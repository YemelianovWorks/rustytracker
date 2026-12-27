//! Rewrites the patterns with the effects and the 32 channels of an XM. Notes
//! that go on under the next one of their channel stay in a channel of their
//! own, so notes of one channel can move between several.

use super::instruments::{key_for_note, Banks, Voice};
use super::macros::FilterChange;
use super::{
    place_to_pan, Cell, NewNote, Song, FILE_CHANNELS, MACRO, MIDDLE_C, NOTES, SMOOTH_MACRO,
};
use crate::effects::*;
use crate::orders::playable_orders;
use rustytracker_core::{
    EffectCommand, Filter, FrequencyTable, Module, ModuleHeader, ModuleTitle, Note, Pattern,
    PatternCell, DEFAULT_BPM, DEFAULT_EFFECT_SLOTS, DEFAULT_MAIN_VOLUME, DEFAULT_TICK_SPEED,
    EDITOR_PATTERN_CHANNELS, MAX_PATTERNS,
};
use std::collections::HashMap;

const CHANNELS: usize = EDITOR_PATTERN_CHANNELS as usize;
const MIN_TEMPO: u8 = 32;
const NOTE_CUT: u8 = 254;
const FOREVER: u64 = u64::MAX;
/// The end of the 1024 steps a released note fades out in.
const FULL_FADE: u64 = 1024;

const SPEED: u8 = 1;
const JUMP: u8 = 2;
const BREAK: u8 = 3;
const SPECIAL: u8 = 19;
const TEMPO: u8 = 20;

/// The effects of a cell while it is made: the two of an XM, one that has no place
/// there, and what the note before does. Only songs that need them keep the last two.
const SLOTS: usize = 4;
const EXTRA: usize = 2;
const KEEP: usize = 3;

type Row = Vec<PatternCell>;

/// A note that is heard.
#[derive(Clone, Copy)]
struct Sounding {
    voice: Voice,
    /// Where in the XM.
    channel: usize,
    new_note: NewNote,
    is_released: bool,
}

/// A channel of the song.
#[derive(Clone)]
struct Track {
    /// Where its next note goes, if nothing sounds there.
    home: Option<usize>,
    sounding: Option<Sounding>,
    /// Older notes that go on.
    tails: Vec<Sounding>,
    instrument: u8,
    volume: u8,
    channel_volume: u8,
    pan: u8,
    /// The panning the XM has there.
    heard_pan: u8,
    is_surround: bool,
    /// Whether the XM has surround sound there.
    heard_surround: bool,
    memory: Memory,
    filter: ChannelFilter,
    /// Which message `Z00` to `Z7F` send.
    macro_choice: u8,
}

/// The filter of a channel: what it lets through, and its resonance.
#[derive(Clone, Copy, PartialEq, Eq)]
struct ChannelFilter {
    cutoff: u8,
    resonance: u8,
}

impl Default for ChannelFilter {
    fn default() -> Self {
        Self {
            cutoff: 127,
            resonance: 0,
        }
    }
}

impl ChannelFilter {
    fn start_note(&mut self, own: Filter) {
        self.cutoff = own.cutoff.unwrap_or(self.cutoff);
        self.resonance = own.resonance.unwrap_or(self.resonance);
    }
}

/// The last values of effects, for those that have none.
#[derive(Clone, Default)]
struct Memory {
    volume_slide: u8,
    slide: u8,
    tone_slide: u8,
    vibrato: u8,
    tremor: u8,
    arpeggio: u8,
    channel_slide: u8,
    offset: u8,
    pan_slide: u8,
    retrigger: u8,
    tremolo: u8,
    panbrello: u8,
    special: u8,
    global_slide: u8,
    tempo: u8,
}

/// What a row of a pattern does to the whole song.
#[derive(Clone)]
struct State {
    tracks: Vec<Track>,
    /// The filter each channel of the XM is left with.
    filters: [ChannelFilter; CHANNELS],
    /// When each channel of the XM falls silent.
    ends: [u64; CHANNELS],
    speed: u8,
    tempo: u8,
    global_volume: u8,
    now: u64,
}

/// A pattern of the song, with the channel and the volume of its channels before.
type Key = (usize, Vec<(Option<usize>, u8)>);

/// A pattern as written, with the state after it.
struct Written {
    index: usize,
    end: State,
}

struct Converter<'a> {
    song: &'a Song,
    banks: Banks<'a>,
    /// The channels of the song that are used.
    channels: Vec<usize>,
    order_map: Vec<u8>,
    state: State,
    patterns: Vec<Vec<Row>>,
    written: HashMap<Key, Written>,
}

