//! Changing notes, volumes and instrument numbers over a block or the whole
//! song, stretching patterns, and clearing out what a song does not use.

use crate::editor::RtBlock;
use crate::effects::{RtEffect, VOLUME};
use crate::instrument::{frames, store};
use crate::RtEditor;
use rustytracker_core::{
    EffectCommand, Module, Note, Pattern, PatternCell, Sample, SampleData, SampleLoopKind,
    FIRST_XM_NOTE_VALUE, MAX_XM_NOTES,
};
use std::collections::BTreeSet;
use std::ops::RangeInclusive;

const MAX_PATTERN_ROWS: u16 = 256;
const FULL_VOLUME: f32 = 64.0;

/// Matches the `RT_CLEAN_` numbers in the C header.
const PATTERNS: u8 = 1;
const INSTRUMENTS: u8 = 2;
const SAMPLES: u8 = 4;
const TAILS: u8 = 8;
const SIXTEEN_BITS: u8 = 16;

/// How many things of each kind a cleanup removes or makes smaller.
#[repr(C)]
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct RtCleaning {
    pub patterns: u32,
    pub instruments: u32,
    pub samples: u32,
    pub tails: u32,
    pub sixteen_bits: u32,
}

fn change_cells(
    pattern: &mut Pattern,
    rows: RangeInclusive<u16>,
    channels: RangeInclusive<u16>,
    mut change: impl FnMut(u16, &mut PatternCell),
) {
    for row in rows {
        for channel in channels.clone() {
            let Ok(cell) = pattern.cell(channel, row) else {
                continue;
            };
            let mut new = cell.clone();
            change(row, &mut new);
            // The place and the number of effects are those of the old cell.
            let _ = pattern.set_cell(channel, row, new);
        }
    }
}

/// The rows of a pattern that `source` picks, one after another.
fn rearranged(old: &Pattern, rows: u16, source: impl Fn(u16) -> Option<u16>) -> Option<Pattern> {
    let mut new = Pattern::new(rows, old.channels(), old.effect_slots());
    for row in 0..rows {
        let Some(from) = source(row) else { continue };
        for channel in 0..old.channels() {
            let cell = old.cell(channel, from).ok()?.clone();
            new.set_cell(channel, row, cell).ok()?;
        }
    }
    Some(new)
}

/// The volume a cell's note starts with, from 0 to 64, if its instrument sets one.
fn own_volume(module: &Module, cell: &PatternCell) -> Option<u8> {
    let owner = usize::from(cell.instrument).checked_sub(1)?;
    let owner = module.instruments.get(owner)?;
    let sample = match cell.note {
        Note::Off => return None,
        Note::Key(key) => owner.note_sample_map.get(usize::from(key).checked_sub(1)?),
        Note::Empty => owner.sample_slots.first(),
    };
    let sample = module.samples.get((*sample?)?)?;
    let volume = EffectCommand {
        effect: VOLUME,
        operand: sample.volume,
    };
    Some(RtEffect::from(volume).operand)
}

/// Multiplies the volumes in a cell. A note that starts as loud as its sample
/// gets a volume of its own, if there is room for one.
fn scale_volume(module: &Module, cell: &mut PatternCell, scale: f32) {
    let scaled = |volume: u8| {
        let volume = (f32::from(volume) * scale).round().clamp(0.0, FULL_VOLUME);
        let effect = RtEffect {
            number: VOLUME,
            operand: volume as u8,
        };
        effect.to_engine().unwrap_or_default()
    };
    let mut has_volume = false;
    for effect in &mut cell.effects {
        if effect.effect == VOLUME {
            *effect = scaled(RtEffect::from(*effect).operand);
            has_volume = true;
        }
    }
    let Some(own) = own_volume(module, cell).filter(|_| !has_volume) else {
        return;
    };
    let new = scaled(own);
    let room = cell
        .effects
        .iter_mut()
        .find(|effect| **effect == EffectCommand::default());
    if let Some(room) = room.filter(|_| RtEffect::from(new).operand != own) {
        *room = new;
    }
}

