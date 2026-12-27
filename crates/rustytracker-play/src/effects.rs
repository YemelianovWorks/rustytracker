use crate::auto_vibrato::PERIOD_OFFSET_SCALE;
use crate::channel::{period_for_note, sample_period_for_note, PlaybackChannelState};
use crate::envelope::{
    envelope_has_sustain, PLAYBACK_ENVELOPE_DEFAULT_PANNING, PLAYBACK_ENVELOPE_DEFAULT_PITCH,
    PLAYBACK_ENVELOPE_DEFAULT_VOLUME,
};
use rustytracker_core::{
    FrequencyTable, Module, INTERNAL_EFFECT_ENVELOPES, INTERNAL_EFFECT_SOUND_CONTROL,
    NOTES_PER_OCTAVE,
};

pub const EFFECT_VIBRATO: u8 = 0x04;
pub const EFFECT_VIBRATO_VOLSLIDE: u8 = 0x06;
pub const EFFECT_VOLUME: u8 = 0x0c;
pub const EFFECT_PANNING: u8 = 0x08;
pub const EFFECT_VOLUME_SLIDE: u8 = 0x0a;
pub const EFFECT_FINE_VOLUME_SLIDE_UP: u8 = 0x3a;
pub const EFFECT_FINE_VOLUME_SLIDE_DOWN: u8 = 0x3b;
pub const EFFECT_NOTE_CUT: u8 = 0x3c;
pub const EFFECT_ARPEGGIO_ZERO: u8 = 0x00;
pub const EFFECT_PORTAMENTO_UP: u8 = 0x01;
pub const EFFECT_PORTAMENTO_DOWN: u8 = 0x02;
pub const EFFECT_TONE_PORTAMENTO: u8 = 0x03;
pub const EFFECT_SAMPLE_OFFSET: u8 = 0x09;
pub const EFFECT_ARPEGGIO_NONZERO: u8 = 0x20;

pub const EFFECT_GLISSANDO_CONTROL: u8 = 0x33;
pub const EFFECT_VIBRATO_CONTROL: u8 = 0x34;
pub const EFFECT_TREMOLO: u8 = 0x07;
pub const EFFECT_TREMOLO_CONTROL: u8 = 0x37;
pub const EFFECT_GLOBAL_VOLUME: u8 = 0x10;
pub const EFFECT_GLOBAL_VOLUME_SLIDE: u8 = 0x11;
pub const EFFECT_PANNING_SLIDE: u8 = 0x19;
pub const EFFECT_TREMOR: u8 = 0x1d;
pub const EFFECT_TONE_PORTAMENTO_VOLSLIDE: u8 = 0x05;
pub const EFFECT_KEY_OFF: u8 = 0x14;
pub const EFFECT_ENVELOPE_POSITION: u8 = 0x15;
pub const EFFECT_MULTI_RETRIG: u8 = 0x1b;
/// Impulse Tracker's `Yxx`, under the number OpenMPT gives it in an XM.
pub const EFFECT_PANBRELLO: u8 = 0x22;
/// Lets the note before go on in the background when a new one starts, as Impulse
/// Tracker does. Only counts after the columns of an XM, which has no such thing.
/// The operand is made of the `KEEP` flags.
pub const EFFECT_KEEP_NOTE: u8 = 0xf0;
/// The note is released.
pub const KEEP_RELEASED: u8 = 0x01;
/// Earlier notes that are like the new one end: those with the same key, sample
/// or instrument.
pub const KEEP_UNLESS_SAME_KEY: u8 = 0x10;
pub const KEEP_UNLESS_SAME_SAMPLE: u8 = 0x20;
pub const KEEP_UNLESS_SAME_INSTRUMENT: u8 = 0x30;
/// They are released instead of cut.
pub const KEEP_RELEASES_SAME: u8 = 0x40;
/// Impulse Tracker's `Zxx`, under the number OpenMPT gives it in an XM.
pub const EFFECT_FILTER: u8 = 0x23;
pub const EFFECT_FINE_PORTAMENTO_UP: u8 = 0x31;
pub const EFFECT_FINE_PORTAMENTO_DOWN: u8 = 0x32;
pub const EFFECT_FINETUNE: u8 = 0x35;
pub const EFFECT_PATTERN_LOOP: u8 = 0x36;
pub const EFFECT_RETRIG: u8 = 0x39;
pub const EFFECT_NOTE_DELAY: u8 = 0x3d;
pub const EFFECT_PATTERN_DELAY: u8 = 0x3e;
pub const EFFECT_EXTRA_FINE_PORTAMENTO_UP: u8 = 0x41;
pub const EFFECT_EXTRA_FINE_PORTAMENTO_DOWN: u8 = 0x42;