pub(crate) fn convert(song: &Song) -> Module {
    let (orders, order_map) = playable_orders(&song.orders, song.patterns.len().max(1));
    let channels = used_channels(song);
    let track = |(index, &channel): (usize, &usize)| Track {
        home: Some(index).filter(|&index| index < CHANNELS),
        sounding: None,
        tails: Vec::new(),
        instrument: 0,
        volume: MAX_VOLUME,
        channel_volume: song.volumes[channel],
        pan: song.places[channel].unwrap_or(PAN_CENTER),
        heard_pan: PAN_CENTER,
        is_surround: song.surround[channel],
        heard_surround: false,
        memory: Memory::default(),
        filter: ChannelFilter::default(),
        macro_choice: 0,
    };
    let speed = match song.speed {
        0 => DEFAULT_TICK_SPEED as u8,
        speed => speed.min(MAX_SPEED),
    };
    let tempo = match song.tempo {
        MIN_TEMPO.. => song.tempo,
        _ => DEFAULT_BPM as u8,
    };
    let state = State {
        tracks: channels.iter().enumerate().map(track).collect(),
        filters: [ChannelFilter::default(); CHANNELS],
        ends: [0; CHANNELS],
        speed,
        tempo,
        global_volume: song.global_volume,
        now: 0,
    };
    let mut converter = Converter {
        song,
        banks: Banks::new(song),
        channels,
        order_map,
        state,
        patterns: Vec::new(),
        written: HashMap::new(),
    };
    let orders = orders
        .iter()
        .map(|&order| converter.pattern(order.into()) as u8);
    let orders = orders.collect::<Vec<_>>();

    let used = |row: &Row| row.iter().rposition(|cell| *cell != empty_cell());
    let rows = converter.patterns.iter().flatten();
    let channel_count = rows.filter_map(used).max().unwrap_or(0) + 1;
    let cells = converter.patterns.iter().flatten().flatten();
    let slots = cells.filter_map(|cell| cell.effects.iter().rposition(|effect| *effect != NONE));
    let slots = slots.max().unwrap_or(0) + 1;
    let slots = slots.max(DEFAULT_EFFECT_SLOTS.into());
    let patterns = converter.patterns.iter().map(|rows| {
        let mut pattern = Pattern::new(rows.len() as u16, channel_count as u16, slots as u8);
        for (index, row) in rows.iter().enumerate() {
            for (channel, cell) in row.iter().take(channel_count).enumerate() {
                let mut cell = cell.clone();
                cell.effects.truncate(slots);
                pattern
                    .set_cell(channel as u16, index as u16, cell)
                    .expect("the cell is in the pattern");
            }
        }
        leave_loops(&mut pattern);
        pattern
    });
    let patterns = patterns.collect();
    let (instruments, samples) = converter.banks.finish();
    let mut module = Module {
        header: ModuleHeader {
            title: ModuleTitle::new(&song.title),
            channel_count: channel_count as u16,
            frequency_table: if song.is_linear {
                FrequencyTable::Linear
            } else {
                FrequencyTable::Amiga
            },
            bpm: tempo.into(),
            tick_speed: speed.into(),
            main_volume: DEFAULT_MAIN_VOLUME,
            restart_position: 0,
            is_mod: false,
        },
        orders,
        patterns,
        instruments,
        samples,
    };
    set_global_volume(&mut module, song.global_volume.div_ceil(2));
    module
}

/// Channels with something in them. Those that are off are left out.
fn used_channels(song: &Song) -> Vec<usize> {
    let is_used = |&channel: &usize| {
        let cells = song.patterns.iter().flat_map(|pattern| {
            let cells = pattern.cells.iter();
            cells.skip(channel).step_by(FILE_CHANNELS)
        });
        song.places[channel].is_some() && cells.into_iter().any(|cell| *cell != Cell::default())
    };
    let channels = (0..FILE_CHANNELS).filter(is_used).collect::<Vec<_>>();
    if channels.is_empty() {
        vec![0]
    } else {
        channels
    }
}

fn empty_cell() -> PatternCell {
    PatternCell {
        effects: vec![NONE; SLOTS],
        ..PatternCell::default()
    }
}

