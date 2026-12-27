//! Plays single notes while the song is paused, so they can be heard as they
//! are entered. The main thread asks for a note through an atomic and the
//! audio thread picks the request up at its next buffer.

use crate::scope::Scopes;
use crate::{normalize, RtEditor};
use rustytracker_core::{Module, FIRST_XM_NOTE_VALUE, MAX_XM_NOTES};
use rustytracker_play::{PlaybackSettings, PreviewVoice};
use std::cell::UnsafeCell;
use std::sync::atomic::{AtomicU32, Ordering};

pub struct RtPreview {
    /// The song's instruments, without its patterns.
    pub(crate) module: Module,
    pub(crate) scopes: Scopes,
    /// Touched by `rt_preview_render` only.
    voice: UnsafeCell<Voice>,
    request: AtomicU32,
}

struct Voice {
    preview: PreviewVoice,
    handled: u32,
}

/// The count makes the same note twice in a row two different requests.
fn next_request(last: u32, instrument: u8, note: u8) -> u32 {
    ((last >> 16).wrapping_add(1) << 16) | u32::from(instrument) << 8 | u32::from(note)
}

/// # Safety
/// `editor` must be a live editor that nothing else is changing.
#[no_mangle]
pub unsafe extern "C" fn rt_preview_new(editor: *const RtEditor) -> *mut RtPreview {
    let mut module = (*editor).module().clone();
    module.patterns = Vec::new();
    module.orders = Vec::new();
    Box::into_raw(Box::new(RtPreview {
        module,
        scopes: Scopes::default(),
        voice: UnsafeCell::new(Voice {
            preview: PreviewVoice::new(),
            handled: 0,
        }),
        request: AtomicU32::new(0),
    }))
}

/// # Safety
/// `preview` must be null or come from `rt_preview_new`, and nothing may use
/// it during or after this call.
#[no_mangle]
pub unsafe extern "C" fn rt_preview_free(preview: *mut RtPreview) {
    if !preview.is_null() {
        drop(Box::from_raw(preview));
    }
}

/// # Safety
/// `preview` must be a live preview, and only one thread may ask for notes.
#[no_mangle]
pub unsafe extern "C" fn rt_preview_note(preview: *const RtPreview, instrument: u8, note: u8) {
    let request = &(*preview).request;
    let next = next_request(request.load(Ordering::Relaxed), instrument, note);
    request.store(next, Ordering::Relaxed);
}

/// # Safety
/// As for `rt_song_render`.
#[no_mangle]
pub unsafe extern "C" fn rt_preview_render(
    preview: *mut RtPreview,
    sample_rate: u32,
    left: *mut f32,
    right: *mut f32,
    frames: usize,
) {
    let RtPreview {
        module,
        scopes,
        voice,
        request,
    } = &*preview;
    let left = std::slice::from_raw_parts_mut(left, frames);
    let right = std::slice::from_raw_parts_mut(right, frames);
    let voice = &mut *voice.get();

    let request = request.load(Ordering::Relaxed);
    if request != voice.handled {
        voice.handled = request;
        let [note, instrument, ..] = request.to_le_bytes();
        voice.preview.note_off();
        if (FIRST_XM_NOTE_VALUE..=MAX_XM_NOTES).contains(&note) {
            // An instrument without a sample is silent, as it is in the song.
            let settings = PlaybackSettings::default();
            let _ = voice.preview.note_on(module, instrument, note, settings);
        }
    }

    for (left, right) in left.iter_mut().zip(right) {
        let frame = if sample_rate == 0 {
            (0, 0)
        } else {
            let frame = voice.preview.render_stereo_frame(module, sample_rate);
            frame.unwrap_or_else(|_| {
                voice.preview.note_off();
                (0, 0)
            })
        };
        *left = normalize(frame.0);
        *right = normalize(frame.1);
    }
    scopes.note_preview(&voice.preview, module);
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::editor::{rt_editor_free, rt_editor_open};
    use crate::tests::tiny_mod;
    use std::ptr::null_mut;

    #[test]
    fn notes_sound_until_released() {
        let bytes = tiny_mod();
        unsafe {
            let editor = rt_editor_open(bytes.as_ptr(), bytes.len(), null_mut(), 0);
            let preview = rt_preview_new(editor);
            rt_editor_free(editor); // the preview has its own copy
            let is_heard = |rate| {
                let (mut left, mut right) = (vec![9.0f32; 4800], vec![9.0f32; 4800]);
                rt_preview_render(preview, rate, left.as_mut_ptr(), right.as_mut_ptr(), 4800);
                assert!(left.iter().chain(&right).all(|s| (-1.0..=1.0).contains(s)));
                left.iter().any(|sample| *sample != 0.0)
            };
            assert!(!is_heard(48_000));
            rt_preview_note(preview, 1, 49);
            assert!(is_heard(48_000));
            assert!(is_heard(48_000), "the looped sample keeps sounding");
            assert!(!is_heard(0));
            rt_preview_note(preview, 1, 0);
            assert!(!is_heard(48_000));

            // Nothing to play, and none of it may stop the next note.
            for (instrument, note) in [(1, 97), (1, 255), (0, 49), (200, 49), (255, 1)] {
                rt_preview_note(preview, instrument, note);
                is_heard(48_000);
            }
            rt_preview_note(preview, 1, 49);
            assert!(is_heard(48_000));
            rt_preview_free(preview);
        }
    }

    #[test]
    fn repeating_a_note_is_a_new_request() {
        let first = next_request(0, 1, 49);
        assert_ne!(first, next_request(first, 1, 49));
        assert_ne!(next_request(0xffff_0131, 1, 49), 0xffff_0131);
    }
}
