//! C interface of the playback engine for the iOS app.
//!
//! The audio thread renders while the main thread reads the position, so the
//! engine sits in an `UnsafeCell` only `rt_song_render` touches, and the
//! position is published through an atomic. An edited song reaches the audio
//! thread through a one-place mailbox, and the old one comes back through
//! another, so the audio thread neither locks nor frees.

mod draft;
mod editor;
mod effects;
mod export;
mod heard;
mod instrument;
mod new_song;
mod pattern_text;
mod picture;
mod preview;
mod sample_tools;
mod scope;
mod song_tools;

use editor::RtEditor;
use heard::Heard;
use rustytracker_core::{Module, Pattern};
use rustytracker_play::{MixerTrackControl, PlaybackSettings, PlaybackState, Repeat};
use rustytracker_xm::XM_HEADER_SIGNATURE;
use scope::Scopes;
use std::cell::UnsafeCell;
use std::ffi::{c_char, CString};
use std::ptr::null_mut;
use std::sync::atomic::{AtomicBool, AtomicPtr, AtomicU32, AtomicU64, Ordering};
use std::sync::Arc;

const PCM16_MIN: i32 = -32_768;
const PCM16_MAX: i32 = 32_767;
const PCM16_NORMALIZATION: f32 = 32_768.0;

#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RtSongInfo {
    pub channels: u16,
    pub orders: u16,
    pub patterns: u16,
    pub is_mod: u8,
}

#[repr(u32)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RtSongState {
    Playing = 0,
    Ended = 1,
    Failed = 2,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RtSongPosition {
    pub order: u16,
    pub row: u16,
    pub state: RtSongState,
}

impl RtSongPosition {
    fn pack(self) -> u64 {
        u64::from(self.order) | u64::from(self.row) << 16 | u64::from(self.state as u32) << 32
    }

    fn unpack(value: u64) -> Self {
        Self {
            order: value as u16,
            row: (value >> 16) as u16,
            state: match value >> 32 {
                0 => RtSongState::Playing,
                1 => RtSongState::Ended,
                _ => RtSongState::Failed,
            },
        }
    }
}

pub struct RtSong {
    /// The song as the main thread sees it, and as the audio thread plays it.
    module: UnsafeCell<Arc<Module>>,
    playing: UnsafeCell<Arc<Module>>,
    /// Mailboxes to and from the audio thread, holding `Arc::into_raw` or null.
    next: AtomicPtr<Module>,
    played: AtomicPtr<Module>,
    /// Silenced channels, one bit each, and what the mixer was last told.
    muted: AtomicU32,
    mixed_muted: UnsafeCell<u32>,
    /// An `RtRepeat`.
    repeat: AtomicU32,
    surround: AtomicBool,
    title: CString,
    playback: UnsafeCell<PlaybackState>,
    position: AtomicU64,
    scopes: Scopes,
    heard: Heard,
}

/// Empties a mailbox and frees what was in it.
fn discard(mailbox: &AtomicPtr<Module>, replacement: *mut Module) {
    let old = mailbox.swap(replacement, Ordering::AcqRel);
    if !old.is_null() {
        // SAFETY: mailboxes only hold pointers from `Arc::into_raw`, and the
        // swap makes this thread the only owner.
        drop(unsafe { Arc::from_raw(old) });
    }
}

impl Drop for RtSong {
    fn drop(&mut self) {
        discard(&self.next, null_mut());
        discard(&self.played, null_mut());
    }
}

impl RtSong {
    /// Picks up an edited song, muted channels, surround sound and what to repeat. Audio thread only.
    ///
    /// # Safety
    /// No other thread may be rendering.
    unsafe fn receive(&self, playback: &mut PlaybackState) {
        // Wait while the last song has not been taken back.
        if self.played.load(Ordering::Acquire).is_null() {
            let next = self.next.swap(null_mut(), Ordering::AcqRel);
            if !next.is_null() {
                let old = std::mem::replace(&mut *self.playing.get(), Arc::from_raw(next));
                self.played
                    .store(Arc::into_raw(old).cast_mut(), Ordering::Release);
            }
        }
        playback.set_repeat(match self.repeat.load(Ordering::Relaxed) {
            1 => Repeat::Song,
            2 => Repeat::Pattern,
            _ => Repeat::Off,
        });
        playback.set_surround(self.surround.load(Ordering::Relaxed));
        let muted = self.muted.load(Ordering::Relaxed);
        if muted != *self.mixed_muted.get() {
            *self.mixed_muted.get() = muted;
            playback.set_track_controls(&std::array::from_fn::<_, 32, _>(|channel| {
                MixerTrackControl {
                    muted: muted & 1 << channel != 0,
                    ..MixerTrackControl::default()
                }
            }));
        }
    }
}