pub(crate) const EFFECT_MEMORY_REUSE_OPERAND: u8 = 0;
const EFFECT_LOW_NIBBLE_MASK: u8 = 0x0f;
const EFFECT_HIGH_NIBBLE_SHIFT: u32 = 4;
const EFFECT_VOLUME_SCALE: u8 = 4;
const EFFECT_PORTAMENTO_PERIOD_SCALE: u32 = 4;
/// Shortest and longest period, and so the highest and lowest pitch, a slide reaches.
type SlideLimits = (u32, u32);
const FT2_SLIDE_LIMITS: SlideLimits = (50, u32::MAX);
/// Notes B-3 and C-1 of ProTracker.
const PROTRACKER_SLIDE_LIMITS: SlideLimits = (113 * 4, 856 * 4);
pub(crate) const EFFECT_SAMPLE_OFFSET_FRAME_SCALE: usize = 256;
const ARPEGGIO_TICK_CYCLE: u16 = 3;
/// FT2 reads its arpeggio steps from a table with this many entries. Slower rows
/// run into the numbers behind it.
const FT2_ARPEGGIO_TABLE_LENGTH: u16 = 16;
/// Highest note, counting from C-0 as 1, that an arpeggio reaches in FT2.
const FT2_ARPEGGIO_NOTE_LIMIT: i32 = 97;
/// FT2 keeps the vibrato of both columns with the effect column.
const FT2_EFFECT_COLUMN: usize = 1;
pub(crate) const PLAYBACK_EMPTY_PERIOD: u32 = 0;
const PANBRELLO_HEIGHT: f32 = 64.0;
const VIBRATO_TABLE_INDEX_MASK: usize = 31;
const VIBRATO_PHASE_MASK: usize = 63;
const VIBRATO_NEGATIVE_PHASE_START: usize = 31;
const VIBRATO_SCALE_SHIFT: u32 = 5;

pub const VIB_TAB: [i32; 32] = [
    0, 24, 49, 74, 97, 120, 141, 161, 180, 197, 212, 224, 235, 244, 250, 253, 255, 253, 250, 244,
    235, 224, 212, 197, 180, 161, 141, 120, 97, 74, 49, 24,
];

fn should_apply_arpeggio(effect: u8, operand: u8) -> bool {
    effect == EFFECT_ARPEGGIO_NONZERO
        || (effect == EFFECT_ARPEGGIO_ZERO && operand != EFFECT_MEMORY_REUSE_OPERAND)
}

/// Operand to use for an effect with memory: zero repeats the last value.
fn remember(memory: &mut u8, operand: u8) -> u8 {
    if operand != EFFECT_MEMORY_REUSE_OPERAND {
        *memory = operand;
    }
    *memory
}

/// Volume after a multi retrig, by the high nibble of its operand.
fn multi_retrig_volume(volume: u8, change: u8) -> u8 {
    match change {
        0x1..=0x5 => volume.saturating_sub(EFFECT_VOLUME_SCALE << (change - 0x1)),
        0x6 => (u16::from(volume) * 2 / 3) as u8,
        0x7 => volume / 2,
        0x9..=0xd => volume.saturating_add(EFFECT_VOLUME_SCALE << (change - 0x9)),
        0xe => (u16::from(volume) * 3 / 2).min(u16::from(u8::MAX)) as u8,
        0xf => volume.saturating_mul(2),
        _ => volume,
    }
}

/// Where a tick lies in its row.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) struct RowTick {
    /// Ticks since the row began. A pattern delay counts on past the row's speed.
    pub tick: u16,
    /// The channel's cell starts now: on tick 0, or later with a note delay.
    pub starts_cell: bool,
    /// A pattern delay begins the row again. ProTracker then repeats some effects
    /// that otherwise run once.
    pub repeats_row: bool,
    /// Ticks per row, without a pattern delay.
    pub speed: u16,
    /// Nothing but the next row follows.
    pub is_last: bool,
}