impl Converter<'_> {
    /// Writes a pattern of the song, unless it is there already with its notes
    /// in the same channels.
    fn pattern(&mut self, number: usize) -> usize {
        self.settle();
        let places = self.state.tracks.iter().map(|track| {
            let place = track.sounding.map(|sounding| sounding.channel);
            (place.filter(|_| place != track.home), track.channel_volume)
        });
        let key = (number, places.collect::<Vec<_>>());
        let is_full = self.patterns.len() >= MAX_PATTERNS;
        let known = self.written.get(&key).or_else(|| {
            let mut same = self.written.iter().filter(|((n, _), _)| *n == number);
            same.next().map(|(_, written)| written).filter(|_| is_full)
        });
        if let Some(Written { index, end }) = known {
            let index = *index;
            self.state = end.clone();
            return index;
        }
        if is_full {
            return 0;
        }

        let rows = self
            .song
            .patterns
            .get(number)
            .map_or(64, |pattern| pattern.rows);
        let mut written = Vec::with_capacity(rows);
        // The song goes on from here, though a loop may play the rest.
        let mut end = None;
        for row in 0..rows {
            written.push(self.row(number, row));
            if end.is_none() && self.leaves(number, row) {
                end = Some(self.state.clone());
            }
        }
        self.state = end.unwrap_or_else(|| self.state.clone());
        self.settle();
        self.patterns.push(written);
        let index = self.patterns.len() - 1;
        let end = self.state.clone();
        self.written.insert(key, Written { index, end });
        index
    }

    fn cell_of(&self, number: usize, row: usize, channel: usize) -> Cell {
        let pattern = self.song.patterns.get(number);
        let cell = pattern.and_then(|p| p.cells.get(row * FILE_CHANNELS + channel));
        cell.copied().unwrap_or_default()
    }

    fn leaves(&self, number: usize, row: usize) -> bool {
        let mut effects = self
            .channels
            .iter()
            .map(|&c| self.cell_of(number, row, c).effect);
        effects.any(|effect| matches!(effect, JUMP | BREAK))
    }

    /// Forgets the notes that have ended.
    fn settle(&mut self) {
        let State {
            tracks, ends, now, ..
        } = &mut self.state;
        for track in tracks {
            let is_heard = |sounding: &Sounding| ends[sounding.channel] > *now;
            track.tails.retain(is_heard);
            track.sounding = track.sounding.filter(is_heard);
        }
    }

    fn row(&mut self, number: usize, row: usize) -> Row {
        let mut cells = vec![empty_cell(); CHANNELS];
        for &channel in &self.channels {
            let cell = self.cell_of(number, row, channel);
            match cell.effect {
                SPEED if cell.operand != 0 => self.state.speed = cell.operand.min(MAX_SPEED),
                TEMPO if cell.operand >= MIN_TEMPO => self.state.tempo = cell.operand,
                _ => {}
            }
        }
        // What the whole song hears can be in any channel.
        let mut shared = Vec::new();
        for index in 0..self.channels.len() {
            let cell = self.cell_of(number, row, self.channels[index]);
            if cell != Cell::default() {
                self.cell(index, cell, &mut cells, &mut shared);
            }
        }
        for effect in shared {
            let is_free = |cell: &PatternCell| cell.effects[1] == NONE;
            let is_filter = |cell: &PatternCell| cell.effects[1].effect == FILTER;
            let place = cells.iter().position(is_free);
            let place = place.or_else(|| cells.iter().position(is_filter));
            if let Some(cell) = place.map(|index| &mut cells[index]) {
                if cell.effects[1] != NONE && cell.effects[EXTRA] == NONE {
                    cell.effects[EXTRA] = cell.effects[1];
                }
                cell.effects[1] = effect;
            } else if let Some(cell) = cells.iter_mut().find(|cell| cell.effects[EXTRA] == NONE) {
                cell.effects[EXTRA] = effect;
            }
        }
        // A loop starts and ends in the same channel, wherever the notes are.
        for (index, &channel) in self.channels.iter().enumerate().take(CHANNELS) {
            let cell = self.cell_of(number, row, channel);
            let special = &self.state.tracks[index].memory.special;
            if cell.effect == SPECIAL && special >> 4 == 0xb {
                let slots = &mut cells[index].effects;
                if slots[1] != NONE && slots[0] == NONE {
                    slots.swap(0, 1);
                }
                slots[1] = command(PATTERN_LOOP, special & LOW);
            }
        }
        self.state.now += u64::from(self.state.speed);
        cells
    }

    fn cell(
        &mut self,
        index: usize,
        raw: Cell,
        row: &mut [PatternCell],
        shared: &mut Vec<EffectCommand>,
    ) {
        let mut effects = Effects::default();
        self.volume_column(index, raw.volume, &mut effects);
        self.effect(index, raw, &mut effects, row, shared);
        let track = &mut self.state.tracks[index];
        if raw.instrument != 0 {
            track.instrument = raw.instrument;
        }
        let number = track.instrument;
        let now = self.state.now;
        let is_heard = |sounding: &Sounding| self.state.ends[sounding.channel] > now;
        let heard = track.sounding.filter(is_heard);

        let mut cell = empty_cell();
        let mut volume = match raw.volume {
            Some(volume @ 0..=MAX_VOLUME) => Some(volume),
            _ => None,
        };
        let played = raw.note.filter(|&note| usize::from(note) < NOTES);
        let voice = played.and_then(|note| self.banks.voice(number, note));
        // An instrument number alone brings the volume of its sample back.
        let default = voice.or(heard
            .map(|sounding| sounding.voice)
            .filter(|_| played.is_none()));
        let default = default.filter(|_| raw.instrument != 0);
        let default = default.map(|voice| self.song.samples[voice.sample].volume);
        let is_default = volume.is_none() && default.is_some();
        volume = volume.or(default);

        let mut brings_volume = false;
        let mut starts = None;
        let mut place = heard.map(|sounding| sounding.channel);
        match (raw.note, voice) {
            (Some(note), Some(voice)) if usize::from(note) < NOTES => {
                let slides = effects.slides_to_note
                    && heard.is_some_and(|heard| !(heard.is_released && self.song.linked_slides));
                if let Some(pan) = self.banks.own_pan(voice).filter(|_| raw.instrument != 0) {
                    self.state.tracks[index].pan = pan;
                    self.state.tracks[index].is_surround = false;
                }
                if slides {
                    // The key that is as far from the one that plays.
                    let playing = heard.map_or(MIDDLE_C, |sounding| sounding.voice.note);
                    let (_, octaves) = key_for_note(playing);
                    let key = i32::from(key_for_note(voice.note).0)
                        + 12 * i32::from(key_for_note(voice.note).1 - octaves);
                    cell.note = Note::Key(key.clamp(1, 96) as u8);
                } else {
                    effects.drop_slide_to_note();
                    let (sounding, keep) = self.start(index, voice, heard, row);
                    cell.effects[KEEP] = keep;
                    starts = Some(voice);
                    let track = &mut self.state.tracks[index];
                    place = Some(sounding.channel);
                    brings_volume = is_default && track.channel_volume == MAX_VOLUME;
                    let needs_pan = !track.is_surround
                        && effects.pan.is_none()
                        && !effects.has_room(track.pan, !brings_volume);
                    let played = self.banks.play(voice, track.pan, needs_pan);
                    cell.note = Note::Key(played.key);
                    cell.instrument = played.instrument;
                    track.heard_pan = played.pan;
                    track.heard_surround = false;
                    if volume.is_none() {
                        // Without a number the note keeps its volume.
                        volume = Some(track.volume);
                    }
                }
            }
            (Some(note), None) if usize::from(note) < NOTES => {
                // Nothing to play, which is silence in the original too.
                volume = None;
            }
            (Some(NOTE_CUT), _) => {
                volume = None;
                if let Some(channel) = place {
                    cell.effects[0] = command(VOLUME, 0);
                    self.state.ends[channel] = now;
                }
                self.state.tracks[index].sounding = None;
            }
            (Some(_), _) if self.song.has_instruments => {
                if let Some(sounding) = heard {
                    cell.note = Note::Off;
                    if let Some(sounding) = &mut self.state.tracks[index].sounding {
                        sounding.is_released = true;
                    }
                    self.release(sounding);
                }
                volume = volume.filter(|_| !is_default);
            }
            _ => {}
        }

        let track = &mut self.state.tracks[index];
        if let Some(volume) = volume {
            track.volume = volume;
        }
        if let Some(pan) = effects.pan {
            track.pan = pan;
            track.is_surround = false;
        }
        track.is_surround |= effects.is_surround;
        if cell.effects[0] == NONE && !brings_volume && (volume.is_some() || effects.channel_volume)
        {
            let heard = u16::from(track.volume) * u16::from(track.channel_volume) / 64;
            effects.put(command(VOLUME, volume_255(heard as u8)));
        }
        if track.is_surround {
            if !track.heard_surround && place.is_some() {
                track.heard_surround = effects.put_apart(command(SOUND_CONTROL, 1));
            }
        } else if (track.pan != track.heard_pan || track.heard_surround) && place.is_some() {
            track.heard_surround = false;
            effects.put_pan(track.pan);
            track.heard_pan = track.pan;
        }
        if let Some(pan) = effects.pan_after {
            (track.pan, track.heard_pan) = (pan, pan);
        }
        track.volume = effects.volume_after(track.volume, self.state.speed);
        effects.scale_slides(track.channel_volume);
        let own = starts.and_then(|voice| self.song.instruments.get(voice.source));
        let own = own.map(|instrument| instrument.filter).unwrap_or_default();
        track.filter.start_note(own);
        match effects.filter {
            Some(FilterChange::Cutoff(cutoff)) => track.filter.cutoff = cutoff,
            Some(FilterChange::Resonance(resonance)) => track.filter.resonance = resonance,
            None => {}
        }
        let Some(channel) = place.or(track.home) else {
            return;
        };
        if self.song.has_filter {
            let filter = track.filter;
            self.state.filters[channel].start_note(own);
            self.set_filter(channel, filter, &mut effects);
        }
        for (slot, effect) in effects.slots.into_iter().enumerate() {
            if cell.effects[slot] == NONE {
                cell.effects[slot] = effect;
            }
        }
        // Another channel may have released a note here.
        if row[channel].note == Note::Empty || cell.note != Note::Empty {
            row[channel] = cell;
        }
    }

    /// Brings the filter of the XM's channel to that of the song's.
    fn set_filter(&mut self, channel: usize, filter: ChannelFilter, effects: &mut Effects) {
        let heard = &mut self.state.filters[channel];
        if heard.cutoff != filter.cutoff && effects.put_filter(command(FILTER, filter.cutoff)) {
            heard.cutoff = filter.cutoff;
        }
        // An XM has only 16 steps.
        let step = filter.resonance.div_ceil(8).min(15);
        if heard.resonance.div_ceil(8).min(15) != step
            && effects.put_filter(command(FILTER, 0x80 | step))
        {
            heard.resonance = step * 8;
        }
    }

    /// Starts `voice`, in another channel if the note before goes on.
    fn start(
        &mut self,
        index: usize,
        voice: Voice,
        heard: Option<Sounding>,
        row: &mut [PatternCell],
    ) -> (Sounding, EffectCommand) {
        self.end_duplicates(index, voice, row);
        let new_note = self.song.instruments.get(voice.source).map(|i| i.new_note);
        let goes_on = heard.filter(|heard| {
            heard.new_note != NewNote::Cut && self.state.ends[heard.channel] > self.state.now
        });
        let home = self.state.tracks[index].home;
        let mut channel = heard.map(|heard| heard.channel).or(home);
        let mut keep = NONE;
        if goes_on.is_some() || channel.is_none() {
            let free = self.free_channel(index);
            let free = free.or_else(|| channel.map_or_else(|| self.oldest_tail(), |_| None));
            if let Some(free) = free {
                channel = Some(free);
                if let Some(tail) = goes_on {
                    if tail.new_note == NewNote::Release {
                        self.release(tail);
                        row[tail.channel].note = Note::Off;
                    }
                    self.state.tracks[index].tails.push(tail);
                }
            } else if let Some(tail) = goes_on {
                keep = self.keep(tail);
            }
        } else if let Some(home) = home.filter(|&home| self.state.ends[home] <= self.state.now) {
            channel = Some(home);
        }
        let sounding = Sounding {
            voice,
            channel: channel.unwrap_or(CHANNELS - 1),
            new_note: new_note.unwrap_or_default(),
            is_released: false,
        };
        self.state.ends[sounding.channel] = self.state.now.saturating_add(self.length(voice));
        self.state.tracks[index].sounding = Some(sounding);
        (sounding, keep)
    }

    /// Lets the engine play the rest of a note that no channel is left for.
    fn keep(&self, tail: Sounding) -> EffectCommand {
        let instrument = self.song.instruments.get(tail.voice.source);
        let same = instrument.map_or(0, |instrument| {
            let releases = instrument.duplicate_action != NewNote::Cut;
            match instrument.duplicate_check {
                check @ 1..=3 => {
                    check << KEEP_CHECK_SHIFT | if releases { KEEP_RELEASES_SAME } else { 0 }
                }
                _ => 0,
            }
        });
        let is_released = tail.new_note == NewNote::Release || tail.is_released;
        command(
            KEEP_NOTE,
            same | if is_released { KEEP_RELEASED } else { 0 },
        )
    }

    /// Some instruments end older notes that are like the new one.
    fn end_duplicates(&mut self, index: usize, voice: Voice, row: &mut [PatternCell]) {
        const SAME_NOTE: u8 = 1;
        const SAME_SAMPLE: u8 = 2;
        const SAME_INSTRUMENT: u8 = 3;
        for tail in std::mem::take(&mut self.state.tracks[index].tails) {
            let instrument = &self.song.instruments[tail.voice.source];
            let is_same = tail.voice.source == voice.source
                && match instrument.duplicate_check {
                    SAME_NOTE => tail.voice.note == voice.note,
                    SAME_SAMPLE => tail.voice.sample == voice.sample,
                    SAME_INSTRUMENT => true,
                    _ => false,
                };
            if is_same && instrument.duplicate_action == NewNote::Cut {
                self.cut(tail, row);
                continue;
            }
            if is_same && row[tail.channel].note == Note::Empty {
                row[tail.channel].note = Note::Off;
                self.release(tail);
            }
            self.state.tracks[index].tails.push(tail);
        }
    }

    fn cut(&mut self, sounding: Sounding, row: &mut [PatternCell]) {
        row[sounding.channel].effects[0] = command(VOLUME, 0);
        self.state.ends[sounding.channel] = self.state.now;
    }

    /// A channel where nothing sounds and that no other one goes back to.
    fn free_channel(&self, index: usize) -> Option<usize> {
        let State {
            tracks, ends, now, ..
        } = &self.state;
        let has_spare = tracks.len() <= CHANNELS;
        let is_free = |&channel: &usize| {
            let own = tracks[index].home == Some(channel);
            let foreign = tracks.iter().any(|track| track.home == Some(channel)) && !own;
            ends[channel] <= *now && !(has_spare && foreign)
        };
        tracks[index]
            .home
            .filter(is_free)
            .or_else(|| (0..CHANNELS).find(is_free))
    }

    /// Ends the older note that has the least left, for its channel.
    fn oldest_tail(&mut self) -> Option<usize> {
        let State { tracks, ends, .. } = &mut self.state;
        let tails = tracks.iter().flat_map(|track| &track.tails);
        let channel = tails.map(|tail| tail.channel).min_by_key(|&c| ends[c])?;
        for track in tracks {
            track.tails.retain(|tail| tail.channel != channel);
        }
        Some(channel)
    }

    /// The ticks until a sample without a loop ends, or its envelope.
    fn length(&self, voice: Voice) -> u64 {
        let sample = &self.song.samples[voice.sample];
        let envelope = self.song.instruments.get(voice.source);
        let envelope = envelope.map(|instrument| &instrument.volume_envelope);
        let last = envelope.filter(|e| e.flags == super::instruments::ENVELOPE_ON);
        let last = last.and_then(|envelope| envelope.points.last());
        let silent_from = last.filter(|point| point.value == 0);
        let silent_from = silent_from.map_or(FOREVER, |point| u64::from(point.frame) + 1);
        if sample.loop_length > 0 {
            return silent_from;
        }
        let octaves = (f64::from(voice.note) - f64::from(MIDDLE_C)) / 12.0;
        let rate = f64::from(sample.rate.max(1)) * octaves.exp2();
        let seconds = sample.data.frame_count() as f64 / rate;
        let ticks = seconds * f64::from(self.state.tempo) * 0.4;
        silent_from.min(ticks as u64 + 1)
    }

    fn release(&mut self, sounding: Sounding) {
        let instrument = self.song.instruments.get(sounding.voice.source);
        let Some(instrument) = instrument else { return };
        let envelope = &instrument.volume_envelope;
        let loops = envelope.flags & super::instruments::ENVELOPE_LOOPS != 0;
        let last = envelope
            .points
            .last()
            .filter(|last| !loops && last.value == 0);
        let fades = match instrument.fadeout {
            0 => FOREVER,
            fadeout => FULL_FADE.div_ceil(fadeout.into()),
        };
        let ticks = fades.min(last.map_or(FOREVER, |last| last.frame.into()));
        let end = &mut self.state.ends[sounding.channel];
        *end = (*end).min(self.state.now.saturating_add(ticks));
    }

    fn volume_column(&mut self, index: usize, value: Option<u8>, effects: &mut Effects) {
        const TONE_SLIDES: [u8; 10] = [0, 1, 4, 8, 16, 32, 64, 96, 128, 255];
        let old = self.song.old_effects;
        let memory = &mut self.state.tracks[index].memory;
        let slide = |value: u8, memory: &mut u8| {
            if value != 0 {
                *memory = value;
            }
            *memory
        };
        match value.unwrap_or(0) {
            value @ 65..=74 => effects.put(command(FINE_VOLUME_UP, value - 65)),
            value @ 75..=84 => effects.put(command(FINE_VOLUME_DOWN, value - 75)),
            value @ 85..=94 => effects.put(command(VOLUME_SLIDE, (value - 85) << 4)),
            value @ 95..=104 => effects.put(command(VOLUME_SLIDE, value - 95)),
            value @ 105..=114 => {
                let value = slide((value - 105) * 4, &mut memory.slide);
                effects.put(command(PORTAMENTO_DOWN, value));
            }
            value @ 115..=124 => {
                let value = slide((value - 115) * 4, &mut memory.slide);
                effects.put(command(PORTAMENTO_UP, value));
            }
            value @ 128..=192 => effects.pan = Some(place_to_pan(value - 128)),
            value @ 193..=202 => {
                let value = slide(
                    TONE_SLIDES[usize::from(value - 193)],
                    &mut memory.tone_slide,
                );
                effects.slide_to_note(command(TONE_PORTAMENTO, value));
            }
            value @ 203..=212 => {
                let depth = value - 203;
                memory.vibrato = memory.vibrato & 0xf0
                    | if depth == 0 {
                        memory.vibrato & LOW
                    } else {
                        depth
                    };
                let low = memory.vibrato & LOW;
                let low = if old { low } else { low.div_ceil(2) };
                effects.put(command(VIBRATO, memory.vibrato & 0xf0 | low));
            }
            _ => {}
        }
    }

    fn effect(
        &mut self,
        index: usize,
        raw: Cell,
        effects: &mut Effects,
        row: &mut [PatternCell],
        shared: &mut Vec<EffectCommand>,
    ) {
        let (linked, old) = (self.song.linked_slides, self.song.old_effects);
        let speed = self.state.speed;
        let track = &mut self.state.tracks[index];
        let memory = &mut track.memory;
        let recall = |memory: &mut u8| {
            if raw.operand != 0 {
                *memory = raw.operand;
            }
            *memory
        };
        let letter = match raw.effect {
            MACRO | SMOOTH_MACRO => {
                effects.filter = self.song.macros.change(track.macro_choice, raw.operand);
                return;
            }
            0 | 27.. => return,
            effect => char::from(b'A' + effect - 1),
        };
        match letter {
            'A' if raw.operand != 0 => {
                shared.push(command(SPEED_OR_TEMPO, raw.operand.min(MAX_SPEED)));
            }
            'B' => {
                let target = self.order_map.get(usize::from(raw.operand));
                shared.push(command(POSITION_JUMP, target.copied().unwrap_or_default()));
            }
            // Rows are in tens and ones there.
            'C' => {
                let row = raw.operand.min(99);
                shared.push(command(PATTERN_BREAK, ((row / 10) << 4) | (row % 10)));
            }
            'D' => {
                let operand = recall(&mut memory.volume_slide);
                let (up, down) = (operand >> 4, operand & LOW);
                effects.put(match (up, down) {
                    (0, 0) => NONE,
                    (up, 0) => command(VOLUME_SLIDE, up << 4),
                    (0, down) => command(VOLUME_SLIDE, down),
                    (up, LOW) => command(FINE_VOLUME_UP, up),
                    (LOW, down) => command(FINE_VOLUME_DOWN, down),
                    (_, down) => command(VOLUME_SLIDE, down),
                });
                // The fastest slides also start in the first tick.
                match (up, down) {
                    (LOW, 0) => effects.put(command(FINE_VOLUME_UP, LOW)),
                    (0, LOW) => effects.put(command(FINE_VOLUME_DOWN, LOW)),
                    _ => {}
                }
            }
            'E' | 'F' => {
                let operand = recall(&mut memory.slide);
                if linked {
                    memory.tone_slide = operand;
                }
                let [coarse, fine, extra] = if letter == 'E' {
                    [
                        PORTAMENTO_DOWN,
                        FINE_PORTAMENTO_DOWN,
                        EXTRA_FINE_PORTAMENTO_DOWN,
                    ]
                } else {
                    [PORTAMENTO_UP, FINE_PORTAMENTO_UP, EXTRA_FINE_PORTAMENTO_UP]
                };
                effects.put(match operand >> 4 {
                    _ if operand == 0 => NONE,
                    0xf => command(fine, operand & LOW),
                    0xe => command(extra, operand & LOW),
                    _ => command(coarse, operand),
                });
            }
            'G' => {
                let operand = recall(&mut memory.tone_slide);
                if linked {
                    memory.slide = operand;
                }
                effects.slide_to_note(command(TONE_PORTAMENTO, operand));
            }
            'H' | 'U' => {
                let keep = |new: u8, old: u8| if new == 0 { old } else { new };
                let high = keep(raw.operand >> 4, memory.vibrato >> 4);
                let low = keep(raw.operand & LOW, memory.vibrato & LOW);
                memory.vibrato = high << 4 | low;
                let depth = if letter == 'U' { low.div_ceil(4) } else { low };
                let depth = if old { depth } else { depth.div_ceil(2) };
                effects.put(command(VIBRATO, high << 4 | depth));
            }
            'I' => {
                let operand = recall(&mut memory.tremor);
                let (on, off) = (operand >> 4, operand & LOW);
                // An XM counts one tick more.
                let less = |ticks: u8| if old { ticks } else { ticks.saturating_sub(1) };
                effects.put(command(TREMOR, less(on) << 4 | less(off)));
            }
            'J' => {
                let operand = recall(&mut memory.arpeggio);
                let swapped = operand.rotate_left(4);
                let operand = if speed.is_multiple_of(3) {
                    swapped
                } else {
                    operand
                };
                effects.put(command(ARPEGGIO, operand));
            }
            'K' | 'L' => {
                let operand = recall(&mut memory.volume_slide);
                let operand = plain_slide(operand >> 4, operand & LOW);
                if letter == 'K' {
                    effects.put(command(VIBRATO_VOLUME_SLIDE, operand));
                } else {
                    effects.slide_to_note(command(TONE_PORTAMENTO_VOLUME_SLIDE, operand));
                }
            }
            'M' if raw.operand <= MAX_VOLUME => {
                track.channel_volume = raw.operand;
                effects.channel_volume = true;
            }
            'N' => {
                let operand = recall(&mut memory.channel_slide);
                track.channel_volume = slid(track.channel_volume, operand, speed, MAX_VOLUME);
                effects.channel_volume = true;
            }
            'O' => {
                let operand = recall(&mut memory.offset);
                let voice = raw.note.and_then(|note| {
                    let number = if raw.instrument != 0 {
                        raw.instrument
                    } else {
                        track.instrument
                    };
                    self.banks.voice(number, note)
                });
                let sample = voice.map(|voice| &self.song.samples[voice.sample]);
                let length = sample.map_or(0, |sample| sample.data.frame_count());
                // Past the end the sample starts over. In old songs it is over,
                // unless it loops.
                let is_over = old && sample.is_some_and(|sample| sample.loop_length == 0);
                if operand != 0 && (is_over || usize::from(operand) * 256 < length) {
                    effects.put(command(SAMPLE_OFFSET, operand));
                }
            }
            'P' => {
                let operand = recall(&mut memory.pan_slide);
                let (left, right) = (operand >> 4, operand & LOW);
                // An XM has four times as many places.
                let by = |places: u8| places.saturating_mul(4);
                let ticks = speed.saturating_sub(1);
                let pan = match (left, right) {
                    (0, by_tick) => track.pan.saturating_add(by(by_tick).saturating_mul(ticks)),
                    (by_tick, 0) => track.pan.saturating_sub(by(by_tick).saturating_mul(ticks)),
                    (LOW, once) => track.pan.saturating_add(by(once)),
                    (once, LOW) => track.pan.saturating_sub(by(once)),
                    _ => track.pan,
                };
                if (left == 0 || right == 0) && left.max(right) <= 3 {
                    effects.put(command(PAN_SLIDE, by(right) << 4 | by(left)));
                    effects.pan_after = Some(pan);
                } else {
                    effects.pan = Some(pan);
                }
            }
            'Q' => {
                let operand = recall(&mut memory.retrigger);
                effects.put(command(MULTI_RETRIG, operand));
            }
            'R' => {
                let operand = recall(&mut memory.tremolo);
                effects.put(command(TREMOLO, operand));
            }
            'Y' => {
                let keep = |new: u8, old: u8| if new == 0 { old } else { new };
                let high = keep(raw.operand >> 4, memory.panbrello >> 4);
                let low = keep(raw.operand & LOW, memory.panbrello & LOW);
                memory.panbrello = high << 4 | low;
                effects.put(command(PANBRELLO, memory.panbrello));
            }
            'S' => {
                let operand = recall(&mut memory.special);
                self.special(index, operand, effects, row, shared);
            }
            'T' => {
                let operand = recall(&mut memory.tempo);
                let ticks = speed.saturating_sub(1);
                let change = (operand & LOW).saturating_mul(ticks);
                self.state.tempo = match operand >> 4 {
                    0 => self.state.tempo.saturating_sub(change).max(MIN_TEMPO),
                    1 => self.state.tempo.saturating_add(change),
                    _ => operand,
                };
                shared.push(command(SPEED_OR_TEMPO, self.state.tempo));
            }
            'V' if raw.operand <= 128 => {
                self.state.global_volume = raw.operand;
                shared.push(command(GLOBAL_VOLUME, volume_255(raw.operand.div_ceil(2))));
            }
            'W' => {
                // Half steps do not exist in an XM, so this goes row by row.
                let operand = recall(&mut memory.global_slide);
                self.state.global_volume = slid(self.state.global_volume, operand, speed, 128);
                let volume = self.state.global_volume.div_ceil(2);
                shared.push(command(GLOBAL_VOLUME, volume_255(volume)));
            }
            'X' => effects.pan = Some(off_center(raw.operand)),
            _ => {}
        }
    }

    fn special(
        &mut self,
        index: usize,
        operand: u8,
        effects: &mut Effects,
        row: &mut [PatternCell],
        shared: &mut Vec<EffectCommand>,
    ) {
        let low = operand & LOW;
        match operand >> 4 {
            0x1 => effects.put(command(GLISSANDO, low)),
            0x3 => effects.put(command(VIBRATO_WAVE, low)),
            0x4 => effects.put(command(TREMOLO_WAVE, low)),
            0x7 => match low {
                // Cut or release the older notes.
                0..=2 => {
                    for tail in std::mem::take(&mut self.state.tracks[index].tails) {
                        if low == 0 {
                            self.cut(tail, row);
                        } else {
                            row[tail.channel].note = Note::Off;
                            self.release(tail);
                            self.state.tracks[index].tails.push(tail);
                        }
                    }
                }
                3..=6 => {
                    if let Some(sounding) = &mut self.state.tracks[index].sounding {
                        sounding.new_note = super::new_note(low - 3);
                    }
                }
                0x7..=0xc => effects.put(command(ENVELOPES, low)),
                _ => {}
            },
            0x8 => effects.pan = Some(pan(low)),
            0x9 if low == 1 && self.song.is_stereo => effects.is_surround = true,
            0xc => effects.put(command(CUT_NOTE, low.max(1))),
            0xd => effects.put(command(DELAY_NOTE, low.max(1))),
            0xe => shared.push(command(PATTERN_DELAY, low)),
            0xf => self.state.tracks[index].macro_choice = low,
            _ => {}
        }
    }
}