/// Whether playback can go on with `new` in place of `old`: only cells differ.
fn same_shape(old: &Module, new: &Module) -> bool {
    old.orders == new.orders
        && old.header == new.header
        && old.instruments.len() == new.instruments.len()
        // A note in the middle of an envelope would run past its new points.
        && (old.instruments.iter().zip(&new.instruments)).all(|(old, new)| {
            old.volume_envelope == new.volume_envelope
                && old.panning_envelope == new.panning_envelope
                && old.pitch_envelope == new.pitch_envelope
        })
        && old.samples.len() == new.samples.len()
        && old.patterns.len() == new.patterns.len()
        && (old.patterns.iter().zip(&new.patterns))
            .all(|(old, new)| (old.rows(), old.channels()) == (new.rows(), new.channels()))
}

/// About half an hour of music. Songs that loop would otherwise be searched
/// forever for a row they never play.
const SEEK_TICK_LIMIT: usize = 100_000;

fn read_module(bytes: &[u8]) -> Result<Module, String> {
    if bytes.starts_with(XM_HEADER_SIGNATURE) {
        rustytracker_xm::parse_xm_module(bytes)
            .map_err(|error| format!("This XM file is damaged ({error:?})"))
    } else if let Some(imported) = rustytracker_import::import(bytes) {
        imported.map_err(|error| format!("This song is damaged ({error})"))
    } else {
        rustytracker_mod::parse_mod_module(bytes)
            .map_err(|error| format!("Not a readable XM, MOD, S3M or IT file ({error})"))
    }
}

fn start(module: &Module) -> Result<PlaybackState, String> {
    PlaybackState::start_with_settings(module, PlaybackSettings::default())
        .map_err(|error| format!("This song cannot be played ({error:?})"))
}

/// Playback that has just reached `row` of `order`, with the tempo, volumes
/// and instruments the song has set by then. `None` if the song never plays it.
fn play_up_to(module: &Module, order: u16, row: u16) -> Result<Option<PlaybackState>, String> {
    let mut playback = start(module)?;
    for _ in 0..SEEK_TICK_LIMIT {
        let position = position_of(&playback);
        if (position.order, position.row) == (order, row) {
            return Ok(Some(playback));
        }
        if position.state != RtSongState::Playing || playback.advance_tick(module).is_err() {
            break;
        }
    }
    Ok(None)
}

fn song(module: Module, playback: PlaybackState) -> RtSong {
    let title = module.header.title.as_str().replace('\0', " ");
    let position = AtomicU64::new(position_of(&playback).pack());
    let module = Arc::new(module);
    RtSong {
        module: UnsafeCell::new(module.clone()),
        playing: UnsafeCell::new(module),
        next: AtomicPtr::new(null_mut()),
        played: AtomicPtr::new(null_mut()),
        muted: AtomicU32::new(0),
        mixed_muted: UnsafeCell::new(0),
        repeat: AtomicU32::new(0),
        surround: AtomicBool::new(true),
        title: CString::new(title).unwrap_or_default(),
        playback: UnsafeCell::new(playback),
        position,
        scopes: Scopes::default(),
        heard: Heard::default(),
    }
}

fn position_of(playback: &PlaybackState) -> RtSongPosition {
    let clock = playback.clock();
    RtSongPosition {
        order: clock.cursor().order_index() as u16,
        row: clock.cursor().row(),
        state: if playback.song_ended() {
            RtSongState::Ended
        } else {
            RtSongState::Playing
        },
    }
}

fn normalize(sample: i32) -> f32 {
    sample.clamp(PCM16_MIN, PCM16_MAX) as f32 / PCM16_NORMALIZATION
}

