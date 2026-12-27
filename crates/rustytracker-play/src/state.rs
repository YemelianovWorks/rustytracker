use rustytracker_core::{FrequencyTable, Module};

use crate::channel::{ChannelSampleFrame, PlaybackChannelState};
use crate::error::{validate_sample_rate, PlaybackResult};
use crate::mixer::{Mixer, MixerTrackControl};
use crate::sequencer::{Repeat, Sequencer};
use crate::{PlaybackClock, PlaybackRowState, TickAdvance};
use crate::{
    PlaybackMixerMode, PlaybackSettings, RawMonoPcmFrame, RawStereoPcmFrame, PLAYBACK_MONO_SILENCE,
    PLAYBACK_STEREO_SILENCE,
};

const MILKY_MIXER_BASE_FREQUENCY: i64 = 48_000;
const MILKY_MIXER_TIMER_FREQUENCY: i64 = 250;
const MILKY_MIXER_BEAT_LENGTH: i64 = MILKY_MIXER_BASE_FREQUENCY / MILKY_MIXER_TIMER_FREQUENCY;
const MILKY_BPM_TICK_BASE: i64 = 625;

#[derive(Debug, Clone, PartialEq)]
pub struct PlaybackState {
    pub(crate) sequencer: Sequencer,
    pub(crate) mixer: Mixer,
    tick_samples_fractional_rem: i64,
    initialized: bool,
    settings: PlaybackSettings,
}

impl PlaybackState {
    pub fn start(module: &Module) -> PlaybackResult<Self> {
        Self::start_with_settings(module, PlaybackSettings::default())
    }

    pub fn start_with_config(module: &Module, use_pal_clock: bool) -> PlaybackResult<Self> {
        let mixer_mode = if use_pal_clock {
            PlaybackMixerMode::Amiga
        } else {
            PlaybackMixerMode::HiFi
        };
        Self::start_with_mixer_mode(module, mixer_mode)
    }

    pub fn start_with_mixer_mode(
        module: &Module,
        mixer_mode: PlaybackMixerMode,
    ) -> PlaybackResult<Self> {
        Self::start_with_settings(module, PlaybackSettings::with_mixer_mode(mixer_mode))
    }

    pub fn start_with_settings(
        module: &Module,
        settings: PlaybackSettings,
    ) -> PlaybackResult<Self> {
        Self::start_from(module, settings, PlaybackClock::start(module)?)
    }

    /// Starts at a row as if the song began there, whether or not the song
    /// ever gets to it.
    pub fn start_at(
        module: &Module,
        settings: PlaybackSettings,
        order_index: usize,
        row: u16,
    ) -> PlaybackResult<Self> {
        let clock = PlaybackClock::start_at(module, order_index, row)?;
        Self::start_from(module, settings, clock)
    }

    fn start_from(
        module: &Module,
        settings: PlaybackSettings,
        clock: PlaybackClock,
    ) -> PlaybackResult<Self> {
        let sequencer = Sequencer::start_from(module, clock)?;
        let mixer = Mixer::new(sequencer.channels.len());

        let mut state = Self {
            sequencer,
            mixer,
            tick_samples_fractional_rem: 0,
            initialized: false,
            settings,
        };

        // Sync initial state of sequencer to mixer
        let initial_cmds = state.sequencer.generate_initial_commands();
        state.mixer.handle_commands(&initial_cmds);
        state.mixer.sync_to_channels(&mut state.sequencer.channels);

        Ok(state)
    }

    pub fn settings(&self) -> PlaybackSettings {
        self.settings
    }

    pub fn clock(&self) -> PlaybackClock {
        self.sequencer.clock
    }

    pub fn channels(&self) -> &[PlaybackChannelState] {
        &self.sequencer.channels[..self.sequencer.song_channels]
    }

    /// Notes that go on after their channel has started another one.
    pub fn background(&self) -> &[PlaybackChannelState] {
        &self.sequencer.channels[self.sequencer.song_channels..]
    }

    pub fn set_track_controls(&mut self, controls: &[MixerTrackControl]) {
        self.mixer.set_track_controls(controls);
    }

    /// Whether surround sound is heard as such or from the middle.
    pub fn set_surround(&mut self, is_on: bool) {
        self.mixer.plays_surround = is_on;
    }

