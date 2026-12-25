//! C interface of the playback engine for the iOS app.
//!
//! The audio thread renders while the main thread reads the position, so the
//! engine sits in an `UnsafeCell` only `rt_song_render` touches, and the
//! position is published through an atomic.

use rustytracker_core::Module;
use rustytracker_play::{PlaybackSettings, PlaybackState};
use rustytracker_xm::XM_HEADER_SIGNATURE;
use std::cell::UnsafeCell;
use std::ffi::{c_char, CString};
use std::sync::atomic::{AtomicU64, Ordering};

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
    module: Module,
    title: CString,
    playback: UnsafeCell<PlaybackState>,
    position: AtomicU64,
}

fn open(bytes: &[u8]) -> Result<RtSong, String> {
    let module = if bytes.starts_with(XM_HEADER_SIGNATURE) {
        rustytracker_xm::parse_xm_module(bytes)
            .map_err(|error| format!("This XM file is damaged ({error:?})"))?
    } else {
        rustytracker_mod::parse_mod_module(bytes)
            .map_err(|error| format!("Not a readable XM or MOD file ({error})"))?
    };
    let playback = PlaybackState::start_with_settings(&module, PlaybackSettings::default())
        .map_err(|error| format!("This song cannot be played ({error:?})"))?;
    let title = module.header.title.as_str().replace('\0', " ");
    let position = AtomicU64::new(position_of(&playback).pack());
    Ok(RtSong {
        module,
        title: CString::new(title).unwrap_or_default(),
        playback: UnsafeCell::new(playback),
        position,
    })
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
/// `error` must be null or point to `capacity` writable bytes.
unsafe fn write_error(message: &str, error: *mut c_char, capacity: usize) {
    if error.is_null() || capacity == 0 {
        return;
    }
    let mut length = message.len().min(capacity - 1);
    while !message.is_char_boundary(length) {
        length -= 1;
    }
    std::ptr::copy_nonoverlapping(message.as_ptr(), error.cast::<u8>(), length);
    *error.add(length) = 0;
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
    match open(bytes) {
        Ok(song) => Box::into_raw(Box::new(song)),
        Err(message) => {
            write_error(&message, error, error_capacity);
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
    let module = &(*song).module;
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
    // At 0 Hz a tick never fills up, so the engine would not return.
    let mut failed = sample_rate == 0
        || RtSongPosition::unpack(song.position.load(Ordering::Relaxed)).state
            == RtSongState::Failed;

    for (left, right) in left.iter_mut().zip(right) {
        let frame = if failed {
            (0, 0)
        } else {
            playback
                .render_raw_stereo_frame(&song.module, sample_rate)
                .unwrap_or_else(|_| {
                    failed = true;
                    (0, 0)
                })
        };
        *left = normalize(frame.0);
        *right = normalize(frame.1);
    }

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

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CStr;

    const RATE: u32 = 48_000;

    /// A 4-channel MOD playing one square-wave note: rows 0-3, then rows
    /// 60-63 of the same pattern, where the song ends by itself.
    fn tiny_mod() -> Vec<u8> {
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
            .starts_with("Not a readable XM or MOD"));
        let mut xm = XM_HEADER_SIGNATURE.to_vec();
        xm.push(0);
        assert!(open_song(&xm)
            .unwrap_err()
            .starts_with("This XM file is damaged"));
        assert!(unsafe { rt_song_open(std::ptr::null(), 0, std::ptr::null_mut(), 0) }.is_null());
        unsafe { rt_song_free(std::ptr::null_mut()) };
    }

    #[test]
    fn long_reasons_are_cut_at_a_character() {
        let mut error = [1 as c_char; 4];
        unsafe { write_error("abїї", error.as_mut_ptr(), error.len()) };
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
}