/// Copies as much of `message` as fits, always ending with a NUL.
///
/// # Safety
/// `output` must be null or point to `capacity` writable bytes.
unsafe fn write_text(message: &str, output: *mut c_char, capacity: usize) {
    if output.is_null() || capacity == 0 {
        return;
    }
    let mut length = message.len().min(capacity - 1);
    while !message.is_char_boundary(length) {
        length -= 1;
    }
    std::ptr::copy_nonoverlapping(message.as_ptr(), output.cast::<u8>(), length);
    *output.add(length) = 0;
}

/// # Safety
/// `bytes` must be null or point to `length` readable bytes, and `error` must
/// be null or point to `error_capacity` writable bytes.
#[no_mangle]
pub unsafe extern "C" fn rt_song_open(
    bytes: *const u8,
    length: usize,
    error: *mut c_char,
    error_capacity: usize,
) -> *mut RtSong {
    let bytes = if bytes.is_null() {
        &[]
    } else {
        std::slice::from_raw_parts(bytes, length)
    };
    let opened =
        read_module(bytes).and_then(|module| start(&module).map(|playback| song(module, playback)));
    match opened {
        Ok(song) => Box::into_raw(Box::new(song)),
        Err(message) => {
            write_text(&message, error, error_capacity);
            std::ptr::null_mut()
        }
    }
}

/// # Safety
/// `song` must be null or come from `rt_song_open`, and nothing may use it
/// during or after this call.
#[no_mangle]
pub unsafe extern "C" fn rt_song_free(song: *mut RtSong) {
    if !song.is_null() {
        drop(Box::from_raw(song));
    }
}

/// # Safety
/// `song` must be a live song from `rt_song_open`.
#[no_mangle]
pub unsafe extern "C" fn rt_song_info(song: *const RtSong) -> RtSongInfo {
    let module = &*(*song).module.get();
    RtSongInfo {
        channels: module.header.channel_count,
        orders: module.orders.len() as u16,
        patterns: module.patterns.len() as u16,
        is_mod: u8::from(module.header.is_mod),
    }
}

/// # Safety
/// `song` must be a live song from `rt_song_open`.
#[no_mangle]
pub unsafe extern "C" fn rt_song_title(song: *const RtSong) -> *const c_char {
    (*song).title.as_ptr()
}

/// # Safety
/// `song` must be a live song from `rt_song_open` that no other thread is
/// rendering, and `left` and `right` must each point to `frames` writable
/// floats that do not overlap.
#[no_mangle]
pub unsafe extern "C" fn rt_song_render(
    song: *mut RtSong,
    sample_rate: u32,
    left: *mut f32,
    right: *mut f32,
    frames: usize,
) {
    let song = &*song;
    let left = std::slice::from_raw_parts_mut(left, frames);
    let right = std::slice::from_raw_parts_mut(right, frames);
    let playback = &mut *song.playback.get();
    song.receive(playback);
    let module = &**song.playing.get();
    // At 0 Hz a tick never fills up, so the engine would not return.
    let mut failed = sample_rate == 0
        || RtSongPosition::unpack(song.position.load(Ordering::Relaxed)).state
            == RtSongState::Failed;

    for (left, right) in left.iter_mut().zip(&mut *right) {
        let frame = if failed {
            (0, 0)
        } else {
            playback
                .render_raw_stereo_frame(module, sample_rate)
                .unwrap_or_else(|_| {
                    failed = true;
                    (0, 0)
                })
        };
        *left = normalize(frame.0);
        *right = normalize(frame.1);
    }

    song.scopes.note(playback, module);
    song.heard.note(left, right);
    let mut position = position_of(playback);
    if failed {
        position.state = RtSongState::Failed;
    }
    song.position.store(position.pack(), Ordering::Relaxed);
}

/// # Safety
/// `song` must be a live song from `rt_song_open`.
#[no_mangle]
pub unsafe extern "C" fn rt_song_position(song: *const RtSong) -> RtSongPosition {
    RtSongPosition::unpack((*song).position.load(Ordering::Relaxed))
}

