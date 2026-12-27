//! Editing instruments: their samples, envelopes and fadeout. Every change is
//! one step in the editor's undo history.

use crate::song_tools::change_all;
use crate::{write_text, RtEditor};
use rustytracker_core::{
    Envelope, EnvelopePoint, Instrument, InstrumentName, Module, Sample, SampleData,
    SampleLoopKind, SampleName, Vibrato,
};
use rustytracker_xm::{parse_xi_instrument, write_xi_instrument, XmParseError};
use std::collections::BTreeMap;
use std::ffi::{c_char, CStr};
use std::ops::Range;

/// What other trackers can read.
const MAX_INSTRUMENTS: usize = 128;
const MAX_POINTS: usize = 12;
const MAX_VOLUME: u8 = 64;
/// Notes end at once. The engine counts in halves of what XM files store.
const MAX_FADEOUT: u16 = 0x7fff;
/// Envelope values go up to 64 in XM and to 256 in the engine.
const ENVELOPE_SCALE: u16 = 4;
const ENVELOPE_ON: u8 = 1;
/// A sample recorded at this rate sounds as it was when played as C-4.
pub(crate) const RATE_AT_C4: f64 = 8_363.0;

/// The engine keeps twice the depth that XM files store.
const MAX_VIBRATO_DEPTH: u8 = 0x7f;
const VIBRATO_WAVEFORMS: u8 = 4;

const KEYS: usize = 96;
const NO_SAMPLE: u8 = 0xff;

const CROP: u8 = 0;
const CUT: u8 = 1;
const REVERSE: u8 = 2;
const NORMALIZE: u8 = 3;
const FADE_IN: u8 = 4;
const FADE_OUT: u8 = 5;
const SILENCE: u8 = 6;

/// Positions and lengths are in frames.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct RtSample {
    pub length: u32,
    pub loop_start: u32,
    pub loop_length: u32,
    /// 0 none, 1 forward, 2 back and forth.
    pub loop_kind: u8,
    pub volume: u8,
    pub panning: u8,
    pub finetune: i8,
    pub relative_note: i8,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct RtEnvelopePoint {
    pub tick: u16,
    pub value: u16,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct RtEnvelope {
    pub points: [RtEnvelopePoint; MAX_POINTS],
    pub count: u8,
    pub sustain: u8,
    pub loop_start: u8,
    pub loop_end: u8,
    pub flags: u8,
}

/// The vibrato an instrument puts on all of its notes, as XM files store it.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct RtVibrato {
    pub waveform: u8,
    pub sweep: u8,
    pub depth: u8,
    pub rate: u8,
}

fn loop_kind(number: u8) -> Option<SampleLoopKind> {
    match number {
        0 => Some(SampleLoopKind::None),
        1 => Some(SampleLoopKind::Forward),
        2 => Some(SampleLoopKind::PingPong),
        _ => None,
    }
}

fn describe(sample: &Sample) -> RtSample {
    let looped = sample.loop_kind != SampleLoopKind::None;
    RtSample {
        length: sample.data.frame_count() as u32,
        loop_start: if looped { sample.loop_start } else { 0 },
        loop_length: if looped { sample.loop_length } else { 0 },
        loop_kind: match sample.loop_kind {
            SampleLoopKind::None => 0,
            SampleLoopKind::Forward => 1,
            SampleLoopKind::PingPong => 2,
        },
        volume: (u16::from(sample.volume) * 64 / 255) as u8,
        panning: sample.panning,
        finetune: sample.finetune,
        relative_note: sample.relative_note,
    }
}

pub(crate) fn set_loop(sample: &mut Sample, kind: SampleLoopKind, frames: Range<u32>) {
    let is_loop = kind != SampleLoopKind::None && !frames.is_empty();
    sample.loop_kind = if is_loop { kind } else { SampleLoopKind::None };
    sample.loop_start = if is_loop { frames.start } else { 0 };
    sample.loop_length = if is_loop {
        frames.end - frames.start
    } else {
        0
    };
}

pub(crate) fn frames(data: &SampleData) -> Vec<i16> {
    match data {
        SampleData::Empty => Vec::new(),
        SampleData::Pcm8(values) => values.iter().map(|value| i16::from(*value) << 8).collect(),
        SampleData::Pcm16(values) => values.to_vec(),
    }
}

/// Keeps the sample as fine as it was: 8 bits stay 8 bits.
pub(crate) fn store(sample: &mut Sample, frames: Vec<i16>) {
    sample.length = frames.len() as u32;
    sample.data = if matches!(sample.data, SampleData::Pcm8(_)) {
        let round = |frame: i16| ((i32::from(frame) + 128) >> 8).min(127) as i8;
        SampleData::pcm8(frames.into_iter().map(round).collect())
    } else {
        SampleData::pcm16(frames)
    };
}

pub(crate) fn scale(frames: &mut [i16], gain: impl Fn(usize) -> f32) {
    for (index, frame) in frames.iter_mut().enumerate() {
        // The cast saturates.
        *frame = (f32::from(*frame) * gain(index)).round() as i16;
    }
}