impl RowTick {
    /// Which note an arpeggio plays: 0 for the note itself, 1 or 2 for the others.
    fn arpeggio_step(self, is_mod: bool) -> u16 {
        if is_mod {
            return self.tick % ARPEGGIO_TICK_CYCLE;
        }
        // FT2 counts the ticks of a row down.
        match self.tick % self.speed.max(1) {
            0 => 0,
            tick => match self.speed - tick {
                FT2_ARPEGGIO_TABLE_LENGTH => 0,
                left if left > FT2_ARPEGGIO_TABLE_LENGTH => 2,
                left => left % ARPEGGIO_TICK_CYCLE,
            },
        }
    }
}

/// What a pitch envelope adds to `period`, in 256ths, for a value in 65536ths.
fn pitch_envelope_offset(period: u32, value: i32, table: FrequencyTable) -> i32 {
    const STEPS_PER_SEMITONE: f64 = 8.0;
    const LINEAR_PERIODS_PER_SEMITONE: f64 = 64.0;
    let up = f64::from(value) / 65_536.0 - f64::from(PLAYBACK_ENVELOPE_DEFAULT_PITCH);
    let semitones = up / STEPS_PER_SEMITONE;
    let offset = match table {
        FrequencyTable::Linear => -semitones * LINEAR_PERIODS_PER_SEMITONE,
        FrequencyTable::Amiga => {
            f64::from(period) * ((-semitones / f64::from(NOTES_PER_OCTAVE)).exp2() - 1.0)
        }
    };
    (offset * PERIOD_OFFSET_SCALE) as i32
}

