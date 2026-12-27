use crate::auto_vibrato::AutoVibratoState;
use crate::effects::{
    EFFECT_FINETUNE, EFFECT_GLISSANDO_CONTROL, EFFECT_KEY_OFF, EFFECT_MEMORY_REUSE_OPERAND,
    EFFECT_NOTE_DELAY, EFFECT_SAMPLE_OFFSET, EFFECT_SAMPLE_OFFSET_FRAME_SCALE,
    EFFECT_TONE_PORTAMENTO, EFFECT_TONE_PORTAMENTO_VOLSLIDE, EFFECT_TREMOLO_CONTROL,
    EFFECT_VIBRATO_CONTROL, PLAYBACK_EMPTY_PERIOD,
};
use crate::envelope::{
    envelope_goes_on, envelope_is_active, PlaybackEnvelopeState, PLAYBACK_DEFAULT_FADEOUT_VOLUME,
    PLAYBACK_ENVELOPE_DEFAULT_PANNING, PLAYBACK_ENVELOPE_DEFAULT_VOLUME,
};
use crate::error::{PlaybackError, PlaybackResult};
use crate::filter::{ChannelFilter, FilterSettings};
use crate::RawMonoPcmFrame;
use rustytracker_core::{
    EffectCommand, FrequencyTable, Module, Note, PatternCell, Sample, DEFAULT_EFFECT_SLOTS,
    DEFAULT_INSTRUMENT_NUMBER, FIRST_XM_NOTE_VALUE, SAMPLE_DEFAULT_PANNING,
};

pub const PLAYBACK_INSTRUMENT_NUMBER_BASE: u8 = 1;
pub const PLAYBACK_SAMPLE_START_FRAME: usize = 0;
pub const PLAYBACK_SAMPLE_FRAME_STEP: usize = 1;
pub const PLAYBACK_EMPTY_VOLUME: u8 = 0;
pub const PLAYBACK_PCM8_TO_I16_SHIFT: u32 = 8;
const XM_LINEAR_PERIOD_BASE: i32 = 7680;
const XM_LINEAR_PERIOD_NOTE_SHIFT: u32 = 6;
const XM_LINEAR_FINETUNE_DIVISOR: i32 = 2;
const AMIGA_NOTE_MIN: i32 = 1;
const AMIGA_NOTE_MAX: i32 = 120;
const AMIGA_FINETUNE_CENTER: i32 = 128;
const AMIGA_FINETUNE_MIN: i32 = 0;
const AMIGA_FINETUNE_MAX: i32 = 255;
const AMIGA_FINETUNE_TABLE_SHIFT: u32 = 4;
const AMIGA_LOG_PERIOD_INTERP_CENTER: i32 = 8;
const AMIGA_LOG_PERIOD_INTERP_DENOMINATOR: i32 = 15;
const AMIGA_PANNING_LEFT: u8 = 0;
const AMIGA_PANNING_RIGHT: u8 = 255;
const AMIGA_LOG_PERIOD_TABLE: [i32; 105] = [
    907 * 32,
    900 * 32,
    894 * 32,
    887 * 32,
    881 * 32,
    875 * 32,
    868 * 32,
    862 * 32,
    856 * 32,
    850 * 32,
    844 * 32,
    838 * 32,
    832 * 32,
    826 * 32,
    820 * 32,
    814 * 32,
    808 * 32,
    802 * 32,
    796 * 32,
    791 * 32,
    785 * 32,
    779 * 32,
    774 * 32,
    768 * 32,
    762 * 32,
    757 * 32,
    752 * 32,
    746 * 32,
    741 * 32,
    736 * 32,
    730 * 32,
    725 * 32,
    720 * 32,
    715 * 32,
    709 * 32,
    704 * 32,
    699 * 32,
    694 * 32,
    689 * 32,
    684 * 32,
    678 * 32,
    675 * 32,
    670 * 32,
    665 * 32,
    660 * 32,
    655 * 32,
    651 * 32,
    646 * 32,
    640 * 32,
    636 * 32,
    632 * 32,
    628 * 32,
    623 * 32,
    619 * 32,
    614 * 32,
    610 * 32,
    604 * 32,
    601 * 32,
    597 * 32,
    592 * 32,
    588 * 32,
    584 * 32,
    580 * 32,
    575 * 32,
    570 * 32,
    567 * 32,
    563 * 32,
    559 * 32,
    555 * 32,
    551 * 32,
    547 * 32,
    543 * 32,
    538 * 32,
    535 * 32,
    532 * 32,
    528 * 32,
    524 * 32,
    520 * 32,
    516 * 32,
    513 * 32,
    508 * 32,
    505 * 32,
    502 * 32,
    498 * 32,
    494 * 32,
    491 * 32,
    487 * 32,
    484 * 32,
    480 * 32,
    477 * 32,
    474 * 32,
    470 * 32,
    467 * 32,
    463 * 32,
    460 * 32,
    457 * 32,
    453 * 32,
    450 * 32,
    447 * 32,
    443 * 32,
    440 * 32,
    437 * 32,
    434 * 32,
    431 * 32,
    428 * 32,
];
const PLAYBACK_EMPTY_SAMPLE_FRACTION: u32 = 0;
const PLAYBACK_EMPTY_SAMPLE_FRAME: usize = PLAYBACK_SAMPLE_START_FRAME;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PlaybackSampleValue {
    Pcm8(i8),
    Pcm16(i16),
}

