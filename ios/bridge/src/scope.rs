//! What each channel sounds like right now, for drawing. The audio thread
//! notes where every channel is in its sample; the drawing thread reads the
//! sample from there on.

use crate::RtSong;
use rustytracker_core::{FrequencyTable, Module, Sample, SampleData, SampleLoopKind};
use rustytracker_play::{PlaybackChannelState, PlaybackState};
use std::sync::atomic::{AtomicU64, Ordering};

const CHANNELS: usize = 32;
const FULL_LEVEL: f64 = 65_535.0;

/// The frame, sample and loudness of a channel, and frames a second. The two
/// may be from different moments, which cannot be seen.
#[derive(Default)]
struct Channel {
    place: AtomicU64,
    speed: AtomicU64,
}

#[derive(Default)]
pub struct Scopes([Channel; CHANNELS]);

/// Frames a second, as the mixer counts them.
fn speed(channel: &PlaybackChannelState, table: FrequencyTable) -> f64 {
    let period = f64::from(channel.period) + f64::from(channel.period_offset) / 256.0;
    match table {
        _ if period <= 0.0 => 0.0,
        FrequencyTable::Linear => 8_363.0 * ((4_608.0 - period) / 768.0).exp2(),
        FrequencyTable::Amiga => 14_317_056.0 / period,
    }
}

impl Scopes {
    /// Called by the audio thread. A loudness of 0 means silence.
    pub fn note(&self, playback: &PlaybackState, module: &Module) {
        let table = module.header.frequency_table;
        let song_level = if playback.song_ended() {
            0.0
        } else {
            f64::from(playback.global_volume()) / 255.0
        };
        for (scope, channel) in self.0.iter().zip(playback.channels()) {
            let level = song_level * f64::from(channel.volume) / 255.0
                * (f64::from(channel.volume_envelope_val) / 256.0)
                * (f64::from(channel.fadeout_volume) / 65_536.0);
            let place = match channel.sample_index.map(u16::try_from) {
                Some(Ok(number)) if channel.active => {
                    let sample = module.samples.get(usize::from(number));
                    let frame = match sample {
                        // On its way back, as `value` counts on.
                        Some(sample) if channel.sample_backward => {
                            let (start, length) = (sample.loop_start, sample.loop_length);
                            let end = start as usize + length as usize * 2;
                            (end + start as usize).saturating_sub(channel.sample_frame + 1)
                        }
                        _ => channel.sample_frame,
                    };
                    (frame as u64 & 0xffff_ffff) << 32
                        | u64::from(number) << 16
                        | (level * FULL_LEVEL) as u64
                }
                _ => 0,
            };
            scope.place.store(place, Ordering::Relaxed);
            let speed = speed(channel, table).to_bits();
            scope.speed.store(speed, Ordering::Relaxed);
        }
    }

    /// Fills `points` with what the channel plays over the next `seconds`.
    /// False if it is silent.
    fn draw(&self, module: &Module, channel: usize, seconds: f64, points: &mut [f32]) -> bool {
        let Some(scope) = self.0.get(channel) else {
            return false;
        };
        let place = scope.place.load(Ordering::Relaxed);
        let level = (place & 0xffff) as f64 / FULL_LEVEL;
        let sample = module.samples.get((place >> 16 & 0xffff) as usize);
        let Some(sample) = sample.filter(|_| level > 0.0) else {
            return false;
        };
        let speed = f64::from_bits(scope.speed.load(Ordering::Relaxed));
        let step = speed * seconds / points.len().max(1) as f64;
        let start = (place >> 32) as f64;
        for (index, point) in points.iter_mut().enumerate() {
            let frame = (start + step * index as f64) as usize;
            *point = (value(sample, frame) * level) as f32;
        }
        true
    }
}