impl PlaybackChannelState {
    pub(crate) fn process_tick_effects(&mut self, module: &Module, row_tick: RowTick) {
        let RowTick {
            tick,
            starts_cell,
            repeats_row,
            is_last,
            ..
        } = row_tick;
        let runs_once = starts_cell || (repeats_row && module.header.is_mod);
        self.ensure_effect_memory_slots();

        let is_mod = module.header.is_mod;
        // Files with more channels come from other trackers, which slide further.
        let limits = if is_mod && module.header.channel_count == 4 {
            PROTRACKER_SLIDE_LIMITS
        } else {
            FT2_SLIDE_LIMITS
        };
        // Pitch set by an arpeggio or vibrato on this tick.
        let mut moved_period = None;
        let mut active_tremolo_slot = None;
        let mut active_tremor_op = None;
        let mut sets_volume = false;
        let mut key_off = false;
        let mut retrigger = false;

        // Fine slides come first, so a vibrato in the other column already hears them.
        for slot_idx in 0..self.active_effects.len() {
            let effect = self.active_effects[slot_idx];
            match effect.effect {
                EFFECT_FINE_PORTAMENTO_UP if runs_once => {
                    let op = remember(&mut self.fine_portamento_up_memory, effect.operand);
                    self.slide_up(u32::from(op) * EFFECT_PORTAMENTO_PERIOD_SCALE, limits);
                }
                EFFECT_FINE_PORTAMENTO_DOWN if runs_once => {
                    let op = remember(&mut self.fine_portamento_down_memory, effect.operand);
                    self.slide_down(u32::from(op) * EFFECT_PORTAMENTO_PERIOD_SCALE, limits);
                }
                EFFECT_EXTRA_FINE_PORTAMENTO_UP if starts_cell => {
                    let op = remember(&mut self.extra_fine_portamento_up_memory, effect.operand);
                    self.slide_up(u32::from(op), limits);
                }
                EFFECT_EXTRA_FINE_PORTAMENTO_DOWN if starts_cell => {
                    let op = remember(&mut self.extra_fine_portamento_down_memory, effect.operand);
                    self.slide_down(u32::from(op), limits);
                }
                EFFECT_FILTER if starts_cell => self.filter.apply_effect(effect.operand),
                _ => {}
            }
        }

        for slot_idx in 0..self.active_effects.len() {
            let effect = self.active_effects[slot_idx];
            match effect.effect {
                EFFECT_VOLUME if runs_once => {
                    self.base_volume = effect.operand;
                    sets_volume = true;
                }
                EFFECT_PANNING if starts_cell => {
                    self.panning = effect.operand;
                    self.panning_offset = 0;
                    self.is_surround = false;
                }
                INTERNAL_EFFECT_SOUND_CONTROL if starts_cell && effect.operand <= 1 => {
                    self.is_surround = effect.operand == 1;
                }
                INTERNAL_EFFECT_ENVELOPES if starts_cell => self.switch_envelope(effect.operand),
                EFFECT_FINE_VOLUME_SLIDE_UP if runs_once => {
                    let mut op = effect.operand;
                    if op == EFFECT_MEMORY_REUSE_OPERAND {
                        op = self.fine_volume_slide_memory;
                    } else {
                        self.fine_volume_slide_memory = op;
                    }
                    self.base_volume = self
                        .base_volume
                        .saturating_add(op.saturating_mul(EFFECT_VOLUME_SCALE));
                }
                EFFECT_FINE_VOLUME_SLIDE_DOWN if runs_once => {
                    let mut op = effect.operand;
                    if op == EFFECT_MEMORY_REUSE_OPERAND {
                        op = self.fine_volume_slide_memory;
                    } else {
                        self.fine_volume_slide_memory = op;
                    }
                    self.base_volume = self
                        .base_volume
                        .saturating_sub(op.saturating_mul(EFFECT_VOLUME_SCALE));
                }
                EFFECT_NOTE_CUT if tick == u16::from(effect.operand) => {
                    self.base_volume = 0;
                }
                EFFECT_VOLUME_SLIDE if tick > 0 => self.slide_volume(effect.operand),
                EFFECT_GLISSANDO_CONTROL if starts_cell => {
                    self.glissando = effect.operand != 0;
                }
                EFFECT_VIBRATO_CONTROL if starts_cell => {
                    self.vibrato_waveform.fill(effect.operand);
                }
                EFFECT_TREMOLO_CONTROL if starts_cell => {
                    self.tremolo_waveform.fill(effect.operand);
                }
                EFFECT_TREMOLO => {
                    let x = effect.operand >> EFFECT_HIGH_NIBBLE_SHIFT;
                    let y = effect.operand & EFFECT_LOW_NIBBLE_MASK;
                    if x > EFFECT_MEMORY_REUSE_OPERAND {
                        self.tremolo_speed[slot_idx] = x;
                    }
                    if y > EFFECT_MEMORY_REUSE_OPERAND {
                        self.tremolo_depth[slot_idx] = y;
                    }
                    active_tremolo_slot = Some(slot_idx);
                }
                EFFECT_PANNING_SLIDE if tick > 0 => {
                    let mut op = effect.operand;
                    if op == EFFECT_MEMORY_REUSE_OPERAND {
                        op = self.panning_slide_memory;
                    } else {
                        self.panning_slide_memory = op;
                    }

                    let x = op >> EFFECT_HIGH_NIBBLE_SHIFT;
                    let y = op & EFFECT_LOW_NIBBLE_MASK;
                    if x > EFFECT_MEMORY_REUSE_OPERAND {
                        self.panning = self.panning.saturating_add(x);
                    } else if y > EFFECT_MEMORY_REUSE_OPERAND {
                        self.panning = self.panning.saturating_sub(y);
                    }
                }
                EFFECT_PANBRELLO => self.move_panning(effect.operand),
                EFFECT_TREMOR => {
                    let mut op = effect.operand;
                    if op == EFFECT_MEMORY_REUSE_OPERAND {
                        op = self.tremor_memory;
                    } else {
                        self.tremor_memory = op;
                    }
                    active_tremor_op = Some(op);
                }
                effect_id if should_apply_arpeggio(effect_id, effect.operand) => {
                    let mut op = effect.operand;
                    if effect_id == EFFECT_ARPEGGIO_NONZERO && op == EFFECT_MEMORY_REUSE_OPERAND {
                        op = self.arpeggio_memory;
                    } else {
                        self.arpeggio_memory = op;
                    }
                    moved_period = self
                        .arpeggio_period(module, op, row_tick.arpeggio_step(is_mod))
                        .or(moved_period);
                }
                EFFECT_PORTAMENTO_UP => {
                    let op = remember(&mut self.portamento_up_speed, effect.operand);
                    if tick > 0 {
                        self.slide_up(u32::from(op) * EFFECT_PORTAMENTO_PERIOD_SCALE, limits);
                    }
                }
                EFFECT_PORTAMENTO_DOWN => {
                    let op = remember(&mut self.portamento_down_speed, effect.operand);
                    if tick > 0 {
                        self.slide_down(u32::from(op) * EFFECT_PORTAMENTO_PERIOD_SCALE, limits);
                    }
                }
                EFFECT_TONE_PORTAMENTO => {
                    // FT2 ignores the speed given next to a note delay.
                    let operand = if self.cell_is_delayed && !module.header.is_mod {
                        EFFECT_MEMORY_REUSE_OPERAND
                    } else {
                        effect.operand
                    };
                    let speed = remember(&mut self.tone_portamento_speed, operand);
                    if tick > 0 {
                        self.slide_to_target_period(speed);
                    }
                }
                EFFECT_TONE_PORTAMENTO_VOLSLIDE if tick > 0 => {
                    self.slide_to_target_period(self.tone_portamento_speed);
                    self.slide_volume(effect.operand);
                }
                EFFECT_VIBRATO => {
                    let slot = if is_mod {
                        slot_idx
                    } else {
                        slot_idx.max(FT2_EFFECT_COLUMN.min(self.vibrato_pos.len() - 1))
                    };
                    let x = effect.operand >> EFFECT_HIGH_NIBBLE_SHIFT;
                    let y = effect.operand & EFFECT_LOW_NIBBLE_MASK;
                    if x > EFFECT_MEMORY_REUSE_OPERAND {
                        self.vibrato_speed[slot] = x;
                    }
                    if y > EFFECT_MEMORY_REUSE_OPERAND {
                        self.vibrato_depth[slot] = y;
                    }
                    let period = self.vibrato_period(slot, tick);
                    moved_period = Some(period);
                    if is_last && !is_mod {
                        self.held_vibrato_period = (slot_idx != slot).then_some(period);
                    }
                }
                EFFECT_VIBRATO_VOLSLIDE => {
                    moved_period = Some(self.vibrato_period(slot_idx, tick));
                    if tick > 0 {
                        self.slide_volume(effect.operand);
                    }
                }
                EFFECT_KEY_OFF if tick > 0 && tick == u16::from(effect.operand) => {
                    key_off = true;
                }
                EFFECT_ENVELOPE_POSITION if starts_cell => {
                    self.set_envelope_position(module, effect.operand);
                }
                EFFECT_RETRIG => {
                    let interval = i16::from(effect.operand & EFFECT_LOW_NIBBLE_MASK);
                    if runs_once {
                        self.retrig_counter = i16::from(interval > 0 && self.cell_has_note);
                        if interval == 0 && !self.cell_has_note {
                            self.restart_envelopes(module);
                            retrigger = true;
                        }
                    }
                    if interval > 0 && tick > 0 {
                        if self.retrig_counter >= interval {
                            self.retrig_counter = 0;
                            self.restart_envelopes(module);
                            retrigger = true;
                        }
                        self.retrig_counter += 1;
                    }
                }
                EFFECT_MULTI_RETRIG => {
                    if starts_cell {
                        let interval = effect.operand & EFFECT_LOW_NIBBLE_MASK;
                        let change = effect.operand & !EFFECT_LOW_NIBBLE_MASK;
                        if interval > 0 {
                            self.multi_retrig_memory =
                                (self.multi_retrig_memory & !EFFECT_LOW_NIBBLE_MASK) | interval;
                        }
                        if change > 0 {
                            self.multi_retrig_memory =
                                (self.multi_retrig_memory & EFFECT_LOW_NIBBLE_MASK) | change;
                        }
                        // FT2 waits one tick longer when the volume column sets a volume.
                        if sets_volume && !module.header.is_mod {
                            self.multi_retrig_counter = -1;
                        }
                        self.multi_retrig_counter += i16::from(self.cell_has_note);
                    }
                    let interval = i16::from(self.multi_retrig_memory & EFFECT_LOW_NIBBLE_MASK);
                    if interval > 0 {
                        if self.multi_retrig_counter >= interval {
                            self.multi_retrig_counter = 0;
                            self.base_volume = multi_retrig_volume(
                                self.base_volume,
                                self.multi_retrig_memory >> EFFECT_HIGH_NIBBLE_SHIFT,
                            );
                            retrigger = true;
                        }
                        self.multi_retrig_counter += 1;
                    }
                }
                _ => {}
            }
        }

        if key_off {
            self.key_off(module);
        }
        if retrigger {
            self.retrigger_sample(module);
        }

        let mut volume_offset = 0;

        if let Some(slot) = active_tremolo_slot {
            let tm = self.calc_tremolo(slot);
            if tick > 0 {
                self.tremolo_pos[slot] =
                    self.tremolo_pos[slot].wrapping_add(self.tremolo_speed[slot]);
            }
            volume_offset += tm;
        }

        let mut effective_base_period = self.base_period;
        if self.glissando {
            if let Some(sample_index) = self.sample_index {
                if let Some(sample) = module.samples.get(sample_index) {
                    let mut min_diff = i32::MAX;
                    let mut best_period = self.base_period;
                    for note in 1..=120 {
                        let p = sample_period_for_note(note, sample, module.header.frequency_table);
                        let diff = (p as i32 - self.base_period as i32).abs();
                        if diff < min_diff {
                            min_diff = diff;
                            best_period = p;
                        }
                    }
                    effective_base_period = best_period;
                }
            }
        }

        self.period = moved_period
            .or(self.held_vibrato_period)
            .unwrap_or(effective_base_period);
        self.volume = (self.base_volume as i32 + volume_offset).clamp(0, 255) as u8;

        if let Some(tremor_op) = active_tremor_op {
            let on_ticks = u16::from(tremor_op >> EFFECT_HIGH_NIBBLE_SHIFT) + 1;
            let off_ticks = u16::from(tremor_op & EFFECT_LOW_NIBBLE_MASK) + 1;
            let cycle = on_ticks + off_ticks;
            if self.tremor_tick % cycle >= on_ticks {
                self.volume = 0;
            }
            self.tremor_tick = self.tremor_tick.wrapping_add(1);
        } else {
            self.tremor_tick = 0;
        }

        let mut volume_envelope_val = PLAYBACK_ENVELOPE_DEFAULT_VOLUME;
        let mut panning_envelope_val = PLAYBACK_ENVELOPE_DEFAULT_PANNING;
        let mut period_offset = 0;
        let mut filter_settings = None;

        if self.active {
            if let Some(ins_idx) = self.envelope_instrument_index {
                if ins_idx < module.instruments.len() {
                    let ins = &module.instruments[ins_idx];

                    volume_envelope_val = self
                        .volume_envelope_state
                        .get_value(&ins.volume_envelope, PLAYBACK_ENVELOPE_DEFAULT_VOLUME);
                    panning_envelope_val = self
                        .panning_envelope_state
                        .get_value(&ins.panning_envelope, PLAYBACK_ENVELOPE_DEFAULT_PANNING);

                    if !self.keyon {
                        self.fadeout_volume = self
                            .fadeout_volume
                            .saturating_sub(u32::from(ins.volume_fadeout));
                    }

                    self.volume_envelope_state
                        .advance(&ins.volume_envelope, self.keyon);
                    self.panning_envelope_state
                        .advance(&ins.panning_envelope, self.keyon);
                    period_offset = self.auto_vibrato_state.advance(&ins.vibrato);

                    let mut filter_envelope = None;
                    if self.pitch_envelope_state.is_active(&ins.pitch_envelope) {
                        let value = self
                            .pitch_envelope_state
                            .get_fine_value(&ins.pitch_envelope, PLAYBACK_ENVELOPE_DEFAULT_PITCH);
                        self.pitch_envelope_state
                            .advance(&ins.pitch_envelope, self.keyon);
                        if ins.filter.is_some_and(|filter| filter.has_envelope) {
                            filter_envelope = Some((value >> 16) as u16);
                        } else {
                            let table = module.header.frequency_table;
                            let bend = pitch_envelope_offset(self.period, value, table);
                            period_offset = period_offset.saturating_add(bend);
                        }
                    }
                    if ins.filter.is_some() {
                        filter_settings = self.filter.settings(filter_envelope);
                    }
                }
            }
        }

        self.volume_envelope_val = volume_envelope_val;
        self.panning_envelope_val = panning_envelope_val;
        self.period_offset = period_offset;
        self.filter_settings = filter_settings;
    }

