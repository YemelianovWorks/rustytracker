use crate::{FILE_CHANNELS, PAN_CENTER, PAN_NIBBLE_SCALE, ROWS};
use rustytracker_core::{
    EffectCommand, Instrument, Module, Note, Pattern, PatternCell, Sample, DEFAULT_EFFECT_SLOTS,
    DEFAULT_INSTRUMENTS, EDITOR_PATTERN_CHANNELS, MAX_XM_NOTES, NOTES_PER_OCTAVE,
    SAMPLES_PER_INSTRUMENT, SAMPLE_DEFAULT_PANNING,
};
use std::collections::HashMap;

/// Higher speeds would set the tempo in an XM.
pub(crate) const MAX_SPEED: u8 = 0x1f;
const MAX_VOLUME: u8 = 64;
const NOTE_CUT: u8 = 254;
const LOW: u8 = 0x0f;
const SURROUND: u8 = 0xa4;

const PORTAMENTO_UP: u8 = 0x01;
const PORTAMENTO_DOWN: u8 = 0x02;
const TONE_PORTAMENTO: u8 = 0x03;
const VIBRATO: u8 = 0x04;
const TONE_PORTAMENTO_VOLUME_SLIDE: u8 = 0x05;
const VIBRATO_VOLUME_SLIDE: u8 = 0x06;
const TREMOLO: u8 = 0x07;
const PANNING: u8 = 0x08;
const SAMPLE_OFFSET: u8 = 0x09;
const VOLUME_SLIDE: u8 = 0x0a;
const POSITION_JUMP: u8 = 0x0b;
const VOLUME: u8 = 0x0c;
const PATTERN_BREAK: u8 = 0x0d;
const SPEED_OR_TEMPO: u8 = 0x0f;
const GLOBAL_VOLUME: u8 = 0x10;
const GLOBAL_VOLUME_SLIDE: u8 = 0x11;
const MULTI_RETRIG: u8 = 0x1b;
const TREMOR: u8 = 0x1d;
const ARPEGGIO: u8 = 0x20;
const FINE_PORTAMENTO_UP: u8 = 0x31;
const FINE_PORTAMENTO_DOWN: u8 = 0x32;
const GLISSANDO: u8 = 0x33;
const VIBRATO_WAVE: u8 = 0x34;
const FINETUNE: u8 = 0x35;
const PATTERN_LOOP: u8 = 0x36;
const TREMOLO_WAVE: u8 = 0x37;
const FINE_VOLUME_UP: u8 = 0x3a;
const FINE_VOLUME_DOWN: u8 = 0x3b;
const CUT_NOTE: u8 = 0x3c;
const DELAY_NOTE: u8 = 0x3d;
const PATTERN_DELAY: u8 = 0x3e;
const EXTRA_FINE_PORTAMENTO_UP: u8 = 0x41;
const EXTRA_FINE_PORTAMENTO_DOWN: u8 = 0x42;

const NONE: EffectCommand = EffectCommand {
    effect: 0,
    operand: 0,
};

/// A cell as the file has it. Effects count from A = 1.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub(crate) struct RawCell {
    pub(crate) note: Option<u8>,
    pub(crate) instrument: u8,
    pub(crate) volume: Option<u8>,
    pub(crate) effect: u8,
    pub(crate) operand: u8,
}

pub(crate) struct Converter {
    /// The channels of the file to keep, and where each of them is heard.
    pub(crate) channels: Vec<usize>,
    pub(crate) pans: Vec<u8>,
    pub(crate) order_map: Vec<u8>,
    /// Ticks per row at the place that is being converted.
    pub(crate) speed: u8,
    /// Volume slides also work on the first tick of a row.
    pub(crate) fast_slides: bool,
    pub(crate) instruments: Vec<Instrument>,
    pub(crate) samples: Vec<Sample>,
    pub(crate) next_instrument: usize,
    /// Instruments added to be heard at another panning or some octaves up.
    pub(crate) copies: HashMap<(u8, u8, u8), u8>,
}

