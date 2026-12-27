//! Effects by the numbers XM gives them, 0 to X, and Y and Z of Impulse Tracker
//! songs. The engine stores E, X,
//! arpeggio and volumes in forms of its own.

use rustytracker_core::{
    EffectCommand, EFFECT_NIBBLE_MASK, INTERNAL_EFFECT_EXTENDED_BASE, INTERNAL_EFFECT_EXTENDED_MAX,
    INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE, INTERNAL_EFFECT_EXTRA_FINE_PORTA_MAX,
    INTERNAL_EFFECT_EXTRA_FINE_PORTA_MIN, INTERNAL_EFFECT_NONZERO_ARPEGGIO, XM_EFFECT_EXTENDED,
};

use rustytracker_play::EFFECT_FILTER;

pub const VOLUME: u8 = 0x0c;
const GLOBAL_VOLUME: u8 = 0x10;
const EXTRA_FINE_PORTA: u8 = 0x21;
const LAST: u8 = EFFECT_FILTER;
/// XM has no effect W, and the engine uses its number for arpeggio.
const UNUSED: u8 = INTERNAL_EFFECT_NONZERO_ARPEGGIO;
/// Stands for something without a number.
pub const UNKNOWN: u8 = 0xff;
const NIBBLE_BITS: u32 = 4;
const XM_VOLUME_MAX: u16 = 64;
const ENGINE_VOLUME_MAX: u16 = 255;

/// Number 0 with operand 0 is no effect.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RtEffect {
    pub number: u8,
    pub operand: u8,
}

impl From<EffectCommand> for RtEffect {
    fn from(EffectCommand { effect, operand }: EffectCommand) -> Self {
        let nibbles = |high: u8| high << NIBBLE_BITS | operand & EFFECT_NIBBLE_MASK;
        let (number, operand) = match effect {
            INTERNAL_EFFECT_NONZERO_ARPEGGIO => (0, operand),
            VOLUME | GLOBAL_VOLUME => {
                let volume = u16::from(operand) * XM_VOLUME_MAX / ENGINE_VOLUME_MAX;
                (effect, volume as u8)
            }
            INTERNAL_EFFECT_EXTENDED_BASE..=INTERNAL_EFFECT_EXTENDED_MAX => (
                XM_EFFECT_EXTENDED,
                nibbles(effect - INTERNAL_EFFECT_EXTENDED_BASE),
            ),
            INTERNAL_EFFECT_EXTRA_FINE_PORTA_MIN..=INTERNAL_EFFECT_EXTRA_FINE_PORTA_MAX => (
                EXTRA_FINE_PORTA,
                nibbles(effect - INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE),
            ),
            0..=LAST => (effect, operand),
            _ => (UNKNOWN, operand),
        };
        Self { number, operand }
    }
}

impl RtEffect {
    /// How the engine stores this effect, or `None` if there is no such effect.
    /// Volumes above 40 hex become 40.
    pub fn to_engine(self) -> Option<EffectCommand> {
        let Self { number, operand } = self;
        let (high, low) = (operand >> NIBBLE_BITS, operand & EFFECT_NIBBLE_MASK);
        let (effect, operand) = match number {
            0 if operand != 0 => (INTERNAL_EFFECT_NONZERO_ARPEGGIO, operand),
            VOLUME | GLOBAL_VOLUME => {
                // The smallest stored volume that reads back as this one.
                let volume = u16::from(operand).min(XM_VOLUME_MAX) * ENGINE_VOLUME_MAX;
                (number, volume.div_ceil(XM_VOLUME_MAX) as u8)
            }
            XM_EFFECT_EXTENDED => (INTERNAL_EFFECT_EXTENDED_BASE + high, low),
            EXTRA_FINE_PORTA => {
                let effect = INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE + high;
                if !(INTERNAL_EFFECT_EXTRA_FINE_PORTA_MIN..=INTERNAL_EFFECT_EXTRA_FINE_PORTA_MAX)
                    .contains(&effect)
                {
                    return None;
                }
                (effect, low)
            }
            UNUSED => return None,
            0..=LAST => (number, operand),
            _ => return None,
        };
        Some(EffectCommand { effect, operand })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_effect_survives_the_engine() {
        for number in (0..EXTRA_FINE_PORTA).filter(|number| *number != UNUSED) {
            for operand in 0..=255 {
                let shown = RtEffect::from(RtEffect { number, operand }.to_engine().unwrap());
                let operand = match number {
                    VOLUME | GLOBAL_VOLUME => operand.min(64),
                    _ => operand,
                };
                assert_eq!(shown, RtEffect { number, operand });
            }
        }
        let porta = RtEffect {
            number: EXTRA_FINE_PORTA,
            operand: 0x15,
        };
        assert_eq!(RtEffect::from(porta.to_engine().unwrap()), porta);
        for number in [0x22, EFFECT_FILTER] {
            let effect = RtEffect {
                number,
                operand: 0x82,
            };
            assert_eq!(RtEffect::from(effect.to_engine().unwrap()), effect);
        }
    }

    #[test]
    fn effects_without_a_number_are_refused() {
        for (number, operand) in [
            (UNUSED, 1),
            (EXTRA_FINE_PORTA, 0x35),
            (LAST + 1, 0),
            (UNKNOWN, 0),
        ] {
            assert_eq!(RtEffect { number, operand }.to_engine(), None);
        }
    }
}