/// The value at a frame, counted on through the loop, from -1 to 1.
fn value(sample: &Sample, frame: usize) -> f64 {
    let (start, length) = (sample.loop_start as usize, sample.loop_length as usize);
    let frame = match sample.loop_kind {
        _ if length == 0 || frame < start + length => frame,
        SampleLoopKind::None => frame,
        SampleLoopKind::Forward => start + (frame - start) % length,
        SampleLoopKind::PingPong => {
            let place = (frame - start) % (length * 2);
            start + place.min(length * 2 - 1 - place)
        }
    };
    match &sample.data {
        SampleData::Empty => 0.0,
        SampleData::Pcm8(all) => all.get(frame).map_or(0.0, |one| f64::from(*one) / 128.0),
        SampleData::Pcm16(all) => all.get(frame).map_or(0.0, |one| f64::from(*one) / 32_768.0),
    }
}

/// # Safety
/// `song` must be a live song, used by no other thread except one that may be
/// rendering it, and `points` must point to `count` writable floats.
#[no_mangle]
pub unsafe extern "C" fn rt_song_scope(
    song: *const RtSong,
    channel: u16,
    seconds: f64,
    points: *mut f32,
    count: usize,
) -> bool {
    let song = &*song;
    let points = std::slice::from_raw_parts_mut(points, count);
    let is_muted = channel < 32 && song.muted.load(Ordering::Relaxed) & 1 << channel != 0;
    let module = &*song.module.get();
    !is_muted && song.scopes.draw(module, channel.into(), seconds, points)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::editor::*;
    use crate::{rt_song_free, rt_song_render, rt_song_set_muted};
    use std::ptr::null_mut;

    #[test]
    fn scopes_show_what_is_heard() {
        const RATE: u32 = 48_000;
        const COUNT: usize = 480;
        let editor = rt_editor_new();
        let cell = RtCell {
            order: 0,
            row: 0,
            channel: 2,
        };
        unsafe {
            assert!(rt_editor_set_note(editor, cell, 49, 1));
            let song = rt_editor_song(editor, 0, 0, null_mut(), 0);
            let mut points = [0f32; COUNT];
            let mut scope = |channel| {
                let seconds = COUNT as f64 / f64::from(RATE);
                let sounds =
                    rt_song_scope(song, channel, seconds, points.as_mut_ptr(), points.len());
                sounds.then(|| points.to_vec())
            };
            assert!(scope(2).is_none(), "nothing was played yet");
            let (mut left, mut right) = ([0f32; COUNT], [0f32; COUNT]);
            let mut render = || {
                rt_song_render(song, RATE, left.as_mut_ptr(), right.as_mut_ptr(), COUNT);
                left.iter()
                    .zip(&right)
                    .map(|(l, r)| l + r)
                    .collect::<Vec<_>>()
            };
            render();
            let seen = scope(2).unwrap();
            assert!(scope(1).is_none() && scope(40).is_none());
            let heard = render();
            // The mixer smooths steps between frames; the shape is the same.
            let same = seen.iter().zip(&heard);
            let product: f32 = same.map(|(a, b)| a * b).sum();
            let size = |all: &[f32]| all.iter().map(|a| a * a).sum::<f32>().sqrt();
            let likeness = product / size(&seen) / size(&heard);
            assert!(likeness > 0.9, "{likeness}");
            assert!((size(&seen) / size(&heard) - 1.0).abs() < 0.2);
            rt_song_set_muted(song, 1 << 2);
            assert!(scope(2).is_none());
            rt_song_free(song);
            rt_editor_free(editor);
        }
    }

    #[test]
    fn loops_are_followed() {
        let mut sample = Sample {
            data: SampleData::pcm8((0..10).collect()),
            length: 10,
            loop_start: 4,
            loop_length: 3,
            ..Sample::default()
        };
        let read = |sample: &Sample| -> Vec<_> {
            (3..13)
                .map(|at| (value(sample, at) * 128.0) as i8)
                .collect()
        };
        assert_eq!(read(&sample), [3, 4, 5, 6, 7, 8, 9, 0, 0, 0]);
        sample.loop_kind = SampleLoopKind::Forward;
        assert_eq!(read(&sample), [3, 4, 5, 6, 4, 5, 6, 4, 5, 6]);
        sample.loop_kind = SampleLoopKind::PingPong;
        assert_eq!(read(&sample), [3, 4, 5, 6, 6, 5, 4, 4, 5, 6]);
    }
}