/// A volume after a row of sliding it.
fn slid(volume: u8, operand: u8, speed: u8, most: u8) -> u8 {
    let ticks = speed.saturating_sub(1);
    let up = |by: u8| volume.saturating_add(by).min(most);
    match (operand >> 4, operand & LOW) {
        (0, 0) => volume,
        (by, 0) => up(by.saturating_mul(ticks)),
        (0, by) => volume.saturating_sub(by.saturating_mul(ticks)),
        (by, LOW) => up(by),
        (LOW, by) => volume.saturating_sub(by),
        _ => volume,
    }
}

/// The effects of a cell, first the one for the volume column.
#[derive(Clone, Default)]
struct Effects {
    slots: [EffectCommand; EXTRA + 1],
    pan: Option<u8>,
    is_surround: bool,
    /// Where a slide leads.
    pan_after: Option<u8>,
    slides_to_note: bool,
    channel_volume: bool,
    filter: Option<FilterChange>,
}

impl Effects {
    /// Puts a filter effect where it takes no other's place, in the song or in
    /// a saved XM, which only has it in the second slot.
    fn put_filter(&mut self, effect: EffectCommand) -> bool {
        // These count on from where they were in the same slot.
        let stays = |effect: EffectCommand| {
            matches!(effect.effect, VIBRATO | VIBRATO_VOLUME_SLIDE | TREMOLO)
        };
        if self.slots[1] != NONE {
            if self.slots[0] != NONE || stays(self.slots[1]) {
                let has_room = self.slots[EXTRA] == NONE;
                if has_room {
                    self.slots[EXTRA] = effect;
                }
                return has_room;
            }
            self.slots.swap(0, 1);
        }
        self.slots[1] = effect;
        true
    }

