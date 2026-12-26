//! Copying, resampling, effects and computed waves for the sample editor.

use crate::instrument::{frames, scale, set_loop, store, RATE_AT_C4};
use crate::RtEditor;
use rustytracker_core::{Sample, SampleData, SampleLoopKind};
use std::f32::consts::{FRAC_1_SQRT_2, PI, TAU};
use std::ops::Range;

/// Matches the `RT_TOOL_` numbers in the C header.
const VOLUME: u8 = 0;
const LOW_PASS: u8 = 1;
const HIGH_PASS: u8 = 2;
const EQUALIZER: u8 = 3;
const ECHO: u8 = 4;
const REVERB: u8 = 5;
const DISTORTION: u8 = 6;
const CENTER: u8 = 7;
const RESAMPLE: u8 = 8;
const SMOOTH_LOOP: u8 = 9;

const SINE: u8 = 0;
const TRIANGLE: u8 = 1;
const SAW: u8 = 2;
const SQUARE: u8 = 3;
const NOISE: u8 = 4;
const WAVES: u8 = 5;

/// Six minutes at 44.1 kHz.
const MAX_FRAMES: usize = 1 << 24;
/// The sound of an echo or reverb goes on for this long at most.
const MAX_TAIL_SECONDS: f32 = 4.0;
/// Tails end where they are this quiet.
const SILENT: f32 = 0.001;
/// Filters forget what came before within this time.
const SETTLE_SECONDS: f32 = 0.2;
const MIDDLE_C: f32 = 261.625_58;
const WAVE_PEAK: f32 = 0.8;
const MIN_LOOP: u32 = 2;

/// Frames a second when C-4 plays the sample.
fn rate(sample: &Sample) -> f32 {
    let semitones = f64::from(sample.relative_note) + f64::from(sample.finetune) / 128.0;
    (RATE_AT_C4 * (semitones / 12.0).exp2()) as f32
}

/// A second-order filter, with coefficients from the Audio EQ Cookbook.
struct Biquad {
    b: [f32; 3],
    a: [f32; 2],
    past: [f32; 2],
}

enum Shape {
    LowPass,
    HighPass,
    LowShelf,
    Peak,
    HighShelf,
}

impl Biquad {
    fn new(shape: &Shape, frequency: f32, rate: f32, decibels: f32) -> Self {
        let angle = TAU * (frequency / rate).clamp(0.0005, 0.49);
        let (sin, cos) = angle.sin_cos();
        let alpha = sin * FRAC_1_SQRT_2;
        let gain = 10f32.powf(decibels / 40.0);
        let slope = 2.0 * gain.sqrt() * alpha;
        let (up, down) = (gain + 1.0, gain - 1.0);
        let (b, a) = match shape {
            Shape::LowPass => {
                let side = (1.0 - cos) / 2.0;
                (
                    [side, 1.0 - cos, side],
                    [1.0 + alpha, -2.0 * cos, 1.0 - alpha],
                )
            }
            Shape::HighPass => {
                let side = (1.0 + cos) / 2.0;
                (
                    [side, -1.0 - cos, side],
                    [1.0 + alpha, -2.0 * cos, 1.0 - alpha],
                )
            }
            Shape::Peak => (
                [1.0 + alpha * gain, -2.0 * cos, 1.0 - alpha * gain],
                [1.0 + alpha / gain, -2.0 * cos, 1.0 - alpha / gain],
            ),
            Shape::LowShelf => (
                [
                    gain * (up - down * cos + slope),
                    2.0 * gain * (down - up * cos),
                    gain * (up - down * cos - slope),
                ],
                [
                    up + down * cos + slope,
                    -2.0 * (down + up * cos),
                    up + down * cos - slope,
                ],
            ),
            Shape::HighShelf => (
                [
                    gain * (up + down * cos + slope),
                    -2.0 * gain * (down + up * cos),
                    gain * (up + down * cos - slope),
                ],
                [
                    up - down * cos + slope,
                    2.0 * (down - up * cos),
                    up - down * cos - slope,
                ],
            ),
        };
        Self {
            b: b.map(|value| value / a[0]),
            a: [a[1] / a[0], a[2] / a[0]],
            past: [0.0; 2],
        }
    }

    fn run(&mut self, sound: &mut [f32]) {
        for value in sound {
            let input = *value;
            let output = self.b[0] * input + self.past[0];
            self.past[0] = self.b[1] * input - self.a[0] * output + self.past[1];
            self.past[1] = self.b[2] * input - self.a[1] * output;
            *value = output;
        }
    }
}

