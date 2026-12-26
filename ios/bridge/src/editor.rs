//! Editing for the iOS app. The editor owns the song being changed; playback
//! gets copies of it, so an edit never touches what the audio thread reads.

use crate::effects::{RtEffect, UNKNOWN, VOLUME};
use crate::new_song::new_song;
use crate::sample_tools::Clip;
use crate::{play_up_to, read_module, song, start, write_text, RtSong};
use rustytracker_core::validation::validate_module_for_export;
use rustytracker_core::{
    EffectCommand, FrequencyTable, Module, ModuleTitle, Note, Pattern, PatternCell,
    FIRST_XM_NOTE_VALUE, MAX_ACTIVE_ORDERS, MAX_PATTERNS, MAX_XM_NOTES, NOTE_OFF_VALUE,
};
use rustytracker_edit::{ModuleEditor, Selection};
use rustytracker_play::{PlaybackSettings, PlaybackState};
use std::ffi::{c_char, CStr};

/// Matches `RT_VOLUME_COLUMN` in the C header.
const VOLUME_COLUMN: u8 = 0;
const NO_EFFECT: RtEffect = RtEffect {
    number: 0,
    operand: 0,
};

/// What effect F can set: more is a tempo, less a speed.
const MIN_BPM: u16 = 32;
const MAX_BPM: u16 = 255;
const MAX_SPEED: u16 = 31;

/// The most rows an XM pattern can have.
const MAX_PATTERN_ROWS: u16 = 256;

/// Beats per minute, and ticks per row.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RtTempo {
    pub bpm: u16,
    pub speed: u16,
}

/// The editor, and the rows of cells and the part of a sample last copied.
pub struct RtEditor(
    pub(crate) ModuleEditor,
    Vec<Vec<PatternCell>>,
    pub(crate) Clip,
);

/// A rectangle of cells, with its last row and channel included.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RtBlock {
    pub order: u16,
    pub first_row: u16,
    pub last_row: u16,
    pub first_channel: u16,
    pub last_channel: u16,
}

impl From<RtBlock> for Selection {
    fn from(block: RtBlock) -> Self {
        Self {
            start_channel: block.first_channel,
            end_channel: block.last_channel,
            start_row: block.first_row,
            end_row: block.last_row,
        }
    }
}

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

    pub(crate) fn pattern(&self, order: u16) -> Option<usize> {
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

    /// The pattern a block lies in, if all of the block does.
    pub(crate) fn block_pattern(&self, block: RtBlock) -> Option<usize> {
        let index = self.pattern(block.order)?;
        let pattern = &self.module().patterns[index];
        let fits = block.first_row <= block.last_row
            && block.last_row < pattern.rows()
            && block.first_channel <= block.last_channel
            && block.last_channel < pattern.channels();
        fits.then_some(index)
    }

    fn copy(&mut self, block: RtBlock) -> bool {
        let Some(index) = self.block_pattern(block) else {
            return false;
        };
        let pattern = &self.module().patterns[index];
        let copied = (block.first_row..=block.last_row)
            .map(|row| {
                (block.first_channel..=block.last_channel)
                    .filter_map(|channel| pattern.cell(channel, row).ok().cloned())
                    .collect()
            })
            .collect();
        self.1 = copied;
        true
    }

    /// Writes the copied cells with their top left corner at `cell`. What does
    /// not fit in the pattern is left out.
    fn paste(&mut self, cell: RtCell) -> bool {
        let Some(index) = self.pattern(cell.order) else {
            return false;
        };
        let mut module = self.module().clone();
        let pattern = &mut module.patterns[index];
        let slots = usize::from(pattern.effect_slots());
        for (row, cells) in (cell.row..pattern.rows()).zip(&self.1) {
            for (channel, copied) in (cell.channel..pattern.channels()).zip(cells) {
                let mut copied = copied.clone();
                copied.effects.resize(slots, EffectCommand::default());
                if pattern.set_cell(channel, row, copied).is_err() {
                    return false;
                }
            }
        }
        if module.patterns[index] == self.module().patterns[index] {
            return false;
        }
        self.0.replace_module_with_undo(module);
        true
    }

    /// Plays another pattern after `order`: an empty one of the same length, or
    /// a copy.
    fn add_pattern(&mut self, order: u16, copy: bool) -> bool {
        let mut module = self.module().clone();
        let Some(old) = self.pattern(order) else {
            return false;
        };
        let new = module.patterns.len();
        if new >= MAX_PATTERNS || module.orders.len() >= MAX_ACTIVE_ORDERS {
            return false;
        }
        let old = &module.patterns[old];
        let pattern = if copy {
            old.clone()
        } else {
            Pattern::new(old.rows(), old.channels(), old.effect_slots())
        };
        module.patterns.push(pattern);
        module.orders.insert(usize::from(order) + 1, new as u8);
        self.0.replace_module_with_undo(module);
        true
    }

    /// Changes the length of the pattern at `order`, wherever it is played.
    /// Rows past the new end are lost.
    fn set_rows(&mut self, order: u16, rows: u16) -> bool {
        let Some(index) = self.pattern(order) else {
            return false;
        };
        let mut module = self.module().clone();
        let old = &module.patterns[index];
        if !(1..=MAX_PATTERN_ROWS).contains(&rows) || rows == old.rows() {
            return false;
        }
        let mut new = Pattern::new(rows, old.channels(), old.effect_slots());
        for row in 0..rows.min(old.rows()) {
            for channel in 0..old.channels() {
                let Ok(cell) = old.cell(channel, row) else {
                    return false;
                };
                if new.set_cell(channel, row, cell.clone()).is_err() {
                    return false;
                }
            }
        }
        module.patterns[index] = new;
        self.0.replace_module_with_undo(module);
        true
    }

    /// The position the song goes on from after its end, as the engine takes it.
    fn restart(&self) -> u16 {
        let restart = self.module().header.restart_position;
        if usize::from(restart) < self.module().orders.len() {
            restart
        } else {
            0
        }
    }

    fn set_header(&mut self, title: &str, tempo: RtTempo, restart: u16, linear: bool) -> bool {
        if usize::from(restart) >= self.module().orders.len() {
            return false;
        }
        if !(MIN_BPM..=MAX_BPM).contains(&tempo.bpm) || !(1..=MAX_SPEED).contains(&tempo.speed) {
            return false;
        }
        let mut module = self.module().clone();
        module.header.title = ModuleTitle::new(title);
        module.header.bpm = tempo.bpm;
        module.header.tick_speed = tempo.speed;
        module.header.frequency_table = if linear {
            FrequencyTable::Linear
        } else {
            FrequencyTable::Amiga
        };
        // An invalid position in the file means the same as 0, so leave it.
        if restart != self.restart() {
            module.header.restart_position = restart;
        }
        let changed = module.header != self.module().header;
        self.0.replace_module_with_undo(module);
        changed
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
        Ok(module) => Box::into_raw(Box::new(RtEditor(
            ModuleEditor::new(module),
            Vec::new(),
            Clip::default(),
        ))),
        Err(message) => {
            write_text(&message, error, error_capacity);
            std::ptr::null_mut()
        }
    }
}

