//! The vibrato an instrument puts on all of its notes. FT2 moves the pitch in
//! fractions of a period, so offsets are in 256ths.

use rustytracker_core::Vibrato;

pub(crate) const PERIOD_OFFSET_SCALE: f64 = 256.0;

const WAVEFORM_SINE: u8 = 0;
const WAVEFORM_SQUARE: u8 = 1;
const WAVEFORM_RAMP_DOWN: u8 = 2;
const WAVEFORM_RAMP_UP: u8 = 3;

/// One wave is 256 steps long; its shape changes every fourth.
const STEPS_PER_PHASE_SHIFT: u8 = 2;
const PHASE_MASK: u8 = 63;
const HALF_WAVE: u8 = 32;
const AMPLITUDE: i32 = 255;
/// 255 / 31 in 65536ths: a ramp goes from 0 to the amplitude in half a wave.
const RAMP_STEP: i32 = 539_087;
const RAMP_STEP_SHIFT: u32 = 16;

const HALF_SINE: [u8; HALF_WAVE as usize] = [
    0, 24, 49, 74, 97, 120, 141, 161, 180, 197, 212, 224, 235, 244, 250, 253, 255, 253, 250, 244,
    235, 224, 212, 197, 180, 161, 141, 120, 97, 74, 49, 24,
];

/// Where a note is in its instrument's vibrato.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct AutoVibratoState {
    pub position: u8,
    /// Ticks since the note began, until the vibrato is at its full depth.
    pub sweep_tick: u8,
}

impl AutoVibratoState {
    /// The offset for this tick; then moves on to the next.
    pub(crate) fn advance(&mut self, vibrato: &Vibrato) -> i32 {
        if vibrato.depth == 0 || vibrato.rate == 0 {
            return 0;
        }
        let offset = self.period_offset(vibrato);
        self.position = self.position.wrapping_add(vibrato.rate);
        if self.sweep_tick < vibrato.sweep {
            self.sweep_tick += 1;
        }
        offset
    }

    fn period_offset(self, vibrato: &Vibrato) -> i32 {
        let phase = (self.position >> STEPS_PER_PHASE_SHIFT) & PHASE_MASK;
        let step = phase % HALF_WAVE;
        let second_half = phase >= HALF_WAVE;
        let ramp = || {
            let value = (i32::from(step) * RAMP_STEP) >> RAMP_STEP_SHIFT;
            if second_half {
                AMPLITUDE - value
            } else {
                value
            }
        };
        let level = match vibrato.waveform {
            WAVEFORM_SINE => !i32::from(HALF_SINE[usize::from(step)]),
            WAVEFORM_SQUARE => AMPLITUDE,
            WAVEFORM_RAMP_DOWN => ramp(),
            WAVEFORM_RAMP_UP => -ramp(),
            _ => 0,
        };
        // `Vibrato::depth` is twice the depth of an XM file.
        let mut offset = (level * i32::from(vibrato.depth)) >> 1;
        if vibrato.sweep > 0 {
            // The order of these steps decides how the result is rounded.
            let grown = offset * i32::from(self.sweep_tick) * 256;
            offset = (grown / i32::from(vibrato.sweep)) >> 8;
        }
        if second_half {
            -offset
        } else {
            offset
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn offsets(vibrato: Vibrato, ticks: usize) -> Vec<i32> {
        let mut state = AutoVibratoState::default();
        (0..ticks).map(|_| state.advance(&vibrato)).collect()
    }

    const FULL: Vibrato = Vibrato {
        waveform: WAVEFORM_SQUARE,
        sweep: 0,
        depth: 16,
        rate: 64,
    };

    #[test]
    fn a_square_goes_up_and_down_by_half_the_wave() {
        assert_eq!(offsets(FULL, 5), [2_040, 2_040, -2_040, -2_040, 2_040]);
    }

    #[test]
    fn the_sweep_reaches_the_full_depth() {
        let swept = Vibrato {
            sweep: 4,
            rate: 1,
            ..FULL
        };
        assert_eq!(offsets(swept, 6), [0, 510, 1_020, 1_530, 2_040, 2_040]);
    }

    #[test]
    fn sine_and_ramps_start_at_the_note() {
        let sine = Vibrato {
            waveform: WAVEFORM_SINE,
            ..FULL
        };
        assert_eq!(offsets(sine, 4), [-8, -2_048, 8, 2_048]);
        let down = Vibrato {
            waveform: WAVEFORM_RAMP_DOWN,
            ..FULL
        };
        let up = Vibrato {
            waveform: WAVEFORM_RAMP_UP,
            ..FULL
        };
        let falling = offsets(down, 4);
        assert_eq!(falling, [0, 1_048, -2_040, -992]);
        assert!(offsets(up, 4)
            .iter()
            .zip(&falling)
            .all(|(up, down)| *up == -down));
    }

    #[test]
    fn nothing_moves_without_depth_or_rate() {
        for still in [
            Vibrato { depth: 0, ..FULL },
            Vibrato { rate: 0, ..FULL },
            Vibrato {
                waveform: 9,
                ..FULL
            },
        ] {
            assert_eq!(offsets(still, 3), [0, 0, 0]);
        }
    }

    #[test]
    fn extreme_values_do_not_overflow() {
        for waveform in 0..4 {
            for depth in [1, 15, 127, 128, 255] {
                let vibrato = Vibrato {
                    waveform,
                    sweep: 255,
                    depth,
                    rate: 255,
                };
                offsets(vibrato, 600);
            }
        }
    }
}