/// Adds what an echo repeats every `delay` frames.
fn echo(sound: &mut [f32], delay: usize, feedback: f32) {
    for index in delay..sound.len() {
        sound[index] += sound[index - delay] * feedback;
    }
}

/// Schroeder's reverb: combs side by side, then all-passes in a row.
fn reverb(sound: &mut [f32], rate: f32, feedback: f32, wet: f32) {
    let frames = |milliseconds: f32| ((milliseconds * rate / 1000.0) as usize).max(1);
    let mut room = vec![0.0; sound.len()];
    for milliseconds in [29.7, 37.1, 41.1, 43.7] {
        let mut comb = sound.to_vec();
        echo(&mut comb, frames(milliseconds), feedback);
        for (sum, value) in room.iter_mut().zip(comb) {
            *sum += value / 4.0;
        }
    }
    for milliseconds in [5.0, 1.7] {
        let delay = frames(milliseconds);
        let input = room.clone();
        for index in 0..room.len() {
            let (old_in, old_out) = match index.checked_sub(delay) {
                Some(past) => (input[past], room[past]),
                None => (0.0, 0.0),
            };
            room[index] = old_in + 0.7 * (old_out - input[index]);
        }
    }
    for (value, room) in sound.iter_mut().zip(room) {
        *value += (room - *value) * wet;
    }
}

/// Frames until something repeated every `delay` frames cannot be heard.
fn tail(delay: f32, feedback: f32, rate: f32) -> usize {
    let repeats = SILENT.ln() / feedback.clamp(0.01, 0.99).ln();
    (delay * repeats).min(MAX_TAIL_SECONDS * rate) as usize
}

/// Keeps the sound below the limit without clipping it.
fn fit(sound: &mut [f32]) {
    let peak = sound.iter().fold(0f32, |peak, value| peak.max(value.abs()));
    if peak > 1.0 {
        sound.iter_mut().for_each(|value| *value /= peak);
    }
}

fn to_floats(frames: &[i16]) -> Vec<f32> {
    frames
        .iter()
        .map(|frame| f32::from(*frame) / 32_768.0)
        .collect()
}

fn to_frames(sound: &[f32]) -> impl Iterator<Item = i16> + '_ {
    // The cast saturates.
    sound.iter().map(|value| (value * 32_768.0).round() as i16)
}

/// Whether the sample is one wave that repeats, so that its end leads to its
/// start.
fn is_ring(sample: &Sample) -> bool {
    sample.loop_kind == SampleLoopKind::Forward
        && sample.loop_start == 0
        && sample.loop_length as usize == sample.data.frame_count()
}

/// Changes the pace of the frames with a windowed sinc, which also keeps out
/// what the new rate cannot hold. A ring goes on at either end.
fn resample(sound: &[f32], factor: f64, ring: bool) -> Vec<f32> {
    const CROSSINGS: f64 = 16.0;
    const STEPS: f64 = 256.0;
    let kernel: Vec<f32> = (0..=(CROSSINGS * STEPS) as usize + 1)
        .map(|index| {
            let x = (index as f64 / STEPS) as f32;
            if index == 0 {
                return 1.0;
            }
            let window = 0.5 + 0.5 * (PI * (x / CROSSINGS as f32).min(1.0)).cos();
            (PI * x).sin() / (PI * x) * window
        })
        .collect();
    let cutoff = factor.min(1.0);
    let reach = CROSSINGS / cutoff;
    let length = ((sound.len() as f64 * factor).round() as usize).max(1);
    (0..length)
        .map(|index| {
            let center = index as f64 / factor;
            let (mut first, mut last) = ((center - reach).ceil(), (center + reach).floor());
            if !ring {
                first = first.max(0.0);
                last = last.min((sound.len() - 1) as f64);
            }
            let (mut sum, mut weights) = (0f32, 0f32);
            for place in first as i64..=last as i64 {
                let value = sound[place.rem_euclid(sound.len() as i64) as usize];
                let step = (place as f64 - center).abs() * cutoff * STEPS;
                let at = step as usize;
                let part = (step - at as f64) as f32;
                let weight = kernel[at] * (1.0 - part) + kernel[at + 1] * part;
                sum += value * weight;
                weights += weight;
            }
            sum / weights
        })
        .collect()
}