    /// Sets what follows the last row, from the next row on.
    pub fn set_repeat(&mut self, repeat: Repeat) {
        self.sequencer.repeat = repeat;
    }

    pub fn track_activity_mask(&self) -> u32 {
        let mut mask = 0u32;

        for channel in self.channels() {
            if channel.active {
                let shift = usize::from(channel.channel);
                if shift < u32::BITS as usize {
                    mask |= 1u32 << shift;
                }
            }
        }

        mask
    }

    pub fn global_volume(&self) -> u8 {
        self.sequencer.global_volume
    }

    pub fn song_ended(&self) -> bool {
        self.sequencer.song_ended
    }

    pub fn row_state(&self, module: &Module) -> PlaybackResult<PlaybackRowState> {
        self.sequencer.clock.row_state(module)
    }

    pub fn advance_tick(&mut self, module: &Module) -> PlaybackResult<TickAdvance> {
        let already_ended = self.sequencer.song_ended;
        let advance = self.sequencer.advance_tick(module)?;
        // An ended song does not repeat the commands of its last tick.
        if !already_ended {
            for command in self.sequencer.commands() {
                self.mixer.handle_commands(std::slice::from_ref(&command));
            }
        }
        self.mixer.sync_to_channels(&mut self.sequencer.channels);
        Ok(advance)
    }

    pub fn step_samples(&mut self, module: &Module) -> PlaybackResult<Vec<ChannelSampleFrame>> {
        self.mixer
            .step_samples(module, &mut self.sequencer.channels)
    }

    pub fn render_raw_mono_pcm(
        &mut self,
        module: &Module,
        sample_rate: u32,
        frame_count: usize,
    ) -> PlaybackResult<Vec<RawMonoPcmFrame>> {
        validate_sample_rate(sample_rate)?;
        let mut rendered = vec![PLAYBACK_MONO_SILENCE; frame_count];
        self.render_raw_mono_into(module, sample_rate, &mut rendered)?;
        Ok(rendered)
    }

    pub fn render_raw_mono_into(
        &mut self,
        module: &Module,
        sample_rate: u32,
        output: &mut [RawMonoPcmFrame],
    ) -> PlaybackResult<()> {
        validate_sample_rate(sample_rate)?;
        for frame in output {
            *frame = self.render_raw_mono_frame(module, sample_rate)?;
        }
        Ok(())
    }

    pub fn render_raw_stereo_pcm(
        &mut self,
        module: &Module,
        sample_rate: u32,
        frame_count: usize,
    ) -> PlaybackResult<Vec<RawStereoPcmFrame>> {
        validate_sample_rate(sample_rate)?;
        let mut rendered = vec![PLAYBACK_STEREO_SILENCE; frame_count];
        self.render_raw_stereo_into(module, sample_rate, &mut rendered)?;
        Ok(rendered)
    }

    pub fn render_raw_stereo_into(
        &mut self,
        module: &Module,
        sample_rate: u32,
        output: &mut [RawStereoPcmFrame],
    ) -> PlaybackResult<()> {
        validate_sample_rate(sample_rate)?;
        for frame in output {
            *frame = self.render_raw_stereo_frame(module, sample_rate)?;
        }
        Ok(())
    }

    pub fn render_to_wav(&mut self, module: &Module, sample_rate: u32) -> PlaybackResult<Vec<u8>> {
        let frames = u64::from(sample_rate)
            .checked_mul(crate::wav::WAV_MAX_RENDER_SECONDS)
            .ok_or(crate::PlaybackError::WavSizeOverflow)?;
        self.render_to_wav_bounded(module, sample_rate, frames)
    }

    pub fn render_to_wav_bounded(
        &mut self,
        module: &Module,
        sample_rate: u32,
        max_frames: u64,
    ) -> PlaybackResult<Vec<u8>> {
        crate::wav::validate_wav_render(sample_rate, max_frames)?;
        let mut buffer = std::io::Cursor::new(Vec::new());
        crate::wav::render(
            self,
            module,
            sample_rate,
            max_frames,
            &mut buffer,
            Some(crate::wav::WAV_MEMORY_LIMIT),
        )?;
        Ok(buffer.into_inner())
    }

