use rustytracker_core::{Module, Sample, SampleLoopKind, SAMPLE_DEFAULT_PANNING};

use crate::auto_vibrato::PERIOD_OFFSET_SCALE;
use crate::channel::{
    ChannelSampleFrame, PlaybackChannelState, PLAYBACK_EMPTY_VOLUME, PLAYBACK_SAMPLE_FRAME_STEP,
    PLAYBACK_SAMPLE_START_FRAME,
};
use crate::error::{PlaybackError, PlaybackResult};
use crate::filter::VoiceFilter;
use crate::sample::{get_sample_value, period_to_frequency, sample_value_at_frame};
use crate::warmth::MasterWarmth;
use crate::{
    PlaybackMixerMode, RawMonoPcmFrame, RawStereoPcmFrame, SequencerCommand, PLAYBACK_MONO_SILENCE,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MixerTrackControl {
    pub armed: bool,
    pub solo: bool,
    pub muted: bool,
    pub stopped: bool,
    pub volume: u8,
    pub pan: u8,
}

impl Default for MixerTrackControl {
    fn default() -> Self {
        Self {
            armed: true,
            solo: false,
            muted: false,
            stopped: false,
            volume: u8::MAX,
            pan: SAMPLE_DEFAULT_PANNING,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MixerVoice {
    pub channel: u16,
    pub active: bool,
    pub sample_index: Option<usize>,
    pub sample_frame: usize,
    pub sample_frame_fraction: u32,
    pub volume: u8,
    pub panning: u8,
    pub is_surround: bool,
    pub period: u32,
    /// Added to `period`, in 256ths.
    pub period_offset: i32,
    pub volume_envelope_val: u16,
    pub panning_envelope_val: u16,
    pub fadeout_volume: u32,
    pub keyon: bool,
    pub sample_backward: bool,
}

impl MixerVoice {
    pub fn empty(channel: u16) -> Self {
        Self {
            channel,
            active: false,
            sample_index: None,
            sample_frame: PLAYBACK_SAMPLE_START_FRAME,
            sample_frame_fraction: 0,
            volume: PLAYBACK_EMPTY_VOLUME,
            panning: SAMPLE_DEFAULT_PANNING,
            is_surround: false,
            period: 0,
            period_offset: 0,
            volume_envelope_val: 256,
            panning_envelope_val: 128,
            fadeout_volume: 65536,
            keyon: true,
            sample_backward: false,
        }
    }

    pub fn stop_sample(&mut self) {
        self.active = false;
        self.sample_index = None;
        self.sample_frame = PLAYBACK_SAMPLE_START_FRAME;
        self.sample_frame_fraction = 0;
    }

    fn advance_sample_position(&mut self, sample: &Sample, step: f64) {
        let frame_count = sample.data.frame_count();
        if frame_count == 0 {
            self.stop_sample();
            return;
        }

        let current_pos =
            self.sample_frame as f64 + (self.sample_frame_fraction as f64 / u32::MAX as f64);

        let has_loop = sample.loop_length > 0 && sample.loop_kind != SampleLoopKind::None;
        if has_loop {
            let loop_start = sample.loop_start as f64;
            let loop_length = sample.loop_length as f64;
            let loop_end = loop_start + loop_length;

            match sample.loop_kind {
                SampleLoopKind::Forward => {
                    let mut next_pos = current_pos + step;
                    if next_pos >= loop_end {
                        let over = next_pos - loop_end;
                        let wraps = (over / loop_length).floor();
                        next_pos = loop_start + over - wraps * loop_length;
                        next_pos = next_pos.clamp(loop_start, loop_end - 0.000001);
                    } else {
                        next_pos = next_pos.min(loop_end - 0.000001);
                    }
                    self.sample_frame = next_pos as usize;
                    self.sample_frame_fraction =
                        ((next_pos - next_pos.floor()) * u32::MAX as f64) as u32;
                }
                SampleLoopKind::PingPong => {
                    if self.sample_backward {
                        let mut next_pos = current_pos - step;
                        if next_pos <= loop_start {
                            self.sample_backward = false;
                            let under = loop_start - next_pos;
                            let wraps = (under / loop_length).floor() as i32;
                            let rem = under - (wraps as f64) * loop_length;
                            if wraps % 2 == 0 {
                                next_pos = loop_start + rem;
                            } else {
                                self.sample_backward = true;
                                next_pos = loop_end - rem;
                            }
                        }
                        next_pos = next_pos.clamp(loop_start, loop_end - 0.000001);
                        self.sample_frame = next_pos as usize;
                        self.sample_frame_fraction =
                            ((next_pos - next_pos.floor()) * u32::MAX as f64) as u32;
                    } else {
                        let mut next_pos = current_pos + step;
                        if next_pos >= loop_end {
                            self.sample_backward = true;
                            let over = next_pos - loop_end;
                            let wraps = (over / loop_length).floor() as i32;
                            let rem = over - (wraps as f64) * loop_length;
                            if wraps % 2 == 0 {
                                next_pos = loop_end - rem;
                            } else {
                                self.sample_backward = false;
                                next_pos = loop_start + rem;
                            }
                            next_pos = next_pos.clamp(loop_start, loop_end - 0.000001);
                        } else {
                            next_pos = next_pos.min(loop_end - 0.000001);
                        }
                        self.sample_frame = next_pos as usize;
                        self.sample_frame_fraction =
                            ((next_pos - next_pos.floor()) * u32::MAX as f64) as u32;
                    }
                }
                SampleLoopKind::None => unreachable!(),
            }
        } else {
            let next_pos = current_pos + step;
            if next_pos >= frame_count as f64 {
                self.stop_sample();
            } else {
                self.sample_frame = next_pos as usize;
                self.sample_frame_fraction =
                    ((next_pos - next_pos.floor()) * u32::MAX as f64) as u32;
            }
        }
    }

    fn render_sample(
        &mut self,
        module: &Module,
        sample_rate: u32,
        mixer_mode: PlaybackMixerMode,
        channels: &[PlaybackChannelState],
        filter: &mut VoiceFilter,
    ) -> PlaybackResult<Option<(f64, u8)>> {
        if !self.active {
            return Ok(None);
        }
        let Some(sample_index) = self.sample_index else {
            self.stop_sample();
            return Ok(None);
        };
        let Some(sample) = module.samples.get(sample_index) else {
            return Err(PlaybackError::MissingSample {
                channel: self.channel,
                instrument_index: channels[self.channel as usize]
                    .instrument_index
                    .unwrap_or(0),
                sample_index,
            });
        };
        if sample.data.frame_count() == 0 || self.sample_frame >= sample.data.frame_count() {
            self.stop_sample();
            return Ok(None);
        }

        let period = f64::from(self.period) + f64::from(self.period_offset) / PERIOD_OFFSET_SCALE;
        let frequency = period_to_frequency(period, module.header.frequency_table, mixer_mode);
        let step = frequency / sample_rate as f64;

        let sample_val = get_sample_value(
            &sample.data,
            self.sample_frame,
            self.sample_frame_fraction,
            sample,
            mixer_mode,
        );
        let sample_val = filter.process(sample_val, sample_rate);

        let vol_factor = (self.volume as f64 / 255.0)
            * (self.volume_envelope_val as f64 / 256.0)
            * (self.fadeout_volume as f64 / 65536.0);

        let channel_mono_pcm = sample_val * vol_factor;

        let mut pan = self.panning as i32 + self.panning_envelope_val as i32 - 128;
        pan = pan.clamp(0, 255);

        self.advance_sample_position(sample, step);

        Ok(Some((channel_mono_pcm, pan as u8)))
    }

    fn advance_sample_frame(&mut self, sample: &Sample) {
        let frame_count = sample.data.frame_count();
        if frame_count == 0 {
            self.stop_sample();
            return;
        }

        let has_loop = sample.loop_length > 0 && sample.loop_kind != SampleLoopKind::None;

        if has_loop {
            let loop_start = sample.loop_start as usize;
            let loop_length = sample.loop_length as usize;
            let loop_end = loop_start + loop_length;

            match sample.loop_kind {
                SampleLoopKind::Forward => {
                    let next_frame = self.sample_frame.saturating_add(PLAYBACK_SAMPLE_FRAME_STEP);
                    if next_frame >= loop_end {
                        self.sample_frame = loop_start + (next_frame - loop_end) % loop_length;
                    } else {
                        self.sample_frame = next_frame;
                    }
                }
                SampleLoopKind::PingPong => {
                    if self.sample_backward {
                        if self.sample_frame <= loop_start {
                            self.sample_backward = false;
                            self.sample_frame = (loop_start + 1).min(loop_end - 1);
                        } else {
                            self.sample_frame =
                                self.sample_frame.saturating_sub(PLAYBACK_SAMPLE_FRAME_STEP);
                        }
                    } else {
                        let next_frame =
                            self.sample_frame.saturating_add(PLAYBACK_SAMPLE_FRAME_STEP);
                        if next_frame >= loop_end {
                            self.sample_backward = true;
                            self.sample_frame =
                                (loop_end as i32 - 2).max(loop_start as i32) as usize;
                        } else {
                            self.sample_frame = next_frame;
                        }
                    }
                }
                SampleLoopKind::None => unreachable!(),
            }
        } else {
            let next_frame = self.sample_frame.saturating_add(PLAYBACK_SAMPLE_FRAME_STEP);
            if next_frame >= frame_count {
                self.stop_sample();
            } else {
                self.sample_frame = next_frame;
            }
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct Mixer {
    pub voices: Vec<MixerVoice>,
    filters: Vec<VoiceFilter>,
    track_controls: Vec<MixerTrackControl>,
    /// The channel a voice came from, whose controls it follows.
    origins: Vec<Option<u16>>,
    warmth: MasterWarmth,
    /// Without it surround sound comes from the middle, which one speaker needs: there
    /// the sides would cancel out.
    pub plays_surround: bool,
}

impl Mixer {
    pub fn new(channel_count: usize) -> Self {
        let voices = (0..channel_count)
            .map(|ch| MixerVoice::empty(ch as u16))
            .collect();
        Self {
            voices,
            filters: vec![VoiceFilter::default(); channel_count],
            track_controls: vec![MixerTrackControl::default(); channel_count],
            origins: vec![None; channel_count],
            warmth: MasterWarmth::new(),
            plays_surround: true,
        }
    }

    pub fn set_track_controls(&mut self, controls: &[MixerTrackControl]) {
        // Updated in place because this runs in the audio callback.
        let controls = controls.iter().copied();
        for (current, control) in self
            .track_controls
            .iter_mut()
            .zip(controls.chain(std::iter::repeat(MixerTrackControl::default())))
        {
            *current = control;
        }
        for (index, origin) in self.origins.iter().enumerate() {
            if let Some(origin) = *origin {
                self.track_controls[index] = self.track_controls[usize::from(origin)];
            }
        }

        for (idx, control) in self.track_controls.iter().enumerate() {
            if !control.armed || control.stopped {
                self.voices[idx].stop_sample();
            }
        }
    }

    pub(crate) fn track_control_or_default(
        track_controls: &[MixerTrackControl],
        channel: u16,
    ) -> MixerTrackControl {
        track_controls
            .get(channel as usize)
            .copied()
            .unwrap_or_default()
    }

    pub(crate) fn has_any_solo(track_controls: &[MixerTrackControl]) -> bool {
        track_controls.iter().any(|control| control.solo)
    }

    pub(crate) fn channel_is_solo_active(
        track_controls: &[MixerTrackControl],
        has_any_solo: bool,
        channel: u16,
    ) -> bool {
        let control = Self::track_control_or_default(track_controls, channel);
        if !control.armed || control.stopped || control.muted {
            return false;
        }

        if !has_any_solo {
            return true;
        }

        control.solo
    }

    fn channel_is_muted_by_controls(
        track_controls: &[MixerTrackControl],
        has_any_solo: bool,
        channel: u16,
    ) -> bool {
        let control = Self::track_control_or_default(track_controls, channel);
        !control.armed
            || control.stopped
            || control.muted
            || !Self::channel_is_solo_active(track_controls, has_any_solo, channel)
    }

    fn apply_sample_gain(control: MixerTrackControl, sample_volume: f64) -> f64 {
        sample_volume * (f64::from(control.volume) / f64::from(u8::MAX))
    }

    pub fn handle_commands(&mut self, commands: &[SequencerCommand]) {
        for cmd in commands {
            match *cmd {
                SequencerCommand::Trigger {
                    channel,
                    sample_index,
                    instrument_index: _,
                    note: _,
                    instrument: _,
                    volume,
                    panning,
                    is_surround,
                    period,
                    offset,
                } => {
                    let res = {
                        let control = Self::track_control_or_default(&self.track_controls, channel);
                        !control.armed || control.stopped
                    };
                    if res {
                        continue;
                    }

                    self.filters[channel as usize] = VoiceFilter::default();
                    let voice = &mut self.voices[channel as usize];
                    voice.active = true;
                    voice.sample_index = Some(sample_index);
                    voice.volume = volume;
                    voice.panning = panning;
                    voice.is_surround = is_surround;
                    voice.period = period;
                    voice.period_offset = 0;
                    voice.volume_envelope_val = 256;
                    voice.panning_envelope_val = 128;
                    voice.fadeout_volume = 65536;
                    voice.keyon = true;
                    voice.sample_backward = false;
                    if let Some(offset_val) = offset {
                        voice.sample_frame = offset_val;
                        voice.sample_frame_fraction = 0;
                    } else {
                        voice.sample_frame = PLAYBACK_SAMPLE_START_FRAME;
                        voice.sample_frame_fraction = 0;
                    }
                }
                SequencerCommand::Update {
                    channel,
                    sample_index,
                    volume,
                    panning,
                    is_surround,
                    period,
                    period_offset,
                    volume_envelope_val,
                    panning_envelope_val,
                    fadeout_volume,
                    keyon,
                    filter,
                } => {
                    let res = {
                        let control = Self::track_control_or_default(&self.track_controls, channel);
                        !control.armed || control.stopped
                    };
                    if res {
                        continue;
                    }

                    let voice = &mut self.voices[channel as usize];
                    voice.sample_index = sample_index;
                    voice.volume = volume;
                    voice.panning = panning;
                    voice.is_surround = is_surround;
                    voice.period = period;
                    voice.period_offset = period_offset;
                    voice.volume_envelope_val = volume_envelope_val;
                    voice.panning_envelope_val = panning_envelope_val;
                    voice.fadeout_volume = fadeout_volume;
                    voice.keyon = keyon;
                    self.filters[channel as usize].set(filter);
                }
                SequencerCommand::Keep { from, channel } => {
                    let (from, to) = (usize::from(from), usize::from(channel));
                    self.voices[to] = self.voices[from].clone();
                    self.voices[to].channel = channel;
                    self.filters[to] = self.filters[from];
                    self.track_controls[to] = self.track_controls[from];
                    self.origins[to] = Some(from as u16);
                }
                SequencerCommand::Stop { channel } => {
                    let voice = &mut self.voices[channel as usize];
                    voice.stop_sample();
                }
            }
        }
    }

    pub fn sync_to_channels(&self, channels: &mut [PlaybackChannelState]) {
        for voice in &self.voices {
            if let Some(ch) = channels.get_mut(voice.channel as usize) {
                ch.active = voice.active;
                ch.sample_index = voice.sample_index;
                ch.sample_frame = voice.sample_frame;
                ch.sample_frame_fraction = voice.sample_frame_fraction;
                ch.sample_backward = voice.sample_backward;
            }
        }
    }

    pub fn render_stereo_frame(
        &mut self,
        module: &Module,
        sample_rate: u32,
        channels: &mut [PlaybackChannelState],
        mixer_mode: PlaybackMixerMode,
    ) -> PlaybackResult<RawStereoPcmFrame> {
        let mut mixed_l = 0.0;
        let mut mixed_r = 0.0;
        let track_controls = self.track_controls.as_slice();
        let has_any_solo = Self::has_any_solo(track_controls);

        for (voice, filter) in self.voices.iter_mut().zip(&mut self.filters) {
            if let Some((channel_mono_pcm, pan)) =
                voice.render_sample(module, sample_rate, mixer_mode, channels, filter)?
            {
                if Self::channel_is_muted_by_controls(track_controls, has_any_solo, voice.channel) {
                    continue;
                }

                let control = Self::track_control_or_default(track_controls, voice.channel);
                let pan = if voice.is_surround {
                    SAMPLE_DEFAULT_PANNING
                } else {
                    pan
                };
                let effective_pan = (i32::from(pan) + i32::from(control.pan)
                    - i32::from(SAMPLE_DEFAULT_PANNING))
                .clamp(0, i32::from(u8::MAX));
                let right_gain = f64::from(effective_pan) / f64::from(u8::MAX);
                let left_gain = 1.0 - right_gain;
                let volume = Self::apply_sample_gain(control, channel_mono_pcm);
                mixed_l += volume * left_gain;
                mixed_r += if voice.is_surround && self.plays_surround {
                    -volume * right_gain
                } else {
                    volume * right_gain
                };
            }
        }

        // Write back state to keep channels in sync
        self.sync_to_channels(channels);

        let (out_l, out_r) = if mixer_mode.uses_warmth() {
            self.warmth.process(mixed_l, mixed_r, sample_rate)
        } else {
            (mixed_l, mixed_r)
        };

        Ok((out_l as i32, out_r as i32))
    }

    pub fn render_mono_frame(
        &mut self,
        module: &Module,
        sample_rate: u32,
        channels: &mut [PlaybackChannelState],
        mixer_mode: PlaybackMixerMode,
    ) -> PlaybackResult<RawMonoPcmFrame> {
        let mut mixed = PLAYBACK_MONO_SILENCE;
        let track_controls = self.track_controls.as_slice();
        let has_any_solo = Self::has_any_solo(track_controls);

        for (voice, filter) in self.voices.iter_mut().zip(&mut self.filters) {
            if let Some((channel_mono_pcm, _)) =
                voice.render_sample(module, sample_rate, mixer_mode, channels, filter)?
            {
                if Self::channel_is_muted_by_controls(track_controls, has_any_solo, voice.channel) {
                    continue;
                }

                let control = Self::track_control_or_default(track_controls, voice.channel);
                mixed += Self::apply_sample_gain(control, channel_mono_pcm) as i32;
            }
        }

        // Write back state to keep channels in sync
        self.sync_to_channels(channels);

        let out = if mixer_mode.uses_warmth() {
            self.warmth.process_mono(mixed as f64, sample_rate)
        } else {
            mixed as f64
        };

        Ok(out as i32)
    }

    pub fn step_samples(
        &mut self,
        module: &Module,
        channels: &mut [PlaybackChannelState],
    ) -> PlaybackResult<Vec<ChannelSampleFrame>> {
        let mut frames = Vec::new();
        for voice in &mut self.voices {
            if !voice.active {
                continue;
            }
            let Some(sample_index) = voice.sample_index else {
                voice.stop_sample();
                continue;
            };
            let Some(sample) = module.samples.get(sample_index) else {
                let ch = &channels[voice.channel as usize];
                return Err(PlaybackError::MissingSample {
                    channel: voice.channel,
                    instrument_index: ch.instrument_index.unwrap_or(0),
                    sample_index,
                });
            };
            let Some(value) = sample_value_at_frame(&sample.data, voice.sample_frame) else {
                voice.stop_sample();
                continue;
            };

            let sample_frame = voice.sample_frame;
            voice.advance_sample_frame(sample);
            frames.push(ChannelSampleFrame {
                channel: voice.channel,
                sample_index,
                sample_frame,
                value,
            });
        }

        // Write back state to keep channels in sync
        self.sync_to_channels(channels);

        Ok(frames)
    }
}
