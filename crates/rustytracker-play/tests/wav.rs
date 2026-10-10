use rustytracker_core::{FrequencyTable, Module, Pattern};
use rustytracker_play::{
    validate_wav_render, wav_byte_len, PlaybackError, PlaybackState, WAV_FRAME_BYTES,
};
use std::io::Cursor;
#[test]
fn riff_size_boundaries_and_invalid_rates_are_checked_without_allocation() {
    let limit = (u64::from(u32::MAX) - 36) / WAV_FRAME_BYTES;
    assert!(wav_byte_len(limit).is_ok());
    for frames in [limit + 1, u64::MAX] {
        assert_eq!(wav_byte_len(frames), Err(PlaybackError::WavSizeOverflow));
    }
    for rate in [0, 192001, 2_000_000_000] {
        assert_eq!(
            validate_wav_render(rate, 1),
            Err(PlaybackError::InvalidSampleRate { sample_rate: rate })
        );
    }
    assert!(validate_wav_render(1, 1).is_ok());
    assert!(validate_wav_render(192000, 1).is_ok());
    assert!(validate_wav_render(1, 0).is_err());
    assert!(validate_wav_render(1, 3601).is_err());
}
#[test]
fn stream_and_memory_wrappers_write_identical_headers_and_pcm() {
    for rate in [1, 8000, 44100, 192000] {
        let mut m = Module::empty_with_channels(1).unwrap();
        m.patterns = vec![Pattern::new(1, 1, 2)];
        m.header.frequency_table = FrequencyTable::Amiga;
        let mut memory = PlaybackState::start(&m).unwrap();
        let mut stream = memory.clone();
        let wav = memory.render_to_wav_bounded(&m, rate, 1).unwrap();
        let mut output = Cursor::new(Vec::new());
        assert_eq!(stream.render_wav_to(&m, rate, 1, &mut output).unwrap(), 1);
        assert_eq!(wav, output.into_inner());
        assert_eq!(wav.len(), 48);
    }
}
#[test]
fn failed_writer_returns_error() {
    struct Broken;
    impl std::io::Write for Broken {
        fn write(&mut self, _: &[u8]) -> std::io::Result<usize> {
            Err(std::io::ErrorKind::PermissionDenied.into())
        }
        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }
    impl std::io::Seek for Broken {
        fn seek(&mut self, _: std::io::SeekFrom) -> std::io::Result<u64> {
            Ok(0)
        }
    }
    let m = Module::empty();
    let mut p = PlaybackState::start(&m).unwrap();
    assert_eq!(
        p.render_wav_to(&m, 44100, 1, &mut Broken),
        Err(PlaybackError::WavWriteFailed {
            kind: std::io::ErrorKind::PermissionDenied
        })
    );
}