/// What a channel remembers from row to row.
#[derive(Clone)]
struct ChannelMemory {
    operand: u8,
    pan: u8,
    has_played: bool,
    /// A tone portamento has given it somewhere to slide to.
    has_target: bool,
}

impl Converter {
    /// Converts the patterns in the order they are played, since an effect
    /// without a value repeats an earlier one.
    pub(crate) fn patterns(&mut self, cells: &[Vec<RawCell>], orders: &[u8]) -> Vec<Pattern> {
        self.set_sample_pans(cells);
        let channels = self.channels.len();
        let empty = Pattern::new(ROWS as u16, channels as u16, DEFAULT_EFFECT_SLOTS);
        let mut patterns = vec![empty; cells.len().max(1)];
        let start = |&pan: &u8| ChannelMemory {
            operand: 0,
            pan,
            has_played: false,
            has_target: false,
        };
        let mut memory = self.pans.iter().map(start).collect::<Vec<_>>();
        let mut is_done = vec![false; cells.len()];
        let unplayed = 0..cells.len();
        for index in orders
            .iter()
            .map(|&order| usize::from(order))
            .chain(unplayed)
        {
            if is_done.get(index) != Some(&false) {
                continue;
            }
            is_done[index] = true;
            for row in 0..ROWS {
                let row_cells = &cells[index][row * FILE_CHANNELS..][..FILE_CHANNELS];
                let mut used = self.channels.iter().map(|&channel| row_cells[channel]);
                let speed = used.rfind(|cell| cell.effect == 1 && cell.operand != 0);
                self.speed = speed.map_or(self.speed, |cell| cell.operand);
                for channel in 0..channels {
                    let raw = cells[index][row * FILE_CHANNELS + self.channels[channel]];
                    let cell = self.cell(raw, &mut memory[channel]);
                    patterns[index]
                        .set_cell(channel as u16, row as u16, cell)
                        .expect("the cell is in the pattern");
                }
            }
            leave_loops(&mut patterns[index]);
        }
        patterns
    }

    /// Gives every sample the panning it is played at most often. Notes that
    /// need another one get it from the cell.
    fn set_sample_pans(&mut self, cells: &[Vec<RawCell>]) {
        let mut counts = HashMap::<(usize, u8), usize>::new();
        for pattern in cells {
            for (index, cell) in pattern.iter().enumerate() {
                let channel = self
                    .channels
                    .iter()
                    .position(|&c| c == index % FILE_CHANNELS);
                if let Some(channel) = channel.filter(|_| cell.instrument != 0) {
                    let key = (usize::from(cell.instrument) - 1, self.pans[channel]);
                    *counts.entry(key).or_default() += 1;
                }
            }
        }
        for index in 0..self.next_instrument {
            let pans = counts
                .iter()
                .filter(|((instrument, _), _)| *instrument == index);
            if let Some(((_, pan), _)) = pans.max_by_key(|((_, pan), count)| (**count, *pan)) {
                self.samples[index * SAMPLES_PER_INSTRUMENT].panning = *pan;
            }
        }
    }

