//! Fits the instruments of a song into those of an XM. A sample there has one
//! volume and panning, and a key always plays the same sample.

use super::{Song, MIDDLE_C, NOTES};
use crate::effects::{volume_255, PAN_CENTER};
use crate::s3m::sample::tuning as amiga_tuning;
use rustytracker_core::{
    Envelope, EnvelopePoint, Filter, Instrument, InstrumentName, Sample, SampleData, SampleName,
    DEFAULT_INSTRUMENTS, DEFAULT_SAMPLE_COUNT, MAX_XM_NOTES, NOTES_PER_OCTAVE,
    SAMPLES_PER_INSTRUMENT,
};
use std::collections::HashMap;

pub(crate) const ENVELOPE_ON: u8 = 1;
pub(crate) const ENVELOPE_SUSTAINS: u8 = 2;
pub(crate) const ENVELOPE_LOOPS: u8 = 4;
const MAX_POINTS: usize = 12;
const FULL_ENVELOPE: u16 = 256;
/// A released note loses its fadeout out of this in every tick.
const FULL_FADE: u16 = 1024;
const FADE_SCALE: u16 = 64;
const MIDDLE_C_RATE: f64 = 8363.0;
/// The key of an XM that is `MIDDLE_C`.
const MIDDLE_KEY: i32 = 49;

/// A sample as an instrument of an XM has it.
#[derive(Clone, Copy, PartialEq, Eq)]
struct Slot {
    sample: usize,
    pan: u8,
    /// Added to its notes, for those an XM has no key for.
    octaves: i8,
}

struct Bank {
    /// The instrument of the song it stands for.
    source: usize,
    slots: Vec<Slot>,
    keys: [Option<u8>; MAX_XM_NOTES as usize],
}

/// What a note of the song plays.
#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) struct Voice {
    pub(crate) source: usize,
    pub(crate) sample: usize,
    pub(crate) note: u8,
}

/// How an XM plays it.
#[derive(Clone, Copy)]
pub(crate) struct Played {
    pub(crate) instrument: u8,
    pub(crate) key: u8,
    pub(crate) pan: u8,
}

pub(crate) struct Banks<'a> {
    song: &'a Song,
    banks: Vec<Bank>,
}

impl<'a> Banks<'a> {
    pub(crate) fn new(song: &'a Song) -> Self {
        let count = if song.has_instruments {
            song.instruments.len()
        } else {
            song.samples.len()
        };
        Self {
            song,
            banks: (0..count).map(Bank::new).collect(),
        }
    }

    /// What `note` plays with instrument `number`, if that has a sample for it.
    pub(crate) fn voice(&self, number: u8, note: u8) -> Option<Voice> {
        let source = usize::from(number).checked_sub(1)?;
        let (note, sample) = if self.song.has_instruments {
            let keys = &self.song.instruments.get(source)?.keys;
            let &(note, sample) = keys.get(usize::from(note))?;
            (note, usize::from(sample).checked_sub(1)?)
        } else {
            (note, source)
        };
        let has_sound = self.song.samples.get(sample)?.data.frame_count() > 0;
        has_sound.then_some(Voice {
            source,
            sample,
            note,
        })
    }

    /// The panning that `voice` brings along.
    pub(crate) fn own_pan(&self, voice: Voice) -> Option<u8> {
        if !self.song.is_stereo {
            return None;
        }
        let instrument = self.song.instruments.get(voice.source);
        let sample = self.song.samples[voice.sample].pan;
        sample.or(instrument.and_then(|instrument| instrument.pan))
    }