    pub fn render_wav_to<W: std::io::Write + std::io::Seek>(
        &mut self,
        module: &Module,
        sample_rate: u32,
        max_frames: u64,
        output: &mut W,
    ) -> PlaybackResult<u64> {
        crate::wav::render(self, module, sample_rate, max_frames, output, None)
    }

    pub fn render_raw_stereo_frame(
        &mut self,
        module: &Module,
        sample_rate: u32,
    ) -> PlaybackResult<RawStereoPcmFrame> {
        let mut current_bpm = self.sequencer.clock.timing().bpm() as i64;
        let (tick_numerator, mut tick_denominator) =
            render_tick_clock(sample_rate, current_bpm, module.header.frequency_table);

        if !self.initialized {
            self.tick_samples_fractional_rem = tick_numerator;
            self.initialized = true;
        }

        while self.tick_samples_fractional_rem <= 0 {
            if self.sequencer.song_ended {
                return Ok(PLAYBACK_STEREO_SILENCE);
            }

            match self.advance_tick(module)? {
                TickAdvance::SongEnd => {
                    return Ok(PLAYBACK_STEREO_SILENCE);
                }
                _ => {
                    let new_bpm = self.sequencer.clock.timing().bpm() as i64;
                    if new_bpm != current_bpm {
                        let old_denom = tick_denominator;
                        let (_, new_denom) =
                            render_tick_clock(sample_rate, new_bpm, module.header.frequency_table);
                        self.tick_samples_fractional_rem =
                            (self.tick_samples_fractional_rem * new_denom) / old_denom;
                        current_bpm = new_bpm;
                        tick_denominator = new_denom;
                    }
                    self.tick_samples_fractional_rem += tick_numerator;
                }
            }
        }

        let frame = self.mixer.render_stereo_frame(
            module,
            sample_rate,
            &mut self.sequencer.channels,
            self.settings.mixer_mode,
        )?;

        self.tick_samples_fractional_rem -= tick_denominator;
        Ok(frame)
    }

    pub fn render_raw_mono_frame(
        &mut self,
        module: &Module,
        sample_rate: u32,
    ) -> PlaybackResult<RawMonoPcmFrame> {
        let mut current_bpm = self.sequencer.clock.timing().bpm() as i64;
        let (tick_numerator, mut tick_denominator) =
            render_tick_clock(sample_rate, current_bpm, module.header.frequency_table);

        if !self.initialized {
            self.tick_samples_fractional_rem = tick_numerator;
            self.initialized = true;
        }

        while self.tick_samples_fractional_rem <= 0 {
            if self.sequencer.song_ended {
                return Ok(PLAYBACK_MONO_SILENCE);
            }

            match self.advance_tick(module)? {
                TickAdvance::SongEnd => {
                    return Ok(PLAYBACK_MONO_SILENCE);
                }
                _ => {
                    let new_bpm = self.sequencer.clock.timing().bpm() as i64;
                    if new_bpm != current_bpm {
                        let old_denom = tick_denominator;
                        let (_, new_denom) =
                            render_tick_clock(sample_rate, new_bpm, module.header.frequency_table);
                        self.tick_samples_fractional_rem =
                            (self.tick_samples_fractional_rem * new_denom) / old_denom;
                        current_bpm = new_bpm;
                        tick_denominator = new_denom;
                    }
                    self.tick_samples_fractional_rem += tick_numerator;
                }
            }
        }

        let frame = self.mixer.render_mono_frame(
            module,
            sample_rate,
            &mut self.sequencer.channels,
            self.settings.mixer_mode,
        )?;

        self.tick_samples_fractional_rem -= tick_denominator;
        Ok(frame)
    }
}

// Helpers
fn render_tick_clock(sample_rate: u32, bpm: i64, table: FrequencyTable) -> (i64, i64) {
    match table {
        FrequencyTable::Linear => (5 * sample_rate as i64, 2 * bpm),
        FrequencyTable::Amiga if sample_rate >= MILKY_MIXER_TIMER_FREQUENCY as u32 => {
            let beat_packet_size =
                (MILKY_MIXER_BEAT_LENGTH * sample_rate as i64) / MILKY_MIXER_BASE_FREQUENCY;
            (beat_packet_size * MILKY_BPM_TICK_BASE, bpm)
        }
        FrequencyTable::Amiga => (5 * i64::from(sample_rate), 2 * bpm),
    }
}