/// Fills the empty cells between two volumes, or two effects of the same kind,
/// with the steps from one to the other.
fn fill_between(pattern: &mut Pattern, rows: RangeInclusive<u16>, channel: u16, column: usize) {
    let mut last: Option<(u16, RtEffect)> = None;
    for row in rows {
        let Ok(cell) = pattern.cell(channel, row) else {
            return;
        };
        let Some(now) = cell.effects.get(column).copied().map(RtEffect::from) else {
            return;
        };
        if now.number == 0 && now.operand == 0 {
            continue;
        }
        let from = last.replace((row, now));
        let Some((first, old)) = from.filter(|(_, old)| old.number == now.number) else {
            continue;
        };
        let (start, end) = (f32::from(old.operand), f32::from(now.operand));
        change_cells(
            pattern,
            first + 1..=row - 1,
            channel..=channel,
            |at, cell| {
                let part = f32::from(at - first) / f32::from(row - first);
                let step = RtEffect {
                    number: now.number,
                    operand: (start + (end - start) * part).round() as u8,
                };
                if let Some(step) = step.to_engine() {
                    cell.effects[column] = step;
                }
            },
        );
    }
}

pub(crate) fn change_all(module: &mut Module, mut change: impl FnMut(&mut PatternCell)) {
    for pattern in &mut module.patterns {
        let (rows, channels) = (pattern.rows(), pattern.channels());
        if rows > 0 && channels > 0 {
            change_cells(pattern, 0..=rows - 1, 0..=channels - 1, |_, cell| {
                change(cell);
            });
        }
    }
}

/// Changes the cells of all patterns, or of a block in the one at `index`.
fn change_area(
    module: &mut Module,
    index: Option<usize>,
    block: RtBlock,
    whole_song: bool,
    mut change: impl FnMut(&mut PatternCell),
) {
    if whole_song {
        change_all(module, change);
    } else if let Some(index) = index {
        let rows = block.first_row..=block.last_row;
        let channels = block.first_channel..=block.last_channel;
        let pattern = &mut module.patterns[index];
        change_cells(pattern, rows, channels, |_, cell| change(cell));
    }
}

/// Removes patterns that are at no position.
fn clean_patterns(module: &mut Module) -> u32 {
    let played: BTreeSet<_> = module.orders.iter().map(|one| usize::from(*one)).collect();
    let old = std::mem::take(&mut module.patterns);
    let count = old.len();
    let mut places = vec![None; count];
    for (index, pattern) in old.into_iter().enumerate() {
        // A song keeps at least one.
        if played.contains(&index) || (index + 1 == count && module.patterns.is_empty()) {
            places[index] = Some(module.patterns.len() as u8);
            module.patterns.push(pattern);
        }
    }
    for order in &mut module.orders {
        // A position without a pattern still has none.
        *order = places
            .get(usize::from(*order))
            .copied()
            .flatten()
            .unwrap_or(*order);
    }
    (count - module.patterns.len()) as u32
}

/// Forgets the frames of samples that no instrument has.
fn drop_loose_samples(module: &mut Module) {
    let owned: BTreeSet<_> = module
        .instruments
        .iter()
        .flat_map(|one| one.sample_slots.iter().chain(&one.note_sample_map))
        .filter_map(|sample| *sample)
        .collect();
    for (index, sample) in module.samples.iter_mut().enumerate() {
        if !owned.contains(&index) {
            *sample = Sample::default();
        }
    }
}

