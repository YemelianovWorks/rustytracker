//! The resonant low-pass filter of Impulse Tracker. Only instruments that ask
//! for it have one; those of an XM never do.

use rustytracker_core::Filter;

/// Notes start with an open filter, which lets everything through.
pub(crate) const OPEN_CUTOFF: u8 = 127;
pub(crate) const NO_RESONANCE: u8 = 0;
/// The envelope value that leaves the cutoff as it is.
const FULL_ENVELOPE: u16 = 256;

/// `Zxx` below this is a cutoff, from here on a resonance.
const FIRST_RESONANCE: u8 = 0x80;
const RESONANCE_MASK: u8 = 0x0f;
const RESONANCE_STEP: u8 = 8;

const LOWEST_FREQUENCY: f64 = 110.0;
/// Steps of the doubled cutoff in an octave, and where the first one starts.
const STEPS_PER_OCTAVE: f64 = 48.0;
const FIRST_OCTAVE: f64 = 0.25;
/// Resonance steps that take away 20 dB of damping.
const RESONANCE_PER_DECADE: f64 = 320.0 / 3.0;

/// How a voice is filtered for the time of a tick.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FilterSettings {
    /// Twice the cutoff, so that envelopes can move it in half steps.
    pub cutoff: u8,
    pub resonance: u8,
}

/// The filter of a channel, which stays until a note or an effect changes it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ChannelFilter {
    pub cutoff: u8,
    pub resonance: u8,
}

impl Default for ChannelFilter {
    fn default() -> Self {
        Self {
            cutoff: OPEN_CUTOFF,
            resonance: NO_RESONANCE,
        }
    }
}

impl ChannelFilter {
    /// A new note brings the settings its instrument has.
    pub(crate) fn start_note(&mut self, filter: &Filter) {
        self.cutoff = filter.cutoff.unwrap_or(self.cutoff).min(OPEN_CUTOFF);
        self.resonance = filter.resonance.unwrap_or(self.resonance).min(OPEN_CUTOFF);
    }

    pub(crate) fn apply_effect(&mut self, operand: u8) {
        if operand < FIRST_RESONANCE {
            self.cutoff = operand;
        } else {
            self.resonance = (operand & RESONANCE_MASK) * RESONANCE_STEP;
        }
    }

    /// The settings with the cutoff moved by `envelope`, or `None` when the
    /// filter lets everything through.
    pub(crate) fn settings(self, envelope: Option<u16>) -> Option<FilterSettings> {
        let envelope = envelope.unwrap_or(FULL_ENVELOPE).min(FULL_ENVELOPE);
        let cutoff = u32::from(self.cutoff) * 2 * u32::from(envelope) / u32::from(FULL_ENVELOPE);
        let is_open = cutoff >= u32::from(OPEN_CUTOFF) * 2 && self.resonance == NO_RESONANCE;
        (!is_open).then_some(FilterSettings {
            cutoff: cutoff as u8,
            resonance: self.resonance,
        })
    }
}

/// Two poles, with the last two frames that came out.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub(crate) struct VoiceFilter {
    settings: Option<FilterSettings>,
    sample_rate: u32,
    gain: f64,
    feedback: [f64; 2],
    last: [f64; 2],
}

impl VoiceFilter {
    pub(crate) fn set(&mut self, settings: Option<FilterSettings>) {
        if self.settings != settings {
            self.settings = settings;
            // Worked out with the next frame, when the sample rate is known.
            self.sample_rate = 0;
        }
    }

    pub(crate) fn process(&mut self, value: f64, sample_rate: u32) -> f64 {
        let Some(settings) = self.settings else {
            self.last = [value; 2];
            return value;
        };
        if self.sample_rate != sample_rate {
            self.set_up(settings, sample_rate);
        }
        let [last, before] = self.last;
        let value = value * self.gain + last * self.feedback[0] + before * self.feedback[1];
        self.last = [value, last];
        value
    }

    fn set_up(&mut self, settings: FilterSettings, sample_rate: u32) {
        let rate = f64::from(sample_rate);
        let octaves = f64::from(settings.cutoff) / STEPS_PER_OCTAVE + FIRST_OCTAVE;
        let frequency = (LOWEST_FREQUENCY * octaves.exp2()).min(rate / 2.0);
        let period = rate / (std::f64::consts::TAU * frequency);
        let damping = 10_f64.powf(-f64::from(settings.resonance) / RESONANCE_PER_DECADE);
        let d = damping * (period + 1.0) - 1.0;
        let e = period * period;
        let total = 1.0 + d + e;
        self.gain = 1.0 / total;
        self.feedback = [(d + 2.0 * e) / total, -e / total];
        self.sample_rate = sample_rate;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const RATE: u32 = 44_100;

    /// How loud a tone comes out, compared with how it went in.
    fn gain(cutoff: u8, resonance: u8, frequency: f64) -> f64 {
        let mut filter = VoiceFilter::default();
        filter.set(ChannelFilter { cutoff, resonance }.settings(None));
        let wave = |frame: u32| {
            (f64::from(frame) * std::f64::consts::TAU * frequency / f64::from(RATE)).sin()
        };
        let out = (0..RATE).map(|frame| filter.process(wave(frame), RATE));
        out.skip(RATE as usize / 2)
            .fold(0.0, |peak: f64, value| peak.max(value.abs()))
    }

    #[test]
    fn takes_away_what_is_above_the_cutoff() {
        assert!((gain(60, 0, 50.0) - 1.0).abs() < 0.1);
        assert!(gain(60, 0, 8_000.0) < 0.05);
        assert!(gain(100, 0, 1_000.0) > gain(40, 0, 1_000.0));
    }

    #[test]
    fn resonance_lifts_the_cutoff() {
        let cutoff = LOWEST_FREQUENCY * (120.0 / STEPS_PER_OCTAVE + FIRST_OCTAVE).exp2();
        assert!(gain(60, 100, cutoff) > 2.0 * gain(60, 0, cutoff));
    }

    #[test]
    fn an_open_filter_changes_nothing() {
        let open = ChannelFilter::default();
        assert_eq!(open.settings(None), None);
        assert_eq!(open.settings(Some(256)), None);
        assert_eq!(open.settings(Some(128)).unwrap().cutoff, 127);
        assert_eq!(gain(127, 0, 20_000.0), gain(127, 0, 20_000.0).min(1.0));
    }

    #[test]
    fn stays_finite_at_any_setting() {
        for cutoff in 0..=127 {
            for resonance in [0, 64, 127] {
                let peak = gain(cutoff, resonance, 440.0);
                assert!(
                    peak.is_finite() && peak < 40.0,
                    "{cutoff} {resonance}: {peak}"
                );
            }
        }
    }

    #[test]
    fn effects_set_the_cutoff_or_the_resonance() {
        let mut filter = ChannelFilter::default();
        filter.apply_effect(0x40);
        filter.apply_effect(0x8f);
        assert_eq!((filter.cutoff, filter.resonance), (0x40, 120));
        filter.start_note(&Filter {
            cutoff: Some(10),
            ..Filter::default()
        });
        assert_eq!((filter.cutoff, filter.resonance), (10, 120));
    }
}