    fn cell(&mut self, raw: RawCell, memory: &mut ChannelMemory) -> PatternCell {
        let mut instrument = raw.instrument;
        let mut effects = [
            NONE,
            self.effect(raw.effect, raw.operand, &mut memory.operand),
        ];
        let mut octaves_up = 0;
        let note = match raw.note {
            Some(note) if note < NOTE_CUT => {
                let (note, above) = convert_note(note);
                octaves_up = above;
                note
            }
            Some(NOTE_CUT) => {
                effects[0] = command(VOLUME, 0);
                Note::Empty
            }
            _ => Note::Empty,
        };
        match raw.volume {
            Some(volume @ 0..=MAX_VOLUME) if effects[0] == NONE => {
                effects[0] = command(VOLUME, volume_255(volume));
            }
            // Written by newer trackers.
            Some(panning @ 128..=192) if effects[0] == NONE => {
                effects[0] = command(PANNING, off_center(volume_255(panning - 128)));
            }
            _ => {}
        }
        // The largest slides start with the row in any song.
        let is_fast = self.fast_slides || matches!(effects[1].operand, 0x0f | 0xf0);
        if is_fast && effects[0] == NONE && effects[1].effect == VOLUME_SLIDE {
            effects[0] = match (effects[1].operand >> 4, effects[1].operand & LOW) {
                (0, down) => command(FINE_VOLUME_DOWN, down),
                (up, _) => command(FINE_VOLUME_UP, up),
            };
        }

        let is_slide = matches!(
            effects[1].effect,
            TONE_PORTAMENTO | TONE_PORTAMENTO_VOLUME_SLIDE
        );
        if note != Note::Empty {
            memory.has_target = is_slide && memory.has_played;
        } else if is_slide && !memory.has_target {
            // An XM would slide to where an earlier one went.
            effects[1] = match effects[1] {
                EffectCommand {
                    effect: TONE_PORTAMENTO_VOLUME_SLIDE,
                    operand,
                } if operand != 0 => command(VOLUME_SLIDE, operand),
                _ => NONE,
            };
        }
        if is_slide && memory.has_played && effects[0].effect == VOLUME {
            // The note goes on, so the number would only change its panning.
            instrument = 0;
        }
        memory.has_played |= note != Note::Empty && instrument != 0;

        let sets_pan = effects.iter().find(|effect| effect.effect == PANNING);
        let mut pan = None;
        if let Some(effect) = sets_pan {
            memory.pan = effect.operand;
        } else if let Some(sample) = self.sample(instrument) {
            // An instrument brings its panning along, which this channel may not have.
            if sample.panning != memory.pan {
                // The volume column has 16 places, the center among them.
                let nibble = (0..=LOW).find(|&nibble| self::pan(nibble) == memory.pan);
                if let Some(nibble) = nibble.filter(|_| effects[0] == NONE) {
                    let place = match nibble {
                        LOW => u8::MAX,
                        _ => nibble * PAN_NIBBLE_SCALE,
                    };
                    effects[0] = command(PANNING, place);
                } else if effects[1] == NONE {
                    effects[1] = command(PANNING, memory.pan);
                } else {
                    pan = Some(memory.pan);
                }
            }
        }
        if let Some(sample) = self.sample(instrument) {
            let pan = pan.unwrap_or(sample.panning);
            if octaves_up > 0 || pan != sample.panning {
                instrument = self.copy(instrument, pan, octaves_up);
            }
        }
        PatternCell {
            note,
            instrument,
            effects: effects.to_vec(),
        }
    }

    fn sample(&self, instrument: u8) -> Option<&Sample> {
        let index = usize::from(instrument).checked_sub(1)?;
        let sample = self.samples.get(index * SAMPLES_PER_INSTRUMENT)?;
        (sample.length > 0).then_some(sample)
    }

    /// The same instrument heard elsewhere, or itself if there is no room.
    fn copy(&mut self, instrument: u8, pan: u8, octaves_up: u8) -> u8 {
        let key = (instrument, pan, octaves_up);
        if let Some(&copy) = self.copies.get(&key) {
            return copy;
        }
        if self.next_instrument >= DEFAULT_INSTRUMENTS {
            return instrument;
        }
        let (from, to) = (usize::from(instrument) - 1, self.next_instrument);
        self.instruments[to].name = self.instruments[from].name.clone();
        let mut sample = self.samples[from * SAMPLES_PER_INSTRUMENT].clone();
        sample.panning = pan;
        sample.relative_note = sample
            .relative_note
            .saturating_add((octaves_up * NOTES_PER_OCTAVE) as i8);
        self.samples[to * SAMPLES_PER_INSTRUMENT] = sample;
        self.next_instrument += 1;
        let copy = self.next_instrument as u8;
        self.copies.insert(key, copy);
        copy
    }

