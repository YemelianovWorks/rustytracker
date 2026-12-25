//! Pattern rows as fixed-width tracker text.

use crate::effects::{RtEffect, UNKNOWN};
use rustytracker_core::{EffectCommand, Note, Pattern, PatternCell, NOTES_PER_OCTAVE};

/// Matches `RT_CELL_COLUMNS` in the C header.
const CELL_COLUMNS: usize = 16;
const NOTE_NAMES: [&str; NOTES_PER_OCTAVE as usize] = [
    "C-", "C#", "D-", "D#", "E-", "F-", "F#", "G-", "G#", "A-", "A#", "B-",
];
const LETTER_RADIX: u32 = 36;

pub fn row(pattern: &Pattern, row: u16) -> Option<String> {
    if row >= pattern.rows() {
        return None;
    }
    let mut line = String::with_capacity(usize::from(pattern.channels()) * CELL_COLUMNS);
    for channel in 0..pattern.channels() {
        let cell = cell(pattern.cell(channel, row).ok()?);
        line.push_str(&format!("{cell:<CELL_COLUMNS$}"));
    }
    Some(line)
}

fn cell(cell: &PatternCell) -> String {
    let instrument = match cell.instrument {
        0 => "..".to_owned(),
        number => format!("{number:02X}"),
    };
    let slot = |index: usize| effect(cell.effects.get(index).copied().unwrap_or_default());
    format!("{} {} {} {}", note(cell.note), instrument, slot(0), slot(1))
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
        assert_eq!(text(0x7f, 0), "???");
    }

    #[test]
    fn cells_have_a_fixed_width() {
        assert_eq!(note(Note::Key(1)), "C-0");
        assert_eq!(note(Note::Key(96)), "B-7");
        assert_eq!(note(Note::Off), "===");
        let pattern = Pattern::new(2, 3, 2);
        let line = row(&pattern, 1).unwrap();
        assert_eq!(line, "... .. ... ...  ".repeat(3));
        assert_eq!(row(&pattern, 2), None);
    }
}
