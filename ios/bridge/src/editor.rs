//! Editing for the iOS app. The editor owns the song being changed; playback
//! gets copies of it, so an edit never touches what the audio thread reads.

use crate::effects::{RtEffect, UNKNOWN, VOLUME};
use crate::{play_up_to, read_module, song, start, write_text, RtSong};
use rustytracker_core::validation::validate_module_for_export;
use rustytracker_core::{Module, Note, FIRST_XM_NOTE_VALUE, MAX_XM_NOTES, NOTE_OFF_VALUE};
use rustytracker_edit::ModuleEditor;
use std::ffi::c_char;

/// Matches `RT_VOLUME_COLUMN` in the C header.
const VOLUME_COLUMN: u8 = 0;
const NO_EFFECT: RtEffect = RtEffect {
    number: 0,
    operand: 0,
};

pub struct RtEditor(ModuleEditor);

#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RtCell {
    pub order: u16,
    pub row: u16,
    pub channel: u16,
}

impl RtEditor {
    pub(crate) fn module(&self) -> &Module {
        self.0.module()
    }

    fn pattern(&self, order: u16) -> Option<usize> {
        let index = usize::from(*self.0.module().orders.get(usize::from(order))?);
        (index < self.0.module().patterns.len()).then_some(index)
    }

    fn set_note(&mut self, cell: RtCell, note: u8, instrument: u8) -> bool {
        let (note, instrument) = match note {
            FIRST_XM_NOTE_VALUE..=MAX_XM_NOTES => (Note::Key(note), instrument),
            // Note offs are written without an instrument.
            NOTE_OFF_VALUE => (Note::Off, 0),
            _ => return false,
        };
        self.pattern(cell.order).is_some_and(|pattern| {
            self.0
                .set_note_with_instrument(pattern, cell.channel, cell.row, note, instrument)
                .is_ok()
        })
    }

    fn effect(&self, cell: RtCell, column: u8) -> Option<RtEffect> {
        let pattern = &self.module().patterns[self.pattern(cell.order)?];
        let cell = pattern.cell(cell.channel, cell.row).ok()?;
        cell.effects
            .get(usize::from(column))
            .map(|effect| RtEffect::from(*effect))
    }

    fn set_effect(&mut self, cell: RtCell, column: u8, effect: RtEffect) -> bool {
        // XM keeps a volume and an effect; other things in the volume column
        // could be lost when the song is saved.
        let fits = column != VOLUME_COLUMN || effect.number == VOLUME || effect == NO_EFFECT;
        if !fits || self.effect(cell, column) == Some(effect) {
            return false;
        }
        let (Some(pattern), Some(command)) = (self.pattern(cell.order), effect.to_engine()) else {
            return false;
        };
        self.0
            .set_effect(pattern, cell.channel, cell.row, column, command)
            .is_ok()
    }

    fn xm(&self) -> Result<Vec<u8>, String> {
        let checked = validate_module_for_export(self.0.module(), "xm");
        if !checked.is_valid() {
            return Err(checked.errors.join("; "));
        }
        rustytracker_xm::write_xm_module(self.0.module())
            .map_err(|error| format!("This song cannot be stored as XM ({error:?})"))
    }
}

/// # Safety
/// As for `rt_song_open`.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_open(
    bytes: *const u8,
    length: usize,
    error: *mut c_char,
    error_capacity: usize,
) -> *mut RtEditor {
    let bytes = if bytes.is_null() {
        &[]
    } else {
        std::slice::from_raw_parts(bytes, length)
    };
    match read_module(bytes) {
        Ok(module) => Box::into_raw(Box::new(RtEditor(ModuleEditor::new(module)))),
        Err(message) => {
            write_text(&message, error, error_capacity);
            std::ptr::null_mut()
        }
    }
}

/// # Safety
/// `editor` must be null or come from `rt_editor_open`, and nothing may use it
/// during or after this call.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_free(editor: *mut RtEditor) {
    if !editor.is_null() {
        drop(Box::from_raw(editor));
    }
}