/// Changes the frames in `range`. False if there is nothing to change.
fn process(sample: &mut Sample, change: u8, range: Range<usize>) -> bool {
    let mut all = frames(&sample.data);
    if range.is_empty() || range.end > all.len() {
        return false;
    }
    let (length, total) = (range.len(), all.len());
    let cut = |frame: u32| match frame as usize {
        frame if frame < range.start => frame as u32,
        frame if frame < range.end => range.start as u32,
        frame => (frame - length) as u32,
    };
    let crop = |frame: u32| ((frame as usize).clamp(range.start, range.end) - range.start) as u32;
    let old_loop = sample.loop_start..sample.loop_start.saturating_add(sample.loop_length);
    let part = &mut all[range.clone()];
    match change {
        CROP => {
            all = part.to_vec();
            set_loop(
                sample,
                sample.loop_kind,
                crop(old_loop.start)..crop(old_loop.end),
            );
        }
        // Without any frames it would not be a sample.
        CUT if length < total => {
            all.drain(range.clone());
            set_loop(
                sample,
                sample.loop_kind,
                cut(old_loop.start)..cut(old_loop.end),
            );
        }
        REVERSE => part.reverse(),
        NORMALIZE => {
            let peak = part.iter().map(|frame| frame.unsigned_abs()).max();
            let peak = f32::from(peak.unwrap_or_default());
            if peak == 0.0 {
                return false;
            }
            scale(part, |_| f32::from(i16::MAX) / peak);
        }
        FADE_IN => scale(part, |index| index as f32 / length as f32),
        FADE_OUT => scale(part, |index| (length - 1 - index) as f32 / length as f32),
        SILENCE => part.fill(0),
        _ => return false,
    }
    store(sample, all);
    true
}

/// Tunes a sample so that C-4 plays it at the rate it was recorded at.
fn tuning(rate: u32) -> (i8, i8) {
    let semitones = 12.0 * (f64::from(rate) / RATE_AT_C4).log2();
    let whole = semitones.round();
    (whole as i8, ((semitones - whole) * 128.0).round() as i8)
}

impl RtEditor {
    pub(crate) fn sample_index(&self, instrument: usize, slot: usize) -> Option<usize> {
        let index = (*self
            .module()
            .instruments
            .get(instrument)?
            .sample_slots
            .get(slot)?)?;
        let sample = self.module().samples.get(index)?;
        (sample.data.frame_count() > 0).then_some(index)
    }

    pub(crate) fn sample(&self, instrument: usize, slot: usize) -> Option<&Sample> {
        Some(&self.module().samples[self.sample_index(instrument, slot)?])
    }

    /// Changes a copy of the song and keeps it if it came out different.
    pub(crate) fn change(&mut self, change: impl FnOnce(&mut Module) -> bool) -> bool {
        let mut module = self.module().clone();
        let changed = change(&mut module) && module != *self.module();
        if changed {
            self.0.replace_module_with_undo(module);
        }
        changed
    }

    fn change_instrument(
        &mut self,
        index: usize,
        change: impl FnOnce(&mut Instrument) -> bool,
    ) -> bool {
        self.change(|module| module.instruments.get_mut(index).is_some_and(change))
    }

    pub(crate) fn change_sample(
        &mut self,
        instrument: usize,
        slot: usize,
        change: impl FnOnce(&mut Sample) -> bool,
    ) -> bool {
        self.sample_index(instrument, slot)
            .is_some_and(|index| self.change(|module| change(&mut module.samples[index])))
    }

    fn load_sample(
        &mut self,
        instrument: usize,
        slot: usize,
        frames: &[i16],
        rate: u32,
        name: &str,
    ) -> bool {
        if frames.is_empty() || rate == 0 {
            return false;
        }
        let (relative_note, finetune) = tuning(rate);
        let sample = Sample {
            name: SampleName::new(name),
            length: frames.len() as u32,
            loop_start: 0,
            relative_note,
            finetune,
            data: SampleData::pcm16(frames.to_vec()),
            ..Sample::default()
        };
        self.put_sample(instrument, slot, sample)
    }

    /// Puts a sample into a slot. The first one gets all keys that have none.
    pub(crate) fn put_sample(&mut self, instrument: usize, slot: usize, sample: Sample) -> bool {
        let name = sample.name.as_str().to_owned();
        self.change(|module| {
            let Some(owner) = module.instruments.get_mut(instrument) else {
                return false;
            };
            let Some(place) = owner.sample_slots.get_mut(slot) else {
                return false;
            };
            let index = match *place {
                Some(index) if index < module.samples.len() => {
                    module.samples[index] = sample;
                    index
                }
                _ => {
                    module.samples.push(sample);
                    module.samples.len() - 1
                }
            };
            *place = Some(index);
            if slot == 0 {
                for note in &mut owner.note_sample_map {
                    note.get_or_insert(index);
                }
            }
            if owner.name.as_str().trim().is_empty() {
                owner.name = InstrumentName::new(&name);
            }
            true
        })
    }

    /// Gives keys, counted from the lowest, to the sample in a slot.
    fn map_keys(&mut self, instrument: usize, keys: Range<usize>, slot: usize) -> bool {
        let Some(sample) = self.sample_index(instrument, slot) else {
            return false;
        };
        self.change_instrument(instrument, |owner| {
            let keys = owner.note_sample_map.get_mut(keys);
            keys.map(|keys| keys.fill(Some(sample))).is_some()
        })
    }

    /// Empties a slot. Its keys go to the first sample that is left.
    fn remove_sample(&mut self, instrument: usize, slot: usize) -> bool {
        let Some(removed) = self.sample_index(instrument, slot) else {
            return false;
        };
        let left = (0..self.module().instruments[instrument].sample_slots.len())
            .filter(|other| *other != slot)
            .find_map(|other| self.sample_index(instrument, other));
        self.change(|module| {
            let owner = &mut module.instruments[instrument];
            owner.sample_slots[slot] = None;
            for key in &mut owner.note_sample_map {
                if *key == Some(removed) {
                    *key = left;
                }
            }
            let mut slots = module.instruments.iter().flat_map(|one| &one.sample_slots);
            if !slots.any(|other| *other == Some(removed)) {
                module.samples[removed] = Sample::default();
            }
            true
        })
    }

    /// Adds a copy of an instrument, with samples of its own, after the last one.
    fn duplicate(&mut self, index: usize) -> bool {
        self.change(|module| {
            if module.instruments.len() >= MAX_INSTRUMENTS {
                return false;
            }
            let Some(mut copy) = module.instruments.get(index).cloned() else {
                return false;
            };
            let mut places = BTreeMap::new();
            let slots = copy.sample_slots.iter_mut();
            for slot in slots.chain(&mut copy.note_sample_map) {
                *slot = slot.and_then(|old| {
                    if let Some(new) = places.get(&old) {
                        return Some(*new);
                    }
                    let sample = module.samples.get(old)?.clone();
                    module.samples.push(sample);
                    places.insert(old, module.samples.len() - 1);
                    Some(module.samples.len() - 1)
                });
            }
            module.instruments.push(copy);
            true
        })
    }

