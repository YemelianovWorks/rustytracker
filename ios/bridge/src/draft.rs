//! Unsaved work, stored so that iOS can close the app. No song format holds all
//! of it: an XM has no filters, and none keeps what can be undone.
//!
//! A draft is only read by the version of the app that wrote it or a later one,
//! so a change to what is stored needs a new `MAGIC`, and a reader for the old.

use crate::editor::RtEditor;
use crate::{read_module, write_text};
use rustytracker_core::{
    EffectCommand, Envelope, EnvelopePoint, Filter, FixedText, FrequencyTable, Instrument, Module,
    ModuleHeader, Note, Pattern, PatternCell, Sample, SampleData, SampleLoopKind, Vibrato,
};
use rustytracker_edit::{EditCommand, ModuleEditor, Selection};
use std::collections::HashMap;
use std::ffi::c_char;
use std::rc::Rc;
use std::sync::Arc;

const MAGIC: &[u8; 8] = b"RTDRAFT1";
const CHECKSUM_LEN: usize = 8;

/// How many cells, samples and instruments the steps to undo may hold together.
/// Older steps are left out, so that storing a big song does not take long.
const MOST_IN_STEPS: usize = 1_000_000;

/// Equal parts are stored once, because most steps change little of a song.
#[derive(Default)]
struct Writer {
    bytes: Vec<u8>,
    parts: Vec<Rc<[u8]>>,
    numbers: HashMap<Rc<[u8]>, u32>,
    /// Sample data by its address, to not even compare it.
    sounds: HashMap<usize, u32>,
}

impl Writer {
    fn part(&mut self, write: impl FnOnce(&mut Self)) -> Rc<[u8]> {
        let outer = std::mem::take(&mut self.bytes);
        write(self);
        std::mem::replace(&mut self.bytes, outer).into()
    }

    fn add(&mut self, part: Rc<[u8]>) -> u32 {
        self.parts.push(part);
        self.parts.len() as u32 - 1
    }

    fn shared(&mut self, write: impl FnOnce(&mut Self)) {
        let part = self.part(write);
        let number = match self.numbers.get(&part) {
            Some(number) => *number,
            None => {
                let number = self.add(part.clone());
                self.numbers.insert(part, number);
                number
            }
        };
        number.write(self);
    }

    fn sound(&mut self, address: usize, write: impl FnOnce(&mut Self)) {
        let number = match self.sounds.get(&address) {
            Some(number) => *number,
            None => {
                let part = self.part(write);
                let number = self.add(part);
                self.sounds.insert(address, number);
                number
            }
        };
        number.write(self);
    }
}

struct Reader<'a> {
    bytes: &'a [u8],
    parts: Rc<Vec<&'a [u8]>>,
    sounds: HashMap<u32, SampleData>,
}

impl<'a> Reader<'a> {
    fn take(&mut self, count: usize) -> Option<&'a [u8]> {
        let (taken, rest) = self.bytes.split_at_checked(count)?;
        self.bytes = rest;
        Some(taken)
    }

    fn within<T>(&mut self, part: u32, read: impl FnOnce(&mut Self) -> Option<T>) -> Option<T> {
        let part = *self.parts.get(part as usize)?;
        let outer = std::mem::replace(&mut self.bytes, part);
        let value = read(self);
        self.bytes = outer;
        value
    }

    fn shared<T>(&mut self, read: impl FnOnce(&mut Self) -> Option<T>) -> Option<T> {
        let part = u32::read(self)?;
        self.within(part, read)
    }

    fn sound(&mut self, read: impl FnOnce(&'a [u8]) -> SampleData) -> Option<SampleData> {
        let part = u32::read(self)?;
        if let Some(sound) = self.sounds.get(&part) {
            return Some(sound.clone());
        }
        let sound = read(self.parts.get(part as usize)?);
        self.sounds.insert(part, sound.clone());
        Some(sound)
    }
}

trait Stored: Sized {
    fn write(&self, to: &mut Writer);
    fn read(from: &mut Reader) -> Option<Self>;
}

macro_rules! stored_numbers {
    ($($number:ty),*) => {$(
        impl Stored for $number {
            fn write(&self, to: &mut Writer) {
                to.bytes.extend_from_slice(&self.to_le_bytes());
            }
            fn read(from: &mut Reader) -> Option<Self> {
                Some(Self::from_le_bytes(from.take(size_of::<Self>())?.try_into().ok()?))
            }
        }
    )*};
}
stored_numbers!(u8, i8, u16, u32);

