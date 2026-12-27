//! Pattern rows as fixed-width tracker text.

use crate::effects::{RtEffect, UNKNOWN};
use rustytracker_core::{EffectCommand, Module, Note, Pattern, PatternCell, NOTES_PER_OCTAVE};

const CELL_COLUMNS: usize = 16;
/// With a third effect.
const WIDE_CELL_COLUMNS: usize = 20;
/// Effects a cell of an XM has.
const XM_EFFECTS: u8 = 2;
const NOTE_NAMES: [&str; NOTES_PER_OCTAVE as usize] = [
    "C-", "C#", "D-", "D#", "E-", "F-", "F#", "G-", "G#", "A-", "A#", "B-",
];
const LETTER_RADIX: u32 = 36;

/// Columns a channel takes in the rows of this song.
pub fn columns(module: &Module) -> usize {
    let has_third = |pattern: &Pattern| pattern.effect_slots() > XM_EFFECTS;
    if module.patterns.iter().any(has_third) {
        WIDE_CELL_COLUMNS
    } else {
        CELL_COLUMNS
    }
}

pub fn row(pattern: &Pattern, row: u16, columns: usize) -> Option<String> {
    if row >= pattern.rows() {
        return None;
    }
    let mut line = String::with_capacity(usize::from(pattern.channels()) * columns);
    for channel in 0..pattern.channels() {
        let cell = cell(pattern.cell(channel, row).ok()?, columns);
        line.push_str(&format!("{cell:<columns$}"));
    }
    Some(line)
}

fn cell(cell: &PatternCell, columns: usize) -> String {
    let instrument = match cell.instrument {
        0 => "..".to_owned(),
        number => format!("{number:02X}"),
    };
    let slot = |index: usize| effect(cell.effects.get(index).copied().unwrap_or_default());
    let mut text = format!("{} {} {} {}", note(cell.note), instrument, slot(0), slot(1));
    if columns == WIDE_CELL_COLUMNS {
        text.push(' ');
        text.push_str(&slot(2));
    }
    text
}

fn note(note: Note) -> String {
    match note {
        Note::Empty => "...".to_owned(),
        Note::Off => "===".to_owned(),
        Note::Key(value) => {
            let key = value.saturating_sub(1);
            let name = NOTE_NAMES[usize::from(key % NOTES_PER_OCTAVE)];
            format!("{name}{:X}", key / NOTES_PER_OCTAVE)
        }
    }
}

/// The effect as XM writes it.
fn effect(command: EffectCommand) -> String {
    match RtEffect::from(command) {
        RtEffect {
            number: 0,
            operand: 0,
        } => "...".to_owned(),
        RtEffect {
            number: UNKNOWN, ..
        } => "???".to_owned(),
        RtEffect { number, operand } => format!("{}{operand:02X}", letter(number)),
    }
}

fn letter(effect: u8) -> char {
    char::from_digit(u32::from(effect), LETTER_RADIX)
        .unwrap_or('?')
        .to_ascii_uppercase()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn effects_use_the_letters_of_xm() {
        let text = |number, operand| {
            effect(EffectCommand {
                effect: number,
                operand,
            })
        };
        assert_eq!(text(0, 0), "...");
        assert_eq!(text(0x20, 0x37), "037");
        assert_eq!(text(0x0a, 0x0f), "A0F");
        assert_eq!(text(0x0c, 255), "C40");
        assert_eq!(text(0x10, 128), "G20");
        assert_eq!(text(0x11, 0x01), "H01");
        assert_eq!(text(0x1b, 0x82), "R82");
        assert_eq!(text(0x3d, 0x02), "ED2");
        assert_eq!(text(0x41, 0x05), "X15");
        assert_eq!(text(0x22, 0x48), "Y48");
        assert_eq!(text(0x23, 0x7f), "Z7F");
        assert_eq!(text(0x7f, 0), "???");
    }

    #[test]
    fn cells_have_a_fixed_width() {
        assert_eq!(note(Note::Key(1)), "C-0");
        assert_eq!(note(Note::Key(96)), "B-7");
        assert_eq!(note(Note::Off), "===");
        let pattern = Pattern::new(2, 3, 2);
        let line = row(&pattern, 1, CELL_COLUMNS).unwrap();
        assert_eq!(line, "... .. ... ...  ".repeat(3));
        assert_eq!(row(&pattern, 2, CELL_COLUMNS), None);
    }

    #[test]
    fn a_third_effect_widens_the_cells() {
        let mut module = Module::empty_with_channels(2).unwrap();
        assert_eq!(columns(&module), 16);
        let mut pattern = Pattern::new(1, 2, 4);
        let mut cell = pattern.cell(1, 0).unwrap().clone();
        cell.effects[2] = EffectCommand {
            effect: 0x23,
            operand: 0x40,
        };
        // What the engine keeps behind the third effect is not shown.
        cell.effects[3].effect = 0xf0;
        pattern.set_cell(1, 0, cell).unwrap();
        module.patterns.push(pattern);
        assert_eq!(columns(&module), 20);
        assert_eq!(
            row(&module.patterns[1], 0, 20).unwrap(),
            "... .. ... ... ...  ... .. ... ... Z40  "
        );
        assert_eq!(
            row(&Pattern::new(1, 2, 2), 0, 20).unwrap(),
            "... .. ... ... ...  ".repeat(2)
        );
    }
}