/// Removes instruments that no cell names, and numbers the rest again.
fn clean_instruments(module: &mut Module) -> u32 {
    let mut named = BTreeSet::new();
    change_all(module, |cell| {
        named.insert(usize::from(cell.instrument));
    });
    let old = std::mem::take(&mut module.instruments);
    let count = old.len();
    let mut numbers = vec![None; count + 1];
    for (index, instrument) in old.into_iter().enumerate() {
        if named.contains(&(index + 1)) || (index + 1 == count && module.instruments.is_empty()) {
            module.instruments.push(instrument);
            numbers[index + 1] = Some(module.instruments.len() as u8);
        }
    }
    change_all(module, |cell| {
        let number = numbers.get(usize::from(cell.instrument)).copied().flatten();
        // A number without an instrument still has none.
        cell.instrument = number.unwrap_or(cell.instrument);
    });
    drop_loose_samples(module);
    (count - module.instruments.len()) as u32
}

/// Each instrument with each key it may play. The row a song goes on from can
/// change what a cell without a note or number means, so such a cell counts for
/// everything in its channel.
fn played_keys(module: &Module) -> BTreeSet<(u8, u8)> {
    let mut played = BTreeSet::new();
    for channel in 0..module.header.channel_count {
        let (mut keys, mut numbers) = (BTreeSet::new(), BTreeSet::new());
        let (mut bare_keys, mut bare_numbers) = (BTreeSet::new(), BTreeSet::new());
        for pattern in &module.patterns {
            for row in 0..pattern.rows() {
                let Ok(cell) = pattern.cell(channel, row) else {
                    continue;
                };
                let key = match cell.note {
                    Note::Key(key) => Some(key),
                    _ => None,
                };
                let number = Some(cell.instrument).filter(|number| *number != 0);
                keys.extend(key);
                numbers.extend(number);
                match (key, number) {
                    (Some(key), Some(number)) => drop(played.insert((number, key))),
                    (Some(key), None) => drop(bare_keys.insert(key)),
                    (None, Some(number)) => drop(bare_numbers.insert(number)),
                    (None, None) => {}
                }
            }
        }
        for key in bare_keys {
            played.extend(numbers.iter().map(|number| (*number, key)));
        }
        for number in bare_numbers {
            played.extend(keys.iter().map(|key| (number, *key)));
        }
    }
    played
}

/// Removes samples that no note plays.
fn clean_samples(module: &mut Module) -> u32 {
    let mut used = BTreeSet::new();
    for (number, key) in played_keys(module) {
        let owner = module.instruments.get(usize::from(number) - 1);
        let sample = owner.and_then(|one| one.note_sample_map.get(usize::from(key) - 1));
        used.extend(sample.copied().flatten());
    }
    let mut removed = BTreeSet::new();
    for instrument in &mut module.instruments {
        let is_used = |sample: &Option<usize>| sample.is_some_and(|index| used.contains(&index));
        let left = instrument
            .sample_slots
            .iter()
            .copied()
            .find(is_used)
            .flatten();
        for slot in &mut instrument.sample_slots {
            let Some(index) = slot.filter(|index| !used.contains(index)) else {
                continue;
            };
            let sample = module.samples.get(index);
            if sample.is_some_and(|sample| sample.data.frame_count() > 0) {
                removed.insert(index);
                *slot = None;
            }
        }
        for key in &mut instrument.note_sample_map {
            if key.is_some_and(|index| removed.contains(&index)) {
                *key = left;
            }
        }
    }
    drop_loose_samples(module);
    removed.len() as u32
}

/// Cuts off what comes after a loop, which is never heard.
fn cut_tails(module: &mut Module) -> u32 {
    let mut count = 0;
    for sample in &mut module.samples {
        let end = sample.loop_start as usize + sample.loop_length as usize;
        let loops = sample.loop_kind != SampleLoopKind::None && sample.loop_length > 0;
        if loops && end < sample.data.frame_count() {
            sample.data = sample.data.crop(0, end);
            sample.length = end as u32;
            count += 1;
        }
    }
    count
}

