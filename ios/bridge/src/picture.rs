//! What is heard of every note, for drawing it: how loud and how high each
//! channel is in each row, from playing the song without mixing it.

use crate::export::{walk, RtMark};
use crate::scope::speed;
use crate::RtSong;
use rustytracker_core::{Module, Sample, SampleData, SampleLoopKind};
use rustytracker_play::PlaybackState;

const STARTS: u8 = 1;
const VIBRATO: u8 = 2;
const ARPEGGIO: u8 = 4;
const RETRIGGER: u8 = 8;
const OFFSET: u8 = 16;
const RELEASED: u8 = 32;
const SURROUND: u8 = 64;

const BLOCK: usize = 256;
/// Steps of the pitch in an octave.
const OCTAVE: f64 = 24.0;

/// A channel in a row. Nothing is heard there if `instrument` is 0.
#[repr(C)]
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct RtHeard {
    pub instrument: u8,
    /// How loud it is when the row, or a note in it, starts and when the row ends.
    pub start: u8,
    pub end: u8,
    /// The key at both moments, in half semitones.
    pub pitch: u8,
    pub pitch_end: u8,
    /// `RtHeardFlags`.
    pub flags: u8,
    /// When the note starts in sixteenths of the row, then how deep a vibrato is.
    pub detail: u8,
    pub pan: u8,
}

/// How loud a sample is from block to block.
struct Levels(Vec<f32>);

impl Levels {
    fn new(sample: &Sample) -> Self {
        fn peaks<T: Copy>(data: &[T], size: impl Fn(T) -> f32) -> Vec<f32> {
            let peak = |block: &[T]| block.iter().map(|&v| size(v)).fold(0.0, f32::max);
            data.chunks(BLOCK).map(peak).collect()
        }
        Self(match &sample.data {
            SampleData::Pcm8(data) => peaks(data, |v| f32::from(v).abs() / 128.0),
            SampleData::Pcm16(data) => peaks(data, |v| f32::from(v).abs() / 32_768.0),
            SampleData::Empty => Vec::new(),
        })
    }
}

/// The note a channel plays.
#[derive(Clone, Copy, Default)]
struct Voice {
    /// Frames of the sample since its start, not counting back in a loop.
    frame: f64,
    key: f64,
    first_speed: f64,
    pitch: f64,
}

impl Voice {
    fn level(&self, sample: &Sample, levels: &Levels) -> f64 {
        let (start, length) = (sample.loop_start as usize, sample.loop_length as usize);
        let mut frame = self.frame as usize;
        if sample.loop_kind != SampleLoopKind::None && length > 0 && frame >= start + length {
            frame = start + (frame - start) % length;
        }
        if frame >= sample.length as usize {
            return 0.0;
        }
        levels.0.get(frame / BLOCK).copied().unwrap_or(0.0).into()
    }
}

/// Calls `write` with every row played for the first time and its channels.
fn picture(module: &Module, mut write: impl FnMut(RtMark, &[RtHeard])) -> Result<f64, String> {
    let levels: Vec<_> = module.samples.iter().map(Levels::new).collect();
    let channels = usize::from(module.header.channel_count);
    let mut voices = vec![Voice::default(); channels];
    let mut row = vec![RtHeard::default(); channels];
    let mut mark = None;
    let mut tick = 0;
    let length = walk(module, |playback, tick_seconds, reached| {
        if let Some(reached) = reached {
            if let Some(mark) = mark.replace(reached) {
                write(mark, &row);
            }
            row.fill(RtHeard::default());
            tick = 0;
        }
        for ((channel, voice), heard) in (playback.channels().iter()).zip(&mut voices).zip(&mut row)
        {
            hear(module, &levels, playback, (channel, voice), heard, tick);
            voice.frame += speed(channel, module.header.frequency_table) * tick_seconds;
        }
        tick += 1;
    })?;
    if let Some(mark) = mark {
        write(mark, &row);
    }
    Ok(length)
}