    /// Swaps the numbers of two instruments, in the cells too, so the song
    /// sounds as before.
    fn swap_instruments(&mut self, first: usize, second: usize) -> bool {
        self.change(|module| {
            let count = module.instruments.len();
            if first >= count || second >= count || first == second {
                return false;
            }
            module.instruments.swap(first, second);
            let (first, second) = (first as u8 + 1, second as u8 + 1);
            change_all(module, |cell| {
                if cell.instrument == first {
                    cell.instrument = second;
                } else if cell.instrument == second {
                    cell.instrument = first;
                }
            });
            true
        })
    }

    /// Puts the instrument of an XI file in place of another.
    fn load_instrument(&mut self, index: usize, bytes: &[u8]) -> Result<bool, String> {
        let (mut new, samples) = parse_xi_instrument(bytes).map_err(|error| match error {
            XmParseError::InvalidSignature => "This is not an XI instrument.".to_owned(),
            XmParseError::UnsupportedVersion(_) => {
                "This version of XI files cannot be read.".to_owned()
            }
            _ => "This XI file is damaged.".to_owned(),
        })?;
        Ok(self.change(|module| {
            let Some(old) = module.instruments.get(index) else {
                return false;
            };
            let old_slots = old.sample_slots.clone();
            // Where each sample of the file went in the song.
            let mut places = vec![None; samples.len()];
            for (slot, sample) in samples.into_iter().enumerate() {
                let old_place = old_slots.get(slot).copied().flatten();
                match old_place.filter(|place| *place < module.samples.len()) {
                    Some(place) => {
                        module.samples[place] = sample;
                        places[slot] = Some(place);
                    }
                    None if sample != Sample::default() => {
                        module.samples.push(sample);
                        places[slot] = Some(module.samples.len() - 1);
                    }
                    None => {}
                }
            }
            for sample in new.sample_slots.iter_mut().chain(&mut new.note_sample_map) {
                *sample = sample.and_then(|sample| places.get(sample).copied().flatten());
            }
            module.instruments[index] = new;
            true
        }))
    }

    fn envelope(&self, instrument: usize, panning: bool) -> Option<RtEnvelope> {
        let owner = self.module().instruments.get(instrument)?;
        let envelope = if panning {
            &owner.panning_envelope
        } else {
            &owner.volume_envelope
        };
        let count = usize::from(envelope.point_count)
            .min(envelope.points.len())
            .min(MAX_POINTS);
        let mut result = RtEnvelope {
            count: count as u8,
            sustain: envelope.sustain_point,
            loop_start: envelope.loop_start_point,
            loop_end: envelope.loop_end_point,
            flags: envelope.flags,
            ..RtEnvelope::default()
        };
        for (to, from) in result.points[..count].iter_mut().zip(&envelope.points) {
            *to = RtEnvelopePoint {
                tick: from.frame,
                value: from.value / ENVELOPE_SCALE,
            };
        }
        Some(result)
    }

