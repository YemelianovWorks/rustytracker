use crate::{PlaybackError, PlaybackResult, PlaybackState};
use rustytracker_core::Module;
use std::io::{Seek, SeekFrom, Write};

pub const WAV_HEADER_SIZE: u64 = 44;
pub const WAV_FRAME_BYTES: u64 = 4;
pub const WAV_MAX_SAMPLE_RATE: u32 = 192_000;
pub const WAV_MAX_RENDER_SECONDS: u64 = 3600;
pub const WAV_MEMORY_LIMIT: u64 = 256 * 1024 * 1024;
const RIFF_OVERHEAD: u64 = 36;
const WAV_CHANNELS: u16 = 2;
const WAV_BITS_PER_SAMPLE: u16 = 16;
const WAV_FORMAT_CHUNK_SIZE: u32 = 16;
const WAV_FORMAT_PCM: u16 = 1;

pub fn wav_byte_len(frames: u64) -> PlaybackResult<u64> {
    let data = frames
        .checked_mul(WAV_FRAME_BYTES)
        .ok_or(PlaybackError::WavSizeOverflow)?;
    let riff = data
        .checked_add(RIFF_OVERHEAD)
        .ok_or(PlaybackError::WavSizeOverflow)?;
    if riff > u64::from(u32::MAX) {
        return Err(PlaybackError::WavSizeOverflow);
    }
    data.checked_add(WAV_HEADER_SIZE)
        .ok_or(PlaybackError::WavSizeOverflow)
}

pub fn validate_wav_render(sample_rate: u32, frames: u64) -> PlaybackResult<u64> {
    if !(crate::PLAYBACK_MIN_SAMPLE_RATE..=WAV_MAX_SAMPLE_RATE).contains(&sample_rate) {
        return Err(PlaybackError::InvalidSampleRate { sample_rate });
    }
    let maximum = u64::from(sample_rate)
        .checked_mul(WAV_MAX_RENDER_SECONDS)
        .ok_or(PlaybackError::WavSizeOverflow)?;
    if frames == 0 || frames > maximum {
        return Err(PlaybackError::WavSizeOverflow);
    }
    sample_rate
        .checked_mul(WAV_FRAME_BYTES as u32)
        .ok_or(PlaybackError::WavSizeOverflow)?;
    wav_byte_len(frames)
}

fn io_error(error: std::io::Error) -> PlaybackError {
    PlaybackError::WavWriteFailed { kind: error.kind() }
}

pub(crate) fn render<W: Write + Seek>(
    playback: &mut PlaybackState,
    module: &Module,
    rate: u32,
    frames: u64,
    output: &mut W,
    memory_limit: Option<u64>,
) -> PlaybackResult<u64> {
    validate_wav_render(rate, frames)?;
    let start = output.stream_position().map_err(io_error)?;
    output
        .write_all(&[0; WAV_HEADER_SIZE as usize])
        .map_err(io_error)?;
    let mut written = 0_u64;
    for _ in 0..frames {
        if playback.song_ended() {
            break;
        }
        if memory_limit
            .is_some_and(|limit| WAV_HEADER_SIZE + (written + 1) * WAV_FRAME_BYTES > limit)
        {
            return Err(PlaybackError::WavAllocationLimit);
        }
        let (left, right) = playback.render_raw_stereo_frame(module, rate)?;
        let mut pcm = [0; WAV_FRAME_BYTES as usize];
        pcm[..2].copy_from_slice(
            &(left.clamp(i32::from(i16::MIN), i32::from(i16::MAX)) as i16).to_le_bytes(),
        );
        pcm[2..].copy_from_slice(
            &(right.clamp(i32::from(i16::MIN), i32::from(i16::MAX)) as i16).to_le_bytes(),
        );
        output.write_all(&pcm).map_err(io_error)?;
        written += 1;
    }
    let data_size = u32::try_from(
        written
            .checked_mul(WAV_FRAME_BYTES)
            .ok_or(PlaybackError::WavSizeOverflow)?,
    )
    .map_err(|_| PlaybackError::WavSizeOverflow)?;
    let riff_size = data_size
        .checked_add(RIFF_OVERHEAD as u32)
        .ok_or(PlaybackError::WavSizeOverflow)?;
    let byte_rate = rate
        .checked_mul(WAV_FRAME_BYTES as u32)
        .ok_or(PlaybackError::WavSizeOverflow)?;
    let mut header = [0; WAV_HEADER_SIZE as usize];
    header[0..4].copy_from_slice(b"RIFF");
    header[4..8].copy_from_slice(&riff_size.to_le_bytes());
    header[8..12].copy_from_slice(b"WAVE");
    header[12..16].copy_from_slice(b"fmt ");
    header[16..20].copy_from_slice(&WAV_FORMAT_CHUNK_SIZE.to_le_bytes());
    header[20..22].copy_from_slice(&WAV_FORMAT_PCM.to_le_bytes());
    header[22..24].copy_from_slice(&WAV_CHANNELS.to_le_bytes());
    header[24..28].copy_from_slice(&rate.to_le_bytes());
    header[28..32].copy_from_slice(&byte_rate.to_le_bytes());
    header[32..34].copy_from_slice(&(WAV_FRAME_BYTES as u16).to_le_bytes());
    header[34..36].copy_from_slice(&WAV_BITS_PER_SAMPLE.to_le_bytes());
    header[36..40].copy_from_slice(b"data");
    header[40..44].copy_from_slice(&data_size.to_le_bytes());
    let end = output.stream_position().map_err(io_error)?;
    output.seek(SeekFrom::Start(start)).map_err(io_error)?;
    output.write_all(&header).map_err(io_error)?;
    output.seek(SeekFrom::Start(end)).map_err(io_error)?;
    output.flush().map_err(io_error)?;
    Ok(written)
}
