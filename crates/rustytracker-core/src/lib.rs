//! Typed core model for RustyTracker.
//!
//! This crate intentionally starts with domain invariants only. File formats,
//! playback, and editing commands live in separate crates once their tests are
//! in place.

pub const DEFAULT_SONG_CHANNELS: u16 = 8;
pub const EDITOR_PATTERN_CHANNELS: u16 = 32;
pub const MIN_CHANNEL_COUNT: u16 = 1;
pub const DEFAULT_PATTERN_ROWS: u16 = 64;
pub const DEFAULT_EFFECT_SLOTS: u8 = 2;
pub const DEFAULT_BPM: u16 = 125;
pub const DEFAULT_TICK_SPEED: u16 = 6;
pub const DEFAULT_MAIN_VOLUME: u16 = 255;
pub const EMPTY_PATTERN_NUMBER: u8 = 0;
pub const MIN_ACTIVE_ORDERS: usize = 1;
pub const INSERT_AFTER_OFFSET: usize = 1;
pub const ORDER_SEQUENCE_STEP: u8 = 1;
pub const EMPTY_SAMPLE_LENGTH: u32 = 0;

pub const MAX_ORDERS: usize = 256;
pub const MAX_ACTIVE_ORDERS: usize = 255;
pub const MAX_PATTERNS: usize = 256;
pub const MAX_INSTRUMENTS: usize = 255;
pub const DEFAULT_INSTRUMENTS: usize = 128;
pub const SAMPLES_PER_INSTRUMENT: usize = 16;
pub const DEFAULT_SAMPLE_COUNT: usize = DEFAULT_INSTRUMENTS * SAMPLES_PER_INSTRUMENT;
pub const MAX_XM_NOTES: u8 = 96;
pub const NOTE_OFF_VALUE: u8 = 121;
pub const TITLE_TEXT_LEN: usize = 20;
pub const INSTRUMENT_NAME_LEN: usize = 22;
pub const SAMPLE_NAME_LEN: usize = 22;
pub const SAMPLE_DEFAULT_VOLUME: u8 = 0xff;
pub const SAMPLE_DEFAULT_PANNING: u8 = 0x80;
pub const SAMPLE_DEFAULT_FLAGS: u8 = 3;
pub const SAMPLE_DEFAULT_VOLUME_FADEOUT: u16 = 65_535;
pub const SAMPLE_DEFAULT_TYPE: u8 = 0;
pub const SAMPLE_DEFAULT_FINETUNE: i8 = 0;
pub const SAMPLE_DEFAULT_RELATIVE_NOTE: i8 = 0;
pub const NOTES_PER_OCTAVE: u8 = 12;
pub const FIRST_XM_NOTE_VALUE: u8 = 1;
pub const EMPTY_NOTE_VALUE: u8 = 0;
pub const DEFAULT_INSTRUMENT_NUMBER: u8 = 0;
pub const DEFAULT_NOTE_SAMPLE_INDEX: usize = 0;
pub const EMPTY_ENVELOPE_POINT_COUNT: u8 = 0;
pub const EMPTY_ENVELOPE_POINT_INDEX: u8 = 0;
pub const EMPTY_ENVELOPE_FLAGS: u8 = 0;
pub const EFFECT_NIBBLE_MASK: u8 = 0x0f;
pub const XM_EFFECT_EXTENDED: u8 = 0x0e;
pub const INTERNAL_EFFECT_NONZERO_ARPEGGIO: u8 = 0x20;
pub const INTERNAL_EFFECT_EXTENDED_BASE: u8 = 0x30;
pub const INTERNAL_EFFECT_EXTENDED_MAX: u8 = INTERNAL_EFFECT_EXTENDED_BASE + EFFECT_NIBBLE_MASK;
pub const INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE: u8 = 0x40;
/// `X0x` to `XFx`. FastTracker 2 has the slides `X1x` and `X2x`, other trackers more.
pub const INTERNAL_EFFECT_X_MIN: u8 = INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE;
pub const INTERNAL_EFFECT_X_MAX: u8 = INTERNAL_EFFECT_X_MIN + EFFECT_NIBBLE_MASK;
/// `X7x`, our own: turns envelopes of the note off and on like Impulse Tracker's `S7x`.
pub const INTERNAL_EFFECT_ENVELOPES: u8 = 0x47;
/// `X9x` as in OpenMPT: `X91` turns surround sound on, `X90` off.
pub const INTERNAL_EFFECT_SOUND_CONTROL: u8 = 0x49;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CoreError {
    InvalidChannelCount(u16),
    InvalidChannel { channel: u16, capacity: u16 },
    InvalidRow { row: u16, rows: u16 },
    InvalidEffectSlot { slot: u8, slots: u8 },
    InvalidNote { octave: u8, note: u8 },
    EmptyOrderList,
    TooManyOrders { requested: usize, maximum: usize },
    InvalidOrderIndex { index: usize, len: usize },
    InvalidInstrumentIndex { index: usize, len: usize },
    InvalidSampleIndex { index: usize, len: usize },
    InvalidSampleSlot { slot: usize, slots: usize },
    InvalidSampleLoop,
    InvalidSampleRange,
    InstrumentReferenceOverflow,
    ChannelAllocationOccupied { channel: u16 },
    PatternNumberOverflow,
}

