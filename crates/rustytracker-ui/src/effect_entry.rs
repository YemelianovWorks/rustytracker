use rustytracker_core::{
    EffectCommand, INTERNAL_EFFECT_EXTENDED_BASE, INTERNAL_EFFECT_EXTENDED_MAX,
    INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE, INTERNAL_EFFECT_EXTRA_FINE_PORTA_MAX,
    INTERNAL_EFFECT_EXTRA_FINE_PORTA_MIN, INTERNAL_EFFECT_NONZERO_ARPEGGIO, XM_EFFECT_EXTENDED,
};

const EFFECT_ENTRY_MASK: u16 = 0x0fff;
const EFFECT_NIBBLE_BITS: u32 = 4;
const EFFECT_COMMAND_SHIFT: u32 = 8;
const EFFECT_COMMAND_MASK: u16 = !EFFECT_OPERAND_MASK;
const EFFECT_OPERAND_MASK: u16 = 0x00ff;
const EMPTY_EFFECT_COMMAND: u8 = 0x00;
const EMPTY_EFFECT_OPERAND: u8 = 0x00;
const NIBBLE_MASK: u8 = 0x0f;
const EFFECT_VOLUME: u8 = 0x0c;
const EFFECT_GLOBAL_VOLUME: u8 = 0x10;
/// Volumes are typed and shown as 0-64 (hex 40) but stored as 0-255.
const SHOWN_VOLUME_MAX: u16 = 64;
const STORED_VOLUME_MAX: u16 = 255;
/// Z, a filter of Impulse Tracker, is digit 35 of base 36. XM ends at X.
const EFFECT_LAST_LETTER: u8 = 0x23;
const EFFECT_LETTER_RADIX: u32 = 36;

/// The effect as XM writes it, for example `C40`, `ED2` or `X15`.
pub(crate) fn effect_text(command: EffectCommand) -> String {
    let EffectCommand { effect, operand } = command;
    match effect {
        EMPTY_EFFECT_COMMAND if operand == EMPTY_EFFECT_OPERAND => "...".to_owned(),
        INTERNAL_EFFECT_NONZERO_ARPEGGIO => format!("0{operand:02X}"),
        EFFECT_VOLUME | EFFECT_GLOBAL_VOLUME => {
            format!("{}{:02X}", effect_letter(effect), shown_volume(operand))
        }
        INTERNAL_EFFECT_EXTENDED_BASE..=INTERNAL_EFFECT_EXTENDED_MAX => format!(
            "E{:X}{:X}",
            effect - INTERNAL_EFFECT_EXTENDED_BASE,
            operand & NIBBLE_MASK
        ),
        INTERNAL_EFFECT_EXTRA_FINE_PORTA_MIN..=INTERNAL_EFFECT_EXTRA_FINE_PORTA_MAX => format!(
            "X{:X}{:X}",
            effect - INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE,
            operand & NIBBLE_MASK
        ),
        EMPTY_EFFECT_COMMAND..=EFFECT_LAST_LETTER => {
            format!("{}{operand:02X}", effect_letter(effect))
        }
        _ => "???".to_owned(),
    }
}

fn effect_letter(effect: u8) -> char {
    char::from_digit(u32::from(effect), EFFECT_LETTER_RADIX)
        .unwrap_or('?')
        .to_ascii_uppercase()
}

fn shown_volume(stored: u8) -> u8 {
    (u16::from(stored) * SHOWN_VOLUME_MAX / STORED_VOLUME_MAX) as u8
}

/// The smallest stored volume that is shown as `shown`, as the XM reader does.
fn stored_volume(shown: u8) -> u8 {
    let shown = u16::from(shown).min(SHOWN_VOLUME_MAX);
    (shown * STORED_VOLUME_MAX).div_ceil(SHOWN_VOLUME_MAX) as u8
}