/// # Safety
/// `editor` must be a live editor, and `error` must be null or point to
/// `error_capacity` writable bytes.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_song(
    editor: *const RtEditor,
    order: u16,
    row: u16,
    error: *mut c_char,
    error_capacity: usize,
) -> *mut RtSong {
    let module = (*editor).0.module().clone();
    let playback = play_up_to(&module, order, row).and_then(|found| match found {
        Some(playback) => Ok(playback),
        // A row that is jumped over: start with its pattern, or from the top.
        None => play_up_to(&module, order, 0)?.map_or_else(|| start(&module), Ok),
    });
    match playback {
        Ok(playback) => Box::into_raw(Box::new(song(module, playback))),
        Err(message) => {
            write_text(&message, error, error_capacity);
            std::ptr::null_mut()
        }
    }
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_set_note(
    editor: *mut RtEditor,
    cell: RtCell,
    note: u8,
    instrument: u8,
) -> bool {
    (*editor).set_note(cell, note, instrument)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_clear_cell(editor: *mut RtEditor, cell: RtCell) -> bool {
    let editor = &mut *editor;
    editor
        .pattern(cell.order)
        .is_some_and(|pattern| editor.0.clear_cell(pattern, cell.channel, cell.row).is_ok())
}

/// # Safety
/// `editor` must be a live editor.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_effect(
    editor: *const RtEditor,
    cell: RtCell,
    column: u8,
) -> RtEffect {
    (*editor).effect(cell, column).unwrap_or(RtEffect {
        number: UNKNOWN,
        operand: 0,
    })
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_set_effect(
    editor: *mut RtEditor,
    cell: RtCell,
    column: u8,
    effect: RtEffect,
) -> bool {
    (*editor).set_effect(cell, column, effect)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_undo(editor: *mut RtEditor) -> bool {
    (*editor).0.undo()
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_redo(editor: *mut RtEditor) -> bool {
    (*editor).0.redo()
}

/// # Safety
/// `editor` must be a live editor.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_can_undo(editor: *const RtEditor) -> bool {
    (*editor).0.can_undo()
}

/// # Safety
/// `editor` must be a live editor.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_can_redo(editor: *const RtEditor) -> bool {
    (*editor).0.can_redo()
}

/// # Safety
/// `editor` must be a live editor.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_instrument_count(editor: *const RtEditor) -> usize {
    (*editor).0.module().instruments.len()
}

/// # Safety
/// `editor` must be a live editor, and `name` must point to `capacity`
/// writable bytes.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_instrument_name(
    editor: *const RtEditor,
    index: usize,
    name: *mut c_char,
    capacity: usize,
) {
    let instruments = &(*editor).0.module().instruments;
    let text = instruments
        .get(index)
        .map(|instrument| instrument.name.as_str().replace('\0', " "));
    write_text(text.as_deref().unwrap_or_default(), name, capacity);
}

/// # Safety
/// `editor` must be a live editor, `length` must be writable, and `error` must
/// be null or point to `error_capacity` writable bytes.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_write_xm(
    editor: *const RtEditor,
    length: *mut usize,
    error: *mut c_char,
    error_capacity: usize,
) -> *mut u8 {
    match (*editor).xm() {
        Ok(bytes) => {
            *length = bytes.len();
            Box::into_raw(bytes.into_boxed_slice()).cast()
        }
        Err(message) => {
            *length = 0;
            write_text(&message, error, error_capacity);
            std::ptr::null_mut()
        }
    }
}