    /// Turns an envelope off and on: 7 and 8 for the volume, 9 and A for the panning,
    /// B and C for the pitch or filter.
    fn switch_envelope(&mut self, operand: u8) {
        let envelope = match operand {
            0x7 | 0x8 => &mut self.volume_envelope_state,
            0x9 | 0xa => &mut self.panning_envelope_state,
            0xb | 0xc => &mut self.pitch_envelope_state,
            _ => return,
        };
        envelope.switched = Some(operand % 2 == 0);
    }

    /// This tick of a panbrello, which has a wave of 256 steps. The panning stays
    /// there until the next note or panning effect.
    fn move_panning(&mut self, operand: u8) {
        remember(
            &mut self.panbrello_speed,
            operand >> EFFECT_HIGH_NIBBLE_SHIFT,
        );
        remember(&mut self.panbrello_depth, operand & EFFECT_LOW_NIBBLE_MASK);
        let angle = f32::from(self.panbrello_pos) * std::f32::consts::TAU / 256.0;
        let wave = (angle.sin() * PANBRELLO_HEIGHT) as i16;
        self.panning_offset = (wave * i16::from(self.panbrello_depth) + 2) / 8;
        self.panbrello_pos = self.panbrello_pos.wrapping_add(self.panbrello_speed);
    }