/// Plays the song on as it is in `editor` now. Returns false, and changes
/// nothing, if more was edited than cells and samples.
///
/// # Safety
/// `song` and `editor` must be live and not used by another thread, except that
/// one may be rendering the song.
#[no_mangle]
pub unsafe extern "C" fn rt_song_update(song: *const RtSong, editor: *const RtEditor) -> bool {
    let song = &*song;
    let edited = (*editor).module();
    if !same_shape(&*song.module.get(), edited) {
        return false;
    }
    let edited = Arc::new(edited.clone());
    *song.module.get() = edited.clone();
    discard(&song.played, null_mut());
    discard(&song.next, Arc::into_raw(edited).cast_mut());
    true
}

/// # Safety
/// `song` must be a live song from `rt_song_open`.
#[no_mangle]
pub unsafe extern "C" fn rt_song_set_muted(song: *const RtSong, channels: u32) {
    (*song).muted.store(channels, Ordering::Relaxed);
}

/// # Safety
/// `song` must be a live song from `rt_song_open`.
#[no_mangle]
pub unsafe extern "C" fn rt_song_set_repeat(song: *const RtSong, repeat: u32) {
    (*song).repeat.store(repeat, Ordering::Relaxed);
}

/// # Safety
/// `song` must be a live song from `rt_song_open`.
#[no_mangle]
pub unsafe extern "C" fn rt_song_set_surround(song: *const RtSong, is_on: bool) {
    (*song).surround.store(is_on, Ordering::Relaxed);
}

/// # Safety
/// `song` must be a live song from `rt_song_open`.
#[no_mangle]
pub unsafe extern "C" fn rt_song_order_pattern(song: *const RtSong, order: u16) -> u8 {
    let module = &*(*song).module.get();
    let pattern = module.orders.get(usize::from(order));
    pattern.copied().unwrap_or_default()
}

fn pattern_at(module: &Module, order: u16) -> Option<&Pattern> {
    let index = *module.orders.get(usize::from(order))?;
    module.patterns.get(usize::from(index))
}

/// # Safety
/// `song` must be a live song from `rt_song_open`.
#[no_mangle]
pub unsafe extern "C" fn rt_song_order_rows(song: *const RtSong, order: u16) -> u16 {
    pattern_at(&*(*song).module.get(), order).map_or(0, Pattern::rows)
}

/// # Safety
/// `song` must be a live song from `rt_song_open`.
#[no_mangle]
pub unsafe extern "C" fn rt_song_cell_columns(song: *const RtSong) -> usize {
    pattern_text::columns(&*(*song).module.get())
}