fn make_eight_bits(module: &mut Module, only_count: bool) -> u32 {
    let mut count = 0;
    for sample in &mut module.samples {
        if !matches!(sample.data, SampleData::Pcm16(_)) || sample.data.frame_count() == 0 {
            continue;
        }
        count += 1;
        if !only_count {
            let all = frames(&sample.data);
            sample.data = SampleData::pcm8(Vec::new());
            store(sample, all);
        }
    }
    count
}

fn clean(module: &mut Module, parts: u8, only_count: bool) -> RtCleaning {
    let mut done = RtCleaning::default();
    let wants = |part: u8| parts & part != 0;
    // Patterns first: what only they use is not used any more.
    if wants(PATTERNS) {
        done.patterns = clean_patterns(module);
    }
    if wants(INSTRUMENTS) {
        done.instruments = clean_instruments(module);
    }
    if wants(SAMPLES) {
        done.samples = clean_samples(module);
    }
    if wants(TAILS) {
        done.tails = cut_tails(module);
    }
    if wants(SIXTEEN_BITS) {
        done.sixteen_bits = make_eight_bits(module, only_count);
    }
    done
}

impl RtEditor {
    /// Moves notes, of one instrument or of all if it is 0. Changes nothing if
    /// any note would leave the range, and returns how many would.
    fn transpose_area(
        &mut self,
        block: RtBlock,
        whole_song: bool,
        instrument: u8,
        semitones: i8,
    ) -> Result<bool, u32> {
        let moved = |cell: &PatternCell| match cell.note {
            Note::Key(key) if instrument == 0 || cell.instrument == instrument => {
                let new = key.checked_add_signed(semitones);
                Some(new.filter(|new| (FIRST_XM_NOTE_VALUE..=MAX_XM_NOTES).contains(new)))
            }
            _ => None,
        };
        let mut outside = 0;
        let mut new = self.module().clone();
        let index = self.block_pattern(block);
        change_area(&mut new, index, block, whole_song, |cell| {
            match moved(cell) {
                Some(Some(key)) => cell.note = Note::Key(key),
                Some(None) => outside += 1,
                None => {}
            }
        });
        if outside > 0 {
            return Err(outside);
        }
        Ok(self.change(|module| {
            *module = new;
            true
        }))
    }

    /// Fades volumes from one percentage to another over the rows of a block.
    fn fade(&mut self, block: RtBlock, from: f32, to: f32) -> bool {
        let Some(index) = self.block_pattern(block) else {
            return false;
        };
        if !(0.0..=1_000.0).contains(&from) || !(0.0..=1_000.0).contains(&to) {
            return false;
        }
        let length = f32::from((block.last_row - block.first_row).max(1));
        self.change(|module| {
            let mut pattern = module.patterns[index].clone();
            let rows = block.first_row..=block.last_row;
            let channels = block.first_channel..=block.last_channel;
            change_cells(&mut pattern, rows, channels, |row, cell| {
                let part = f32::from(row - block.first_row) / length;
                scale_volume(module, cell, (from + (to - from) * part) / 100.0);
            });
            module.patterns[index] = pattern;
            true
        })
    }

    fn fill(&mut self, block: RtBlock) -> bool {
        let Some(index) = self.block_pattern(block) else {
            return false;
        };
        self.change(|module| {
            let pattern = &mut module.patterns[index];
            for channel in block.first_channel..=block.last_channel {
                for column in 0..usize::from(pattern.effect_slots()) {
                    fill_between(pattern, block.first_row..=block.last_row, channel, column);
                }
            }
            true
        })
    }

    /// Spreads the rows of a pattern over twice as many, or keeps every other one.
    fn stretch(&mut self, order: u16, longer: bool) -> bool {
        let Some(index) = self.pattern(order) else {
            return false;
        };
        self.change(|module| {
            let old = &module.patterns[index];
            let new = if longer && old.rows() <= MAX_PATTERN_ROWS / 2 {
                rearranged(old, old.rows() * 2, |row| (row % 2 == 0).then_some(row / 2))
            } else if !longer && old.rows() >= 2 {
                rearranged(old, old.rows() / 2, |row| Some(row * 2))
            } else {
                None
            };
            new.map(|new| module.patterns[index] = new).is_some()
        })
    }

