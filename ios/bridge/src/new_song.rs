//! An empty song with a small set of instruments, all computed here.

use rustytracker_core::{
    Instrument, InstrumentName, Module, ModuleTitle, Pattern, Sample, SampleData, SampleLoopKind,
    SampleName, DEFAULT_EFFECT_SLOTS, DEFAULT_PATTERN_ROWS, DEFAULT_SONG_CHANNELS,
};
use std::f32::consts::TAU;

/// An XM sample plays at this rate when its note is C-4, so a wave of 32
/// frames sounds as middle C.
const RATE_AT_C4: f32 = 8_363.0;
const OCTAVE: i8 = 12;
const PEAK: f32 = 30_000.0;

/// One period of a wave, an octave up for twice the detail.
fn wave(shape: impl Fn(f32) -> f32) -> Sample {
    const FRAMES: u32 = 64;
    let frames = (0..FRAMES).map(|frame| shape(frame as f32 / FRAMES as f32));
    Sample {
        loop_length: FRAMES,
        loop_kind: SampleLoopKind::Forward,
        ..sample(frames)
    }
}

/// A sound of `seconds` that dies away; `shape` gets the time in seconds and
/// a random value.
fn hit(seconds: f32, shape: impl Fn(f32, f32) -> f32) -> Sample {
    let rate = RATE_AT_C4 * 2.0;
    let mut noise = 0x2f6b_1d35_u32;
    let frames = (0..(seconds * rate) as u32).map(|frame| {
        // Xorshift: the same noise in every song.
        noise ^= noise << 13;
        noise ^= noise >> 17;
        noise ^= noise << 5;
        let time = frame as f32 / rate;
        shape(time, noise as f32 / u32::MAX as f32 * 2.0 - 1.0) * (1.0 - time / seconds)
    });
    sample(frames)
}

fn sample(frames: impl Iterator<Item = f32>) -> Sample {
    let data: Vec<i16> = frames
        .map(|value| (value.clamp(-1.0, 1.0) * PEAK) as i16)
        .collect();
    Sample {
        length: data.len() as u32,
        relative_note: OCTAVE,
        data: SampleData::pcm16(data),
        ..Sample::default()
    }
}

fn instruments() -> Vec<(&'static str, Sample)> {
    let sine = |phase: f32| (phase * TAU).sin();
    vec![
        (
            "Square lead",
            wave(|phase| if phase < 0.5 { 0.5 } else { -0.5 }),
        ),
        (
            "Pulse lead",
            wave(|phase| if phase < 0.25 { 0.6 } else { -0.2 }),
        ),
        ("Saw bass", wave(|phase| (phase * 2.0 - 1.0) * 0.6)),
        ("Triangle", wave(|phase| 1.0 - 4.0 * (phase - 0.5).abs())),
        ("Sine", wave(sine)),
        (
            "Organ",
            wave(|phase| 0.5 * sine(phase) + 0.3 * sine(phase * 2.0) + 0.2 * sine(phase * 4.0)),
        ),
        // The pitch falls from 200 Hz to 50 Hz.
        (
            "Kick",
            hit(0.3, |time, _| {
                sine(50.0 * time + 150.0 / 30.0 * (1.0 - (-30.0 * time).exp()))
            }),
        ),
        (
            "Snare",
            hit(0.2, |time, noise| {
                0.6 * noise * (-12.0 * time).exp() + 0.4 * sine(180.0 * time)
            }),
        ),
        (
            "Hi-hat",
            hit(0.08, |time, noise| 0.5 * noise * (-40.0 * time).exp()),
        ),
    ]
}

pub fn new_song() -> Module {
    let mut module = Module::empty();
    module.header.title = ModuleTitle::new("New song");
    module.patterns = vec![Pattern::new(
        DEFAULT_PATTERN_ROWS,
        DEFAULT_SONG_CHANNELS,
        DEFAULT_EFFECT_SLOTS,
    )];
    module.instruments.clear();
    module.samples.clear();
    for (index, (name, mut sample)) in instruments().into_iter().enumerate() {
        let mut instrument = Instrument::empty_without_instrument_samples();
        instrument.name = InstrumentName::new(name);
        instrument.sample_slots[0] = Some(index);
        instrument.note_sample_map.fill(Some(index));
        sample.name = SampleName::new(name);
        module.instruments.push(instrument);
        module.samples.push(sample);
    }
    module
}