    /// Finds a key for `voice`, best with the panning `pan`. Unless
    /// `needs_pan`, another panning will do.
    pub(crate) fn play(&mut self, voice: Voice, pan: u8, needs_pan: bool) -> Played {
        let (key, octaves) = key_for_note(voice.note);
        let wanted = Slot {
            sample: voice.sample,
            pan,
            octaves,
        };
        let is_same = |slot: &Slot| (slot.sample, slot.octaves) == (wanted.sample, wanted.octaves);
        let exact = self.find(voice.source, key, |slot| *slot == wanted);
        let known = exact.or_else(|| {
            let found = self.find(voice.source, key, is_same);
            found.filter(|_| !needs_pan)
        });
        let place = known
            .or_else(|| self.add(voice.source, key, wanted))
            .or_else(|| self.find(voice.source, key, is_same));
        let (bank, slot) = place.unwrap_or((voice.source, 0));
        let pan = self.banks[bank]
            .slots
            .get(slot)
            .map_or(pan, |slot| slot.pan);
        Played {
            instrument: bank as u8 + 1,
            key,
            pan,
        }
    }

    /// The bank and slot that play what fits on `key`, taking the key if it is free.
    fn find(
        &mut self,
        source: usize,
        key: u8,
        fits: impl Fn(&Slot) -> bool,
    ) -> Option<(usize, usize)> {
        let key = usize::from(key) - 1;
        for (index, bank) in self.banks.iter_mut().enumerate() {
            if bank.source != source {
                continue;
            }
            let slot = match bank.keys[key] {
                Some(slot) => Some(usize::from(slot)).filter(|&slot| fits(&bank.slots[slot])),
                None => bank.slots.iter().position(&fits),
            };
            if let Some(slot) = slot {
                bank.keys[key] = Some(slot as u8);
                return Some((index, slot));
            }
        }
        None
    }

    fn add(&mut self, source: usize, key: u8, slot: Slot) -> Option<(usize, usize)> {
        let key = usize::from(key) - 1;
        let has_room = |bank: &Bank| {
            bank.source == source
                && bank.keys[key].is_none()
                && bank.slots.len() < SAMPLES_PER_INSTRUMENT
        };
        let index = match self.banks.iter().position(has_room) {
            Some(index) => index,
            None if self.banks.len() < DEFAULT_INSTRUMENTS => {
                self.banks.push(Bank::new(source));
                self.banks.len() - 1
            }
            None => return None,
        };
        let bank = &mut self.banks[index];
        bank.slots.push(slot);
        bank.keys[key] = Some(bank.slots.len() as u8 - 1);
        Some((index, bank.slots.len() - 1))
    }

    pub(crate) fn finish(mut self) -> (Vec<Instrument>, Vec<Sample>) {
        self.fill_keys();
        let mut instruments = (0..DEFAULT_INSTRUMENTS)
            .map(Instrument::empty)
            .collect::<Vec<_>>();
        let mut samples = vec![Sample::default(); DEFAULT_SAMPLE_COUNT];
        let mut scaled = HashMap::new();
        for (index, bank) in self.banks.iter().enumerate() {
            let first = index * SAMPLES_PER_INSTRUMENT;
            let instrument = &mut instruments[index];
            self.set_up(instrument, bank);
            for (key, slot) in bank.keys.iter().enumerate() {
                let slot = slot.unwrap_or(0);
                instrument.note_sample_map[key] = Some(first + usize::from(slot));
            }
            for (place, slot) in bank.slots.iter().enumerate() {
                samples[first + place] = self.sample(bank.source, slot, &mut scaled);
            }
        }
        (instruments, samples)
    }

    /// Gives the keys the song does not play what they play in the original.
    fn fill_keys(&mut self) {
        for source in 0..self.banks.len() {
            if self.banks[source].source != source {
                break;
            }
            for note in 0..NOTES as u8 {
                let (key, octaves) = key_for_note(note);
                let is_free = self.banks[source].keys[usize::from(key) - 1].is_none();
                let voice = self.voice(source as u8 + 1, note);
                let Some(voice) = voice.filter(|v| octaves == 0 && is_free && v.note == note)
                else {
                    continue;
                };
                let slot = Slot {
                    sample: voice.sample,
                    pan: self.own_pan(voice).unwrap_or(PAN_CENTER),
                    octaves,
                };
                let bank = &mut self.banks[source];
                let known = bank
                    .slots
                    .iter()
                    .position(|s| s.sample == slot.sample && s.octaves == 0);
                let place = known.or_else(|| {
                    (bank.slots.len() < SAMPLES_PER_INSTRUMENT).then(|| {
                        bank.slots.push(slot);
                        bank.slots.len() - 1
                    })
                });
                bank.keys[usize::from(key) - 1] = place.map(|place| place as u8);
            }
        }
    }