/// A new song with a few instruments and one empty pattern.
#[no_mangle]
pub extern "C" fn rt_editor_new() -> *mut RtEditor {
    Box::into_raw(Box::new(RtEditor(
        ModuleEditor::new(new_song()),
        Vec::new(),
        Clip::default(),
    )))
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_add_pattern(
    editor: *mut RtEditor,
    order: u16,
    copy: bool,
) -> bool {
    (*editor).add_pattern(order, copy)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_repeat_order(editor: *mut RtEditor, order: u16) -> bool {
    let editor = &mut (*editor).0;
    editor.insert_duplicate_order(usize::from(order)).is_ok()
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_remove_order(editor: *mut RtEditor, order: u16) -> bool {
    let editor = &mut (*editor).0;
    editor.module().orders.len() > 1 && editor.delete_order(usize::from(order)).is_ok()
}

/// # Safety
/// `editor` must be a live editor.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_tempo(editor: *const RtEditor) -> RtTempo {
    let header = &(*editor).module().header;
    RtTempo {
        bpm: header.bpm,
        speed: header.tick_speed,
    }
}

/// # Safety
/// `editor` must be a live editor that nothing else is using, and `title` must
/// end with a NUL.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_set_header(
    editor: *mut RtEditor,
    title: *const c_char,
    tempo: RtTempo,
    restart: u16,
    linear: bool,
) -> bool {
    let title = CStr::from_ptr(title).to_string_lossy();
    (*editor).set_header(&title, tempo, restart, linear)
}

/// # Safety
/// `editor` must be a live editor.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_is_linear(editor: *const RtEditor) -> bool {
    (*editor).module().header.frequency_table == FrequencyTable::Linear
}