    fn put(&mut self, effect: EffectCommand) {
        let slot = usize::from(!fits_volume_column(effect));
        if effect == NONE {
        } else if self.slots[slot] == NONE {
            self.slots[slot] = effect;
        } else if slot == 0 && self.slots[1] == NONE {
            self.slots[1] = effect;
        } else if slot == 1 && fits_volume_column(self.slots[1]) && self.slots[0] == NONE {
            self.slots.swap(0, 1);
            self.slots[1] = effect;
        } else if effect.effect == VOLUME && self.slots[0].effect != VOLUME {
            // Slides matter less than where they start.
            if self.slots[EXTRA] == NONE {
                self.slots[EXTRA] = self.slots[0];
            }
            self.slots[0] = effect;
        } else if self.slots[EXTRA] == NONE {
            self.slots[EXTRA] = effect;
        }
    }

    fn slide_to_note(&mut self, effect: EffectCommand) {
        self.slides_to_note = true;
        self.put(effect);
    }

    fn drop_slide_to_note(&mut self) {
        for slot in &mut self.slots {
            *slot = match *slot {
                EffectCommand {
                    effect: TONE_PORTAMENTO,
                    ..
                } => NONE,
                EffectCommand {
                    effect: TONE_PORTAMENTO_VOLUME_SLIDE,
                    operand,
                } if operand != 0 => command(VOLUME_SLIDE, operand),
                EffectCommand {
                    effect: TONE_PORTAMENTO_VOLUME_SLIDE,
                    ..
                } => NONE,
                other => other,
            };
        }
    }