pub(crate) fn append_effect_digit(effect: EffectCommand, digit: u8) -> EffectCommand {
    let entry_value = effect_to_entry_value(effect);
    let shifted_value = (entry_value << EFFECT_NIBBLE_BITS) | u16::from(digit & NIBBLE_MASK);
    let value = if preserves_effect_command_during_append(effect) {
        (entry_value & EFFECT_COMMAND_MASK) | (shifted_value & EFFECT_OPERAND_MASK)
    } else {
        shifted_value & EFFECT_ENTRY_MASK
    };
    effect_from_entry_value(value)
}

fn effect_to_entry_value(effect: EffectCommand) -> u16 {
    let (command, operand) = if (INTERNAL_EFFECT_EXTENDED_BASE..=INTERNAL_EFFECT_EXTENDED_MAX)
        .contains(&effect.effect)
    {
        (
            XM_EFFECT_EXTENDED,
            ((effect.effect - INTERNAL_EFFECT_EXTENDED_BASE) << EFFECT_NIBBLE_BITS)
                | (effect.operand & NIBBLE_MASK),
        )
    } else if effect.effect == INTERNAL_EFFECT_NONZERO_ARPEGGIO {
        (EMPTY_EFFECT_COMMAND, effect.operand)
    } else if (INTERNAL_EFFECT_EXTRA_FINE_PORTA_MIN..=INTERNAL_EFFECT_EXTRA_FINE_PORTA_MAX)
        .contains(&effect.effect)
    {
        (effect.effect, effect.operand)
    } else if effect.effect == EFFECT_VOLUME {
        (EFFECT_VOLUME, shown_volume(effect.operand))
    } else {
        (effect.effect & NIBBLE_MASK, effect.operand)
    };

    (u16::from(command) << EFFECT_COMMAND_SHIFT) | u16::from(operand)
}

fn preserves_effect_command_during_append(effect: EffectCommand) -> bool {
    (INTERNAL_EFFECT_EXTRA_FINE_PORTA_MIN..=INTERNAL_EFFECT_EXTRA_FINE_PORTA_MAX)
        .contains(&effect.effect)
}