    fn swap_channels(&mut self, first: u16, second: u16) -> bool {
        self.change(|module| {
            let count = module.header.channel_count;
            if first >= count || second >= count {
                return false;
            }
            for pattern in &mut module.patterns {
                for row in 0..pattern.rows() {
                    let (Ok(a), Ok(b)) = (pattern.cell(first, row), pattern.cell(second, row))
                    else {
                        return false;
                    };
                    let (a, b) = (a.clone(), b.clone());
                    if pattern.set_cell(first, row, b).is_err()
                        || pattern.set_cell(second, row, a).is_err()
                    {
                        return false;
                    }
                }
            }
            true
        })
    }
}

/// # Safety
/// `editor` must be a live editor that nothing else is using, and `outside` a
/// place for a number.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_transpose_area(
    editor: *mut RtEditor,
    block: RtBlock,
    whole_song: bool,
    instrument: u8,
    semitones: i8,
    outside: *mut u32,
) -> bool {
    let result = (*editor).transpose_area(block, whole_song, instrument, semitones);
    *outside = result.err().unwrap_or(0);
    result.unwrap_or(false)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_replace_instrument(
    editor: *mut RtEditor,
    block: RtBlock,
    whole_song: bool,
    old: u8,
    new: u8,
) -> bool {
    let editor = &mut *editor;
    let exists = (1..=editor.module().instruments.len()).contains(&usize::from(new));
    let index = editor.block_pattern(block);
    exists
        && old != 0
        && editor.change(|module| {
            change_area(module, index, block, whole_song, |cell| {
                if cell.instrument == old {
                    cell.instrument = new;
                }
            });
            true
        })
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_fade(
    editor: *mut RtEditor,
    block: RtBlock,
    from: f32,
    to: f32,
) -> bool {
    (*editor).fade(block, from, to)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_fill(editor: *mut RtEditor, block: RtBlock) -> bool {
    (*editor).fill(block)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_stretch(
    editor: *mut RtEditor,
    order: u16,
    longer: bool,
) -> bool {
    (*editor).stretch(order, longer)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_swap_channels(
    editor: *mut RtEditor,
    first: u16,
    second: u16,
) -> bool {
    (*editor).swap_channels(first, second)
}

/// # Safety
/// `editor` must be a live editor.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_count_unused(editor: *const RtEditor, parts: u8) -> RtCleaning {
    clean(&mut (*editor).module().clone(), parts, true)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_clean(editor: *mut RtEditor, parts: u8) -> bool {
    (*editor).change(|module| clean(module, parts, false) != RtCleaning::default())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::editor::{rt_editor_free, rt_editor_new, rt_editor_undo};
    use crate::sample_tools::rt_editor_make_wave;

    struct Editor(*mut RtEditor);

    impl Drop for Editor {
        fn drop(&mut self) {
            unsafe { rt_editor_free(self.0) };
        }
    }

    impl Editor {
        fn new(change: impl FnOnce(&mut Module)) -> Self {
            let editor = Self(rt_editor_new());
            editor.get().change(|module| {
                change(module);
                true
            });
            editor
        }

        #[allow(clippy::mut_from_ref)]
        fn get(&self) -> &mut RtEditor {
            unsafe { &mut *self.0 }
        }

        fn cell(&self, pattern: usize, channel: u16, row: u16) -> PatternCell {
            let pattern = &self.get().module().patterns[pattern];
            pattern.cell(channel, row).unwrap().clone()
        }

        fn volume(&self, row: u16) -> Option<u8> {
            let effect = RtEffect::from(self.cell(0, 0, row).effects[0]);
            (effect.number == VOLUME).then_some(effect.operand)
        }

        fn undo(&self) {
            assert!(unsafe { rt_editor_undo(self.0) });
        }
    }

    fn put(module: &mut Module, pattern: usize, channel: u16, row: u16, key: u8, instrument: u8) {
        change_cells(
            &mut module.patterns[pattern],
            row..=row,
            channel..=channel,
            |_, cell| {
                cell.note = if key == 0 {
                    Note::Empty
                } else {
                    Note::Key(key)
                };
                cell.instrument = instrument;
            },
        );
    }

    fn effect(module: &mut Module, row: u16, column: usize, number: u8, operand: u8) {
        let effect = RtEffect { number, operand }.to_engine().unwrap();
        change_cells(&mut module.patterns[0], row..=row, 0..=0, |_, cell| {
            cell.effects[column] = effect;
        });
    }

    fn block(rows: RangeInclusive<u16>, channels: RangeInclusive<u16>) -> RtBlock {
        RtBlock {
            order: 0,
            first_row: *rows.start(),
            last_row: *rows.end(),
            first_channel: *channels.start(),
            last_channel: *channels.end(),
        }
    }

    #[test]
    fn notes_move_unless_one_leaves_the_range() {
        let editor = Editor::new(|module| {
            module.patterns.push(module.patterns[0].clone());
            put(module, 0, 0, 0, 49, 1);
            put(module, 0, 1, 1, 90, 2);
            put(module, 1, 0, 0, 60, 1);
        });
        let all = block(0..=63, 0..=7);
        let edit = editor.get();
        assert_eq!(edit.transpose_area(all, false, 0, 7), Err(1));
        assert_eq!(editor.cell(0, 0, 0).note, Note::Key(49));
        assert_eq!(edit.transpose_area(all, true, 1, 7), Ok(true));
        assert_eq!(editor.cell(0, 0, 0).note, Note::Key(56));
        assert_eq!(editor.cell(0, 1, 1).note, Note::Key(90));
        assert_eq!(editor.cell(1, 0, 0).note, Note::Key(67));
        editor.undo();
        assert_eq!(
            edit.transpose_area(block(0..=0, 0..=0), false, 0, -12),
            Ok(true)
        );
        assert_eq!(editor.cell(0, 0, 0).note, Note::Key(37));
        assert_eq!(editor.cell(1, 0, 0).note, Note::Key(60));
        assert_eq!(
            edit.transpose_area(block(9..=9, 0..=0), false, 0, 1),
            Ok(false)
        );
        assert_eq!(
            edit.transpose_area(block(0..=64, 0..=0), false, 0, 1),
            Ok(false)
        );
    }

    #[test]
    fn instruments_are_replaced_where_asked() {
        let editor = Editor::new(|module| {
            for channel in 0..2 {
                put(module, 0, channel, 0, 49, 1);
            }
        });
        let one = block(0..=63, 1..=1);
        unsafe {
            assert!(!rt_editor_replace_instrument(editor.0, one, false, 1, 0));
            assert!(!rt_editor_replace_instrument(editor.0, one, false, 1, 200));
            assert!(!rt_editor_replace_instrument(editor.0, one, false, 3, 2));
            assert!(rt_editor_replace_instrument(editor.0, one, false, 1, 2));
            assert_eq!(editor.cell(0, 0, 0).instrument, 1);
            assert_eq!(editor.cell(0, 1, 0).instrument, 2);
            assert!(rt_editor_replace_instrument(editor.0, one, true, 1, 2));
            assert_eq!(editor.cell(0, 0, 0).instrument, 2);
        }
    }

    #[test]
    fn volumes_fade_over_the_rows() {
        let editor = Editor::new(|module| {
            module.samples.iter_mut().for_each(|one| one.volume = 255);
            for row in [0, 2, 3] {
                put(module, 0, 0, row, 49, 1);
            }
            effect(module, 3, 0, VOLUME, 40);
            put(module, 0, 0, 4, 0, 1);
            effect(module, 4, 0, 1, 5);
        });
        assert!(editor.get().fade(block(0..=4, 0..=0), 100.0, 0.0));
        assert_eq!(editor.volume(0), None, "as loud as before");
        assert_eq!(editor.volume(1), None);
        assert_eq!(editor.volume(2), Some(32));
        assert_eq!(editor.volume(3), Some(10));
        let last = editor.cell(0, 0, 4);
        assert_eq!(RtEffect::from(last.effects[0]).number, 1, "kept");
        assert_eq!(RtEffect::from(last.effects[1]).operand, 0);
        assert_eq!(RtEffect::from(last.effects[1]).number, VOLUME);
        editor.undo();
        assert!(editor.get().fade(block(3..=3, 0..=0), 200.0, 200.0));
        assert_eq!(editor.volume(3), Some(64));
        assert!(!editor.get().fade(block(0..=4, 0..=0), f32::NAN, 0.0));
    }

    #[test]
    fn steps_are_filled_in_between() {
        let editor = Editor::new(|module| {
            effect(module, 0, 0, VOLUME, 0);
            effect(module, 4, 0, VOLUME, 64);
            effect(module, 0, 1, 8, 0x80);
            effect(module, 2, 1, 8, 0x40);
            effect(module, 4, 1, 1, 9);
        });
        assert!(editor.get().fill(block(0..=63, 0..=0)));
        let volumes: Vec<_> = (0..6).map(|row| editor.volume(row)).collect();
        assert_eq!(
            volumes,
            [Some(0), Some(16), Some(32), Some(48), Some(64), None]
        );
        let other = |row| RtEffect::from(editor.cell(0, 0, row).effects[1]);
        assert_eq!((other(1).number, other(1).operand), (8, 0x60));
        assert_eq!(
            (other(3).number, other(3).operand),
            (0, 0),
            "not the same effect"
        );
        assert!(
            !editor.get().fill(block(0..=63, 0..=0)),
            "nothing left to fill"
        );
    }

    #[test]
    fn patterns_stretch_and_channels_swap() {
        let editor = Editor::new(|module| {
            put(module, 0, 0, 1, 49, 1);
            put(module, 0, 0, 2, 50, 1);
        });
        let edit = editor.get();
        assert!(edit.stretch(0, true));
        assert_eq!(edit.module().patterns[0].rows(), 128);
        assert_eq!(editor.cell(0, 0, 2).note, Note::Key(49));
        assert_eq!(editor.cell(0, 0, 3).note, Note::Empty);
        assert_eq!(editor.cell(0, 0, 4).note, Note::Key(50));
        assert!(edit.stretch(0, true));
        assert!(!edit.stretch(0, true), "256 rows is the most");
        assert!(edit.stretch(0, false) && edit.stretch(0, false));
        assert_eq!(editor.cell(0, 0, 1).note, Note::Key(49));
        assert!(edit.swap_channels(0, 3));
        assert_eq!(editor.cell(0, 3, 1).note, Note::Key(49));
        assert_eq!(editor.cell(0, 0, 1).note, Note::Empty);
        assert!(!edit.swap_channels(0, 8));
        while edit.stretch(0, false) {}
        assert_eq!(edit.module().patterns[0].rows(), 1);
    }

    #[test]
    fn what_is_not_used_goes_away() {
        let editor = Editor::new(|module| {
            // Positions play the first and third pattern.
            let empty = module.patterns[0].clone();
            module.patterns.extend([empty.clone(), empty]);
            module.orders = vec![0, 2, 0];
            put(module, 0, 0, 0, 49, 2);
            put(module, 1, 0, 0, 49, 1);
            put(module, 2, 0, 0, 50, 3);
        });
        let count = editor.get().module().instruments.len() as u32;
        let names = |editor: &Editor| -> Vec<_> {
            let instruments = &editor.get().module().instruments;
            instruments.iter().map(|one| one.name.clone()).collect()
        };
        let old = names(&editor);
        unsafe {
            let unused = rt_editor_count_unused(editor.0, INSTRUMENTS);
            assert_eq!((unused.patterns, unused.instruments), (0, count - 3));
            let unused = rt_editor_count_unused(editor.0, PATTERNS | INSTRUMENTS);
            assert_eq!((unused.patterns, unused.instruments), (1, count - 2));
            assert_eq!(names(&editor), old, "only counted");
            assert!(rt_editor_clean(editor.0, PATTERNS | INSTRUMENTS));
            assert!(!rt_editor_clean(editor.0, PATTERNS | INSTRUMENTS));
        }
        assert_eq!(editor.get().module().orders, [0, 1, 0]);
        assert_eq!(names(&editor), old[1..3]);
        assert_eq!(editor.cell(0, 0, 0).instrument, 1);
        assert_eq!(editor.cell(1, 0, 0).instrument, 2);
        editor.undo();
        assert_eq!(names(&editor), old);

        let empty = Editor::new(|_| {});
        unsafe { rt_editor_clean(empty.0, PATTERNS | INSTRUMENTS) };
        assert_eq!(empty.get().module().instruments.len(), 1, "one is kept");
    }

    #[test]
    fn only_samples_that_no_note_plays_go_away() {
        let editor = Editor::new(|_| {});
        let edit = editor.get();
        for slot in 1..4 {
            assert!(unsafe { rt_editor_make_wave(editor.0, 0, slot, 0, 1.0, 0, 64) });
        }
        let slots = |editor: &Editor| -> Vec<_> {
            let slots = &editor.get().module().instruments[0].sample_slots;
            (0..4).map(|slot| slots[slot].is_some()).collect()
        };
        edit.change(|module| {
            let first = &mut module.instruments[0];
            for slot in 0..4 {
                first.note_sample_map[slot * 24..][..24].fill(first.sample_slots[slot]);
            }
            put(module, 0, 0, 0, 30, 1);
            // Without a number, this may be any instrument of the channel.
            put(module, 0, 0, 1, 60, 0);
            // In a channel of its own it is not.
            put(module, 0, 1, 1, 80, 0);
            true
        });
        assert!(unsafe { rt_editor_clean(editor.0, SAMPLES) });
        assert_eq!(slots(&editor), [false, true, true, false]);
        let first = &edit.module().instruments[0];
        assert_eq!(first.note_sample_map[29], first.sample_slots[1]);
        assert_eq!(first.note_sample_map[59], first.sample_slots[2]);
        assert_eq!(first.note_sample_map[95], first.sample_slots[1]);
        let bytes = rustytracker_xm::write_xm_module(edit.module()).unwrap();
        assert!(crate::read_module(&bytes).is_ok());
    }

    #[test]
    fn samples_get_smaller() {
        let editor = Editor::new(|_| {});
        let place = editor.get().module().instruments[0].sample_slots[0].unwrap();
        editor.get().change(|module| {
            let sample = &mut module.samples[place];
            sample.data = SampleData::pcm16((0..100).map(|i| i * 256).collect());
            sample.length = 100;
            sample.loop_kind = SampleLoopKind::PingPong;
            (sample.loop_start, sample.loop_length) = (10, 40);
            true
        });
        let count = unsafe { rt_editor_count_unused(editor.0, TAILS | SIXTEEN_BITS) };
        assert!(count.tails >= 1 && count.sixteen_bits >= 1);
        assert!(unsafe { rt_editor_clean(editor.0, TAILS | SIXTEEN_BITS) });
        let sample = &editor.get().module().samples[place];
        assert_eq!(
            (sample.length, sample.loop_start, sample.loop_length),
            (50, 10, 40)
        );
        assert_eq!(sample.data, SampleData::pcm8((0..50).collect()));
        let bytes = rustytracker_xm::write_xm_module(editor.get().module()).unwrap();
        let saved = crate::read_module(&bytes).unwrap();
        let place = saved.instruments[0].sample_slots[0].unwrap();
        assert_eq!(saved.samples[place].data, sample.data);
    }
}