/// Structs, field by field. A new field does not compile until it is listed.
macro_rules! stored_structs {
    ($($name:ident { $($field:ident),* })*) => {$(
        impl Stored for $name {
            fn write(&self, to: &mut Writer) {
                let Self { $($field),* } = self;
                $($field.write(to);)*
            }
            fn read(from: &mut Reader) -> Option<Self> {
                Some(Self { $($field: Stored::read(from)?),* })
            }
        }
    )*};
}
stored_structs! {
    EffectCommand { effect, operand }
    PatternCell { note, instrument, effects }
    EnvelopePoint { frame, value }
    Envelope { points, point_count, sustain_point, loop_start_point, loop_end_point, flags }
    Vibrato { waveform, sweep, depth, rate }
    Filter { cutoff, resonance, has_envelope }
    Instrument {
        name, sample_slots, note_sample_map, volume_envelope, panning_envelope, vibrato,
        volume_fadeout, pitch_envelope, filter
    }
    Sample {
        name, length, loop_start, loop_length, loop_kind, volume, panning, flags, volume_fadeout,
        sample_type, finetune, relative_note, data
    }
    ModuleHeader {
        title, channel_count, frequency_table, bpm, tick_speed, main_volume, restart_position,
        is_mod
    }
    Selection { start_channel, end_channel, start_row, end_row }
}

/// Enums by a number for each case.
macro_rules! stored_enums {
    ($($name:ident { $($number:literal $case:ident $(($value:ident))? $({ $($field:ident),* })?),* $(,)? })*) => {$(
        impl Stored for $name {
            fn write(&self, to: &mut Writer) {
                match self {
                    $(Self::$case $(($value))? $({ $($field),* })? => {
                        to.bytes.push($number);
                        $($value.write(to);)?
                        $($($field.write(to);)*)?
                    })*
                }
            }
            fn read(from: &mut Reader) -> Option<Self> {
                match u8::read(from)? {
                    $($number => {
                        $(let $value = Stored::read(from)?;)?
                        $($(let $field = Stored::read(from)?;)*)?
                        Some(Self::$case $(($value))? $({ $($field),* })?)
                    })*
                    _ => None,
                }
            }
        }
    )*};
}
stored_enums! {
    Note { 0 Empty, 1 Key(key), 2 Off }
    FrequencyTable { 0 Amiga, 1 Linear }
    SampleLoopKind { 0 None, 1 Forward, 2 PingPong }
    EditCommand {
        0 SetNote { pattern_idx, channel, row, old_note, new_note },
        1 SetInstrument { pattern_idx, channel, row, old_instrument, new_instrument },
        2 SetEffect { pattern_idx, channel, row, slot, old_effect, new_effect },
        3 ClearCell { pattern_idx, channel, row, old_cell, new_cell },
        4 InsertOrder { index, pattern_idx },
        5 DeleteOrder { index, old_pattern_idx, was_only_one },
        6 SetOrder { index, old_pattern_idx, new_pattern_idx },
        7 MoveOrder { from_idx, to_idx },
        8 TransposeSelection { pattern_idx, selection, semitones, old_cells },
        9 RemapInstrumentSelection { pattern_idx, selection, from_ins, to_ins, old_cells },
        10 ClearSelection {
            pattern_idx, selection, clear_notes, clear_instruments, clear_effects, old_cells
        },
        11 InsertRow { pattern_idx, row_idx, discarded_row_cells },
        12 DeleteRow { pattern_idx, row_idx, deleted_row_cells },
        13 ReplaceModule { old_module, new_module },
        14 EditInstrumentAndSample {
            instrument_index, sample_index, old_instrument, old_sample, new_instrument, new_sample
        },
    }
}

impl Stored for bool {
    fn write(&self, to: &mut Writer) {
        to.bytes.push(u8::from(*self));
    }
    fn read(from: &mut Reader) -> Option<Self> {
        Some(u8::read(from)? != 0)
    }
}

impl Stored for usize {
    fn write(&self, to: &mut Writer) {
        (*self as u32).write(to);
    }
    fn read(from: &mut Reader) -> Option<Self> {
        Some(u32::read(from)? as usize)
    }
}

impl<T: Stored> Stored for Option<T> {
    fn write(&self, to: &mut Writer) {
        self.is_some().write(to);
        if let Some(value) = self {
            value.write(to);
        }
    }
    fn read(from: &mut Reader) -> Option<Self> {
        if bool::read(from)? {
            Some(Some(T::read(from)?))
        } else {
            Some(None)
        }
    }
}