fn hear(
    module: &Module,
    levels: &[Levels],
    playback: &PlaybackState,
    (channel, voice): (&rustytracker_play::PlaybackChannelState, &mut Voice),
    heard: &mut RtHeard,
    tick: u16,
) {
    let speed = speed(channel, module.header.frequency_table);
    let starts = channel.triggered;
    if let Some(offset) = starts {
        voice.frame = offset.unwrap_or(0) as f64;
        voice.key = f64::from(channel.key.unwrap_or(0));
        voice.first_speed = speed;
    }
    let sample = channel.sample_index.filter(|_| channel.active);
    let (Some(number), Some(instrument)) = (sample, channel.instrument_index) else {
        heard.end = 0;
        return;
    };
    let (Some(sample), Some(levels)) = (module.samples.get(number), levels.get(number)) else {
        return;
    };
    let level = f64::from(playback.global_volume()) / 255.0 * f64::from(channel.volume) / 255.0
        * (f64::from(channel.volume_envelope_val) / 256.0)
        * (f64::from(channel.fadeout_volume) / 65_536.0)
        * voice.level(sample, levels);
    let level = (level * 255.0).ceil().min(255.0) as u8;

    let mut flags = heard.flags;
    let mut depth = 0;
    for effect in &channel.active_effects {
        flags |= match effect.effect {
            0x04 | 0x06 => {
                depth = channel.vibrato_depth.iter().copied().max().unwrap_or(0) & 15;
                VIBRATO
            }
            0x20 => ARPEGGIO,
            0x1b | 0x39 => RETRIGGER,
            _ => 0,
        };
    }
    if !channel.keyon {
        flags |= RELEASED;
    }
    if channel.is_surround {
        flags |= SURROUND;
    }
    // These wander around the pitch, which the flags say already.
    if starts.is_some() || flags & (VIBRATO | ARPEGGIO) == 0 {
        let moved = if voice.first_speed > 0.0 && speed > 0.0 {
            (speed / voice.first_speed).log2() * OCTAVE
        } else {
            0.0
        };
        voice.pitch = (voice.key * 2.0 + moved).clamp(0.0, 255.0);
    }
    let pitch = voice.pitch.round() as u8;

    let is_new = starts.is_some() && heard.flags & STARTS == 0;
    if is_new {
        flags = flags & !RELEASED | STARTS;
        if starts.flatten().is_some_and(|offset| offset > 0) {
            flags |= OFFSET;
        }
        let speed = playback.clock().timing().tick_speed.max(1);
        heard.detail = ((tick * 16 / speed).min(15) as u8) << 4;
    }
    if is_new || heard.instrument == 0 {
        heard.start = level;
        heard.pitch = pitch;
    }
    heard.instrument = (instrument + 1).min(255) as u8;
    heard.end = level;
    heard.pitch_end = pitch;
    heard.flags = flags;
    heard.detail = heard.detail & 0xf0 | depth.max(heard.detail & 15);
    heard.pan = channel.panning;
}

/// As `rt_song_timeline`, and writes what is heard of each channel in these rows.
///
/// # Safety
/// `song` must be a live song that nothing updates during this call, `marks` must
/// point to `rows` writable marks, `heard` to as many for every channel, and
/// `length` to a writable number.
#[no_mangle]
pub unsafe extern "C" fn rt_song_picture(
    song: *const RtSong,
    marks: *mut RtMark,
    rows: usize,
    heard: *mut RtHeard,
    length: *mut f64,
) -> usize {
    let mut count = 0;
    let seconds = picture(&*(*song).module.get(), |mark, row| {
        if count < rows {
            marks.add(count).write(mark);
            let place = heard.add(count * row.len());
            place.copy_from_nonoverlapping(row.as_ptr(), row.len());
            count += 1;
        }
    });
    *length = seconds.unwrap_or(0.0);
    count
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::read_module;
    use crate::tests::tiny_mod;

    #[test]
    fn a_note_is_heard_until_the_song_ends() {
        let module = read_module(&tiny_mod()).unwrap();
        let mut rows = Vec::new();
        let length = picture(&module, |mark, row| rows.push((mark.row, row.to_vec()))).unwrap();
        assert!(length > 0.0);
        let first = rows[0].1[0];
        assert_eq!((first.instrument, first.flags), (1, STARTS));
        assert!(first.start > 100, "{first:?}");
        // The sample is looped, so the note goes on without starting again.
        let next = rows[1].1[0];
        assert_eq!(
            (next.instrument, next.flags, next.pitch),
            (1, 0, first.pitch)
        );
        assert_eq!(next.start, first.end);
        assert_eq!(rows[0].1[1], RtHeard::default());
    }

    #[test]
    #[ignore = "needs songs"]
    fn real_songs_take_little_time() {
        for path in std::fs::read_to_string(std::env::var("SONGS").unwrap())
            .unwrap()
            .lines()
        {
            let module = read_module(&std::fs::read(path).unwrap()).unwrap();
            let started = std::time::Instant::now();
            let (mut rows, mut full) = (0, 0);
            let length = picture(&module, |_, row| {
                rows += 1;
                full += row.iter().filter(|heard| heard.end > 0).count();
            });
            let name = path.rsplit('/').next().unwrap();
            println!(
                "TIME {:4} ms {rows} rows {full} heard {length:?} {name}",
                started.elapsed().as_millis()
            );
        }
    }
}