/// # Safety
/// `song` must be a live song from `rt_song_open`, and `text` must point to
/// `capacity` writable bytes.
#[no_mangle]
pub unsafe extern "C" fn rt_song_row_text(
    song: *const RtSong,
    order: u16,
    row: u16,
    text: *mut c_char,
    capacity: usize,
) -> usize {
    let module = &*(*song).module.get();
    let columns = pattern_text::columns(module);
    let line = pattern_at(module, order)
        .and_then(|pattern| pattern_text::row(pattern, row, columns))
        .filter(|line| line.len() < capacity)
        .unwrap_or_default();
    write_text(&line, text, capacity);
    line.len()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CStr;

    const RATE: u32 = 48_000;

    /// A 4-channel MOD playing one square-wave note: rows 0-3, then rows
    /// 60-63 of the same pattern, where the song ends by itself.
    pub(crate) fn tiny_mod() -> Vec<u8> {
        let mut bytes = vec![0u8; 1084 + 1024];
        bytes[..4].copy_from_slice(b"Tiny");
        bytes[20 + 22..20 + 24].copy_from_slice(&16u16.to_be_bytes()); // words
        bytes[20 + 25] = 64; // volume
        bytes[20 + 28..20 + 30].copy_from_slice(&16u16.to_be_bytes()); // loop
        bytes[950] = 2; // orders, both pattern 0
        bytes[1080..1084].copy_from_slice(b"M.K.");
        bytes[1084..1088].copy_from_slice(&[0x01, 0xac, 0x10, 0x00]); // C-2
        bytes[1084 + 3 * 16 + 2] = 0x0d; // pattern break on row 3
        bytes[1084 + 3 * 16 + 3] = 0x60; // to row 60
        bytes.extend((0..32).map(|i| if i < 16 { 64u8 } else { 192 }));
        bytes
    }

    fn open_song(bytes: &[u8]) -> Result<*mut RtSong, String> {
        let mut error = [0 as c_char; 200];
        let song =
            unsafe { rt_song_open(bytes.as_ptr(), bytes.len(), error.as_mut_ptr(), error.len()) };
        if song.is_null() {
            let text = unsafe { CStr::from_ptr(error.as_ptr()) };
            return Err(text.to_str().unwrap().to_owned());
        }
        Ok(song)
    }

    #[test]
    fn plays_a_mod_to_its_end_then_stays_silent() {
        let song = open_song(&tiny_mod()).unwrap();
        let (mut left, mut right) = (vec![9.0f32; 512], vec![9.0f32; 512]);
        unsafe {
            let info = rt_song_info(song);
            assert_eq!((info.channels, info.orders, info.is_mod), (4, 2, 1));
            assert_eq!(CStr::from_ptr(rt_song_title(song)).to_str(), Ok("Tiny"));

            let (mut heard, mut last_order) = (false, 0);
            for _ in 0..RATE as usize * 3 / 512 {
                rt_song_render(song, RATE, left.as_mut_ptr(), right.as_mut_ptr(), 512);
                heard |= left.iter().any(|sample| *sample != 0.0);
                assert!(left.iter().chain(&right).all(|s| (-1.0..=1.0).contains(s)));
                last_order = last_order.max(rt_song_position(song).order);
            }
            assert!(heard);
            assert_eq!(last_order, 1);
            assert_eq!(rt_song_position(song).state, RtSongState::Ended);
            assert!(left.iter().chain(&right).all(|sample| *sample == 0.0));
            rt_song_free(song);
        }
    }

    #[test]
    fn repeats_the_song_or_a_pattern() {
        // The song takes about two seconds.
        for (repeat, orders) in [(1, 0..=1), (2, 0..=0)] {
            let song = open_song(&tiny_mod()).unwrap();
            let (mut left, mut right) = (vec![0.0f32; 512], vec![0.0f32; 512]);
            let mut wraps = 0;
            unsafe {
                rt_song_set_repeat(song, repeat);
                let mut last = rt_song_position(song);
                for _ in 0..RATE as usize * 8 / 512 {
                    rt_song_render(song, RATE, left.as_mut_ptr(), right.as_mut_ptr(), 512);
                    let now = rt_song_position(song);
                    assert_eq!(now.state, RtSongState::Playing);
                    assert!(orders.contains(&now.order));
                    wraps += u32::from((now.order, now.row) < (last.order, last.row));
                    last = now;
                }
                assert!(wraps >= 3, "{wraps}");
                rt_song_set_repeat(song, 0);
                for _ in 0..RATE as usize * 3 / 512 {
                    rt_song_render(song, RATE, left.as_mut_ptr(), right.as_mut_ptr(), 512);
                }
                assert_eq!(rt_song_position(song).state, RtSongState::Ended);
                rt_song_free(song);
            }
        }
    }

    #[test]
    fn a_zero_sample_rate_fails_instead_of_hanging() {
        let song = open_song(&tiny_mod()).unwrap();
        let (mut left, mut right) = ([9.0f32; 16], [9.0f32; 16]);
        unsafe {
            rt_song_render(song, 0, left.as_mut_ptr(), right.as_mut_ptr(), 16);
            assert_eq!(rt_song_position(song).state, RtSongState::Failed);
            rt_song_free(song);
        }
        assert!(left.iter().chain(&right).all(|sample| *sample == 0.0));
    }

    #[test]
    fn unreadable_files_give_a_reason() {
        assert!(open_song(b"not a song")
            .unwrap_err()
            .starts_with("Not a readable XM, MOD, S3M or IT"));
        let mut xm = XM_HEADER_SIGNATURE.to_vec();
        xm.push(0);
        assert!(open_song(&xm)
            .unwrap_err()
            .starts_with("This XM file is damaged"));
        assert!(unsafe { rt_song_open(std::ptr::null(), 0, std::ptr::null_mut(), 0) }.is_null());
        unsafe { rt_song_free(std::ptr::null_mut()) };
    }

    #[test]
    fn pattern_rows_are_readable() {
        let song = open_song(&tiny_mod()).unwrap();
        let mut text = [1 as c_char; 100];
        let mut read = |order, row, capacity| unsafe {
            let length = rt_song_row_text(song, order, row, text.as_mut_ptr(), capacity);
            let line = CStr::from_ptr(text.as_ptr()).to_str().unwrap().to_owned();
            assert_eq!(line.len(), length);
            line
        };
        unsafe {
            assert_eq!(
                (rt_song_order_rows(song, 1), rt_song_order_rows(song, 2)),
                (64, 0)
            );
        }
        let first = read(0, 0, 100);
        assert_eq!(first.len(), 4 * 16);
        assert!(first.starts_with("C-"), "{first}");
        assert_eq!(&first[4..6], "01");
        assert!(read(1, 3, 100).contains("D60"));
        assert_eq!(read(0, 64, 100), "");
        assert_eq!(read(2, 0, 100), "");
        assert_eq!(read(0, 0, 64), "", "no room for the NUL");
        unsafe { rt_song_free(song) };
    }

    #[test]
    fn long_reasons_are_cut_at_a_character() {
        let mut error = [1 as c_char; 4];
        unsafe { write_text("abїї", error.as_mut_ptr(), error.len()) };
        assert_eq!(unsafe { CStr::from_ptr(error.as_ptr()) }.to_str(), Ok("ab"));
    }

    #[test]
    fn positions_survive_packing() {
        for state in [
            RtSongState::Playing,
            RtSongState::Ended,
            RtSongState::Failed,
        ] {
            let position = RtSongPosition {
                order: 255,
                row: 1023,
                state,
            };
            assert_eq!(RtSongPosition::unpack(position.pack()), position);
        }
    }

    /// The loudest sample of the next half second.
    unsafe fn peak(song: *mut RtSong) -> f32 {
        let (mut left, mut right) = (vec![0.0f32; 24_000], vec![0.0f32; 24_000]);
        rt_song_render(song, RATE, left.as_mut_ptr(), right.as_mut_ptr(), 24_000);
        left.iter()
            .chain(&right)
            .fold(0.0, |peak, sample| sample.abs().max(peak))
    }

    #[test]
    fn a_playing_song_takes_edits_and_mutes() {
        unsafe {
            let editor = editor::rt_editor_new();
            let song = editor::rt_editor_song(editor, 0, 0, null_mut(), 0);
            assert_eq!(peak(song), 0.0);
            for row in 0..64 {
                let cell = editor::RtCell {
                    order: 0,
                    row,
                    channel: 2,
                };
                assert!(editor::rt_editor_set_note(editor, cell, 49, 1));
                // More updates than the audio thread picks up.
                assert!(rt_song_update(song, editor));
            }
            assert!(peak(song) > 0.01);
            assert_eq!(rt_song_position(song).state, RtSongState::Playing);

            rt_song_set_muted(song, 1 << 2);
            peak(song);
            assert_eq!(peak(song), 0.0);
            rt_song_set_muted(song, 1 << 1);
            assert!(peak(song) > 0.01);

            assert!(editor::rt_editor_add_pattern(editor, 0, false));
            assert!(!rt_song_update(song, editor), "another pattern");
            assert_eq!(rt_song_order_pattern(song, 0), 0);
            rt_song_free(song);
            editor::rt_editor_free(editor);
        }
    }

    #[test]
    fn edits_can_arrive_while_another_thread_renders() {
        struct Shared(*mut RtSong);
        unsafe impl Send for Shared {}
        unsafe {
            let editor = editor::rt_editor_new();
            let song = editor::rt_editor_song(editor, 0, 0, null_mut(), 0);
            let shared = Shared(song);
            let audio = std::thread::spawn(move || {
                let shared = shared;
                for _ in 0..20 {
                    peak(shared.0);
                }
            });
            let mut note = 0;
            while !audio.is_finished() {
                note = note % 90 + 1;
                let cell = editor::RtCell {
                    order: 0,
                    row: u16::from(note) % 64,
                    channel: 0,
                };
                assert!(editor::rt_editor_set_note(editor, cell, note, 1));
                assert!(rt_song_update(song, editor));
                rt_song_set_muted(song, u32::from(note) & 1);
            }
            audio.join().unwrap();
            rt_song_free(song);
            editor::rt_editor_free(editor);
        }
    }
}