impl<T: Stored> Stored for Vec<T> {
    fn write(&self, to: &mut Writer) {
        self.len().write(to);
        for value in self {
            value.write(to);
        }
    }
    fn read(from: &mut Reader) -> Option<Self> {
        (0..usize::read(from)?).map(|_| T::read(from)).collect()
    }
}

impl<T: Stored> Stored for Box<T> {
    fn write(&self, to: &mut Writer) {
        (**self).write(to);
    }
    fn read(from: &mut Reader) -> Option<Self> {
        T::read(from).map(Box::new)
    }
}

impl<A: Stored, B: Stored, C: Stored> Stored for (A, B, C) {
    fn write(&self, to: &mut Writer) {
        self.0.write(to);
        self.1.write(to);
        self.2.write(to);
    }
    fn read(from: &mut Reader) -> Option<Self> {
        Some((A::read(from)?, B::read(from)?, C::read(from)?))
    }
}

impl<const LEN: usize> Stored for FixedText<LEN> {
    fn write(&self, to: &mut Writer) {
        self.as_str().len().write(to);
        to.bytes.extend_from_slice(self.as_str().as_bytes());
    }
    fn read(from: &mut Reader) -> Option<Self> {
        let len = usize::read(from)?;
        Some(Self::new(std::str::from_utf8(from.take(len)?).ok()?))
    }
}

impl Stored for Pattern {
    fn write(&self, to: &mut Writer) {
        self.rows().write(to);
        self.channels().write(to);
        self.effect_slots().write(to);
        for row in 0..self.rows() {
            for channel in 0..self.channels() {
                if let Ok(cell) = self.cell(channel, row) {
                    cell.write(to);
                }
            }
        }
    }
    fn read(from: &mut Reader) -> Option<Self> {
        let (rows, channels) = (u16::read(from)?, u16::read(from)?);
        let mut pattern = Self::new(rows, channels, u8::read(from)?);
        for row in 0..rows {
            for channel in 0..channels {
                let cell = PatternCell::read(from)?;
                pattern.set_cell(channel, row, cell).ok()?;
            }
        }
        Some(pattern)
    }
}

impl Stored for SampleData {
    fn write(&self, to: &mut Writer) {
        match self {
            Self::Empty => to.bytes.push(0),
            Self::Pcm8(data) => {
                to.bytes.push(1);
                to.sound(Arc::as_ptr(data) as usize, |to| {
                    to.bytes.extend(data.iter().map(|value| *value as u8));
                });
            }
            Self::Pcm16(data) => {
                to.bytes.push(2);
                to.sound(Arc::as_ptr(data) as usize, |to| {
                    to.bytes
                        .extend(data.iter().flat_map(|value| value.to_le_bytes()));
                });
            }
        }
    }
    fn read(from: &mut Reader) -> Option<Self> {
        match u8::read(from)? {
            0 => Some(Self::Empty),
            1 => from.sound(|bytes| Self::pcm8(bytes.iter().map(|value| *value as i8).collect())),
            2 => from.sound(|bytes| {
                let pairs = bytes.chunks_exact(2);
                Self::pcm16(
                    pairs
                        .map(|pair| i16::from_le_bytes([pair[0], pair[1]]))
                        .collect(),
                )
            }),
            _ => None,
        }
    }
}

/// A list that is shared with other songs in the same draft, as is each item.
struct SharedList;

impl SharedList {
    fn write(items: &[impl Stored], to: &mut Writer) {
        to.shared(|to| {
            items.len().write(to);
            for item in items {
                to.shared(|to| item.write(to));
            }
        });
    }
    fn read<T: Stored>(from: &mut Reader) -> Option<Vec<T>> {
        from.shared(|from| {
            (0..usize::read(from)?)
                .map(|_| from.shared(T::read))
                .collect()
        })
    }
}

impl Stored for Module {
    fn write(&self, to: &mut Writer) {
        let Self {
            header,
            orders,
            patterns,
            instruments,
            samples,
        } = self;
        header.write(to);
        orders.write(to);
        SharedList::write(patterns, to);
        SharedList::write(instruments, to);
        SharedList::write(samples, to);
    }
    fn read(from: &mut Reader) -> Option<Self> {
        Some(Self {
            header: Stored::read(from)?,
            orders: Stored::read(from)?,
            patterns: SharedList::read(from)?,
            instruments: SharedList::read(from)?,
            samples: SharedList::read(from)?,
        })
    }
}