    fn set_up(&self, instrument: &mut Instrument, bank: &Bank) {
        let first = bank
            .slots
            .first()
            .map(|slot| &self.song.samples[slot.sample]);
        if let Some(sample) = first {
            instrument.vibrato = sample.vibrato;
        }
        instrument.filter = self.song.has_filter.then(Filter::default);
        let Some(source) = self.song.instruments.get(bank.source) else {
            let sample = &self.song.samples[bank.source];
            instrument.name = InstrumentName::new(&sample.name);
            instrument.volume_fadeout = 0;
            return;
        };
        instrument.name = InstrumentName::new(&source.name);
        instrument.volume_fadeout = source.fadeout.saturating_mul(FADE_SCALE);
        instrument.volume_envelope = simplify(ending(&source.volume_envelope, source.fadeout));
        instrument.filter = self.song.has_filter.then_some(source.filter);
        instrument.pitch_envelope = source.pitch_envelope.clone();
        if self.song.is_stereo {
            instrument.panning_envelope = simplify(source.pan_envelope.clone());
        }
    }

    fn sample(
        &self,
        source: usize,
        slot: &Slot,
        scaled: &mut HashMap<(usize, u32), SampleData>,
    ) -> Sample {
        let sample = &self.song.samples[slot.sample];
        let volume = self.song.instruments.get(source).map_or(128, |i| i.volume);
        let gain = u32::from(sample.global_volume) * u32::from(volume);
        let data = scaled
            .entry((slot.sample, gain))
            .or_insert_with(|| scale(&sample.data, gain));
        let (note, finetune) = if self.song.is_linear {
            linear_tuning(sample.rate)
        } else {
            amiga_tuning(sample.rate)
        };
        Sample {
            name: SampleName::new(&sample.name),
            length: data.frame_count() as u32,
            loop_start: sample.loop_start,
            loop_length: sample.loop_length,
            loop_kind: sample.loop_kind,
            volume: volume_255(sample.volume),
            panning: slot.pan,
            finetune,
            relative_note: note.saturating_add(slot.octaves * NOTES_PER_OCTAVE as i8),
            data: data.clone(),
            ..Sample::default()
        }
    }
}

impl Bank {
    fn new(source: usize) -> Self {
        Self {
            source,
            slots: Vec::new(),
            keys: [None; MAX_XM_NOTES as usize],
        }
    }
}

/// The key of an XM for a note, and the octaves it is away from it.
pub(crate) fn key_for_note(note: u8) -> (u8, i8) {
    let octave = i32::from(NOTES_PER_OCTAVE);
    let mut key = i32::from(note) - i32::from(MIDDLE_C) + MIDDLE_KEY;
    let mut octaves = 0;
    while key < 1 {
        (key, octaves) = (key + octave, octaves - 1);
    }
    while key > MAX_XM_NOTES.into() {
        (key, octaves) = (key - octave, octaves + 1);
    }
    (key as u8, octaves)
}

/// The relative note and finetune that play middle C at `rate`.
fn linear_tuning(rate: u32) -> (i8, i8) {
    if rate == 0 {
        return (0, 0);
    }
    let notes = (f64::from(rate) / MIDDLE_C_RATE).log2() * f64::from(NOTES_PER_OCTAVE);
    let note = notes.round();
    let finetune = ((notes - note) * 128.0).round();
    (
        note.clamp(-96.0, 95.0) as i8,
        finetune.clamp(-128.0, 127.0) as i8,
    )
}