    fn effect(&self, effect: u8, operand: u8, memory: &mut u8) -> EffectCommand {
        // These share one memory in Scream Tracker.
        let operand = if matches!(effect, 4..=6 | 9..=12 | 17..=19) {
            if operand != 0 {
                *memory = operand;
            }
            *memory
        } else {
            operand
        };
        let (high, low) = (operand >> 4, operand & LOW);
        match effect {
            // A: speed
            1 if operand != 0 => command(SPEED_OR_TEMPO, operand.min(MAX_SPEED)),
            // B: jump
            2 => {
                let target = self.order_map.get(usize::from(operand));
                command(POSITION_JUMP, target.copied().unwrap_or_default())
            }
            // C: break
            3 => command(PATTERN_BREAK, operand),
            // D: volume slide
            4 => match (high, low) {
                (0, 0) => NONE,
                (up, 0) => command(VOLUME_SLIDE, up << 4),
                (0, down) => command(VOLUME_SLIDE, down),
                (up, LOW) => command(FINE_VOLUME_UP, up),
                (LOW, down) => command(FINE_VOLUME_DOWN, down),
                (_, down) => command(VOLUME_SLIDE, down),
            },
            // E, F: portamento
            5 => match high {
                0xf => command(FINE_PORTAMENTO_DOWN, low),
                0xe => command(EXTRA_FINE_PORTAMENTO_DOWN, low),
                _ => command(PORTAMENTO_DOWN, operand),
            },
            6 => match high {
                0xf => command(FINE_PORTAMENTO_UP, low),
                0xe => command(EXTRA_FINE_PORTAMENTO_UP, low),
                _ => command(PORTAMENTO_UP, operand),
            },
            // G: tone portamento
            7 => command(TONE_PORTAMENTO, operand),
            // H: vibrato
            8 => command(VIBRATO, operand),
            // I: tremor
            9 => command(TREMOR, operand),
            // J: arpeggio
            // An XM counts its ticks backwards, which mostly swaps the notes.
            10 if operand != 0 && self.speed % 3 == 0 => command(ARPEGGIO, low << 4 | high),
            10 if operand != 0 => command(ARPEGGIO, operand),
            // K, L: vibrato or tone portamento with a volume slide
            11 => command(VIBRATO_VOLUME_SLIDE, plain_slide(high, low)),
            12 => command(TONE_PORTAMENTO_VOLUME_SLIDE, plain_slide(high, low)),
            // O: sample offset
            15 => command(SAMPLE_OFFSET, operand),
            // Q: retrigger
            17 => command(MULTI_RETRIG, operand),
            // R: tremolo
            18 => command(TREMOLO, operand),
            // S: everything else
            19 => match high {
                0x1 => command(GLISSANDO, low),
                0x2 => command(FINETUNE, low),
                0x3 => command(VIBRATO_WAVE, low),
                0x4 => command(TREMOLO_WAVE, low),
                0x8 => command(PANNING, pan(low)),
                0xb => command(PATTERN_LOOP, low),
                0xc if low != 0 => command(CUT_NOTE, low),
                0xd => command(DELAY_NOTE, low),
                0xe => command(PATTERN_DELAY, low),
                _ => NONE,
            },
            // T: tempo
            20 if operand > MAX_SPEED => command(SPEED_OR_TEMPO, operand),
            // U: fine vibrato, a quarter as deep
            21 => command(VIBRATO, high << 4 | low.div_ceil(4)),
            // V, W: global volume
            22 => command(GLOBAL_VOLUME, volume_255(operand)),
            23 => command(GLOBAL_VOLUME_SLIDE, operand),
            // X: panning, up to 80
            24 if operand <= 0x80 => command(PANNING, off_center(operand.saturating_mul(2))),
            // Surround sound is heard on both sides.
            24 if operand == SURROUND => command(PANNING, PAN_CENTER),
            _ => NONE,
        }
    }
}