    fn slide_volume(&mut self, operand: u8) {
        let op = remember(&mut self.volume_slide_memory, operand);
        let up = op >> EFFECT_HIGH_NIBBLE_SHIFT;
        let down = op & EFFECT_LOW_NIBBLE_MASK;
        self.base_volume = if up > 0 {
            self.base_volume.saturating_add(up * EFFECT_VOLUME_SCALE)
        } else {
            self.base_volume.saturating_sub(down * EFFECT_VOLUME_SCALE)
        };
    }

    fn slide_up(&mut self, step: u32, (shortest, _): SlideLimits) {
        let shortest = shortest.min(self.base_period);
        self.base_period = self.base_period.saturating_sub(step).max(shortest);
        self.held_vibrato_period = None;
    }

    fn slide_down(&mut self, step: u32, (_, longest): SlideLimits) {
        let longest = longest.max(self.base_period);
        self.base_period = self.base_period.saturating_add(step).min(longest);
        self.held_vibrato_period = None;
    }

    /// Period of this tick's note of an arpeggio, or `None` before the first note.
    fn arpeggio_period(&self, module: &Module, operand: u8, step: u16) -> Option<u32> {
        let key = self.key?;
        let up = match step {
            0 => return Some(self.base_period),
            1 => operand >> EFFECT_HIGH_NIBBLE_SHIFT,
            _ => operand & EFFECT_LOW_NIBBLE_MASK,
        };
        let mut note = i32::from(key) + i32::from(up);
        let relative_note = i32::from(self.relative_note);
        if !module.header.is_mod {
            note = note.min(FT2_ARPEGGIO_NOTE_LIMIT - relative_note);
        }
        let period = |note: u8| {
            i64::from(period_for_note(
                note,
                self.relative_note,
                self.finetune,
                module.header.frequency_table,
            ))
        };
        let note = note.clamp(1, i32::from(u8::MAX)) as u8;
        let moved = i64::from(self.base_period) + period(note) - period(key);
        Some(moved.clamp(0, i64::from(u32::MAX)) as u32)
    }