fn size(command: &EditCommand) -> usize {
    let module = |module: &Module| {
        let cells: usize = (module.patterns.iter())
            .map(|pattern| usize::from(pattern.rows()) * usize::from(pattern.channels()))
            .sum();
        cells + module.instruments.len() + module.samples.len()
    };
    match command {
        EditCommand::ReplaceModule {
            old_module,
            new_module,
        } => module(old_module) + module(new_module),
        _ => 1,
    }
}

/// FNV-1a, which is enough to notice a file that was cut off or changed.
fn checksum(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |sum, byte| {
        (sum ^ u64::from(*byte)).wrapping_mul(0x0100_0000_01b3)
    })
}

pub(crate) fn write(editor: &ModuleEditor) -> Vec<u8> {
    let mut writer = Writer::default();
    editor.module().write(&mut writer);
    let mut room = MOST_IN_STEPS;
    // The newest step is the last of each, and is left out last.
    for steps in [editor.history().undo_steps(), editor.history().redo_steps()] {
        let kept = (steps.iter().rev())
            .take_while(|step| {
                let left = room.checked_sub(size(step));
                room = left.unwrap_or(0);
                left.is_some()
            })
            .count();
        kept.write(&mut writer);
        for step in steps.iter().skip(steps.len() - kept) {
            step.write(&mut writer);
        }
    }

    let mut bytes = MAGIC.to_vec();
    let mut add = |part: &[u8]| {
        bytes.extend_from_slice(&(part.len() as u32).to_le_bytes());
        bytes.extend_from_slice(part);
    };
    add(&writer.bytes);
    writer.parts.iter().for_each(|part| add(part));
    let sum = checksum(&bytes);
    bytes.extend_from_slice(&sum.to_le_bytes());
    bytes
}

/// `None` if the draft is damaged.
fn read(bytes: &[u8]) -> Option<ModuleEditor> {
    let (stored, sum) = bytes.split_at_checked(bytes.len().checked_sub(CHECKSUM_LEN)?)?;
    if checksum(stored).to_le_bytes() != sum {
        return None;
    }
    let mut reader = Reader {
        bytes: stored.strip_prefix(MAGIC)?,
        parts: Rc::default(),
        sounds: HashMap::new(),
    };
    let mut parts = Vec::new();
    while !reader.bytes.is_empty() {
        let len = usize::read(&mut reader)?;
        parts.push(reader.take(len)?);
    }
    reader.bytes = parts.first()?;
    reader.parts = Rc::new(parts.split_off(1));
    let module = Module::read(&mut reader)?;
    let undo = Vec::read(&mut reader)?;
    let redo = Vec::read(&mut reader)?;
    Some(ModuleEditor::with_history(module, undo, redo))
}

/// # Safety
/// `editor` must be a live editor, and `length` must be writable.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_write_draft(
    editor: *const RtEditor,
    length: *mut usize,
) -> *mut u8 {
    let bytes = write(&(*editor).0);
    *length = bytes.len();
    Box::into_raw(bytes.into_boxed_slice()).cast()
}