fn effect_from_entry_value(value: u16) -> EffectCommand {
    let raw_command = (value >> EFFECT_COMMAND_SHIFT) as u8;
    let command = raw_command & NIBBLE_MASK;
    let operand = (value & EFFECT_OPERAND_MASK) as u8;

    if command == EMPTY_EFFECT_COMMAND && operand == EMPTY_EFFECT_OPERAND {
        EffectCommand::default()
    } else if command == EMPTY_EFFECT_COMMAND {
        EffectCommand {
            effect: INTERNAL_EFFECT_NONZERO_ARPEGGIO,
            operand,
        }
    } else if command == EFFECT_VOLUME {
        EffectCommand {
            effect: EFFECT_VOLUME,
            operand: stored_volume(operand),
        }
    } else if command == XM_EFFECT_EXTENDED {
        EffectCommand {
            effect: INTERNAL_EFFECT_EXTENDED_BASE + (operand >> EFFECT_NIBBLE_BITS),
            operand: operand & NIBBLE_MASK,
        }
    } else if (INTERNAL_EFFECT_EXTRA_FINE_PORTA_MIN..=INTERNAL_EFFECT_EXTRA_FINE_PORTA_MAX)
        .contains(&raw_command)
    {
        EffectCommand {
            effect: raw_command,
            operand,
        }
    } else {
        EffectCommand {
            effect: command,
            operand,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn typed_volumes_mean_what_they_say() {
        let typed = |digits: [u8; 3]| {
            digits
                .into_iter()
                .fold(EffectCommand::default(), append_effect_digit)
        };
        let full = typed([0x0c, 0x04, 0x00]);
        assert_eq!((full.effect, full.operand), (0x0c, 255));
        assert_eq!(effect_text(full), "C40");
        assert_eq!(effect_text(typed([0x0c, 0x02, 0x00])), "C20");
        assert_eq!(effect_text(typed([0x0c, 0x00, 0x00])), "C00");
        assert_eq!(
            effect_text(typed([0x0c, 0x0f, 0x0f])),
            "C40",
            "at most full"
        );
    }

    #[test]
    fn volumes_match_the_xm_reader() {
        for shown in 0..=64u8 {
            // The conversion in rustytracker-xm, which rounds up in 16.16.
            let read = ((u32::from(shown) * 261_120 + 65_535) >> 16) as u8;
            assert_eq!(stored_volume(shown), read, "{shown}");
            assert_eq!(shown_volume(read), shown);
        }
    }

    #[test]
    fn effects_are_shown_with_the_letters_of_xm() {
        let text = |effect, operand| effect_text(EffectCommand { effect, operand });
        assert_eq!(text(0, 0), "...");
        assert_eq!(text(INTERNAL_EFFECT_NONZERO_ARPEGGIO, 0x37), "037");
        assert_eq!(text(0x0a, 0x0f), "A0F");
        assert_eq!(text(0x10, 255), "G40");
        assert_eq!(text(0x11, 0x01), "H01");
        assert_eq!(text(0x14, 0x05), "K05");
        assert_eq!(text(0x15, 0x05), "L05");
        assert_eq!(text(0x19, 0x20), "P20");
        assert_eq!(text(0x1b, 0x82), "R82");
        assert_eq!(text(0x1d, 0x11), "T11");
        assert_eq!(text(0x3d, 0x02), "ED2");
        assert_eq!(text(INTERNAL_EFFECT_EXTRA_FINE_PORTA_MIN, 0x05), "X15");
        assert_eq!(text(0x22, 0x48), "Y48");
        assert_eq!(text(0x23, 0x7f), "Z7F");
        assert_eq!(text(0x7f, 0), "???");
    }

    #[test]
    fn effect_entry_accepts_command_and_operand_nibbles() {
        let mut effect = EffectCommand::default();
        for digit in [0x0f, 0x00, 0x06] {
            effect = append_effect_digit(effect, digit);
        }

        assert_eq!(
            effect,
            EffectCommand {
                effect: 0x0f,
                operand: 0x06,
            }
        );
    }

    #[test]
    fn effect_entry_normalizes_extended_effects() {
        let mut effect = EffectCommand::default();
        for digit in [0x0e, 0x0a, 0x01] {
            effect = append_effect_digit(effect, digit);
        }

        assert_eq!(
            effect,
            EffectCommand {
                effect: 0x3a,
                operand: 0x01,
            }
        );
        assert_eq!(effect_to_entry_value(effect), 0x0ea1);
    }

    #[test]
    fn effect_entry_normalizes_nonzero_arpeggio() {
        let mut effect = EffectCommand::default();
        for digit in [0x00, 0x03, 0x07] {
            effect = append_effect_digit(effect, digit);
        }

        assert_eq!(
            effect,
            EffectCommand {
                effect: INTERNAL_EFFECT_NONZERO_ARPEGGIO,
                operand: 0x37,
            }
        );
    }

    #[test]
    fn effect_entry_preserves_extra_fine_portamento_internal_effects() {
        let effect = EffectCommand {
            effect: INTERNAL_EFFECT_EXTRA_FINE_PORTA_MIN,
            operand: 0x05,
        };
        let value = effect_to_entry_value(effect);

        assert_eq!(value, 0x4105);
        assert_eq!(effect_from_entry_value(value), effect);
    }

    #[test]
    fn effect_entry_append_preserves_extra_fine_portamento_internal_effect() {
        let mut effect = EffectCommand {
            effect: INTERNAL_EFFECT_EXTRA_FINE_PORTA_MIN,
            operand: 0x05,
        };
        effect = append_effect_digit(effect, 0x0a);

        assert_eq!(
            effect,
            EffectCommand {
                effect: INTERNAL_EFFECT_EXTRA_FINE_PORTA_MIN,
                operand: 0x5a,
            }
        );
    }
}