/// After a loop, an XM starts the next pattern at the row the loop started at.
/// A break in the last row prevents that.
fn leave_loops(pattern: &mut Pattern) {
    let last = pattern.rows() - 1;
    let effects = |row: u16| -> Vec<EffectCommand> {
        let cells = (0..pattern.channels()).filter_map(|channel| pattern.cell(channel, row).ok());
        cells.map(|cell| cell.effects[1]).collect()
    };
    let loops = (1..last).any(|row| effects(row).contains(&command(PATTERN_LOOP, 0)));
    let is_flow = |effect: &EffectCommand| {
        matches!(effect.effect, PATTERN_LOOP | PATTERN_BREAK | POSITION_JUMP)
    };
    if !loops || effects(last).iter().any(is_flow) {
        return;
    }
    if let Some(channel) = effects(last).iter().position(|effect| *effect == NONE) {
        let channel = channel as u16;
        let mut cell = pattern
            .cell(channel, last)
            .expect("the channel exists")
            .clone();
        cell.effects[1] = command(PATTERN_BREAK, 0);
        pattern
            .set_cell(channel, last, cell)
            .expect("the channel exists");
    }
}

/// Fine slides do not work together with other effects.
fn plain_slide(high: u8, low: u8) -> u8 {
    match (high, low) {
        (up, 0) => up << 4,
        (0, down) => down,
        (_, LOW) | (LOW, _) => 0,
        (_, down) => down,
    }
}

fn command(effect: u8, operand: u8) -> EffectCommand {
    EffectCommand { effect, operand }
}

/// The panning for one of 16 places.
pub(crate) fn pan(nibble: u8) -> u8 {
    // An XM reads the last place as the edge.
    match nibble {
        LOW => u8::MAX,
        _ => off_center(nibble * PAN_NIBBLE_SCALE),
    }
}

/// The very center would mean the panning of a MOD channel.
fn off_center(pan: u8) -> u8 {
    if pan == SAMPLE_DEFAULT_PANNING {
        PAN_CENTER
    } else {
        pan
    }
}

/// The note, and how many octaves it is above those an XM has.
fn convert_note(note: u8) -> (Note, u8) {
    let (octave, key) = (note >> 4, note & LOW);
    if key >= NOTES_PER_OCTAVE {
        return (Note::Empty, 0);
    }
    let highest = MAX_XM_NOTES / NOTES_PER_OCTAVE - 1;
    let note = octave.min(highest) * NOTES_PER_OCTAVE + key + 1;
    (Note::Key(note), octave.saturating_sub(highest).min(2))
}

/// From 64 steps to 255, so that XM files keep it exactly.
pub(crate) fn volume_255(volume: u8) -> u8 {
    let volume = u32::from(volume.min(MAX_VOLUME));
    ((volume * 261_120 + 65_535) >> 16) as u8
}

/// An XM always starts at full volume, so a song that does not says so in its
/// first row, in a channel of its own if the others are taken.
pub(crate) fn set_global_volume(module: &mut Module, volume: u8) {
    if volume >= MAX_VOLUME {
        return;
    }
    let first = usize::from(module.orders[0]);
    let channels = module.header.channel_count;
    let cell = |channel| module.patterns[first].cell(channel, 0).ok();
    let sets_volume = |channel| cell(channel).is_some_and(|c| c.effects[1].effect == GLOBAL_VOLUME);
    if (0..channels).any(sets_volume) {
        return;
    }
    let is_free = |channel: &u16| cell(*channel).is_some_and(|cell| cell.effects[1] == NONE);
    let free = (0..channels).find(is_free);
    let channel = match free {
        Some(channel) => channel,
        None if channels < EDITOR_PATTERN_CHANNELS => {
            for pattern in &mut module.patterns {
                pattern
                    .insert_channel(channels)
                    .expect("there is room for a channel");
            }
            module.header.channel_count += 1;
            channels
        }
        None => {
            module.header.main_volume = volume_255(volume).into();
            return;
        }
    };
    let pattern = &mut module.patterns[first];
    let mut cell = pattern
        .cell(channel, 0)
        .expect("the channel exists")
        .clone();
    cell.effects[1] = command(GLOBAL_VOLUME, volume_255(volume));
    pattern
        .set_cell(channel, 0, cell)
        .expect("the channel exists");
}