/// Turns the volume down to `gain` of 64 times 128.
fn scale(data: &SampleData, gain: u32) -> SampleData {
    const FULL: i32 = 64 * 128;
    let gain = gain as i32;
    match data {
        _ if gain >= FULL => data.clone(),
        SampleData::Empty => SampleData::Empty,
        SampleData::Pcm8(frames) => {
            // More bits, or quiet samples would become noise.
            let scaled = frames
                .iter()
                .map(|&f| (i32::from(f) * 256 * gain / FULL) as i16);
            SampleData::pcm16(scaled.collect())
        }
        SampleData::Pcm16(frames) => {
            let scaled = frames.iter().map(|&f| (i32::from(f) * gain / FULL) as i16);
            SampleData::pcm16(scaled.collect())
        }
    }
}

/// An XM cuts a released note without an envelope, and does not fade out at
/// the end of one, so this adds what is missing.
fn ending(envelope: &Envelope, fadeout: u16) -> Envelope {
    let mut envelope = envelope.clone();
    if envelope.points.is_empty() {
        let point = |frame| EnvelopePoint {
            frame,
            value: FULL_ENVELOPE,
        };
        envelope.points = vec![point(0), point(1)];
        envelope.flags = ENVELOPE_ON;
    } else if envelope.flags & (ENVELOPE_SUSTAINS | ENVELOPE_LOOPS) == 0 && fadeout > 0 {
        let last = envelope.points[envelope.points.len() - 1];
        if last.value > 0 {
            envelope.points.push(EnvelopePoint {
                frame: last.frame.saturating_add(FULL_FADE.div_ceil(fadeout)),
                value: 0,
            });
        }
    }
    envelope.point_count = envelope.points.len() as u8;
    envelope
}

/// Leaves out the points that change the shape least, until an XM has room.
fn simplify(mut envelope: Envelope) -> Envelope {
    while envelope.points.len() > MAX_POINTS {
        let kept = [
            envelope.sustain_point,
            envelope.loop_start_point,
            envelope.loop_end_point,
        ];
        let error = |index: usize| {
            let [a, b, c] = [index - 1, index, index + 1].map(|i| envelope.points[i]);
            let width = f64::from(c.frame) - f64::from(a.frame);
            let part = (f64::from(b.frame) - f64::from(a.frame)) / width.max(1.0);
            let line = f64::from(a.value) + (f64::from(c.value) - f64::from(a.value)) * part;
            (f64::from(b.value) - line).abs() * width
        };
        let inner = (1..envelope.points.len() - 1).filter(|&i| !kept.contains(&(i as u8)));
        let Some(index) = inner.min_by(|&a, &b| error(a).total_cmp(&error(b))) else {
            break;
        };
        envelope.points.remove(index);
        let shift = |point: &mut u8| *point -= u8::from(usize::from(*point) > index);
        shift(&mut envelope.sustain_point);
        shift(&mut envelope.loop_start_point);
        shift(&mut envelope.loop_end_point);
    }
    envelope.point_count = envelope.points.len() as u8;
    envelope
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_note_has_a_key() {
        assert_eq!(key_for_note(60), (49, 0));
        assert_eq!(key_for_note(12), (1, 0));
        assert_eq!(key_for_note(11), (12, -1));
        assert_eq!(key_for_note(107), (96, 0));
        assert_eq!(key_for_note(119), (96, 1));
    }

    #[test]
    fn long_envelopes_keep_their_shape_and_marks() {
        let point = |frame: u16| EnvelopePoint {
            frame: frame * 10,
            value: if frame == 7 { 256 } else { 0 },
        };
        let envelope = simplify(Envelope {
            points: (0..20).map(point).collect(),
            sustain_point: 7,
            loop_start_point: 15,
            loop_end_point: 19,
            ..Envelope::default()
        });
        assert_eq!(envelope.points.len(), MAX_POINTS);
        let at = |index: u8| envelope.points[usize::from(index)];
        assert_eq!(at(envelope.sustain_point), point(7));
        assert_eq!(at(envelope.loop_start_point), point(15));
        assert_eq!(at(envelope.loop_end_point), point(19));
    }
}
