use rustytracker_core::{Envelope, EnvelopePoint, ENVELOPE_CARRY_FLAG};

const XM_ENVELOPE_ENABLED_FLAG: u8 = 0x01;
const XM_ENVELOPE_SUSTAIN_FLAG: u8 = 0x02;
const XM_ENVELOPE_LOOP_FLAG: u8 = 0x04;

pub(crate) const PLAYBACK_DEFAULT_FADEOUT_VOLUME: u32 = 65536;
const PLAYBACK_ENVELOPE_INTERPOLATION_SHIFT: u32 = 16;
const PLAYBACK_ENVELOPE_INTERPOLATION_SCALE: i32 = 1_i32 << PLAYBACK_ENVELOPE_INTERPOLATION_SHIFT;
pub(crate) const PLAYBACK_ENVELOPE_DEFAULT_VOLUME: u16 = 256;
pub(crate) const PLAYBACK_ENVELOPE_DEFAULT_PANNING: u16 = 128;
pub(crate) const PLAYBACK_ENVELOPE_DEFAULT_PITCH: u16 = 128;

/// Points in use. XM files store a fixed-size table, so `points` can be longer.
fn active_points(env: &Envelope) -> &[EnvelopePoint] {
    &env.points[..env.points.len().min(usize::from(env.point_count))]
}

pub(crate) fn envelope_has_sustain(env: &Envelope) -> bool {
    (env.flags & XM_ENVELOPE_SUSTAIN_FLAG) != 0
}

pub(crate) fn envelope_goes_on(env: &Envelope) -> bool {
    (env.flags & ENVELOPE_CARRY_FLAG) != 0
}

pub(crate) fn envelope_is_active(env: &Envelope) -> bool {
    (env.flags & XM_ENVELOPE_ENABLED_FLAG) != 0 && !active_points(env).is_empty()
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PlaybackEnvelopeState {
    pub a: usize,
    pub b: usize,
    pub step: u16,
    /// Turned off or on by an effect, for as long as the note lasts.
    pub(crate) switched: Option<bool>,
}

impl PlaybackEnvelopeState {
    pub fn new() -> Self {
        Self {
            a: 0,
            b: 1,
            step: 0,
            switched: None,
        }
    }

    pub(crate) fn is_active(&self, env: &Envelope) -> bool {
        match self.switched {
            Some(is_on) => is_on && !active_points(env).is_empty(),
            None => envelope_is_active(env),
        }
    }

    pub fn reset(&mut self) {
        self.a = 0;
        self.b = 1;
        self.step = 0;
    }

    pub fn advance(&mut self, env: &Envelope, keyon: bool) {
        if !self.is_active(env) {
            return;
        }

        let points = active_points(env);
        let num = points.len();

        let is_sustain_point = (env.flags & XM_ENVELOPE_SUSTAIN_FLAG) != 0
            && self.a == env.sustain_point as usize
            && self.a < num
            && self.step == points[self.a].frame;
        if is_sustain_point && keyon {
            return;
        }

        if self.b < num && self.step != points[self.b].frame {
            self.step += 1;
        }

        if self.b < num && self.step == points[self.b].frame {
            if (env.flags & XM_ENVELOPE_LOOP_FLAG) != 0 {
                let break_loop = !keyon
                    && (env.flags & XM_ENVELOPE_SUSTAIN_FLAG) != 0
                    && env.sustain_point == env.loop_end_point;

                if !break_loop && self.b == env.loop_end_point as usize {
                    self.a = env.loop_start_point as usize;
                    self.b = (env.loop_start_point + 1) as usize;
                    if self.a < num {
                        self.step = points[self.a].frame;
                    }
                    return;
                }
            }

            if self.b < num - 1 {
                self.a += 1;
                self.b += 1;
            }
        }
    }

    /// Moves to `tick` like the XM `L` effect: past the last point the envelope
    /// stays at its end, and a loop end point wraps to the loop start.
    pub(crate) fn set_to_tick(&mut self, env: &Envelope, tick: u16) {
        if !self.is_active(env) {
            return;
        }

        let points = active_points(env);
        let last = points.len() - 1;
        let segment = points
            .windows(2)
            .position(|pair| pair[0].frame <= tick && tick < pair[1].frame);
        if let Some(index) = segment {
            self.a = index;
            self.b = index + 1;
            self.step = tick;
        } else {
            self.a = last;
            self.b = last + 1;
            self.step = points[last].frame;
            if tick > points[last].frame {
                return;
            }
        }

        let loop_start = usize::from(env.loop_start_point);
        let at_loop_end = points
            .get(usize::from(env.loop_end_point))
            .is_some_and(|point| point.frame == self.step);
        if (env.flags & XM_ENVELOPE_LOOP_FLAG) != 0 && at_loop_end && loop_start < points.len() {
            self.a = loop_start;
            self.b = loop_start + 1;
            self.step = points[loop_start].frame;
        }
    }

    pub fn get_value(&self, env: &Envelope, default_val: u16) -> u16 {
        (self.get_fine_value(env, default_val) >> PLAYBACK_ENVELOPE_INTERPOLATION_SHIFT) as u16
    }

    /// The value in 65536ths, for a pitch that moves without steps.
    pub(crate) fn get_fine_value(&self, env: &Envelope, default_val: u16) -> i32 {
        let whole = |value: u16| i32::from(value) << PLAYBACK_ENVELOPE_INTERPOLATION_SHIFT;
        if !self.is_active(env) {
            return whole(default_val);
        }

        let points = active_points(env);
        let num = points.len();
        let idx_a = self.a.min(num - 1);
        let idx_b = self.b.min(num - 1);

        if idx_a == idx_b {
            return whole(points[idx_a].value);
        }

        let p_a = points[idx_a];
        let p_b = points[idx_b];

        if self.step <= p_a.frame {
            return whole(p_a.value);
        }

        let mut dx = p_b.frame as i32 - p_a.frame as i32;
        if dx == 0 {
            dx = 1;
        }

        let t = (p_b.frame as i32 - self.step as i32) * PLAYBACK_ENVELOPE_INTERPOLATION_SCALE / dx;
        let y0 = p_a.value as i32;
        let y1 = p_b.value as i32;

        (y0 * t) + (y1 * (PLAYBACK_ENVELOPE_INTERPOLATION_SCALE - t))
    }
}

impl Default for PlaybackEnvelopeState {
    fn default() -> Self {
        Self::new()
    }
}