/// Resamples all of a sample and tunes it to sound at the same pitch.
fn change_rate(sample: &mut Sample, factor: f64) -> bool {
    let old = frames(&sample.data);
    if !(0.05..=16.0).contains(&factor) || old.len() as f64 * factor > MAX_FRAMES as f64 {
        return false;
    }
    let new = resample(&to_floats(&old), factor, is_ring(sample));
    let length = new.len() as u32;
    let steps = i32::from(sample.relative_note) * 128
        + i32::from(sample.finetune)
        + (factor.log2() * 12.0 * 128.0).round() as i32;
    // The finetune stays within half a semitone.
    let semitones = (steps + 64).div_euclid(128);
    let Ok(relative_note @ -96..=95) = i8::try_from(semitones) else {
        return false;
    };
    let place = |frame: u32| ((f64::from(frame) * factor).round() as u32).min(length);
    let looped = place(sample.loop_start)..place(sample.loop_start + sample.loop_length);
    sample.relative_note = relative_note;
    sample.finetune = (steps - semitones * 128) as i8;
    set_loop(sample, sample.loop_kind, looped);
    store(sample, to_frames(&new).collect());
    true
}

/// Blends the end of a loop into what comes before its start, so that going
/// back makes no click.
fn smooth_loop(sample: &mut Sample) -> bool {
    let (start, length) = (sample.loop_start as usize, sample.loop_length as usize);
    let mut all = frames(&sample.data);
    let blend = start.min(length / 2);
    if sample.loop_kind != SampleLoopKind::Forward || blend == 0 || start + length > all.len() {
        return false;
    }
    let end = start + length;
    for index in 0..blend {
        let part = (index + 1) as f32 / blend as f32;
        let before = f32::from(all[start - blend + index]);
        let now = &mut all[end - blend + index];
        *now = (f32::from(*now) * (1.0 - part) + before * part).round() as i16;
    }
    store(sample, all);
    true
}

/// Applies a tool to the frames in `range`. False if nothing can change.
fn apply(sample: &mut Sample, tool: u8, range: Range<usize>, amounts: [f32; 3]) -> bool {
    let mut all = frames(&sample.data);
    if range.is_empty() || range.end > all.len() || amounts.iter().any(|one| !one.is_finite()) {
        return false;
    }
    match tool {
        RESAMPLE => return change_rate(sample, f64::from(amounts[0])),
        SMOOTH_LOOP => return smooth_loop(sample),
        VOLUME => {
            scale(&mut all[range], |_| amounts[0].max(0.0) / 100.0);
            store(sample, all);
            return true;
        }
        _ => {}
    }
    let rate = rate(sample);
    let mut sound = to_floats(&all[range.clone()]);
    // What comes after the end is only heard if nothing else does.
    let has_room = range.end == all.len() && sample.loop_kind == SampleLoopKind::None;
    let extend = |sound: &mut Vec<f32>, tail: usize| {
        if has_room && all.len() + tail <= MAX_FRAMES {
            sound.resize(sound.len() + tail, 0.0);
        }
    };
    let filter = |shape: &Shape, frequency: f32, decibels: f32, sound: &mut Vec<f32>| {
        let mut filter = Biquad::new(shape, frequency, rate, decibels);
        if is_ring(sample) && range.len() == all.len() {
            // Let it settle, as if the wave had been playing.
            let rounds = (SETTLE_SECONDS * rate) as usize / sound.len() + 1;
            (0..rounds).for_each(|_| filter.run(&mut sound.clone()));
        }
        filter.run(sound);
    };
    match tool {
        LOW_PASS => filter(&Shape::LowPass, amounts[0], 0.0, &mut sound),
        HIGH_PASS => filter(&Shape::HighPass, amounts[0], 0.0, &mut sound),
        EQUALIZER => {
            let bands = [
                (Shape::LowShelf, 250.0),
                (Shape::Peak, 1_000.0),
                (Shape::HighShelf, 4_000.0),
            ];
            for ((shape, frequency), decibels) in bands.iter().zip(amounts) {
                filter(shape, *frequency, decibels.clamp(-24.0, 24.0), &mut sound);
            }
        }
        ECHO => {
            let delay = (amounts[0].clamp(1.0, 2_000.0) * rate / 1000.0).max(1.0);
            let feedback = (amounts[1] / 100.0).clamp(0.0, 0.95);
            extend(&mut sound, tail(delay, feedback, rate));
            echo(&mut sound, delay as usize, feedback);
        }
        REVERB => {
            let feedback = 0.6 + 0.35 * (amounts[0] / 100.0).clamp(0.0, 1.0);
            extend(&mut sound, tail(0.04 * rate, feedback, rate));
            reverb(
                &mut sound,
                rate,
                feedback,
                (amounts[1] / 100.0).clamp(0.0, 1.0),
            );
        }
        DISTORTION => {
            let drive = amounts[0].clamp(1.0, 50.0);
            for value in &mut sound {
                *value = (*value * drive).tanh() / drive.tanh();
            }
        }
        CENTER => {
            let middle = sound.iter().sum::<f32>() / sound.len() as f32;
            sound.iter_mut().for_each(|value| *value -= middle);
        }
        _ => return false,
    }
    if tool != DISTORTION {
        fit(&mut sound);
    }
    all.splice(range, to_frames(&sound));
    store(sample, all);
    true
}