/// # Safety
/// `bytes` must be null, or come from `rt_editor_write_xm` with this `length`
/// and not have been freed.
#[no_mangle]
pub unsafe extern "C" fn rt_bytes_free(bytes: *mut u8, length: usize) {
    if !bytes.is_null() {
        drop(Box::from_raw(std::ptr::slice_from_raw_parts_mut(
            bytes, length,
        )));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tests::tiny_mod;
    use crate::{rt_song_free, rt_song_position, rt_song_row_text};
    use std::ffi::CStr;
    use std::ptr::null_mut;

    const CELL: RtCell = RtCell {
        order: 1,
        row: 62,
        channel: 2,
    };

    struct Editor(*mut RtEditor);

    impl Editor {
        fn open(bytes: &[u8]) -> Self {
            let editor = unsafe { rt_editor_open(bytes.as_ptr(), bytes.len(), null_mut(), 0) };
            assert!(!editor.is_null());
            Self(editor)
        }

        fn cell(&self, cell: RtCell) -> String {
            let mut text = [0 as c_char; 100];
            unsafe {
                let song = rt_editor_song(self.0, 0, 0, null_mut(), 0);
                rt_song_row_text(song, cell.order, cell.row, text.as_mut_ptr(), text.len());
                rt_song_free(song);
                let line = CStr::from_ptr(text.as_ptr()).to_str().unwrap();
                let start = usize::from(cell.channel) * 16;
                line[start..start + 14].to_owned()
            }
        }

        fn xm(&self) -> Vec<u8> {
            let mut length = 0;
            unsafe {
                let bytes = rt_editor_write_xm(self.0, &mut length, null_mut(), 0);
                assert!(!bytes.is_null());
                let copy = std::slice::from_raw_parts(bytes, length).to_vec();
                rt_bytes_free(bytes, length);
                copy
            }
        }
    }

    impl Drop for Editor {
        fn drop(&mut self) {
            unsafe { rt_editor_free(self.0) };
        }
    }

    #[test]
    fn edits_can_be_undone_and_saved() {
        let editor = Editor::open(&tiny_mod());
        let empty = editor.cell(CELL);
        assert!(empty.starts_with("... .."), "{empty}");
        unsafe {
            assert!(!rt_editor_can_undo(editor.0));
            assert!(rt_editor_set_note(editor.0, CELL, 49, 1));
            assert!(editor.cell(CELL).starts_with("C-4 01"));

            assert!(rt_editor_undo(editor.0));
            assert_eq!(editor.cell(CELL), empty);
            assert!(rt_editor_can_redo(editor.0));
            assert!(rt_editor_redo(editor.0));

            let saved = Editor::open(&editor.xm());
            assert!(saved.cell(CELL).starts_with("C-4 01"));

            assert!(rt_editor_set_note(editor.0, CELL, NOTE_OFF_VALUE, 1));
            assert!(editor.cell(CELL).starts_with("=== .."));
            assert!(rt_editor_clear_cell(editor.0, CELL));
            assert_eq!(editor.cell(CELL), empty);
        }
    }

    #[test]
    fn volumes_and_effects_are_saved() {
        let editor = Editor::open(&tiny_mod());
        let set = |column, number, operand| unsafe {
            rt_editor_set_effect(editor.0, CELL, column, RtEffect { number, operand })
        };
        assert!(set(0, VOLUME, 0x20));
        assert!(set(1, 0x0a, 0x04));
        assert_eq!(&editor.cell(CELL)[7..], "C20 A04");
        assert_eq!(
            unsafe { rt_editor_effect(editor.0, CELL, 1) },
            RtEffect {
                number: 0x0a,
                operand: 0x04
            }
        );
        assert_eq!(&Editor::open(&editor.xm()).cell(CELL)[7..], "C20 A04");

        assert!(!set(1, 0x0a, 0x04), "nothing changes");
        assert!(!set(0, 0x0a, 0x04), "not a volume");
        assert!(!set(2, VOLUME, 0x20), "no such column");
        assert!(!set(1, UNKNOWN, 0));
        assert!(set(1, 0, 0x37));
        assert!(set(0, 0, 0));
        assert_eq!(&Editor::open(&editor.xm()).cell(CELL)[7..], "... 037");
        unsafe {
            assert!(rt_editor_undo(editor.0));
            assert_eq!(&editor.cell(CELL)[7..], "C20 037");
            let missing = RtCell { order: 9, ..CELL };
            assert_eq!(rt_editor_effect(editor.0, missing, 0).number, UNKNOWN);
            assert!(!rt_editor_set_effect(editor.0, missing, 0, NO_EFFECT));
        }
    }

    #[test]
    fn impossible_edits_are_refused() {
        let editor = Editor::open(&tiny_mod());
        unsafe {
            for note in [0, 97, 120, 255] {
                assert!(!rt_editor_set_note(editor.0, CELL, note, 1), "{note}");
            }
            for cell in [
                RtCell { order: 2, ..CELL },
                RtCell { row: 64, ..CELL },
                RtCell { channel: 4, ..CELL },
            ] {
                assert!(!rt_editor_set_note(editor.0, cell, 49, 1), "{cell:?}");
                assert!(!rt_editor_clear_cell(editor.0, cell), "{cell:?}");
            }
            assert!(!rt_editor_can_undo(editor.0));
        }
    }

    #[test]
    fn playback_starts_at_the_cursor() {
        let editor = Editor::open(&tiny_mod());
        let start_at = |order, row| unsafe {
            let song = rt_editor_song(editor.0, order, row, null_mut(), 0);
            let position = rt_song_position(song);
            rt_song_free(song);
            (position.order, position.row)
        };
        assert_eq!(start_at(0, 0), (0, 0));
        assert_eq!(start_at(0, 2), (0, 2));
        assert_eq!(start_at(1, 61), (1, 61));
        // The song jumps over these rows, and has no order 9.
        assert_eq!(start_at(1, 10), (0, 0));
        assert_eq!(start_at(9, 0), (0, 0));
    }
}