    fn set_envelope(&mut self, instrument: usize, panning: bool, new: RtEnvelope) -> bool {
        let Some(points) = new.points.get(..usize::from(new.count)) else {
            return false;
        };
        let last = new.count.saturating_sub(1);
        let fits = points.iter().all(|point| point.value <= 64)
            && points.windows(2).all(|pair| pair[0].tick <= pair[1].tick)
            && new.sustain <= last
            && new.loop_start <= new.loop_end
            && new.loop_end <= last
            && (new.flags & ENVELOPE_ON == 0 || !points.is_empty());
        if !fits {
            return false;
        }
        let envelope = Envelope {
            points: points
                .iter()
                .map(|point| EnvelopePoint {
                    frame: point.tick,
                    value: point.value * ENVELOPE_SCALE,
                })
                .collect(),
            point_count: new.count,
            sustain_point: new.sustain,
            loop_start_point: new.loop_start,
            loop_end_point: new.loop_end,
            flags: new.flags,
        };
        self.change_instrument(instrument, |owner| {
            if panning {
                owner.panning_envelope = envelope;
            } else {
                owner.volume_envelope = envelope;
            }
            true
        })
    }
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_add_instrument(editor: *mut RtEditor) -> bool {
    (*editor).change(|module| {
        let has_room = module.instruments.len() < MAX_INSTRUMENTS;
        if has_room {
            let instrument = Instrument::empty_without_instrument_samples();
            module.instruments.push(instrument);
        }
        has_room
    })
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_duplicate_instrument(
    editor: *mut RtEditor,
    index: usize,
) -> bool {
    (*editor).duplicate(index)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_swap_instruments(
    editor: *mut RtEditor,
    first: usize,
    second: usize,
) -> bool {
    (*editor).swap_instruments(first, second)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_delete_instrument(editor: *mut RtEditor, index: usize) -> bool {
    let editor = &mut (*editor).0;
    editor.module().instruments.len() > 1 && editor.delete_instrument(index).is_ok()
}

/// # Safety
/// `editor` must be a live editor that nothing else is using, and `name` must
/// end with a NUL.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_rename_instrument(
    editor: *mut RtEditor,
    index: usize,
    name: *const c_char,
) -> bool {
    let name = InstrumentName::new(&CStr::from_ptr(name).to_string_lossy());
    (*editor).change_instrument(index, |instrument| {
        instrument.name = name;
        true
    })
}

/// # Safety
/// `editor` must be a live editor.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_sample(
    editor: *const RtEditor,
    instrument: usize,
    slot: usize,
) -> RtSample {
    let sample = (*editor).sample(instrument, slot);
    sample.map(describe).unwrap_or_default()
}

/// # Safety
/// `editor` must be a live editor, and `name` must point to `capacity`
/// writable bytes.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_sample_name(
    editor: *const RtEditor,
    instrument: usize,
    slot: usize,
    name: *mut c_char,
    capacity: usize,
) {
    let sample = (*editor).sample(instrument, slot);
    let text = sample.map(|sample| sample.name.as_str().replace('\0', " "));
    write_text(text.as_deref().unwrap_or_default(), name, capacity);
}

/// # Safety
/// `editor` must be a live editor, and `peaks` must point to `2 * columns`
/// writable floats.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_sample_peaks(
    editor: *const RtEditor,
    instrument: usize,
    slot: usize,
    first: u32,
    last: u32,
    peaks: *mut f32,
    columns: usize,
) {
    let peaks = std::slice::from_raw_parts_mut(peaks, columns * 2);
    peaks.fill(0.0);
    let Some(sample) = (*editor).sample(instrument, slot) else {
        return;
    };
    let value = |index: usize| match &sample.data {
        SampleData::Empty => 0.0,
        SampleData::Pcm8(values) => f32::from(values[index]) / 128.0,
        SampleData::Pcm16(values) => f32::from(values[index]) / 32_768.0,
    };
    let last = (last as usize).min(sample.data.frame_count());
    let first = (first as usize).min(last);
    if first == last {
        return;
    }
    let edge = |column: usize| first + (last - first) * column / columns;
    for (column, pair) in peaks.as_chunks_mut::<2>().0.iter_mut().enumerate() {
        let from = edge(column).min(last - 1);
        let to = edge(column + 1).clamp(from + 1, last);
        let (mut low, mut high) = (value(from), value(from));
        for index in from + 1..to {
            low = low.min(value(index));
            high = high.max(value(index));
        }
        pair.copy_from_slice(&[low, high]);
    }
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_set_sample(
    editor: *mut RtEditor,
    instrument: usize,
    slot: usize,
    settings: RtSample,
) -> bool {
    let Some(kind) = loop_kind(settings.loop_kind) else {
        return false;
    };
    (*editor).change_sample(instrument, slot, |sample| {
        let end = settings.loop_start.checked_add(settings.loop_length);
        let end = end.filter(|end| *end as usize <= sample.data.frame_count());
        let loops = kind != SampleLoopKind::None;
        if settings.volume > MAX_VOLUME || loops && (end.is_none() || settings.loop_length == 0) {
            return false;
        }
        set_loop(sample, kind, settings.loop_start..end.unwrap_or_default());
        // Leave a volume between two steps alone unless it is what changes.
        if settings.volume != describe(sample).volume {
            sample.volume = (u16::from(settings.volume) * 255).div_ceil(64) as u8;
        }
        sample.panning = settings.panning;
        sample.finetune = settings.finetune;
        sample.relative_note = settings.relative_note;
        true
    })
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_change_sample(
    editor: *mut RtEditor,
    instrument: usize,
    slot: usize,
    change: u8,
    first: u32,
    last: u32,
) -> bool {
    (*editor).change_sample(instrument, slot, |sample| {
        process(sample, change, first as usize..last as usize)
    })
}

/// # Safety
/// `editor` must be a live editor that nothing else is using, `frames` must
/// point to `length` readable values, and `name` must end with a NUL.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_load_sample(
    editor: *mut RtEditor,
    instrument: usize,
    slot: usize,
    frames: *const i16,
    length: usize,
    sample_rate: u32,
    name: *const c_char,
) -> bool {
    let frames = std::slice::from_raw_parts(frames, length);
    let name = CStr::from_ptr(name).to_string_lossy();
    (*editor).load_sample(instrument, slot, frames, sample_rate, &name)
}

/// # Safety
/// `editor` must be a live editor.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_envelope(
    editor: *const RtEditor,
    instrument: usize,
    panning: bool,
) -> RtEnvelope {
    (*editor).envelope(instrument, panning).unwrap_or_default()
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_set_envelope(
    editor: *mut RtEditor,
    instrument: usize,
    panning: bool,
    envelope: RtEnvelope,
) -> bool {
    (*editor).set_envelope(instrument, panning, envelope)
}

/// # Safety
/// `editor` must be a live editor.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_fadeout(editor: *const RtEditor, instrument: usize) -> u16 {
    let instrument = (*editor).module().instruments.get(instrument);
    instrument.map_or(0, |instrument| instrument.volume_fadeout >> 1)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_set_fadeout(
    editor: *mut RtEditor,
    instrument: usize,
    fadeout: u16,
) -> bool {
    (*editor).change_instrument(instrument, |instrument| {
        // An instrument without a fadeout has all bits set.
        instrument.volume_fadeout = match fadeout {
            MAX_FADEOUT => u16::MAX,
            fadeout => fadeout.saturating_mul(2),
        };
        fadeout <= MAX_FADEOUT
    })
}

/// # Safety
/// `editor` must be a live editor, and `slots` must point to 96 writable bytes.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_key_map(
    editor: *const RtEditor,
    instrument: usize,
    slots: *mut u8,
) {
    let slots = std::slice::from_raw_parts_mut(slots, KEYS);
    slots.fill(NO_SAMPLE);
    let Some(owner) = (*editor).module().instruments.get(instrument) else {
        return;
    };
    for (slot, key) in slots.iter_mut().zip(&owner.note_sample_map) {
        let place = key.and_then(|key| owner.sample_slots.iter().position(|one| *one == Some(key)));
        let place = place.filter(|place| (*editor).sample_index(instrument, *place).is_some());
        *slot = place.map_or(NO_SAMPLE, |place| place as u8);
    }
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_map_keys(
    editor: *mut RtEditor,
    instrument: usize,
    first: usize,
    last: usize,
    slot: usize,
) -> bool {
    first < last && last <= KEYS && (*editor).map_keys(instrument, first..last, slot)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_remove_sample(
    editor: *mut RtEditor,
    instrument: usize,
    slot: usize,
) -> bool {
    (*editor).remove_sample(instrument, slot)
}

/// # Safety
/// `editor` must be a live editor.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_vibrato(
    editor: *const RtEditor,
    instrument: usize,
) -> RtVibrato {
    let instrument = (*editor).module().instruments.get(instrument);
    instrument.map_or_else(RtVibrato::default, |instrument| RtVibrato {
        waveform: instrument.vibrato.waveform,
        sweep: instrument.vibrato.sweep,
        depth: instrument.vibrato.depth >> 1,
        rate: instrument.vibrato.rate,
    })
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_set_vibrato(
    editor: *mut RtEditor,
    instrument: usize,
    vibrato: RtVibrato,
) -> bool {
    if vibrato.waveform >= VIBRATO_WAVEFORMS || vibrato.depth > MAX_VIBRATO_DEPTH {
        return false;
    }
    (*editor).change_instrument(instrument, |instrument| {
        instrument.vibrato = Vibrato {
            waveform: vibrato.waveform,
            sweep: vibrato.sweep,
            depth: vibrato.depth << 1,
            rate: vibrato.rate,
        };
        true
    })
}

/// # Safety
/// `editor` must be a live editor that nothing else is using, `bytes` must
/// point to `length` readable bytes, and `error` must be null or point to
/// `error_capacity` writable bytes.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_load_instrument(
    editor: *mut RtEditor,
    instrument: usize,
    bytes: *const u8,
    length: usize,
    error: *mut c_char,
    error_capacity: usize,
) -> bool {
    let bytes = if bytes.is_null() {
        &[]
    } else {
        std::slice::from_raw_parts(bytes, length)
    };
    match (*editor).load_instrument(instrument, bytes) {
        Ok(changed) => changed,
        Err(message) => {
            write_text(&message, error, error_capacity);
            false
        }
    }
}

/// # Safety
/// `editor` must be a live editor, `length` must be writable, and `error` must
/// be null or point to `error_capacity` writable bytes.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_write_instrument(
    editor: *const RtEditor,
    instrument: usize,
    length: *mut usize,
    error: *mut c_char,
    error_capacity: usize,
) -> *mut u8 {
    let module = (*editor).module();
    let written = match module.instruments.get(instrument) {
        Some(owner) => write_xi_instrument(module, owner)
            .map_err(|_| "This instrument does not fit into an XI file."),
        None => Err("There is no such instrument."),
    };
    match written {
        Ok(bytes) => {
            *length = bytes.len();
            Box::into_raw(bytes.into_boxed_slice()).cast()
        }
        Err(message) => {
            *length = 0;
            write_text(message, error, error_capacity);
            std::ptr::null_mut()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::editor::{
        rt_bytes_free, rt_editor_free, rt_editor_instrument_count, rt_editor_new, rt_editor_open,
        rt_editor_set_note, rt_editor_song, rt_editor_undo, RtCell,
    };
    use crate::export::rt_editor_write_xm;
    use crate::{rt_song_free, rt_song_update};
    use std::ptr::null_mut;

    struct Editor(*mut RtEditor);

    impl Editor {
        fn new() -> Self {
            Self(rt_editor_new())
        }

        fn load(&self, instrument: usize, frames: &[i16], rate: u32) -> bool {
            let (data, length) = (frames.as_ptr(), frames.len());
            unsafe {
                let name = c"Mine".as_ptr();
                rt_editor_load_sample(self.0, instrument, 0, data, length, rate, name)
            }
        }

        fn sample(&self, instrument: usize) -> RtSample {
            unsafe { rt_editor_sample(self.0, instrument, 0) }
        }

        fn frames(&self, instrument: usize) -> Vec<i16> {
            unsafe { frames(&(*self.0).sample(instrument, 0).unwrap().data) }
        }

        fn change(&self, instrument: usize, change: u8, range: Range<u32>) -> bool {
            let Range { start, end } = range;
            unsafe { rt_editor_change_sample(self.0, instrument, 0, change, start, end) }
        }

        fn saved(&self) -> Self {
            let mut length = 0;
            unsafe {
                let bytes = rt_editor_write_xm(self.0, &mut length, null_mut(), 0, null_mut(), 0);
                assert!(!bytes.is_null());
                let editor = rt_editor_open(bytes, length, null_mut(), 0);
                rt_bytes_free(bytes, length);
                assert!(!editor.is_null());
                Self(editor)
            }
        }

        fn undo(&self) {
            assert!(unsafe { rt_editor_undo(self.0) });
        }
    }

    impl Drop for Editor {
        fn drop(&mut self) {
            unsafe { rt_editor_free(self.0) };
        }
    }

    #[test]
    fn instruments_are_copied_and_swapped() {
        let editor = Editor::new();
        let cell = RtCell {
            order: 0,
            row: 0,
            channel: 0,
        };
        unsafe {
            let count = rt_editor_instrument_count(editor.0);
            assert!(rt_editor_set_note(editor.0, cell, 49, 1));
            assert!(!rt_editor_duplicate_instrument(editor.0, count));
            assert!(rt_editor_duplicate_instrument(editor.0, 0));
            assert_eq!(editor.frames(count), editor.frames(0));
            let old = editor.frames(0);
            assert!(editor.change(count, SILENCE, 0..8));
            assert_ne!(editor.frames(count), old);
            assert_eq!(editor.frames(0), old, "has samples of its own");
            assert_eq!(editor.saved().frames(count), editor.frames(count));

            let silenced = editor.frames(count);
            assert!(!rt_editor_swap_instruments(editor.0, 0, 0));
            assert!(!rt_editor_swap_instruments(editor.0, 0, count + 1));
            assert!(rt_editor_swap_instruments(editor.0, 0, count));
            assert_eq!(editor.frames(0), silenced);
            assert_eq!(editor.frames(count), old);
            let pattern = &(*editor.0).module().patterns[0];
            let number = usize::from(pattern.cell(0, 0).unwrap().instrument);
            assert_eq!(number, count + 1, "the note sounds as before");
        }
    }

    #[test]
    fn a_new_instrument_gets_a_sample_and_is_saved() {
        let editor = Editor::new();
        unsafe {
            let new = rt_editor_instrument_count(editor.0);
            assert!(rt_editor_add_instrument(editor.0));
            assert_eq!(editor.sample(new), RtSample::default(), "no sample yet");
            assert!(!editor.change(new, REVERSE, 0..1));
            assert!(!editor.load(new, &[], 44_100));
            assert!(!editor.load(new, &[1], 0));
            assert!(!editor.load(new + 1, &[1], 44_100));
            assert!(editor.load(new, &[100, -200, 300], 44_100));
            assert!(rt_editor_rename_instrument(
                editor.0,
                new,
                c"Voice".as_ptr()
            ));

            let saved = editor.saved();
            assert_eq!(rt_editor_instrument_count(saved.0), new + 1);
            assert_eq!(saved.frames(new), [100, -200, 300]);
            assert_eq!(saved.sample(new), editor.sample(new));
            let instrument = &(*saved.0).module().instruments[new];
            assert_eq!(instrument.name.as_str(), "Voice");
            assert!(instrument.note_sample_map.iter().all(Option::is_some));

            // The song's own instruments keep their sounds.
            assert_eq!(saved.frames(0), Editor::new().frames(0));
            while rt_editor_add_instrument(editor.0) {}
            assert_eq!(rt_editor_instrument_count(editor.0), MAX_INSTRUMENTS);
            assert_eq!(
                rt_editor_instrument_count(editor.saved().0),
                MAX_INSTRUMENTS
            );
        }
    }

    #[test]
    fn keys_are_split_between_samples() {
        let editor = Editor::new();
        let keys = |editor: &Editor, instrument| {
            let mut slots = [0; KEYS];
            unsafe { rt_editor_key_map(editor.0, instrument, slots.as_mut_ptr()) };
            slots
        };
        let load = |slot, frames: &[i16]| unsafe {
            let (data, length) = (frames.as_ptr(), frames.len());
            rt_editor_load_sample(editor.0, 0, slot, data, length, 8_363, c"Next".as_ptr())
        };
        let frames_at = |editor: &Editor, slot| unsafe {
            (*editor.0).sample(0, slot).map(|one| frames(&one.data))
        };
        let first = editor.frames(0);
        assert_eq!(keys(&editor, 0), [0; KEYS]);
        assert_eq!(keys(&editor, 99), [NO_SAMPLE; KEYS]);
        unsafe {
            assert!(!rt_editor_map_keys(editor.0, 0, 48, 96, 1), "no sample");
            assert!(load(1, &[7, 8]));
            assert_eq!(keys(&editor, 0), [0; KEYS], "keys stay where they are");
            assert!(rt_editor_map_keys(editor.0, 0, 48, 96, 1));
            assert!(!rt_editor_map_keys(editor.0, 0, 48, 96, 1), "no change");
            assert!(!rt_editor_map_keys(editor.0, 0, 48, 97, 0));
            assert!(!rt_editor_map_keys(editor.0, 0, 9, 9, 1));
            let mut split = [0; KEYS];
            split[48..].fill(1);
            assert_eq!(keys(&editor, 0), split);
            let saved = editor.saved();
            assert_eq!(keys(&saved, 0), split);
            assert_eq!(frames_at(&saved, 1).unwrap(), [7, 8]);

            // The keys of a sample that goes away play one that is left.
            assert!(rt_editor_remove_sample(editor.0, 0, 0));
            assert!(!rt_editor_remove_sample(editor.0, 0, 0));
            assert_eq!(keys(&editor, 0), [1; KEYS]);
            assert_eq!(keys(&editor.saved(), 0), [1; KEYS]);
            assert_eq!(editor.frames(1), Editor::new().frames(1));
            assert!(load(0, &[3]));
            assert_eq!(keys(&editor, 0), [1; KEYS]);
            assert!(rt_editor_remove_sample(editor.0, 0, 1));
            assert_eq!(keys(&editor, 0), [0; KEYS]);
            assert!(rt_editor_remove_sample(editor.0, 0, 0));
            assert_eq!(keys(&editor, 0), [NO_SAMPLE; KEYS]);
            assert!(load(0, &[4]));
            assert_eq!(keys(&editor, 0), [0; KEYS]);
            for _ in 0..5 {
                editor.undo();
            }
            assert_eq!(keys(&editor, 0), split);
            assert_eq!(frames_at(&editor, 0).unwrap(), first);
        }
    }

    #[test]
    fn vibrato_is_set_and_saved() {
        let editor = Editor::new();
        let vibrato = RtVibrato {
            waveform: 3,
            sweep: 20,
            depth: 15,
            rate: 63,
        };
        unsafe {
            assert!(rt_editor_set_vibrato(editor.0, 1, vibrato));
            assert!(!rt_editor_set_vibrato(editor.0, 1, vibrato), "no change");
            for wrong in [
                RtVibrato {
                    waveform: 4,
                    ..vibrato
                },
                RtVibrato {
                    depth: 128,
                    ..vibrato
                },
            ] {
                assert!(!rt_editor_set_vibrato(editor.0, 1, wrong));
            }
            assert!(!rt_editor_set_vibrato(editor.0, 99, vibrato));
            assert_eq!(rt_editor_vibrato(editor.saved().0, 1), vibrato);
            assert_eq!(rt_editor_vibrato(editor.0, 0), RtVibrato::default());
            assert_eq!(rt_editor_vibrato(editor.0, 99), RtVibrato::default());
        }
    }

    #[test]
    fn an_instrument_moves_to_another_song_as_a_file() {
        let (from, to) = (Editor::new(), Editor::new());
        let mut reason = [0 as c_char; 100];
        unsafe {
            let vibrato = RtVibrato {
                depth: 4,
                rate: 9,
                ..RtVibrato::default()
            };
            assert!(from.load(3, &[5, -6, 7], 22_050));
            assert!(rt_editor_set_vibrato(from.0, 3, vibrato));
            let mut length = 0;
            let file = rt_editor_write_instrument(from.0, 3, &mut length, null_mut(), 0);
            assert!(!file.is_null());
            let load = |instrument, length, reason: &mut [c_char]| {
                let (text, capacity) = (reason.as_mut_ptr(), reason.len());
                rt_editor_load_instrument(to.0, instrument, file, length, text, capacity)
            };
            let samples = (*to.0).module().samples.len();
            let neighbours = (to.frames(0), to.frames(2));
            assert!(load(1, length, &mut reason));
            assert_eq!((*to.0).module().samples.len(), samples, "slots are reused");
            assert_eq!(to.frames(1), [5, -6, 7]);
            assert_eq!((to.frames(0), to.frames(2)), neighbours);

            // An instrument without samples gets places of its own.
            let new = rt_editor_instrument_count(to.0);
            assert!(rt_editor_add_instrument(to.0));
            assert!(load(new, length, &mut reason));
            let saved = to.saved();
            for index in [1, new] {
                assert_eq!(saved.frames(index), [5, -6, 7]);
                assert_eq!(saved.sample(index), from.sample(3));
                assert_eq!(rt_editor_vibrato(saved.0, index), vibrato);
                let keys = &(*saved.0).module().instruments[index].note_sample_map;
                assert!(keys.iter().all(Option::is_some));
            }
            assert_eq!(reason[0], 0);

            assert!(!load(1, length - 1, &mut reason));
            let text = CStr::from_ptr(reason.as_ptr()).to_str().unwrap();
            assert_eq!(text, "This XI file is damaged.");
            assert!(!load(1, 5, &mut reason));
            let text = CStr::from_ptr(reason.as_ptr()).to_str().unwrap();
            assert_eq!(text, "This is not an XI instrument.");
            rt_bytes_free(file, length);
            to.undo();
            to.undo();
            to.undo();
            assert_eq!(to.frames(1), Editor::new().frames(1));
        }
    }

    #[test]
    fn deleting_an_instrument_renumbers_the_notes() {
        let editor = Editor::new();
        let cell = |row| RtCell {
            order: 0,
            row,
            channel: 0,
        };
        unsafe {
            assert!(rt_editor_set_note(editor.0, cell(0), 49, 2));
            assert!(rt_editor_set_note(editor.0, cell(1), 49, 3));
            let third = editor.frames(2);
            assert!(rt_editor_delete_instrument(editor.0, 1));
            let pattern = &(*editor.0).module().patterns[0];
            assert_eq!(pattern.cell(0, 0).unwrap().instrument, 0);
            assert_eq!(pattern.cell(0, 1).unwrap().instrument, 2);
            assert_eq!(editor.frames(1), third);
            while rt_editor_delete_instrument(editor.0, 0) {}
            assert_eq!(rt_editor_instrument_count(editor.0), 1);
        }
    }

    #[test]
    fn loaded_samples_play_at_their_own_pitch() {
        for rate in [8_000_u32, 11_025, 22_050, 44_100, 48_000, 96_000] {
            let editor = Editor::new();
            let wave = |frame: u32| {
                let phase = f64::from(frame) / f64::from(rate) * 261.63 * std::f64::consts::TAU;
                (phase.sin() * 20_000.0) as i16
            };
            assert!(editor.load(0, &(0..rate * 2).map(wave).collect::<Vec<_>>(), rate));
            let (mut left, mut right) = (vec![0.0_f32; 48_000], vec![0.0_f32; 48_000]);
            unsafe {
                let preview = crate::preview::rt_preview_new(editor.0);
                crate::preview::rt_preview_note(preview, 1, 49);
                let (l, r) = (left.as_mut_ptr(), right.as_mut_ptr());
                crate::preview::rt_preview_render(preview, 48_000, l, r, left.len());
                crate::preview::rt_preview_free(preview);
            }
            let periods = left.windows(2).filter(|w| w[0] < 0.0 && w[1] >= 0.0);
            let periods = periods.count();
            assert!((260..=263).contains(&periods), "{rate} Hz: {periods}");
        }
    }

    #[test]
    fn samples_are_changed_and_loops_follow() {
        let editor = Editor::new();
        let ramp: Vec<i16> = (0..10).map(|frame| frame * 100).collect();
        assert!(editor.load(0, &ramp, 8_363));
        let looped = RtSample {
            loop_kind: 1,
            loop_start: 4,
            loop_length: 4,
            volume: 40,
            panning: 10,
            finetune: -5,
            relative_note: 3,
            length: 10,
        };
        let set = |settings| unsafe { rt_editor_set_sample(editor.0, 0, 0, settings) };
        assert!(set(looped));
        assert_eq!(editor.sample(0), looped);
        assert_eq!(editor.saved().sample(0), looped);
        assert!(!set(looped), "nothing changes");
        for wrong in [
            RtSample {
                loop_length: 7,
                ..looped
            },
            RtSample {
                loop_length: 0,
                ..looped
            },
            RtSample {
                loop_start: u32::MAX,
                ..looped
            },
            RtSample {
                loop_kind: 3,
                ..looped
            },
            RtSample {
                volume: 65,
                ..looped
            },
        ] {
            assert!(!set(wrong), "{wrong:?}");
        }

        let loop_of = |editor: &Editor| {
            let sample = editor.sample(0);
            (sample.loop_kind, sample.loop_start, sample.loop_length)
        };
        for (change, range, expected) in [
            (CUT, 0..2, (1, 2, 4)),
            (CUT, 5..7, (1, 4, 2)),
            (CUT, 8..10, (1, 4, 4)),
            (CUT, 3..9, (0, 0, 0)),
            (CROP, 2..10, (1, 2, 4)),
            (CROP, 6..10, (1, 0, 2)),
            (CROP, 0..3, (0, 0, 0)),
        ] {
            let kept = if change == CUT {
                10 - range.len()
            } else {
                range.len()
            };
            assert!(editor.change(0, change, range.clone()));
            assert_eq!(loop_of(&editor), expected, "{change} {range:?}");
            assert_eq!(editor.frames(0).len(), kept);
            editor.undo();
            assert_eq!(editor.sample(0), looped);
        }
        for (change, range) in [(CUT, 0..10), (REVERSE, 3..3), (CROP, 5..11), (7, 0..10)] {
            assert!(!editor.change(0, change, range.clone()), "{change}");
        }
        #[allow(clippy::reversed_empty_ranges)]
        let backwards = 6..2;
        assert!(!editor.change(0, SILENCE, backwards));

        assert!(editor.change(0, REVERSE, 1..4));
        assert_eq!(editor.frames(0)[..5], [0, 300, 200, 100, 400]);
        assert!(editor.change(0, SILENCE, 0..2));
        assert_eq!(editor.frames(0)[..3], [0, 0, 200]);
        assert!(editor.change(0, NORMALIZE, 0..10));
        assert_eq!(editor.frames(0)[9], i16::MAX);
        assert!(!editor.change(0, NORMALIZE, 0..2), "silent");
        assert!(editor.change(0, FADE_OUT, 5..10));
        assert_eq!(editor.frames(0)[9], 0);
        assert!(editor.change(0, FADE_IN, 2..5));
        assert_eq!(editor.frames(0)[2], 0);
    }

    #[test]
    fn eight_bit_samples_stay_exact() {
        let mut sample = Sample {
            data: SampleData::pcm8(vec![-128, -1, 0, 1, 127]),
            ..Sample::default()
        };
        assert!(process(&mut sample, REVERSE, 0..5));
        assert_eq!(sample.data, SampleData::pcm8(vec![127, 1, 0, -1, -128]));
    }

    #[test]
    fn peaks_cover_every_frame() {
        let editor = Editor::new();
        let mut frames = vec![0_i16; 1_000];
        frames[333] = 16_384;
        frames[999] = -32_768;
        assert!(editor.load(0, &frames, 8_363));
        let peaks = |first, last, columns: usize| {
            let mut peaks = vec![9.0_f32; columns * 2];
            unsafe {
                let data = peaks.as_mut_ptr();
                rt_editor_sample_peaks(editor.0, 0, 0, first, last, data, columns);
            }
            peaks
        };
        let all = peaks(0, 1_000, 7);
        assert_eq!(all.iter().copied().fold(0.0, f32::max), 0.5);
        assert_eq!(all.iter().copied().fold(0.0, f32::min), -1.0);
        assert_eq!(peaks(333, 334, 3), [0.5; 6], "more columns than frames");
        assert_eq!(peaks(2_000, 3_000, 2), [0.0; 4]);
        assert_eq!(peaks(9, 3, 2), [0.0; 4]);
    }

    #[test]
    fn envelopes_are_checked_and_saved() {
        let editor = Editor::new();
        let mut envelope = RtEnvelope {
            count: 3,
            sustain: 1,
            loop_start: 0,
            loop_end: 2,
            flags: 7,
            ..RtEnvelope::default()
        };
        for (point, (tick, value)) in envelope.points.iter_mut().zip([(0, 64), (10, 32), (40, 0)]) {
            *point = RtEnvelopePoint { tick, value };
        }
        unsafe {
            for panning in [false, true] {
                assert!(rt_editor_set_envelope(editor.0, 0, panning, envelope));
                assert!(!rt_editor_set_envelope(editor.0, 0, panning, envelope));
                assert_eq!(rt_editor_envelope(editor.0, 0, panning), envelope);
                assert_eq!(rt_editor_envelope(editor.saved().0, 0, panning), envelope);
            }
            let refused = |change: &dyn Fn(&mut RtEnvelope)| {
                let mut wrong = envelope;
                change(&mut wrong);
                assert!(
                    !rt_editor_set_envelope(editor.0, 0, false, wrong),
                    "{wrong:?}"
                );
            };
            refused(&|envelope| envelope.count = 13);
            refused(&|envelope| envelope.count = 0);
            refused(&|envelope| envelope.sustain = 3);
            refused(&|envelope| envelope.loop_end = 3);
            refused(&|envelope| envelope.loop_start = 3);
            refused(&|envelope| envelope.points[1].tick = 41);
            refused(&|envelope| envelope.points[1].value = 65);

            assert!(rt_editor_set_fadeout(editor.0, 0, 0x123));
            assert!(!rt_editor_set_fadeout(editor.0, 0, MAX_FADEOUT + 1));
            assert!(!rt_editor_set_fadeout(editor.0, 99, 1));
            assert_eq!(rt_editor_fadeout(editor.saved().0, 0), 0x123);
            assert!(rt_editor_set_fadeout(editor.0, 0, MAX_FADEOUT));
            assert_eq!(rt_editor_fadeout(editor.saved().0, 0), MAX_FADEOUT);
        }
    }

    #[test]
    fn a_playing_song_takes_new_samples_but_not_new_envelopes() {
        let editor = Editor::new();
        unsafe {
            let song = rt_editor_song(editor.0, 0, 0, null_mut(), 0);
            assert!(editor.load(0, &[1, 2, 3], 8_363));
            assert!(rt_song_update(song, editor.0));
            let envelope = RtEnvelope {
                count: 1,
                flags: ENVELOPE_ON,
                ..RtEnvelope::default()
            };
            assert!(rt_editor_set_envelope(editor.0, 0, false, envelope));
            assert!(!rt_song_update(song, editor.0));
            rt_song_free(song);
        }
    }
}