/// # Safety
/// `editor` must be a live editor.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_restart(editor: *const RtEditor) -> u16 {
    (*editor).restart()
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_set_rows(editor: *mut RtEditor, order: u16, rows: u16) -> bool {
    (*editor).set_rows(order, rows)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_insert_channel(editor: *mut RtEditor, channel: u16) -> bool {
    (*editor).0.insert_track(channel).is_ok()
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_remove_channel(editor: *mut RtEditor, channel: u16) -> bool {
    (*editor).0.delete_track(channel).is_ok()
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
        // The song jumps over the row, but it can start there.
        None => {
            let settings = PlaybackSettings::default();
            PlaybackState::start_at(&module, settings, usize::from(order), row)
                .or_else(|_| start(&module))
        }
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
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_set_instrument(
    editor: *mut RtEditor,
    cell: RtCell,
    instrument: u8,
) -> bool {
    let editor = &mut *editor;
    editor.pattern(cell.order).is_some_and(|pattern| {
        let editor = &mut editor.0;
        editor
            .set_instrument(pattern, cell.channel, cell.row, instrument)
            .is_ok()
    })
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_copy(editor: *mut RtEditor, block: RtBlock) -> bool {
    (*editor).copy(block)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_paste(editor: *mut RtEditor, cell: RtCell) -> bool {
    (*editor).paste(cell)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_clear_block(editor: *mut RtEditor, block: RtBlock) -> bool {
    let editor = &mut *editor;
    editor.block_pattern(block).is_some_and(|pattern| {
        let editor = &mut editor.0;
        editor
            .clear_selection(pattern, block.into(), true, true, true)
            .is_ok()
    })
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_transpose(
    editor: *mut RtEditor,
    block: RtBlock,
    semitones: i8,
) -> bool {
    let editor = &mut *editor;
    editor.block_pattern(block).is_some_and(|pattern| {
        let editor = &mut editor.0;
        editor
            .transpose_selection(pattern, block.into(), semitones)
            .is_ok()
    })
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_insert_row(editor: *mut RtEditor, order: u16, row: u16) -> bool {
    let editor = &mut *editor;
    editor
        .pattern(order)
        .is_some_and(|pattern| editor.0.insert_row(pattern, row).is_ok())
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_delete_row(editor: *mut RtEditor, order: u16, row: u16) -> bool {
    let editor = &mut *editor;
    editor
        .pattern(order)
        .is_some_and(|pattern| editor.0.delete_row(pattern, row).is_ok())
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_set_order_pattern(
    editor: *mut RtEditor,
    order: u16,
    pattern: u8,
) -> bool {
    let editor = &mut (*editor).0;
    usize::from(pattern) < editor.module().patterns.len()
        && editor
            .set_order_pattern(usize::from(order), pattern)
            .is_ok()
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
            let mut text = [0 as c_char; 200];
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

    fn orders(editor: &Editor) -> Vec<u8> {
        unsafe { (*editor.0).module().orders.clone() }
    }

    #[test]
    fn a_new_song_plays_and_is_saved() {
        let editor = Editor(rt_editor_new());
        let count = unsafe { rt_editor_instrument_count(editor.0) };
        for instrument in 1..=count {
            let cell = RtCell {
                order: 0,
                row: instrument as u16 * 4,
                channel: 0,
            };
            assert!(unsafe { rt_editor_set_note(editor.0, cell, 49, instrument as u8) });
        }
        let saved = Editor::open(&editor.xm());
        unsafe {
            assert_eq!(rt_editor_instrument_count(saved.0), count);
            assert_eq!((*saved.0).module().header.title.as_str(), "New song");
            for instrument in 1..=count {
                let is_loop = instrument <= 6;
                for editor in [&editor, &saved] {
                    let preview = crate::preview::rt_preview_new(editor.0);
                    crate::preview::rt_preview_note(preview, instrument as u8, 49);
                    let peak = || {
                        let (mut left, mut right) = ([0.0f32; 24_000], [0.0f32; 24_000]);
                        let (l, r) = (left.as_mut_ptr(), right.as_mut_ptr());
                        crate::preview::rt_preview_render(preview, 48_000, l, r, left.len());
                        left.iter()
                            .fold(0.0f32, |peak, frame| peak.max(frame.abs()))
                    };
                    assert!((0.02..1.0).contains(&peak()), "instrument {instrument}");
                    assert_eq!(peak() > 0.0, is_loop, "instrument {instrument}");
                    crate::preview::rt_preview_free(preview);
                }
            }
        }
    }

    #[test]
    fn new_songs_are_in_tune() {
        let editor = Editor(rt_editor_new());
        unsafe {
            let preview = crate::preview::rt_preview_new(editor.0);
            crate::preview::rt_preview_note(preview, 5, 49);
            let (mut left, mut right) = (vec![0.0f32; 48_000], vec![0.0f32; 48_000]);
            let (l, r) = (left.as_mut_ptr(), right.as_mut_ptr());
            crate::preview::rt_preview_render(preview, 48_000, l, r, left.len());
            crate::preview::rt_preview_free(preview);
            let periods = left.windows(2).filter(|w| w[0] < 0.0 && w[1] >= 0.0);
            assert!((260..=263).contains(&periods.count()), "middle C");
        }
    }

    #[test]
    fn positions_can_be_added_and_removed() {
        let editor = Editor(rt_editor_new());
        let cell = RtCell {
            order: 0,
            row: 0,
            channel: 0,
        };
        unsafe {
            assert!(!rt_editor_remove_order(editor.0, 0), "the only position");
            assert!(rt_editor_set_note(editor.0, cell, 49, 1));
            assert!(rt_editor_add_pattern(editor.0, 0, false));
            assert!(rt_editor_add_pattern(editor.0, 0, true));
            assert!(rt_editor_repeat_order(editor.0, 0));
            assert_eq!(orders(&editor), [0, 0, 2, 1]);
            assert!(editor.cell(RtCell { order: 2, ..cell }).starts_with("C-4"));
            assert!(editor.cell(RtCell { order: 3, ..cell }).starts_with("..."));
            assert_eq!(orders(&Editor::open(&editor.xm())), [0, 0, 2, 1]);
            assert!(rt_editor_remove_order(editor.0, 1));
            assert!(!rt_editor_remove_order(editor.0, 3));
            assert!(!rt_editor_add_pattern(editor.0, 3, false));
            assert!(rt_editor_undo(editor.0) && rt_editor_undo(editor.0));
            assert_eq!(orders(&editor), [0, 2, 1]);
            assert!(rt_editor_undo(editor.0) && rt_editor_undo(editor.0));
            assert_eq!(orders(&editor), [0]);
            while rt_editor_repeat_order(editor.0, 0) {}
            assert!(!rt_editor_add_pattern(editor.0, 0, false));
            assert_eq!(orders(&editor).len(), MAX_ACTIVE_ORDERS);
            assert_eq!(orders(&Editor::open(&editor.xm())), orders(&editor));
        }
    }

    #[test]
    fn blocks_are_copied_moved_and_transposed() {
        let editor = Editor(rt_editor_new());
        let at = |row, channel| RtCell {
            order: 0,
            row,
            channel,
        };
        let block = RtBlock {
            order: 0,
            first_row: 0,
            last_row: 1,
            first_channel: 0,
            last_channel: 1,
        };
        unsafe {
            assert!(!rt_editor_paste(editor.0, at(0, 0)), "nothing copied");
            assert!(rt_editor_set_note(editor.0, at(0, 0), 49, 1));
            assert!(rt_editor_set_note(editor.0, at(1, 1), 52, 2));
            assert!(rt_editor_set_instrument(editor.0, at(1, 1), 3));
            assert!(rt_editor_copy(editor.0, block));
            assert!(rt_editor_paste(editor.0, at(8, 2)));
            assert!(editor.cell(at(8, 2)).starts_with("C-4 01"));
            assert!(editor.cell(at(9, 3)).starts_with("D#4 03"));
            // Only the corner fits.
            assert!(rt_editor_paste(editor.0, at(63, 7)));
            assert!(editor.cell(at(63, 7)).starts_with("C-4 01"));

            assert!(rt_editor_transpose(editor.0, block, 12));
            assert!(editor.cell(at(1, 1)).starts_with("D#5 03"));
            assert!(rt_editor_clear_block(editor.0, block));
            assert!(editor.cell(at(0, 0)).starts_with("... .."));
            assert!(rt_editor_undo(editor.0));
            assert!(editor.cell(at(0, 0)).starts_with("C-5 01"));

            assert!(rt_editor_insert_row(editor.0, 0, 0));
            assert!(editor.cell(at(1, 0)).starts_with("C-5 01"));
            assert!(rt_editor_delete_row(editor.0, 0, 0));
            assert!(editor.cell(at(0, 0)).starts_with("C-5 01"));

            for wrong in [
                RtBlock { order: 9, ..block },
                RtBlock {
                    last_row: 64,
                    ..block
                },
                RtBlock {
                    last_channel: 8,
                    ..block
                },
                RtBlock {
                    first_row: 2,
                    ..block
                },
            ] {
                assert!(!rt_editor_copy(editor.0, wrong), "{wrong:?}");
                assert!(!rt_editor_clear_block(editor.0, wrong), "{wrong:?}");
                assert!(!rt_editor_transpose(editor.0, wrong, 1), "{wrong:?}");
            }
            assert!(rt_editor_add_pattern(editor.0, 0, false));
            assert!(rt_editor_set_order_pattern(editor.0, 1, 0));
            assert!(!rt_editor_set_order_pattern(editor.0, 1, 2));
            assert_eq!(orders(&editor), [0, 0]);
        }
    }

    #[test]
    fn title_and_tempo_can_be_set() {
        let editor = Editor(rt_editor_new());
        let set = |title: &CStr, bpm, speed| unsafe {
            rt_editor_set_header(editor.0, title.as_ptr(), RtTempo { bpm, speed }, 0, true)
        };
        assert!(set(c"My tune", 140, 5));
        assert!(!set(c"My tune", 140, 5), "nothing changes");
        for (bpm, speed) in [(31, 6), (256, 6), (125, 0), (125, 32)] {
            assert!(!set(c"My tune", bpm, speed));
        }
        let saved = Editor::open(&editor.xm());
        unsafe {
            assert_eq!(rt_editor_tempo(saved.0), RtTempo { bpm: 140, speed: 5 });
            assert_eq!((*saved.0).module().header.title.as_str(), "My tune");
            assert!(rt_editor_is_linear(saved.0));
            let tempo = rt_editor_tempo(editor.0);
            let title = c"My tune".as_ptr();
            assert!(rt_editor_set_header(editor.0, title, tempo, 0, false));
            assert!(!rt_editor_is_linear(Editor::open(&editor.xm()).0));
        }
    }

    #[test]
    fn the_restart_position_is_saved() {
        let editor = Editor(rt_editor_new());
        let tempo = unsafe { rt_editor_tempo(editor.0) };
        let set = |restart| unsafe {
            rt_editor_set_header(editor.0, c"New song".as_ptr(), tempo, restart, true)
        };
        unsafe {
            assert!(rt_editor_repeat_order(editor.0, 0));
            assert!(!set(2), "no such position");
            assert!(set(1));
            assert_eq!(rt_editor_restart(Editor::open(&editor.xm()).0), 1);
            assert!(rt_editor_remove_order(editor.0, 1));
            assert_eq!(rt_editor_restart(editor.0), 0, "the position is gone");
            assert!(!set(0), "nothing changes");
        }
    }

    #[test]
    fn patterns_and_songs_change_size() {
        let editor = Editor(rt_editor_new());
        let at = |row, channel| RtCell {
            order: 0,
            row,
            channel,
        };
        let size = |editor: &Editor| unsafe {
            let module = (*editor.0).module();
            let pattern = &module.patterns[0];
            assert_eq!(pattern.channels(), module.header.channel_count);
            (pattern.rows(), pattern.channels())
        };
        unsafe {
            assert!(rt_editor_set_note(editor.0, at(0, 1), 49, 1));
            assert!(rt_editor_set_note(editor.0, at(40, 7), 52, 2));
            for rows in [0, 64, 257] {
                assert!(!rt_editor_set_rows(editor.0, 0, rows), "{rows}");
            }
            assert!(!rt_editor_set_rows(editor.0, 1, 32), "no such position");
            assert!(rt_editor_set_rows(editor.0, 0, 256));
            assert!(rt_editor_set_note(editor.0, at(255, 0), 50, 1));
            assert_eq!(size(&Editor::open(&editor.xm())), (256, 8));
            assert!(rt_editor_set_rows(editor.0, 0, 40));
            assert_eq!(size(&editor), (40, 8));
            assert!(rt_editor_undo(editor.0));
            assert!(editor.cell(at(40, 7)).starts_with("D#4 02"));

            assert!(!rt_editor_insert_channel(editor.0, 9));
            assert!(rt_editor_insert_channel(editor.0, 1));
            assert!(editor.cell(at(0, 1)).starts_with("... .."));
            assert!(editor.cell(at(0, 2)).starts_with("C-4 01"));
            let saved = Editor::open(&editor.xm());
            assert_eq!(size(&saved), (256, 9));
            assert!(saved.cell(at(40, 8)).starts_with("D#4 02"));
            assert!(!rt_editor_remove_channel(editor.0, 9));
            assert!(rt_editor_remove_channel(editor.0, 0));
            assert!(editor.cell(at(0, 1)).starts_with("C-4 01"));
            while rt_editor_remove_channel(editor.0, 0) {}
            assert_eq!(size(&editor), (256, 1));
            while rt_editor_insert_channel(editor.0, 0) {}
            assert_eq!(size(&Editor::open(&editor.xm())), (256, 32));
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
        // The song jumps over this row, and has no order 9 or row 64.
        assert_eq!(start_at(1, 10), (1, 10));
        assert_eq!(start_at(1, 64), (0, 0));
        assert_eq!(start_at(9, 0), (0, 0));
    }
}
