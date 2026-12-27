//! What each channel sounds like right now, for drawing. The audio thread
//! notes where every channel is in its sample; the drawing thread reads the
//! sample from there on.

use crate::editor::RtEditor;
use crate::preview::RtPreview;
use crate::RtSong;
use rustytracker_core::{FrequencyTable, Module, Sample, SampleData, SampleLoopKind};
use rustytracker_play::{PlaybackChannelState, PlaybackState, PreviewVoice};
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
pub(crate) fn speed(channel: &PlaybackChannelState, table: FrequencyTable) -> f64 {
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
        let song_level = if playback.song_ended() {
            0.0
        } else {
            f64::from(playback.global_volume()) / 255.0
        };
        self.note_channels(playback.channels(), song_level, module);
    }

    /// As `note`, for a single note.
    pub fn note_preview(&self, voice: &PreviewVoice, module: &Module) {
        let level = if voice.is_active() { 1.0 } else { 0.0 };
        self.note_channels(std::slice::from_ref(voice.channel()), level, module);
    }

    fn note_channels(&self, channels: &[PlaybackChannelState], song_level: f64, module: &Module) {
        let table = module.header.frequency_table;
        for (scope, channel) in self.0.iter().zip(channels) {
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

    /// Writes where sample `number` is being played, and returns how often.
    fn places(&self, module: &Module, number: usize, muted: u32, places: &mut [RtPlace]) -> usize {
        let Some(sample) = module.samples.get(number) else {
            return 0;
        };
        let mut count = 0;
        for (index, scope) in self.0.iter().enumerate() {
            let place = scope.place.load(Ordering::Relaxed);
            let level = (place & 0xffff) as f64 / FULL_LEVEL;
            let is_muted = muted & 1 << index != 0;
            let is_it = (place >> 16 & 0xffff) as usize == number;
            if level > 0.0 && is_it && !is_muted && count < places.len() {
                places[count] = RtPlace {
                    frame: folded(sample, (place >> 32) as usize) as u32,
                    speed: f64::from_bits(scope.speed.load(Ordering::Relaxed)) as f32,
                    level: level as f32,
                };
                count += 1;
            }
        }
        count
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

/// Where a sample is being played, in frames, and frames a second.
#[repr(C)]
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct RtPlace {
    pub frame: u32,
    pub speed: f32,
    pub level: f32,
}

/// The frame of the sample that is played after `frame` frames.
fn folded(sample: &Sample, frame: usize) -> usize {
    let (start, length) = (sample.loop_start as usize, sample.loop_length as usize);
    match sample.loop_kind {
        _ if length == 0 || frame < start + length => frame,
        SampleLoopKind::None => frame,
        SampleLoopKind::Forward => start + (frame - start) % length,
        SampleLoopKind::PingPong => {
            let place = (frame - start) % (length * 2);
            start + place.min(length * 2 - 1 - place)
        }
    }
}

/// The value at a frame, counted on through the loop, from -1 to 1.
fn value(sample: &Sample, frame: usize) -> f64 {
    let frame = folded(sample, frame);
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

/// Writes where a sample is being played by the song, and returns how many
/// places there are.
///
/// # Safety
/// As for `rt_song_scope`, `editor` must be a live editor that nothing else is
/// changing, and `places` must point to `capacity` writable places.
#[no_mangle]
pub unsafe extern "C" fn rt_song_sample_places(
    song: *const RtSong,
    editor: *const RtEditor,
    instrument: usize,
    slot: usize,
    places: *mut RtPlace,
    capacity: usize,
) -> usize {
    let song = &*song;
    let places = std::slice::from_raw_parts_mut(places, capacity);
    let muted = song.muted.load(Ordering::Relaxed);
    let module = &*song.module.get();
    let number = (*editor).sample_index(instrument, slot);
    number.map_or(0, |number| {
        song.scopes.places(module, number, muted, places)
    })
}

/// As `rt_song_sample_places`, for a note played by itself.
///
/// # Safety
/// `preview` must be a live preview, used by no other thread except one that
/// may be rendering it, and the rest as for `rt_song_sample_places`.
#[no_mangle]
pub unsafe extern "C" fn rt_preview_sample_places(
    preview: *const RtPreview,
    editor: *const RtEditor,
    instrument: usize,
    slot: usize,
    places: *mut RtPlace,
    capacity: usize,
) -> usize {
    let preview = &*preview;
    let places = std::slice::from_raw_parts_mut(places, capacity);
    let number = (*editor).sample_index(instrument, slot);
    number.map_or(0, |number| {
        (preview.scopes).places(&preview.module, number, 0, places)
    })
}

/// As `rt_song_scope`, for a note played by itself.
///
/// # Safety
/// `preview` must be a live preview, used by no other thread except one that
/// may be rendering it, and `points` must point to `count` writable floats.
#[no_mangle]
pub unsafe extern "C" fn rt_preview_scope(
    preview: *const RtPreview,
    seconds: f64,
    points: *mut f32,
    count: usize,
) -> bool {
    let preview = &*preview;
    let points = std::slice::from_raw_parts_mut(points, count);
    preview.scopes.draw(&preview.module, 0, seconds, points)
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
    fn a_note_shows_where_its_sample_is() {
        use crate::preview::*;
        const RATE: u32 = 48_000;
        const COUNT: usize = 48;
        let editor = rt_editor_new();
        unsafe {
            let cell = RtCell {
                order: 0,
                row: 0,
                channel: 2,
            };
            assert!(rt_editor_set_note(editor, cell, 49, 1));
            let song = rt_editor_song(editor, 0, 0, null_mut(), 0);
            let preview = rt_preview_new(editor);
            let (mut left, mut right) = ([0f32; COUNT], [0f32; COUNT]);
            let mut places = [RtPlace::default(); 4];
            let at = places.as_mut_ptr();
            let of_song = |instrument| rt_song_sample_places(song, editor, instrument, 0, at, 4);
            let of_note =
                |instrument| rt_preview_sample_places(preview, editor, instrument, 0, at, 4);
            assert_eq!((of_song(0), of_note(0)), (0, 0));

            rt_song_render(song, RATE, left.as_mut_ptr(), right.as_mut_ptr(), COUNT);
            assert_eq!((of_song(0), of_song(1), of_song(99)), (1, 0, 0));
            let first = *at;
            assert!(first.speed > 0.0 && first.level > 0.0);
            rt_song_set_muted(song, 1 << 2);
            assert_eq!(of_song(0), 0);

            rt_preview_note(preview, 1, 49);
            let mut render =
                || rt_preview_render(preview, RATE, left.as_mut_ptr(), right.as_mut_ptr(), COUNT);
            render();
            assert_eq!((of_note(0), of_note(1)), (1, 0));
            assert_eq!((*at).frame, first.frame);
            render();
            assert_eq!(of_note(0), 1);
            assert_ne!((*at).frame, first.frame, "it moves on");
            let mut points = [0f32; 16];
            assert!(rt_preview_scope(preview, 0.01, points.as_mut_ptr(), 16));
            assert!(points.iter().any(|point| *point != 0.0));
            rt_preview_note(preview, 1, 0);
            render();
            assert_eq!(of_note(0), 0);
            assert!(!rt_preview_scope(preview, 0.01, points.as_mut_ptr(), 16));
            rt_preview_free(preview);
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