pub type CoreResult<T> = Result<T, CoreError>;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FixedText<const CAPACITY: usize> {
    text: String,
}

impl<const CAPACITY: usize> FixedText<CAPACITY> {
    pub fn new(value: &str) -> Self {
        let mut text = String::new();

        for ch in value.chars() {
            if text.len() + ch.len_utf8() > CAPACITY {
                break;
            }
            text.push(ch);
        }

        Self { text }
    }

    pub fn as_str(&self) -> &str {
        &self.text
    }

    pub const fn capacity(&self) -> usize {
        CAPACITY
    }
}

impl<const CAPACITY: usize> Default for FixedText<CAPACITY> {
    fn default() -> Self {
        Self {
            text: String::new(),
        }
    }
}

pub type ModuleTitle = FixedText<TITLE_TEXT_LEN>;
pub type InstrumentName = FixedText<INSTRUMENT_NAME_LEN>;
pub type SampleName = FixedText<SAMPLE_NAME_LEN>;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FrequencyTable {
    Amiga,
    Linear,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NoteName {
    C = 0,
    CSharp = 1,
    D = 2,
    DSharp = 3,
    E = 4,
    F = 5,
    FSharp = 6,
    G = 7,
    GSharp = 8,
    A = 9,
    ASharp = 10,
    B = 11,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Note {
    Empty,
    Key(u8),
    Off,
}

impl Note {
    pub fn key(octave: u8, name: NoteName) -> CoreResult<Self> {
        let value = octave
            .saturating_mul(NOTES_PER_OCTAVE)
            .saturating_add(name as u8)
            .saturating_add(FIRST_XM_NOTE_VALUE);

        if (FIRST_XM_NOTE_VALUE..=MAX_XM_NOTES).contains(&value) {
            Ok(Self::Key(value))
        } else {
            Err(CoreError::InvalidNote {
                octave,
                note: name as u8,
            })
        }
    }

    pub fn raw(self) -> u8 {
        match self {
            Self::Empty => EMPTY_NOTE_VALUE,
            Self::Key(value) => value,
            Self::Off => NOTE_OFF_VALUE,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct EffectCommand {
    pub effect: u8,
    pub operand: u8,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PatternCell {
    pub note: Note,
    pub instrument: u8,
    pub effects: Vec<EffectCommand>,
}

impl Default for PatternCell {
    fn default() -> Self {
        Self {
            note: Note::Empty,
            instrument: DEFAULT_INSTRUMENT_NUMBER,
            effects: vec![EffectCommand::default(); DEFAULT_EFFECT_SLOTS as usize],
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Pattern {
    rows: u16,
    channels: u16,
    effect_slots: u8,
    cells: Vec<PatternCell>,
}

impl Pattern {
    pub fn empty_editor_pattern() -> Self {
        Self::new(
            DEFAULT_PATTERN_ROWS,
            EDITOR_PATTERN_CHANNELS,
            DEFAULT_EFFECT_SLOTS,
        )
    }

    pub fn new(rows: u16, channels: u16, effect_slots: u8) -> Self {
        let cell = PatternCell {
            effects: vec![EffectCommand::default(); effect_slots as usize],
            ..PatternCell::default()
        };
        let len = rows as usize * channels as usize;

        Self {
            rows,
            channels,
            effect_slots,
            cells: vec![cell; len],
        }
    }

    pub fn rows(&self) -> u16 {
        self.rows
    }

    pub fn channels(&self) -> u16 {
        self.channels
    }

    pub fn effect_slots(&self) -> u8 {
        self.effect_slots
    }

    pub fn cell(&self, channel: u16, row: u16) -> CoreResult<&PatternCell> {
        let index = self.index(channel, row)?;
        Ok(&self.cells[index])
    }

    pub fn set_cell(&mut self, channel: u16, row: u16, cell: PatternCell) -> CoreResult<()> {
        if cell.effects.len() != self.effect_slots as usize {
            return Err(CoreError::InvalidEffectSlot {
                slot: cell.effects.len() as u8,
                slots: self.effect_slots,
            });
        }

        let index = self.index(channel, row)?;
        self.cells[index] = cell;
        Ok(())
    }

    pub fn insert_channel(&mut self, index: u16) -> CoreResult<()> {
        let new_channels = self.channels + 1;
        if self.channels >= EDITOR_PATTERN_CHANNELS {
            return Err(CoreError::InvalidChannelCount(new_channels));
        }
        if index > self.channels {
            return Err(CoreError::InvalidChannel {
                channel: index,
                capacity: self.channels,
            });
        }

        let mut next = Vec::with_capacity(self.rows as usize * new_channels as usize);
        let slot_count = usize::from(self.effect_slots);
        let empty_cell = PatternCell {
            effects: vec![EffectCommand::default(); slot_count],
            ..PatternCell::default()
        };

        for row in 0..self.rows {
            for channel in 0..new_channels {
                if channel < index {
                    next.push(self.cell(channel, row)?.clone());
                } else if channel == index {
                    next.push(empty_cell.clone());
                } else {
                    next.push(self.cell(channel - 1, row)?.clone());
                }
            }
        }

        self.channels = new_channels;
        self.cells = next;
        Ok(())
    }

    pub fn remove_channel(&mut self, index: u16) -> CoreResult<()> {
        if self.channels <= MIN_CHANNEL_COUNT {
            return Err(CoreError::InvalidChannelCount(self.channels));
        }
        if index >= self.channels {
            return Err(CoreError::InvalidChannel {
                channel: index,
                capacity: self.channels,
            });
        }

        let old_channels = self.channels;
        let mut next = Vec::with_capacity(self.rows as usize * (old_channels - 1) as usize);

        for row in 0..self.rows {
            for channel in 0..old_channels {
                if channel == index {
                    continue;
                }
                next.push(self.cell(channel, row)?.clone());
            }
        }

        self.channels = old_channels - 1;
        self.cells = next;
        Ok(())
    }

    fn index(&self, channel: u16, row: u16) -> CoreResult<usize> {
        if channel >= self.channels {
            return Err(CoreError::InvalidChannel {
                channel,
                capacity: self.channels,
            });
        }

        if row >= self.rows {
            return Err(CoreError::InvalidRow {
                row,
                rows: self.rows,
            });
        }

        Ok(row as usize * self.channels as usize + channel as usize)
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OrderList {
    orders: Vec<u8>,
}

impl Default for OrderList {
    fn default() -> Self {
        Self {
            orders: vec![EMPTY_PATTERN_NUMBER],
        }
    }
}

impl OrderList {
    pub fn from_orders(orders: Vec<u8>) -> CoreResult<Self> {
        if orders.is_empty() {
            return Err(CoreError::EmptyOrderList);
        }

        if orders.len() > MAX_ACTIVE_ORDERS {
            return Err(CoreError::TooManyOrders {
                requested: orders.len(),
                maximum: MAX_ACTIVE_ORDERS,
            });
        }

        Ok(Self { orders })
    }

    pub fn len(&self) -> usize {
        self.orders.len()
    }

    pub fn is_empty(&self) -> bool {
        self.orders.is_empty()
    }

    pub fn as_slice(&self) -> &[u8] {
        &self.orders
    }

    pub fn set_len_clamped(&mut self, requested: usize) {
        let target = requested.clamp(MIN_ACTIVE_ORDERS, MAX_ACTIVE_ORDERS);
        self.orders.resize(target, EMPTY_PATTERN_NUMBER);
    }

    pub fn insert_duplicate_after(&mut self, index: usize) -> CoreResult<()> {
        let pattern = *self.orders.get(index).ok_or(CoreError::InvalidOrderIndex {
            index,
            len: self.orders.len(),
        })?;
        self.insert_after(index, pattern)
    }

    pub fn sequence_after(&mut self, index: usize) -> CoreResult<u8> {
        if index >= self.orders.len() {
            return Err(CoreError::InvalidOrderIndex {
                index,
                len: self.orders.len(),
            });
        }

        let highest = self
            .orders
            .iter()
            .copied()
            .max()
            .unwrap_or(EMPTY_PATTERN_NUMBER);
        let next = highest
            .checked_add(ORDER_SEQUENCE_STEP)
            .ok_or(CoreError::PatternNumberOverflow)?;
        self.insert_after(index, next)?;
        Ok(next)
    }

    pub fn delete(&mut self, index: usize) -> CoreResult<()> {
        if index >= self.orders.len() {
            return Err(CoreError::InvalidOrderIndex {
                index,
                len: self.orders.len(),
            });
        }

        if self.orders.len() > MIN_ACTIVE_ORDERS {
            self.orders.remove(index);
        }

        Ok(())
    }

    fn insert_after(&mut self, index: usize, pattern: u8) -> CoreResult<()> {
        if self.orders.len() >= MAX_ACTIVE_ORDERS {
            return Err(CoreError::TooManyOrders {
                requested: self.orders.len() + INSERT_AFTER_OFFSET,
                maximum: MAX_ACTIVE_ORDERS,
            });
        }

        if index >= self.orders.len() {
            return Err(CoreError::InvalidOrderIndex {
                index,
                len: self.orders.len(),
            });
        }

        self.orders.insert(index + INSERT_AFTER_OFFSET, pattern);
        Ok(())
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Envelope {
    pub points: Vec<EnvelopePoint>,
    pub point_count: u8,
    pub sustain_point: u8,
    pub loop_start_point: u8,
    pub loop_end_point: u8,
    pub flags: u8,
}

impl Default for Envelope {
    fn default() -> Self {
        Self {
            points: Vec::new(),
            point_count: EMPTY_ENVELOPE_POINT_COUNT,
            sustain_point: EMPTY_ENVELOPE_POINT_INDEX,
            loop_start_point: EMPTY_ENVELOPE_POINT_INDEX,
            loop_end_point: EMPTY_ENVELOPE_POINT_INDEX,
            flags: EMPTY_ENVELOPE_FLAGS,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct EnvelopePoint {
    pub frame: u16,
    pub value: u16,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Vibrato {
    pub waveform: u8,
    pub sweep: u8,
    pub depth: u8,
    pub rate: u8,
}

/// In the flags of a pitch envelope: a new note does not start it over.
pub const ENVELOPE_CARRY_FLAG: u8 = 0x08;

/// The low-pass filter of an instrument from Impulse Tracker. An XM has none.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Filter {
    /// What a note sets, up to 127, or `None` to keep what the channel has.
    pub cutoff: Option<u8>,
    pub resonance: Option<u8>,
    /// The pitch envelope moves the cutoff instead of the pitch.
    pub has_envelope: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum SampleLoopKind {
    #[default]
    None,
    Forward,
    PingPong,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Instrument {
    pub name: InstrumentName,
    pub sample_slots: Vec<Option<usize>>,
    pub note_sample_map: Vec<Option<usize>>,
    pub volume_envelope: Envelope,
    pub panning_envelope: Envelope,
    pub vibrato: Vibrato,
    pub volume_fadeout: u16,
    /// Bends the pitch, or moves the cutoff of `filter`. 128 is the middle, and
    /// 8 are a semitone. With `ENVELOPE_CARRY_FLAG` it goes on from note to
    /// note. An XM has no such envelope.
    pub pitch_envelope: Envelope,
    pub filter: Option<Filter>,
}

impl Instrument {
    pub fn empty_without_instrument_samples() -> Self {
        Self {
            name: InstrumentName::default(),
            sample_slots: vec![None; SAMPLES_PER_INSTRUMENT],
            note_sample_map: vec![None; MAX_XM_NOTES as usize],
            volume_envelope: Envelope::default(),
            panning_envelope: Envelope::default(),
            vibrato: Vibrato::default(),
            volume_fadeout: SAMPLE_DEFAULT_VOLUME_FADEOUT,
            pitch_envelope: Envelope::default(),
            filter: None,
        }
    }

    pub fn empty(index: usize) -> Self {
        let first_sample = index * SAMPLES_PER_INSTRUMENT;
        let sample_slots = (0..SAMPLES_PER_INSTRUMENT)
            .map(|offset| Some(first_sample + offset))
            .collect();

        Self {
            name: InstrumentName::default(),
            sample_slots,
            note_sample_map: vec![Some(first_sample); MAX_XM_NOTES as usize],
            volume_envelope: Envelope::default(),
            panning_envelope: Envelope::default(),
            vibrato: Vibrato::default(),
            volume_fadeout: SAMPLE_DEFAULT_VOLUME_FADEOUT,
            pitch_envelope: Envelope::default(),
            filter: None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub enum SampleData {
    #[default]
    Empty,
    Pcm8(std::sync::Arc<Vec<i8>>),
    Pcm16(std::sync::Arc<Vec<i16>>),
}

impl SampleData {
    pub fn pcm8(v: Vec<i8>) -> Self {
        Self::Pcm8(std::sync::Arc::new(v))
    }

    pub fn pcm16(v: Vec<i16>) -> Self {
        Self::Pcm16(std::sync::Arc::new(v))
    }

    pub fn frame_count(&self) -> usize {
        match self {
            Self::Empty => 0,
            Self::Pcm8(values) => values.len(),
            Self::Pcm16(values) => values.len(),
        }
    }

    pub fn crop(&self, start: usize, end: usize) -> Self {
        match self {
            Self::Empty => Self::Empty,
            Self::Pcm8(values) => Self::pcm8(values[start..end].to_vec()),
            Self::Pcm16(values) => Self::pcm16(values[start..end].to_vec()),
        }
    }

    pub fn reverse(&self) -> Self {
        match self {
            Self::Empty => Self::Empty,
            Self::Pcm8(values) => {
                let mut v = (**values).clone();
                v.reverse();
                Self::pcm8(v)
            }
            Self::Pcm16(values) => {
                let mut v = (**values).clone();
                v.reverse();
                Self::pcm16(v)
            }
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Sample {
    pub name: SampleName,
    pub length: u32,
    pub loop_start: u32,
    pub loop_length: u32,
    pub loop_kind: SampleLoopKind,
    pub volume: u8,
    pub panning: u8,
    pub flags: u8,
    pub volume_fadeout: u16,
    pub sample_type: u8,
    pub finetune: i8,
    pub relative_note: i8,
    pub data: SampleData,
}

impl Default for Sample {
    fn default() -> Self {
        Self {
            name: SampleName::default(),
            length: EMPTY_SAMPLE_LENGTH,
            loop_start: EMPTY_SAMPLE_LENGTH,
            loop_length: EMPTY_SAMPLE_LENGTH,
            loop_kind: SampleLoopKind::default(),
            volume: SAMPLE_DEFAULT_VOLUME,
            panning: SAMPLE_DEFAULT_PANNING,
            flags: SAMPLE_DEFAULT_FLAGS,
            volume_fadeout: SAMPLE_DEFAULT_VOLUME_FADEOUT,
            sample_type: SAMPLE_DEFAULT_TYPE,
            finetune: SAMPLE_DEFAULT_FINETUNE,
            relative_note: SAMPLE_DEFAULT_RELATIVE_NOTE,
            data: SampleData::Empty,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ModuleHeader {
    pub title: ModuleTitle,
    pub channel_count: u16,
    pub frequency_table: FrequencyTable,
    pub bpm: u16,
    pub tick_speed: u16,
    pub main_volume: u16,
    pub restart_position: u16,
    pub is_mod: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Module {
    pub header: ModuleHeader,
    pub orders: Vec<u8>,
    pub patterns: Vec<Pattern>,
    pub instruments: Vec<Instrument>,
    pub samples: Vec<Sample>,
}

impl Module {
    pub fn empty() -> Self {
        Self::empty_with_channels(DEFAULT_SONG_CHANNELS)
            .expect("default channel count must be valid")
    }

    pub fn empty_with_channels(channel_count: u16) -> CoreResult<Self> {
        if !(MIN_CHANNEL_COUNT..=EDITOR_PATTERN_CHANNELS).contains(&channel_count) {
            return Err(CoreError::InvalidChannelCount(channel_count));
        }

        Ok(Self {
            header: ModuleHeader {
                title: ModuleTitle::default(),
                channel_count,
                frequency_table: FrequencyTable::Linear,
                bpm: DEFAULT_BPM,
                tick_speed: DEFAULT_TICK_SPEED,
                main_volume: DEFAULT_MAIN_VOLUME,
                restart_position: EMPTY_PATTERN_NUMBER as u16,
                is_mod: false,
            },
            orders: vec![EMPTY_PATTERN_NUMBER],
            patterns: vec![Pattern::empty_editor_pattern()],
            instruments: (0..DEFAULT_INSTRUMENTS).map(Instrument::empty).collect(),
            samples: vec![Sample::default(); DEFAULT_SAMPLE_COUNT],
        })
    }
}

pub mod validation;