/// `cycles` of a wave over `length` frames.
fn wave(kind: u8, length: usize, cycles: f32) -> Vec<i16> {
    let mut noise = 0x2f6b_1d35_u32;
    let values: Vec<f32> = (0..length)
        .map(|index| {
            let phase = (index as f32 * cycles / length as f32).fract();
            let value = match kind {
                SINE => (phase * TAU).sin(),
                TRIANGLE => 1.0 - 4.0 * ((phase + 0.25).fract() - 0.5).abs(),
                SAW => 1.0 - 2.0 * phase,
                SQUARE if phase < 0.5 => 1.0,
                SQUARE => -1.0,
                _ => {
                    // Xorshift.
                    noise ^= noise << 13;
                    noise ^= noise >> 17;
                    noise ^= noise << 5;
                    noise as f32 / u32::MAX as f32 * 2.0 - 1.0
                }
            };
            value * WAVE_PEAK
        })
        .collect();
    to_frames(&values).collect()
}

/// Copied frames, with the settings of the sample they came from.
#[derive(Default)]
pub struct Clip(Option<Sample>);

impl RtEditor {
    fn copy_frames(&mut self, instrument: usize, slot: usize, range: Range<usize>) -> bool {
        let Some(sample) = self.sample(instrument, slot) else {
            return false;
        };
        let all = frames(&sample.data);
        let Some(part) = all.get(range).filter(|part| !part.is_empty()) else {
            return false;
        };
        let mut clip = sample.clone();
        set_loop(&mut clip, SampleLoopKind::None, 0..0);
        store(&mut clip, part.to_vec());
        self.2 = Clip(Some(clip));
        true
    }

    /// Puts the copied frames in place of `range`, or on top of what is there.
    /// An empty slot gets them as a sample.
    fn paste_frames(
        &mut self,
        instrument: usize,
        slot: usize,
        range: Range<usize>,
        mix: bool,
    ) -> bool {
        let Some(clip) = self.2 .0.clone() else {
            return false;
        };
        if self.sample(instrument, slot).is_none() {
            return self.put_sample(instrument, slot, clip);
        }
        let new = frames(&clip.data);
        self.change_sample(instrument, slot, |sample| {
            let mut all = frames(&sample.data);
            if range.start > range.end || range.end > all.len() {
                return false;
            }
            if mix {
                for (old, new) in all[range.start..].iter_mut().zip(&new) {
                    *old = old.saturating_add(*new);
                }
                store(sample, all);
                return true;
            }
            if all.len() + new.len() > MAX_FRAMES {
                return false;
            }
            // The loop keeps its frames, unless they are replaced.
            let place = |frame: u32| match frame as usize {
                frame if frame <= range.start => frame as u32,
                frame if frame < range.end => range.start as u32,
                frame => (frame - range.len() + new.len()) as u32,
            };
            let end = sample.loop_start + sample.loop_length;
            let looped = place(sample.loop_start)..place(end);
            set_loop(sample, sample.loop_kind, looped);
            all.splice(range, new.iter().copied());
            store(sample, all);
            true
        })
    }