    /// Period of this tick of a vibrato; then moves the wave on.
    fn vibrato_period(&mut self, slot: usize, tick: u16) -> u32 {
        let period = self
            .base_period
            .saturating_add_signed(self.calc_vibrato(slot));
        if tick > 0 {
            self.vibrato_pos[slot] = self.vibrato_pos[slot].wrapping_add(self.vibrato_speed[slot]);
        }
        period
    }

    fn slide_to_target_period(&mut self, speed: u8) {
        if self.target_period == PLAYBACK_EMPTY_PERIOD {
            return;
        }
        self.held_vibrato_period = None;
        let step = u32::from(speed) * EFFECT_PORTAMENTO_PERIOD_SCALE;
        self.base_period = if self.base_period < self.target_period {
            self.base_period
                .saturating_add(step)
                .min(self.target_period)
        } else {
            self.base_period
                .saturating_sub(step)
                .max(self.target_period)
        };
    }

    fn set_envelope_position(&mut self, module: &Module, operand: u8) {
        let Some(instrument) = self
            .envelope_instrument_index
            .and_then(|index| module.instruments.get(index))
        else {
            return;
        };
        let tick = u16::from(operand);
        self.volume_envelope_state
            .set_to_tick(&instrument.volume_envelope, tick);
        // FT2 moves the panning envelope only if the volume envelope has a sustain point.
        if envelope_has_sustain(&instrument.volume_envelope) {
            self.panning_envelope_state
                .set_to_tick(&instrument.panning_envelope, tick);
        }
    }