impl PlaybackSampleValue {
    pub fn raw_mono_pcm(self) -> RawMonoPcmFrame {
        match self {
            Self::Pcm8(value) => RawMonoPcmFrame::from(value) << PLAYBACK_PCM8_TO_I16_SHIFT,
            Self::Pcm16(value) => RawMonoPcmFrame::from(value),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ChannelSampleFrame {
    pub channel: u16,
    pub sample_index: usize,
    pub sample_frame: usize,
    pub value: PlaybackSampleValue,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlaybackChannelState {
    pub channel: u16,
    pub active: bool,
    pub note: Note,
    pub instrument: u8,
    pub instrument_index: Option<usize>,
    pub sample_index: Option<usize>,
    pub sample_frame: usize,
    pub sample_frame_fraction: u32,
    pub volume: u8,
    pub base_volume: u8,
    pub panning: u8,
    pub active_effects: Vec<EffectCommand>,
    pub volume_slide_memory: u8,
    pub fine_volume_slide_memory: u8,
    pub period: u32,
    pub base_period: u32,
    pub target_period: u32,
    pub portamento_up_speed: u8,
    pub portamento_down_speed: u8,
    pub tone_portamento_speed: u8,
    pub arpeggio_memory: u8,
    pub vibrato_speed: Vec<u8>,
    pub vibrato_depth: Vec<u8>,
    pub vibrato_pos: Vec<u8>,
    pub vibrato_waveform: Vec<u8>,
    pub tremolo_waveform: Vec<u8>,
    pub tremolo_speed: Vec<u8>,
    pub tremolo_depth: Vec<u8>,
    pub tremolo_pos: Vec<u8>,
    pub glissando: bool,
    /// Period at which a volume column vibrato left the note. FT2 holds it until
    /// something else sets the pitch.
    pub held_vibrato_period: Option<u32>,
    pub panning_slide_memory: u8,
    pub tremor_memory: u8,
    pub tremor_tick: u16,
    pub sample_offset_memory: u8,
    pub fine_portamento_up_memory: u8,
    pub fine_portamento_down_memory: u8,
    pub extra_fine_portamento_up_memory: u8,
    pub extra_fine_portamento_down_memory: u8,
    pub multi_retrig_memory: u8,
    pub multi_retrig_counter: i16,
    pub retrig_counter: i16,
    /// The last key played or slid to, kept after a note off.
    pub key: Option<u8>,
    /// The key a note delay without a note plays: the last one not slid to.
    pub last_played_key: Option<u8>,
    /// Tuning of the last played key; slides to a note keep it.
    pub relative_note: i8,
    pub finetune: i8,
    /// Sample of the last played key, kept after the voice ends.
    pub played_sample_index: Option<usize>,
    /// Instrument whose envelopes and fadeout run. An instrument number without
    /// a note leaves it alone.
    pub envelope_instrument_index: Option<usize>,
    /// The current cell holds a note or a note off.
    pub cell_has_note: bool,
    /// The current cell started late because of a note delay.
    pub cell_is_delayed: bool,
    /// Tick on which the current row's cell starts, while it is still waiting.
    pub note_delay: Option<u16>,
    pub pattern_loop_start: u16,
    pub pattern_loop_count: u8,
    pub sample_backward: bool,
    pub keyon: bool,
    pub fadeout_volume: u32,
    pub volume_envelope_state: PlaybackEnvelopeState,
    pub panning_envelope_state: PlaybackEnvelopeState,
    pub pitch_envelope_state: PlaybackEnvelopeState,
    pub(crate) pitch_envelope_instrument: Option<usize>,
    pub filter: ChannelFilter,
    /// What the filter does on this tick, if the instrument has one.
    pub filter_settings: Option<FilterSettings>,
    pub volume_envelope_val: u16,
    pub panning_envelope_val: u16,
    pub auto_vibrato_state: AutoVibratoState,
    /// What the instrument's vibrato and pitch envelope add to `period`, in 256ths.
    pub period_offset: i32,
    pub triggered: Option<Option<usize>>,
    /// An effect played the sample again, so its envelopes may be anywhere.
    pub retriggered: bool,
    pub stopped: bool,
    pub panbrello_speed: u8,
    pub panbrello_depth: u8,
    pub panbrello_pos: u8,
    /// Heard from all around: the sides are out of phase, whatever the panning.
    pub is_surround: bool,
    /// What a panbrello adds to the panning.
    pub panning_offset: i16,
    /// The channel this note began in, if it goes on in the background.
    pub kept_from: Option<u16>,
    /// It does so from this tick on.
    pub is_newly_kept: bool,
}

/// The most effects a cell has: those of an XM, one more and `EFFECT_KEEP_NOTE`.
const MOST_EFFECT_SLOTS: usize = 4;

/// With room for every cell, so that playing does not allocate.
fn effect_slots<T: Clone + Default>() -> Vec<T> {
    let mut slots = Vec::with_capacity(MOST_EFFECT_SLOTS);
    slots.resize(DEFAULT_EFFECT_SLOTS.into(), T::default());
    slots
}

impl PlaybackChannelState {
    pub(crate) fn empty(channel: u16) -> Self {
        Self {
            channel,
            active: false,
            note: Note::Empty,
            instrument: DEFAULT_INSTRUMENT_NUMBER,
            instrument_index: None,
            sample_index: None,
            sample_frame: PLAYBACK_EMPTY_SAMPLE_FRAME,
            sample_frame_fraction: PLAYBACK_EMPTY_SAMPLE_FRACTION,
            volume: PLAYBACK_EMPTY_VOLUME,
            base_volume: PLAYBACK_EMPTY_VOLUME,
            panning: SAMPLE_DEFAULT_PANNING,
            active_effects: effect_slots(),
            volume_slide_memory: EFFECT_MEMORY_REUSE_OPERAND,
            fine_volume_slide_memory: EFFECT_MEMORY_REUSE_OPERAND,
            period: PLAYBACK_EMPTY_PERIOD,
            base_period: PLAYBACK_EMPTY_PERIOD,
            target_period: PLAYBACK_EMPTY_PERIOD,
            portamento_up_speed: EFFECT_MEMORY_REUSE_OPERAND,
            portamento_down_speed: EFFECT_MEMORY_REUSE_OPERAND,
            tone_portamento_speed: EFFECT_MEMORY_REUSE_OPERAND,
            arpeggio_memory: EFFECT_MEMORY_REUSE_OPERAND,
            vibrato_speed: effect_slots(),
            vibrato_depth: effect_slots(),
            vibrato_pos: effect_slots(),
            vibrato_waveform: effect_slots(),
            tremolo_waveform: effect_slots(),
            tremolo_speed: effect_slots(),
            tremolo_depth: effect_slots(),
            tremolo_pos: effect_slots(),
            glissando: false,
            held_vibrato_period: None,
            panning_slide_memory: EFFECT_MEMORY_REUSE_OPERAND,
            tremor_memory: EFFECT_MEMORY_REUSE_OPERAND,
            tremor_tick: 0,
            sample_offset_memory: EFFECT_MEMORY_REUSE_OPERAND,
            fine_portamento_up_memory: EFFECT_MEMORY_REUSE_OPERAND,
            fine_portamento_down_memory: EFFECT_MEMORY_REUSE_OPERAND,
            extra_fine_portamento_up_memory: EFFECT_MEMORY_REUSE_OPERAND,
            extra_fine_portamento_down_memory: EFFECT_MEMORY_REUSE_OPERAND,
            multi_retrig_memory: EFFECT_MEMORY_REUSE_OPERAND,
            multi_retrig_counter: 0,
            retrig_counter: 0,
            key: None,
            last_played_key: None,
            relative_note: 0,
            finetune: 0,
            played_sample_index: None,
            envelope_instrument_index: None,
            cell_has_note: false,
            cell_is_delayed: false,
            note_delay: None,
            pattern_loop_start: 0,
            pattern_loop_count: 0,
            sample_backward: false,
            keyon: true,
            fadeout_volume: PLAYBACK_DEFAULT_FADEOUT_VOLUME,
            volume_envelope_state: PlaybackEnvelopeState::new(),
            panning_envelope_state: PlaybackEnvelopeState::new(),
            pitch_envelope_state: PlaybackEnvelopeState::new(),
            pitch_envelope_instrument: None,
            filter: ChannelFilter::default(),
            filter_settings: None,
            volume_envelope_val: PLAYBACK_ENVELOPE_DEFAULT_VOLUME,
            panning_envelope_val: PLAYBACK_ENVELOPE_DEFAULT_PANNING,
            auto_vibrato_state: AutoVibratoState::default(),
            period_offset: 0,
            triggered: None,
            retriggered: false,
            stopped: false,
            panbrello_speed: 0,
            panbrello_depth: 0,
            panbrello_pos: 0,
            is_surround: false,
            panning_offset: 0,
            kept_from: None,
            is_newly_kept: false,
        }
    }

    /// Goes on as `other`, without allocating, for the audio thread.
    pub(crate) fn go_on_as(&mut self, other: &Self) {
        fn copied<T: Clone>(own: &mut Vec<T>, other: &Vec<T>) -> Vec<T> {
            own.clone_from(other);
            std::mem::take(own)
        }
        *self = Self {
            active_effects: copied(&mut self.active_effects, &other.active_effects),
            vibrato_speed: copied(&mut self.vibrato_speed, &other.vibrato_speed),
            vibrato_depth: copied(&mut self.vibrato_depth, &other.vibrato_depth),
            vibrato_pos: copied(&mut self.vibrato_pos, &other.vibrato_pos),
            vibrato_waveform: copied(&mut self.vibrato_waveform, &other.vibrato_waveform),
            tremolo_waveform: copied(&mut self.tremolo_waveform, &other.tremolo_waveform),
            tremolo_speed: copied(&mut self.tremolo_speed, &other.tremolo_speed),
            tremolo_depth: copied(&mut self.tremolo_depth, &other.tremolo_depth),
            tremolo_pos: copied(&mut self.tremolo_pos, &other.tremolo_pos),
            ..*other
        };
    }

    /// How loud it can be, to compare.
    pub(crate) fn loudness(&self) -> u64 {
        u64::from(self.volume)
            * u64::from(self.volume_envelope_val)
            * u64::from(self.fadeout_volume)
    }

    /// The panning on this tick.
    pub(crate) fn heard_panning(&self) -> u8 {
        let panning = i16::from(self.panning) + self.panning_offset;
        panning.clamp(0, i16::from(u8::MAX)) as u8
    }

    /// Leaves the cell for a later tick; until then the channel plays on.
    pub(crate) fn delay_cell(&mut self, tick: u16) {
        self.active_effects.fill(EffectCommand::default());
        self.note_delay = Some(tick);
    }

    pub(crate) fn apply_cell(&mut self, module: &Module, cell: &PatternCell) -> PlaybackResult<()> {
        self.active_effects.clone_from(&cell.effects);
        self.ensure_effect_memory_slots();
        for effect in &cell.effects {
            if effect.effect == EFFECT_GLISSANDO_CONTROL {
                self.glissando = effect.operand != 0;
            } else if effect.effect == EFFECT_VIBRATO_CONTROL {
                self.vibrato_waveform.fill(effect.operand);
            } else if effect.effect == EFFECT_TREMOLO_CONTROL {
                self.tremolo_waveform.fill(effect.operand);
            }
        }
        let has_effect = |id: u8| cell.effects.iter().any(|effect| effect.effect == id);
        self.note_delay = None;
        self.cell_has_note = cell.note != Note::Empty;
        self.cell_is_delayed = note_delay_ticks(cell) > 0;
        let ft2_delay = self.cell_is_delayed && !module.header.is_mod;
        // In FT2 a delayed note is played instead of being slid to.
        let tone_porta = !ft2_delay
            && (has_effect(EFFECT_TONE_PORTAMENTO) || has_effect(EFFECT_TONE_PORTAMENTO_VOLSLIDE));

        let keys_off_now = cell
            .effects
            .iter()
            .any(|effect| effect.effect == EFFECT_KEY_OFF && effect.operand == 0);
        let replayed_key = self
            .last_played_key
            .filter(|_| ft2_delay && cell.note == Note::Empty);
        let note = if keys_off_now {
            Note::Off
        } else {
            replayed_key.map_or(cell.note, Note::Key)
        };

        let sets_instrument = cell.instrument != DEFAULT_INSTRUMENT_NUMBER && note != Note::Off;
        let plays_note = matches!(note, Note::Key(_)) && !tone_porta;
        if sets_instrument {
            let key = match note {
                Note::Key(key) => Some(key),
                _ => self.key,
            };
            let instrument_index = instrument_index_for_number(cell.instrument)
                .filter(|index| instrument_plays(module, *index, key));
            if let Some(index) = instrument_index {
                // FT2 keeps the old instrument while sliding to a note.
                if module.header.is_mod || !tone_porta {
                    self.instrument = cell.instrument;
                    self.instrument_index = Some(index);
                }
            } else if module.header.is_mod || plays_note {
                // Like MilkyTracker, FT2 songs only cut the voice on a newly played
                // note, while ProTracker songs always do.
                self.instrument = DEFAULT_INSTRUMENT_NUMBER;
                self.instrument_index = None;
                self.played_sample_index = None;
                if module.header.is_mod {
                    self.base_volume = PLAYBACK_EMPTY_VOLUME;
                    self.volume = PLAYBACK_EMPTY_VOLUME;
                }
                self.stop_sample();
                return Ok(());
            }
        }

        let finetune = cell
            .effects
            .iter()
            .rfind(|effect| effect.effect == EFFECT_FINETUNE)
            .map(|effect| finetune_for_operand(effect.operand, module.header.is_mod));

        let mut offset_to_apply = None;
        for effect in &cell.effects {
            if effect.effect == EFFECT_SAMPLE_OFFSET {
                let mut op = effect.operand;
                if op == EFFECT_MEMORY_REUSE_OPERAND {
                    op = self.sample_offset_memory;
                } else {
                    self.sample_offset_memory = op;
                }
                offset_to_apply = Some(usize::from(op) * EFFECT_SAMPLE_OFFSET_FRAME_SCALE);
            }
        }

        match note {
            Note::Empty => {}
            Note::Off => self.key_off(module),
            Note::Key(note) => {
                if tone_porta {
                    self.target_period = period_for_note(
                        note,
                        self.relative_note,
                        self.finetune,
                        module.header.frequency_table,
                    );
                    self.last_played_key = self.key;
                    self.key = Some(note);
                } else {
                    self.trigger_key(module, note, offset_to_apply, finetune)?;
                }
            }
        }

        if sets_instrument {
            if module.header.is_mod && !plays_note {
                self.swap_sample(module);
            }
            self.apply_instrument_defaults(module, plays_note);
        }
        if has_effect(EFFECT_NOTE_DELAY) {
            self.restart_envelopes(module);
        }
        Ok(())
    }

    /// Releases the note. Without a volume envelope it falls silent, but the sample
    /// plays on, so a later volume or instrument number brings it back.
    pub(crate) fn key_off(&mut self, module: &Module) {
        let has_volume_envelope = self
            .envelope_instrument_index
            .and_then(|index| module.instruments.get(index))
            .is_some_and(|instrument| envelope_is_active(&instrument.volume_envelope));

        if !has_volume_envelope {
            self.base_volume = PLAYBACK_EMPTY_VOLUME;
            self.volume = PLAYBACK_EMPTY_VOLUME;
        }
        self.keyon = false;
        self.note = Note::Off;
    }

    pub(crate) fn restart_envelopes(&mut self, module: &Module) {
        self.keyon = true;
        self.fadeout_volume = PLAYBACK_DEFAULT_FADEOUT_VOLUME;
        self.volume_envelope_state.reset();
        self.panning_envelope_state.reset();
        // Only within an instrument does the place in the envelope mean the same.
        let goes_on = self.pitch_envelope_instrument == self.envelope_instrument_index
            && (self.envelope_instrument_index)
                .and_then(|index| module.instruments.get(index))
                .is_some_and(|instrument| envelope_goes_on(&instrument.pitch_envelope));
        if !goes_on {
            self.pitch_envelope_state.reset();
        }
        self.pitch_envelope_instrument = self.envelope_instrument_index;
        self.volume_envelope_val = PLAYBACK_ENVELOPE_DEFAULT_VOLUME;
        self.panning_envelope_val = PLAYBACK_ENVELOPE_DEFAULT_PANNING;
        self.auto_vibrato_state = AutoVibratoState::default();
    }

    /// Plays the last key's sample from the start at the current pitch and volume.
    pub(crate) fn retrigger_sample(&mut self, module: &Module) {
        let Some(key) = self.key else {
            return;
        };
        let sample_index = self
            .played_sample_index
            .filter(|index| *index < module.samples.len());
        if sample_index.is_none() {
            return;
        }

        self.note = Note::Key(key);
        self.active = true;
        self.sample_index = sample_index;
        self.sample_frame = PLAYBACK_EMPTY_SAMPLE_FRAME;
        self.sample_frame_fraction = PLAYBACK_EMPTY_SAMPLE_FRACTION;
        self.sample_backward = false;
        self.triggered = Some(None);
        self.retriggered = true;
        self.stopped = false;
    }

    /// ProTracker changes the sample under a playing note, keeping pitch and position.
    fn swap_sample(&mut self, module: &Module) {
        let sample_index = self
            .instrument_index
            .zip(self.key)
            .and_then(|(instrument, key)| mapped_sample(module, instrument, key));
        if let Some(index) = sample_index {
            self.played_sample_index = Some(index);
            if self.active {
                self.sample_index = Some(index);
            }
        }
    }

    /// An instrument number brings back the volume, panning and envelopes, with a
    /// new note or without. A note on its own keeps the ones it finds.
    fn apply_instrument_defaults(&mut self, module: &Module, plays_note: bool) {
        let Some(sample) = self
            .played_sample_index
            .and_then(|index| module.samples.get(index))
        else {
            return;
        };
        self.base_volume = sample.volume;
        self.volume = sample.volume;
        self.panning =
            panning_for_triggered_sample(module.header.frequency_table, self.channel, sample);
        self.is_surround = false;
        self.multi_retrig_counter = 0;
        self.restart_waves();
        if plays_note {
            self.envelope_instrument_index = self.instrument_index;
        }
        self.restart_envelopes(module);
    }

    /// Vibrato, tremolo and tremor start over with an instrument number, not
    /// with a note. Waveforms from 4 up go on instead.
    fn restart_waves(&mut self) {
        for (position, waveform) in self.vibrato_pos.iter_mut().zip(&self.vibrato_waveform) {
            if *waveform < 4 {
                *position = 0;
            }
        }
        for (position, waveform) in self.tremolo_pos.iter_mut().zip(&self.tremolo_waveform) {
            if *waveform < 4 {
                *position = 0;
            }
        }
        self.tremor_tick = 0;
        self.panbrello_pos = 0;
    }

    fn trigger_key(
        &mut self,
        module: &Module,
        note: u8,
        start_offset: Option<usize>,
        finetune: Option<i8>,
    ) -> PlaybackResult<()> {
        self.note = Note::Key(note);
        self.key = Some(note);
        self.last_played_key = Some(note);
        self.held_vibrato_period = None;
        self.panning_offset = 0;
        for envelope in [
            &mut self.volume_envelope_state,
            &mut self.panning_envelope_state,
            &mut self.pitch_envelope_state,
        ] {
            envelope.switched = None;
        }
        self.sample_backward = false;

        let sample_index = self
            .instrument_index
            .zip(note_sample_map_index(note))
            .and_then(|(instrument, index)| {
                module.instruments[instrument]
                    .note_sample_map
                    .get(index)
                    .copied()
            })
            .flatten();
        self.played_sample_index = sample_index;
        let (Some(instrument_index), Some(sample_index)) = (self.instrument_index, sample_index)
        else {
            self.stop_sample();
            return Ok(());
        };
        let Some(sample) = module.samples.get(sample_index) else {
            return Err(PlaybackError::MissingSample {
                channel: self.channel,
                instrument_index,
                sample_index,
            });
        };

        if let Some(filter) = &module.instruments[instrument_index].filter {
            self.filter.start_note(filter);
        }
        self.active = true;
        self.stopped = false;
        self.triggered = Some(start_offset);
        // The voice may start with the envelopes of the note before.
        self.retriggered = true;
        self.sample_index = Some(sample_index);
        self.relative_note = sample.relative_note;
        self.finetune = finetune.unwrap_or(sample.finetune);
        let period = period_for_note(
            note,
            self.relative_note,
            self.finetune,
            module.header.frequency_table,
        );
        self.base_period = period;
        self.period = period;

        if let Some(offset) = start_offset {
            self.sample_frame = offset;
            self.sample_frame_fraction = PLAYBACK_EMPTY_SAMPLE_FRACTION;
            if self.sample_frame >= sample.data.frame_count() {
                self.stop_sample();
            }
        } else {
            self.sample_frame = PLAYBACK_EMPTY_SAMPLE_FRAME;
            self.sample_frame_fraction = PLAYBACK_EMPTY_SAMPLE_FRACTION;
        }

        Ok(())
    }

    pub(crate) fn stop_sample(&mut self) {
        self.active = false;
        self.sample_index = None;
        self.sample_frame = PLAYBACK_EMPTY_SAMPLE_FRAME;
        self.stopped = true;
        self.sample_frame_fraction = PLAYBACK_EMPTY_SAMPLE_FRACTION;
    }
}

pub(crate) fn instrument_index_for_number(instrument: u8) -> Option<usize> {
    instrument
        .checked_sub(PLAYBACK_INSTRUMENT_NUMBER_BASE)
        .map(usize::from)
}

pub(crate) fn mapped_sample(module: &Module, instrument_index: usize, key: u8) -> Option<usize> {
    *module
        .instruments
        .get(instrument_index)?
        .note_sample_map
        .get(note_sample_map_index(key)?)?
}

/// Whether the instrument has a sample for `key`, or exists at all if nothing
/// was played yet.
fn instrument_plays(module: &Module, instrument_index: usize, key: Option<u8>) -> bool {
    match key {
        Some(key) => mapped_sample(module, instrument_index, key).is_some(),
        None => instrument_index < module.instruments.len(),
    }
}

fn note_sample_map_index(note: u8) -> Option<usize> {
    note.checked_sub(FIRST_XM_NOTE_VALUE).map(usize::from)
}

/// Tick on which the cell starts; 0 without a note delay.
pub(crate) fn note_delay_ticks(cell: &PatternCell) -> u16 {
    cell.effects
        .iter()
        .rfind(|effect| effect.effect == EFFECT_NOTE_DELAY)
        .map_or(0, |effect| u16::from(effect.operand))
}

/// Finetune set by `E5x`. ProTracker reads the nibble as signed, FT2 counts up from -128.
fn finetune_for_operand(operand: u8, is_mod: bool) -> i8 {
    let nibble = if is_mod {
        operand
    } else {
        operand.wrapping_sub(8)
    } & 0x0f;
    (nibble << 4) as i8
}

pub(crate) fn sample_period_for_note(note: u8, sample: &Sample, table: FrequencyTable) -> u32 {
    period_for_note(note, sample.relative_note, sample.finetune, table)
}

pub(crate) fn period_for_note(
    note: u8,
    relative_note: i8,
    finetune: i8,
    table: FrequencyTable,
) -> u32 {
    match table {
        FrequencyTable::Linear => linear_period_for_note(note, relative_note, finetune),
        FrequencyTable::Amiga => amiga_log_period_for_note(note, relative_note, finetune),
    }
}

fn linear_period_for_note(note: u8, relative_note: i8, finetune: i8) -> u32 {
    let note_val = i32::from(note) + i32::from(relative_note);
    let period = XM_LINEAR_PERIOD_BASE
        - ((note_val - 1) << XM_LINEAR_PERIOD_NOTE_SHIFT)
        - (i32::from(finetune) / XM_LINEAR_FINETUNE_DIVISOR);
    period.max(0) as u32
}

/// Songs on Amiga periods are spread like a MOD, unless the sample says where it is.
fn panning_for_triggered_sample(table: FrequencyTable, channel: u16, sample: &Sample) -> u8 {
    match table {
        FrequencyTable::Linear => sample.panning,
        FrequencyTable::Amiga if sample.panning != SAMPLE_DEFAULT_PANNING => sample.panning,
        FrequencyTable::Amiga => match channel & 3 {
            0 | 3 => AMIGA_PANNING_LEFT,
            1 | 2 => AMIGA_PANNING_RIGHT,
            _ => unreachable!(),
        },
    }
}

fn amiga_log_period_for_note(note: u8, relative_note: i8, finetune: i8) -> u32 {
    let note_val =
        (i32::from(note) + i32::from(relative_note)).clamp(AMIGA_NOTE_MIN, AMIGA_NOTE_MAX);
    let finetune =
        (i32::from(finetune) + AMIGA_FINETUNE_CENTER).clamp(AMIGA_FINETUNE_MIN, AMIGA_FINETUNE_MAX);
    let octave = (note_val - 1) / 12;
    let semitone = ((note_val - 1) % 12) << 3;
    let table_index = ((finetune >> AMIGA_FINETUNE_TABLE_SHIFT) + semitone) as usize;
    let v1 = AMIGA_LOG_PERIOD_TABLE[table_index];
    let v2 = AMIGA_LOG_PERIOD_TABLE[table_index + 1];
    let t = (finetune >> AMIGA_FINETUNE_TABLE_SHIFT) - AMIGA_LOG_PERIOD_INTERP_CENTER;
    let interpolated = v1 + (t * (v2 - v1)) / AMIGA_LOG_PERIOD_INTERP_DENOMINATOR;

    (interpolated >> octave).max(1) as u32
}
