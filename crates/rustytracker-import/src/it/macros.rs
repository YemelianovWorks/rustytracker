//! What the `Zxx` effects of a song do. They send MIDI messages, and some of
//! those set the filter; the others are left out.

use crate::reader::Reader;

const TEXT_LEN: usize = 32;
const GLOBAL_COUNT: usize = 9;
const CHOICES: usize = 16;
const FIXED: usize = 128;
const FIRST_FIXED: u8 = 0x80;
/// How messages to the filter start, before their number and value.
const FILTER_MESSAGE: &str = "F0F00";

#[derive(Clone, Copy, PartialEq, Eq)]
enum Target {
    Cutoff,
    Resonance,
}

/// Sets one side of the filter to a value up to 127.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum FilterChange {
    Cutoff(u8),
    Resonance(u8),
}

pub(crate) struct Macros {
    /// What `Z00` to `Z7F` set, one of which each channel chooses.
    choices: [Option<Target>; CHOICES],
    /// What each effect from `Z80` on does.
    fixed: Vec<Option<FilterChange>>,
}

impl Default for Macros {
    fn default() -> Self {
        let mut choices = [None; CHOICES];
        choices[0] = Some(Target::Cutoff);
        let fixed = |index: usize| (index < 16).then(|| FilterChange::Resonance(index as u8 * 8));
        Self {
            choices,
            fixed: (0..FIXED).map(fixed).collect(),
        }
    }
}

impl Macros {
    /// Reads the messages of a song that has its own.
    pub(crate) fn read(data: &mut Reader) -> Option<Self> {
        data.bytes(GLOBAL_COUNT * TEXT_LEN).ok()?;
        let mut choices = [None; CHOICES];
        for choice in &mut choices {
            *choice = match message(data)? {
                Some((target, value)) if value == "Z" => Some(target),
                _ => None,
            };
        }
        let mut fixed = Vec::with_capacity(FIXED);
        for _ in 0..FIXED {
            fixed.push(message(data)?.and_then(|(target, value)| {
                let value = u8::from_str_radix(&value, 16).ok()?;
                Some(target.to(value))
            }));
        }
        Some(Self { choices, fixed })
    }

    pub(crate) fn change(&self, choice: u8, operand: u8) -> Option<FilterChange> {
        if operand < FIRST_FIXED {
            Some(self.choices[usize::from(choice) % CHOICES]?.to(operand))
        } else {
            self.fixed[usize::from(operand - FIRST_FIXED)]
        }
    }
}

impl Target {
    fn to(self, value: u8) -> FilterChange {
        let value = value.min(127);
        match self {
            Self::Cutoff => FilterChange::Cutoff(value),
            Self::Resonance => FilterChange::Resonance(value),
        }
    }
}

/// The next message, if it goes to the filter, with its value as text.
fn message(data: &mut Reader) -> Option<Option<(Target, String)>> {
    let bytes = data.bytes(TEXT_LEN).ok()?;
    let text = bytes.iter().take_while(|byte| **byte != 0);
    let text = text.filter(|byte| !byte.is_ascii_whitespace());
    let text = text.map(|byte| char::from(*byte).to_ascii_uppercase());
    let text = text.collect::<String>();
    let parts = text.strip_prefix(FILTER_MESSAGE).and_then(|rest| {
        let target = match rest.chars().next()? {
            '0' => Target::Cutoff,
            '1' => Target::Resonance,
            _ => return None,
        };
        Some((target, rest[1..].to_string()))
    });
    Some(parts)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn songs_without_messages_use_the_usual_ones() {
        let macros = Macros::default();
        assert_eq!(macros.change(0, 0x40), Some(FilterChange::Cutoff(0x40)));
        assert_eq!(macros.change(1, 0x40), None);
        assert_eq!(macros.change(1, 0x82), Some(FilterChange::Resonance(16)));
        assert_eq!(macros.change(0, 0x90), None);
    }

    #[test]
    fn reads_the_messages_of_a_song() {
        let mut data = vec![0; (GLOBAL_COUNT + CHOICES + FIXED) * TEXT_LEN];
        let mut put = |index: usize, text: &str| {
            let start = (GLOBAL_COUNT + index) * TEXT_LEN;
            data[start..start + text.len()].copy_from_slice(text.as_bytes());
        };
        put(0, "Bc z");
        put(3, "F0F001z");
        put(CHOICES + 1, "F0 F0 00 7F");
        let macros = Macros::read(&mut Reader::at(&data, 0)).unwrap();
        assert_eq!(macros.change(0, 5), None);
        assert_eq!(macros.change(3, 5), Some(FilterChange::Resonance(5)));
        assert_eq!(macros.change(0, 0x81), Some(FilterChange::Cutoff(127)));
        assert_eq!(macros.change(0, 0x80), None);
        assert!(Macros::read(&mut Reader::at(&data[1..], 0)).is_none());
    }
}