    pub(crate) fn ensure_effect_memory_slots(&mut self) {
        let len = self.active_effects.len();
        self.vibrato_speed.resize(len, EFFECT_MEMORY_REUSE_OPERAND);
        self.vibrato_depth.resize(len, EFFECT_MEMORY_REUSE_OPERAND);
        self.vibrato_pos.resize(len, EFFECT_MEMORY_REUSE_OPERAND);
        self.vibrato_waveform.resize(len, 0);
        self.tremolo_waveform.resize(len, 0);
        self.tremolo_speed.resize(len, EFFECT_MEMORY_REUSE_OPERAND);
        self.tremolo_depth.resize(len, EFFECT_MEMORY_REUSE_OPERAND);
        self.tremolo_pos.resize(len, EFFECT_MEMORY_REUSE_OPERAND);
    }

    fn calc_vibrato(&self, slot: usize) -> i32 {
        let vp = self.vibrato_pos[slot] as usize;
        let vd = self.vibrato_depth[slot] as i32;
        let wf = self.vibrato_waveform.get(slot).copied().unwrap_or(0) & 3;

        match wf {
            0 => {
                // Sine
                let tab_val = VIB_TAB[vp & VIBRATO_TABLE_INDEX_MASK];
                let mut vm = (tab_val * vd) >> VIBRATO_SCALE_SHIFT;
                if (vp & VIBRATO_PHASE_MASK) > VIBRATO_NEGATIVE_PHASE_START {
                    vm = -vm;
                }
                vm
            }
            1 => {
                // Ramp Down
                let p = vp & VIBRATO_PHASE_MASK;
                let tab_val = 255 - (p as i32 * 8);
                (tab_val * vd) >> VIBRATO_SCALE_SHIFT
            }
            2 | 3 => {
                // Square
                let p = vp & VIBRATO_PHASE_MASK;
                let tab_val = if p < 32 { 255 } else { -255 };
                (tab_val * vd) >> VIBRATO_SCALE_SHIFT
            }
            _ => unreachable!(),
        }
    }

    fn calc_tremolo(&self, slot: usize) -> i32 {
        let vp = self.tremolo_pos[slot] as usize;
        let vd = self.tremolo_depth[slot] as i32;
        let wf = self.tremolo_waveform.get(slot).copied().unwrap_or(0) & 3;

        match wf {
            0 => {
                // Sine
                let tab_val = VIB_TAB[vp & VIBRATO_TABLE_INDEX_MASK];
                let mut vm = (tab_val * vd) >> VIBRATO_SCALE_SHIFT;
                if (vp & VIBRATO_PHASE_MASK) > VIBRATO_NEGATIVE_PHASE_START {
                    vm = -vm;
                }
                vm
            }
            1 => {
                // Ramp Down
                let p = vp & VIBRATO_PHASE_MASK;
                let tab_val = 255 - (p as i32 * 8);
                (tab_val * vd) >> VIBRATO_SCALE_SHIFT
            }
            2 | 3 => {
                // Square
                let p = vp & VIBRATO_PHASE_MASK;
                let tab_val = if p < 32 { 255 } else { -255 };
                (tab_val * vd) >> VIBRATO_SCALE_SHIFT
            }
            _ => unreachable!(),
        }
    }
}