    /// Whether a note has a place left for a panning other than its sample's.
    fn has_room(&self, wanted: u8, sets_volume: bool) -> bool {
        let mut effects = self.clone();
        if sets_volume {
            effects.put(command(VOLUME, 0));
        }
        effects.slots[1] == NONE || (effects.slots[0] == NONE && nibble(wanted).is_some())
    }

    /// Puts an effect that a volume column cannot hold where there is room.
    fn put_apart(&mut self, effect: EffectCommand) -> bool {
        let free = [1, EXTRA]
            .into_iter()
            .find(|&slot| self.slots[slot] == NONE);
        if let Some(slot) = free {
            self.slots[slot] = effect;
        }
        free.is_some()
    }

    fn put_pan(&mut self, wanted: u8) {
        if self.slots[1] == NONE {
            self.slots[1] = command(PANNING, wanted);
        } else if self.slots[0] == NONE {
            self.slots[0] = command(PANNING, wanted);
        } else if self.slots[EXTRA] == NONE {
            self.slots[EXTRA] = command(PANNING, wanted);
        }
    }

    /// Slides are slower in a channel that is turned down.
    fn scale_slides(&mut self, channel_volume: u8) {
        let scale = |by: u8| match u16::from(by) * u16::from(channel_volume) {
            0 => 0,
            scaled => ((scaled + 32) / 64).max(1) as u8,
        };
        for effect in &mut self.slots {
            effect.operand = match effect.effect {
                VOLUME_SLIDE | TONE_PORTAMENTO_VOLUME_SLIDE | VIBRATO_VOLUME_SLIDE => {
                    scale(effect.operand >> 4) << 4 | scale(effect.operand & LOW)
                }
                FINE_VOLUME_UP | FINE_VOLUME_DOWN => scale(effect.operand),
                _ => effect.operand,
            };
        }
    }

    /// The volume a slide leads to in this row.
    fn volume_after(&self, volume: u8, speed: u8) -> u8 {
        self.slots.iter().fold(volume, |volume, effect| {
            let EffectCommand { effect, operand } = *effect;
            match effect {
                VOLUME_SLIDE | TONE_PORTAMENTO_VOLUME_SLIDE | VIBRATO_VOLUME_SLIDE => {
                    slid(volume, operand, speed, MAX_VOLUME)
                }
                FINE_VOLUME_UP => volume.saturating_add(operand).min(MAX_VOLUME),
                FINE_VOLUME_DOWN => volume.saturating_sub(operand),
                _ => volume,
            }
        })
    }
}

/// Which of the 16 places of a volume column `wanted` is.
fn nibble(wanted: u8) -> Option<u8> {
    (0..=LOW).find(|&nibble| pan(nibble) == wanted)
}

/// Whether an XM can have `effect` in the volume column without a change.
fn fits_volume_column(effect: EffectCommand) -> bool {
    matches!(
        effect.effect,
        VOLUME | FINE_VOLUME_UP | FINE_VOLUME_DOWN | VOLUME_SLIDE
    )
}