/// Also reads song files, as drafts were until they had a format of their own.
///
/// # Safety
/// As for `rt_song_open`.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_open_draft(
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
    let editor = if bytes.starts_with(MAGIC) {
        read(bytes).ok_or_else(|| "The file is damaged".to_owned())
    } else {
        read_module(bytes).map(ModuleEditor::new)
    };
    match editor {
        Ok(editor) => Box::into_raw(Box::new(RtEditor::new(editor))),
        Err(message) => {
            write_text(&message, error, error_capacity);
            std::ptr::null_mut()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tests::tiny_mod;

    fn edited() -> ModuleEditor {
        let mut editor = ModuleEditor::new(read_module(&tiny_mod()).unwrap());
        let selection = Selection {
            start_channel: 0,
            end_channel: 1,
            start_row: 0,
            end_row: 3,
        };
        editor.set_note(0, 0, 0, Note::Key(49)).unwrap();
        editor.set_instrument(0, 0, 0, 1).unwrap();
        editor
            .set_effect(
                0,
                0,
                0,
                1,
                EffectCommand {
                    effect: 1,
                    operand: 2,
                },
            )
            .unwrap();
        editor
            .set_note_with_instrument(0, 1, 1, Note::Key(50), 1)
            .unwrap();
        editor.insert_duplicate_order(0).unwrap();
        editor.move_order(0, 1).unwrap();
        editor.set_order_pattern(0, 1).unwrap();
        editor.delete_order(0).unwrap();
        editor.transpose_selection(0, selection, 2).unwrap();
        editor
            .remap_instrument_selection(0, selection, 1, 2)
            .unwrap();
        editor
            .clear_selection(0, selection, true, false, true)
            .unwrap();
        editor.insert_row(0, 2).unwrap();
        editor.delete_row(0, 3).unwrap();
        // What no song format holds.
        let mut module = editor.module().clone();
        module.instruments[0].filter = Some(Filter {
            cutoff: Some(90),
            resonance: None,
            has_envelope: true,
        });
        module.instruments[0].pitch_envelope.points = vec![EnvelopePoint {
            frame: 7,
            value: 130,
        }];
        module.samples[0].data = SampleData::pcm16(vec![-32768, 5, 32767]);
        editor.replace_module_with_undo(module);
        editor
            .edit_instrument_and_sample_with_undo(0, Some(0), |instrument, sample| {
                instrument.volume_fadeout = 77;
                if let Some(sample) = sample {
                    sample.data = SampleData::pcm8(vec![-128, 0, 127]);
                }
            })
            .unwrap();
        editor
    }

    #[test]
    fn a_draft_keeps_the_song_and_every_step() {
        let mut editor = edited();
        assert!(editor.history().undo_steps().len() >= 15);
        editor.undo();
        editor.undo();
        let mut again = read(&write(&editor)).unwrap();
        assert_eq!(again.module(), editor.module());
        assert_eq!(again.history().undo_steps(), editor.history().undo_steps());
        assert_eq!(again.history().redo_steps(), editor.history().redo_steps());
        while again.redo() {}
        assert_eq!(again.module(), edited().module());
        while again.undo() {}
        assert_eq!(again.module(), &read_module(&tiny_mod()).unwrap());
    }

    #[test]
    fn a_damaged_draft_is_refused() {
        let bytes = write(&edited());
        for len in [0, 7, 8, 20, bytes.len() / 2, bytes.len() - 1] {
            assert!(read(&bytes[..len]).is_none(), "{len}");
        }
        for place in (0..bytes.len()).step_by(97) {
            let mut bytes = bytes.clone();
            bytes[place] ^= 4;
            assert!(read(&bytes).is_none(), "{place}");
        }
    }

    #[test]
    fn steps_share_what_they_do_not_change() {
        let mut editor = ModuleEditor::new(read_module(&tiny_mod()).unwrap());
        let mut module = editor.module().clone();
        module.samples[0].data = SampleData::pcm16(vec![1; 100_000]);
        editor.replace_module_with_undo(module);
        let one = write(&editor).len();
        for bpm in 100..130 {
            let mut module = editor.module().clone();
            module.header.bpm = bpm;
            editor.replace_module_with_undo(module);
        }
        assert!(write(&editor).len() < one * 2);
        let again = read(&write(&editor)).unwrap();
        let (SampleData::Pcm16(now), EditCommand::ReplaceModule { old_module, .. }) = (
            &again.module().samples[0].data,
            again.history().undo_steps().back().unwrap(),
        ) else {
            panic!("the sample and the step were stored")
        };
        let SampleData::Pcm16(before) = &old_module.samples[0].data else {
            panic!("the step has the sample")
        };
        assert!(Arc::ptr_eq(now, before), "memory holds the sample once");
    }

    #[test]
    fn a_long_history_loses_its_oldest_steps() {
        let mut module = read_module(&tiny_mod()).unwrap();
        module.patterns = vec![Pattern::new(256, 32, 2); 60];
        let mut editor = ModuleEditor::new(module);
        for bpm in 100..110 {
            let mut module = editor.module().clone();
            module.header.bpm = bpm;
            editor.replace_module_with_undo(module);
        }
        let again = read(&write(&editor)).unwrap();
        let (kept, all) = (again.history().undo_steps(), editor.history().undo_steps());
        assert!((1..all.len()).contains(&kept.len()));
        assert!(kept.iter().rev().eq(all.iter().rev().take(kept.len())));
    }

    #[test]
    fn drafts_of_older_versions_are_read() {
        let bytes = tiny_mod();
        let editor =
            unsafe { rt_editor_open_draft(bytes.as_ptr(), bytes.len(), std::ptr::null_mut(), 0) };
        assert!(!editor.is_null());
        unsafe { crate::editor::rt_editor_free(editor) };
    }
}