    /// Fills `range` with a wave. An empty slot gets a sample of `length`
    /// frames that sounds as middle C at C-4.
    fn make_wave(
        &mut self,
        instrument: usize,
        slot: usize,
        kind: u8,
        cycles: f32,
        range: Range<usize>,
    ) -> bool {
        if kind >= WAVES || !(0.0..=MAX_FRAMES as f32).contains(&cycles) || range.len() > MAX_FRAMES
        {
            return false;
        }
        if self.sample(instrument, slot).is_some() {
            return self.change_sample(instrument, slot, |sample| {
                let mut all = frames(&sample.data);
                let Some(part) = all.get_mut(range).filter(|part| !part.is_empty()) else {
                    return false;
                };
                let length = part.len();
                part.copy_from_slice(&wave(kind, length, cycles));
                store(sample, all);
                true
            });
        }
        let length = range.len();
        if length == 0 || cycles == 0.0 {
            return false;
        }
        let data = wave(kind, length, cycles);
        let mut sample = Sample {
            length: length as u32,
            data: SampleData::pcm16(data),
            ..Sample::default()
        };
        if kind != NOISE {
            let steps = f64::from(MIDDLE_C * length as f32 / cycles) / RATE_AT_C4;
            let steps = (steps.log2() * 12.0 * 128.0).round() as i32;
            let semitones = (steps + 64).div_euclid(128).clamp(-96, 95);
            sample.relative_note = semitones as i8;
            sample.finetune = (steps - semitones * 128).clamp(-128, 127) as i8;
            if length as u32 >= MIN_LOOP {
                set_loop(&mut sample, SampleLoopKind::Forward, 0..length as u32);
            }
        }
        self.put_sample(instrument, slot, sample)
    }
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_apply_tool(
    editor: *mut RtEditor,
    instrument: usize,
    slot: usize,
    tool: u8,
    first: u32,
    last: u32,
    a: f32,
    b: f32,
    c: f32,
) -> bool {
    (*editor).change_sample(instrument, slot, |sample| {
        apply(sample, tool, first as usize..last as usize, [a, b, c])
    })
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_copy_frames(
    editor: *mut RtEditor,
    instrument: usize,
    slot: usize,
    first: u32,
    last: u32,
) -> bool {
    (*editor).copy_frames(instrument, slot, first as usize..last as usize)
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_paste_frames(
    editor: *mut RtEditor,
    instrument: usize,
    slot: usize,
    first: u32,
    last: u32,
    mix: bool,
) -> bool {
    (*editor).paste_frames(instrument, slot, first as usize..last as usize, mix)
}

/// # Safety
/// `editor` must be a live editor.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_copied_frames(editor: *const RtEditor) -> usize {
    let clip = (*editor).2 .0.as_ref();
    clip.map_or(0, |clip| clip.data.frame_count())
}

/// # Safety
/// `editor` must be a live editor that nothing else is using.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_make_wave(
    editor: *mut RtEditor,
    instrument: usize,
    slot: usize,
    wave: u8,
    cycles: f32,
    first: u32,
    last: u32,
) -> bool {
    (*editor).make_wave(
        instrument,
        slot,
        wave,
        cycles,
        first as usize..last as usize,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    const RATE: f32 = 8_363.0;

    fn sample(sound: &[f32]) -> Sample {
        Sample {
            length: sound.len() as u32,
            data: SampleData::pcm16(to_frames(sound).collect()),
            ..Sample::default()
        }
    }

    fn sine(hertz: f32, length: usize) -> Vec<f32> {
        let step = TAU * hertz / RATE;
        (0..length).map(|i| (i as f32 * step).sin() * 0.5).collect()
    }

    fn loudness(sample: &Sample) -> f32 {
        let sound = to_floats(&frames(&sample.data));
        // Leave out where filters settle.
        let middle = &sound[sound.len() / 4..sound.len() * 3 / 4];
        (middle.iter().map(|v| v * v).sum::<f32>() / middle.len() as f32).sqrt() / 0.353_55
    }

    fn applied(sound: &[f32], tool: u8, amounts: [f32; 3]) -> Sample {
        let mut sample = sample(sound);
        assert!(apply(&mut sample, tool, 0..sound.len(), amounts));
        sample
    }

    fn near(value: f32, expected: f32) {
        assert!((value - expected).abs() < 0.05, "{value}, not {expected}");
    }

    #[test]
    fn filters_and_bands_reach_what_they_should() {
        let gain = |hertz, tool, amounts| loudness(&applied(&sine(hertz, 8_000), tool, amounts));
        near(gain(100.0, LOW_PASS, [1_000.0, 0.0, 0.0]), 1.0);
        near(gain(1_000.0, LOW_PASS, [1_000.0, 0.0, 0.0]), FRAC_1_SQRT_2);
        near(gain(3_500.0, LOW_PASS, [500.0, 0.0, 0.0]), 0.0);
        near(gain(100.0, HIGH_PASS, [1_000.0, 0.0, 0.0]), 0.0);
        near(gain(3_500.0, HIGH_PASS, [500.0, 0.0, 0.0]), 1.0);
        for (hertz, amounts) in [
            (30.0, [-6.0, 0.0, 0.0]),
            (1_000.0, [0.0, -6.0, 0.0]),
            (4_150.0, [0.0, 0.0, -6.0]),
        ] {
            near(gain(hertz, EQUALIZER, amounts), 0.501);
        }
        near(gain(400.0, EQUALIZER, [0.0; 3]), 1.0);
        near(gain(400.0, VOLUME, [50.0, 0.0, 0.0]), 0.5);
        // Too loud becomes as loud as it can be.
        near(gain(1_000.0, EQUALIZER, [0.0, 12.0, 0.0]), 2.0);
    }

    #[test]
    fn echoes_fade_after_the_end() {
        let mut click = vec![0.0; 100];
        click[0] = 0.5;
        let echoed = applied(&click, ECHO, [100.0, 50.0, 0.0]);
        let all = to_floats(&frames(&echoed.data));
        assert_eq!(echoed.length as usize, all.len());
        assert!(all.len() > 836 * 9 && all.len() < 836 * 12, "{}", all.len());
        near(all[836], 0.25);
        near(all[1_672], 0.125);

        let mut looped = sample(&click);
        set_loop(&mut looped, SampleLoopKind::Forward, 0..100);
        assert!(apply(&mut looped, REVERB, 0..100, [50.0, 50.0, 0.0]));
        assert_eq!((looped.length, looped.loop_length), (100, 100));
        let room = applied(&sine(440.0, 4_000), REVERB, [100.0, 40.0, 0.0]);
        assert!(room.length > 12_000);
        let end = to_floats(&frames(&room.data));
        assert!(end[4_000..6_000].iter().any(|v| v.abs() > 0.02));
        assert!(end[end.len() - 50..].iter().all(|v| v.abs() < 0.02));
    }

    #[test]
    fn distortion_and_centering() {
        let hard = applied(&sine(440.0, 4_000), DISTORTION, [20.0, 0.0, 0.0]);
        assert!(loudness(&hard) > 2.0);
        let moved: Vec<_> = sine(440.0, 8_363).iter().map(|v| v * 0.5 + 0.3).collect();
        let sound = to_floats(&frames(&applied(&moved, CENTER, [0.0; 3]).data));
        assert!((sound.iter().sum::<f32>() / sound.len() as f32).abs() < 0.001);
    }

    #[test]
    fn a_new_rate_keeps_the_pitch_and_the_loop() {
        for factor in [0.5, 1.5, 2.0] {
            let mut sample = sample(&sine(440.0, 8_000));
            set_loop(&mut sample, SampleLoopKind::PingPong, 2_000..6_000);
            let old = rate(&sample);
            assert!(apply(&mut sample, RESAMPLE, 0..8_000, [factor, 0.0, 0.0]));
            assert_eq!(sample.length, (8_000.0 * factor) as u32);
            assert_eq!(sample.loop_start, (2_000.0 * factor) as u32);
            assert_eq!(sample.loop_length, (4_000.0 * factor) as u32);
            assert!((rate(&sample) / old / factor - 1.0).abs() < 0.0005);
            near(loudness(&sample), 1.0);
            let new = to_floats(&frames(&sample.data));
            for (index, value) in new.iter().enumerate().skip(100).take(1_000) {
                let exact = (index as f32 / factor * TAU * 440.0 / RATE).sin() * 0.5;
                assert!((value - exact).abs() < 0.01, "{index}: {value} {exact}");
            }
        }
        let mut high = sample(&sine(3_500.0, 8_000));
        assert!(apply(&mut high, RESAMPLE, 0..8_000, [0.5, 0.0, 0.0]));
        near(loudness(&high), 0.0);
        assert!(!apply(&mut high, RESAMPLE, 0..4_000, [0.0; 3]));
    }

    #[test]
    fn a_wave_that_repeats_stays_whole() {
        for (tool, amount) in [(RESAMPLE, 2.0), (RESAMPLE, 0.5), (LOW_PASS, 900.0)] {
            let cycle = to_floats(&wave(SAW, 64, 1.0));
            let mut one = sample(&cycle);
            set_loop(&mut one, SampleLoopKind::Forward, 0..64);
            assert!(apply(&mut one, tool, 0..64, [amount, 0.0, 0.0]));
            // The same in the middle of a long sound.
            let long = applied(&cycle.repeat(101), tool, [amount, 0.0, 0.0]);
            let (one, long) = (frames(&one.data), frames(&long.data));
            let start = one.len() * 50;
            for (index, value) in one.iter().enumerate() {
                let exact = long[start + index];
                assert!(
                    value.abs_diff(exact) < 40,
                    "{tool} {index}: {value} {exact}"
                );
            }
        }
    }

    #[test]
    fn a_smooth_loop_goes_back_without_a_step() {
        let ramp: Vec<_> = (0..1_000).map(|i| i as f32 / 1_000.0 - 0.5).collect();
        let mut sample = sample(&ramp);
        assert!(!apply(&mut sample, SMOOTH_LOOP, 0..1_000, [0.0; 3]));
        set_loop(&mut sample, SampleLoopKind::Forward, 400..900);
        assert!(apply(&mut sample, SMOOTH_LOOP, 0..1_000, [0.0; 3]));
        let sound = to_floats(&frames(&sample.data));
        assert!((sound[899] - sound[399]).abs() < 0.001);
        assert!((sound[649] - ramp[649]).abs() < 0.001);
        assert_eq!(sample.length, 1_000);
    }

    #[test]
    fn frames_are_copied_into_places_and_slots() {
        let editor = crate::editor::rt_editor_new();
        unsafe {
            let new = crate::editor::rt_editor_instrument_count(editor);
            assert!(crate::instrument::rt_editor_add_instrument(editor));
            assert!(!rt_editor_paste_frames(editor, new, 0, 0, 0, false));
            assert!(!rt_editor_make_wave(editor, new, 0, WAVES, 1.0, 0, 64));
            assert!(rt_editor_make_wave(editor, new, 0, SAW, 2.0, 0, 64));
            let get = |slot| (*editor).sample(new, slot).unwrap().clone();
            let saw = get(0);
            assert!((rate(&saw) / (MIDDLE_C * 32.0) - 1.0).abs() < 0.0005);
            assert_eq!((saw.loop_start, saw.loop_length), (0, 64));

            assert!(rt_editor_copy_frames(editor, new, 0, 0, 16));
            assert!(!rt_editor_copy_frames(editor, new, 0, 60, 65));
            assert_eq!(rt_editor_copied_frames(editor), 16);
            assert!(rt_editor_paste_frames(editor, new, 1, 0, 0, false));
            assert_eq!(frames(&get(1).data), frames(&saw.data)[..16]);
            assert_eq!(get(1).relative_note, saw.relative_note);

            // In place of eight frames, the loop grows by eight.
            assert!(rt_editor_paste_frames(editor, new, 0, 32, 40, false));
            assert_eq!((get(0).length, get(0).loop_length), (72, 72));
            assert_eq!(frames(&get(0).data)[32..48], frames(&saw.data)[..16]);
            assert!(crate::editor::rt_editor_undo(editor));
            assert!(rt_editor_paste_frames(editor, new, 0, 0, 0, true));
            assert_eq!(get(0).length, 64);
            assert_eq!(frames(&get(0).data)[0], i16::MAX, "saturates");
            assert!(!rt_editor_paste_frames(editor, new, 0, 0, 65, false));

            assert!(rt_editor_make_wave(editor, new, 0, SQUARE, 1.0, 0, 8));
            assert_eq!(
                frames(&get(0).data)[8..],
                frames(
                    &{
                        assert!(crate::editor::rt_editor_undo(editor));
                        get(0)
                    }
                    .data
                )[8..]
            );
            crate::editor::rt_editor_free(editor);
        }
    }

    #[test]
    fn waves_start_at_zero_or_a_peak() {
        for (kind, first) in [(SINE, 0.0), (TRIANGLE, 0.0), (SAW, 0.8), (SQUARE, 0.8)] {
            let sound = to_floats(&wave(kind, 64, 1.0));
            near(sound[0], first);
            assert!(sound.iter().sum::<f32>().abs() < 1.0, "{kind}");
        }
        near(to_floats(&wave(TRIANGLE, 64, 1.0))[16], 0.8);
    }
}
