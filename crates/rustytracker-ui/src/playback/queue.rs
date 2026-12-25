//! Delivery of UI commands to the audio callback without losing any outcome.
use std::sync::Arc;

use rustytracker_core::Module;
use rustytracker_play::{MixerTrackControl, PlaybackState};

use super::AudioCommand;

/// Most commands a backlog can turn into.
const BACKLOG_COMMANDS: usize = 7;
pub(super) const QUEUE_CAPACITY: usize = 256;

/// What the commands that did not fit into the queue add up to.
///
/// Only the latest value of each kind matters to the callback, so a stalled
/// device cannot make this grow.
#[derive(Default)]
struct Backlog {
    /// `Play`, `Pause` or `Stop`.
    transport: Option<AudioCommand>,
    /// The outer `Option` tells whether playback was replaced or cleared.
    playback: Option<Option<PlaybackState>>,
    module: Option<Arc<Module>>,
    controls: Option<Vec<MixerTrackControl>>,
    preview_off: bool,
    preview_on: Option<AudioCommand>,
}

impl Backlog {
    fn is_empty(&self) -> bool {
        self.transport.is_none()
            && self.playback.is_none()
            && self.module.is_none()
            && self.controls.is_none()
            && !self.preview_off
            && self.preview_on.is_none()
    }

    fn add(&mut self, command: AudioCommand) {
        match command {
            AudioCommand::Play | AudioCommand::Pause => self.transport = Some(command),
            AudioCommand::Stop => {
                self.transport = Some(command);
                self.playback = Some(None);
            }
            AudioCommand::SetPlayback(playback) => self.playback = Some(playback),
            AudioCommand::UpdateModule(module) => self.module = Some(module),
            AudioCommand::SetTrackControls(controls) => self.controls = Some(controls),
            AudioCommand::PreviewNoteOn { .. } => self.preview_on = Some(command),
            AudioCommand::PreviewNoteOff => {
                self.preview_off = true;
                self.preview_on = None;
            }
        }
    }

    /// The callback can run between any two of these commands. Old playback and
    /// preview end before the module changes, and new ones start after it.
    fn into_commands(self) -> impl Iterator<Item = AudioCommand> {
        let clear = self
            .playback
            .is_some()
            .then_some(AudioCommand::SetPlayback(None));
        let start = self
            .playback
            .flatten()
            .map(|playback| AudioCommand::SetPlayback(Some(playback)));
        let commands: [Option<AudioCommand>; BACKLOG_COMMANDS] = [
            clear,
            // Before the new playback, because `Stop` would remove it.
            self.transport,
            self.preview_off.then_some(AudioCommand::PreviewNoteOff),
            self.module.map(AudioCommand::UpdateModule),
            self.controls.map(AudioCommand::SetTrackControls),
            start,
            self.preview_on,
        ];
        commands.into_iter().flatten()
    }
}

pub(super) struct CommandQueue {
    producer: rtrb::Producer<AudioCommand>,
    backlog: Backlog,
}

impl CommandQueue {
    pub(super) fn new(producer: rtrb::Producer<AudioCommand>) -> Self {
        Self {
            producer,
            backlog: Backlog::default(),
        }
    }

    /// Sends the command, or keeps its effect until the callback makes room.
    pub(super) fn send(&mut self, command: AudioCommand) {
        if self.producer.is_abandoned() {
            return; // There is no callback, so nothing will ever read this.
        }
        if self.flush() {
            if let Err(rtrb::PushError::Full(command)) = self.producer.push(command) {
                self.backlog.add(command);
            }
        } else {
            self.backlog.add(command);
        }
    }

    /// Moves the backlog to the callback. Returns whether nothing is left waiting.
    pub(super) fn flush(&mut self) -> bool {
        if self.backlog.is_empty() {
            return true;
        }
        if self.producer.is_abandoned() {
            self.backlog = Backlog::default();
            return true;
        }
        if self.producer.slots() < BACKLOG_COMMANDS {
            return false;
        }
        for command in std::mem::take(&mut self.backlog).into_commands() {
            let sent = self.producer.push(command).is_ok();
            debug_assert!(sent, "room was checked above and there is one producer");
        }
        true
    }

    /// Whether the callback has taken every command sent so far.
    pub(super) fn is_drained(&self) -> bool {
        self.producer.is_abandoned()
            || (self.backlog.is_empty()
                && self.producer.slots() == self.producer.buffer().capacity())
    }
}

#[cfg(test)]
mod tests {
    use super::super::*;
    use super::*;
    use rustytracker_core::{Note, SampleData, SampleLoopKind};

    fn song(title: &str) -> Module {
        let mut module = Module::empty();
        module.header.title = rustytracker_core::FixedText::new(title);
        module.samples[0].data = SampleData::pcm16((0..256).map(|i| i * 100).collect::<Vec<_>>());
        module.samples[0].length = 256;
        module.samples[0].loop_kind = SampleLoopKind::Forward;
        module.samples[0].loop_length = 256;
        module.samples[0].volume = 255;
        module.instruments[0].note_sample_map.fill(Some(0));
        let mut cell = module.patterns[0].cell(0, 0).unwrap().clone();
        cell.note = Note::Key(49);
        cell.instrument = 1;
        module.patterns[0].set_cell(0, 0, cell).unwrap();
        module
    }

    struct Callback {
        state: AudioThreadState,
        status: Arc<AudioStatus>,
        _retired: rtrb::Consumer<Arc<Module>>,
    }

    impl Callback {
        fn new() -> Self {
            let (retired, _retired) = rtrb::RingBuffer::new(4096);
            Self {
                state: AudioThreadState {
                    playback: None,
                    module: Some(Arc::new(song("initial"))),
                    transport: PlaybackTransportState::Stopped,
                    track_controls: Vec::new(),
                    sample_rate: 44_100,
                    device_channels: 2,
                    preview: PreviewVoice::new(),
                    retired,
                    pending: None,
                },
                status: Arc::new(AudioStatus::new()),
                _retired,
            }
        }

        fn run(&mut self, consumer: &mut rtrb::Consumer<AudioCommand>, frames: usize) -> Vec<f32> {
            let mut output = vec![0.0; frames * 2];
            write_audio(&mut output, consumer, &self.status, &mut self.state);
            output
        }
    }

    #[test]
    fn the_queue_is_drained_once_the_callback_took_everything() {
        let (producer, mut consumer) = rtrb::RingBuffer::new(BACKLOG_COMMANDS);
        let mut queue = CommandQueue::new(producer);
        assert!(queue.is_drained());
        for _ in 0..=BACKLOG_COMMANDS {
            queue.send(AudioCommand::Play);
        }
        assert!(!queue.is_drained());
        Callback::new().run(&mut consumer, 1);
        assert!(!queue.is_drained(), "one command is still in the backlog");
        assert!(queue.flush());
        assert!(!queue.is_drained());
        Callback::new().run(&mut consumer, 1);
        assert!(queue.is_drained());

        queue.send(AudioCommand::Play);
        drop(consumer);
        assert!(queue.is_drained(), "nothing will ever take it");
    }

    fn command(kind: usize, step: usize) -> AudioCommand {
        let mode = [PlaybackMixerMode::HiFi, PlaybackMixerMode::Amiga][step % 2];
        match kind {
            0 => AudioCommand::Play,
            1 => AudioCommand::Pause,
            2 => AudioCommand::Stop,
            3 => AudioCommand::UpdateModule(Arc::new(song(&step.to_string()))),
            4 => AudioCommand::SetPlayback(None),
            5 | 6 => AudioCommand::SetPlayback(Some(
                PlaybackState::start_with_settings(
                    &song("any"),
                    PlaybackSettings::with_mixer_mode(mode),
                )
                .unwrap(),
            )),
            7 => AudioCommand::SetTrackControls(vec![
                MixerTrackControl {
                    muted: step % 3 == 0,
                    ..MixerTrackControl::default()
                };
                step % 4
            ]),
            8 => AudioCommand::PreviewNoteOn {
                instrument: 1,
                note: 40 + (step % 20) as u8,
                mixer_mode: mode,
            },
            _ => AudioCommand::PreviewNoteOff,
        }
    }

    #[test]
    fn stop_survives_a_full_queue() {
        let (producer, mut consumer) = rtrb::RingBuffer::new(QUEUE_CAPACITY);
        let mut queue = CommandQueue::new(producer);
        queue.send(AudioCommand::Play);
        for _ in 0..1000 {
            queue.send(AudioCommand::SetTrackControls(Vec::new()));
        }
        queue.send(AudioCommand::Stop);
        assert!(!queue.flush(), "the callback has not made room yet");

        let mut callback = Callback::new();
        callback.run(&mut consumer, 0);
        assert_eq!(callback.state.transport, PlaybackTransportState::Playing);
        assert!(queue.flush());
        callback.run(&mut consumer, 0);
        assert_eq!(callback.state.transport, PlaybackTransportState::Stopped);
    }

    /// Whatever is sent, a callback that stalled ends up where one that read
    /// every command would be.
    #[test]
    fn a_stalled_callback_reaches_the_same_state() {
        let mut random = 1_u32;
        let mut next = |limit: usize| {
            random = random.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (random >> 16) as usize % limit
        };
        for round in 0..300 {
            let mut direct = Callback::new();
            let mut stalled = Callback::new();
            let (mut all, mut all_read) = rtrb::RingBuffer::new(64);
            let (producer, mut read) = rtrb::RingBuffer::new(BACKLOG_COMMANDS);
            let mut queue = CommandQueue::new(producer);
            for step in 0..40 {
                let kind = next(10);
                assert!(all.push(command(kind, step)).is_ok());
                queue.send(command(kind, step));
                if next(12) == 0 {
                    stalled.run(&mut read, 0);
                }
            }
            while !queue.flush() {
                stalled.run(&mut read, 0);
            }
            assert_eq!(
                direct.run(&mut all_read, 64),
                stalled.run(&mut read, 64),
                "round {round}"
            );
            let (direct, stalled) = (&direct.state, &stalled.state);
            assert_eq!(direct.transport, stalled.transport, "round {round}");
            assert_eq!(direct.playback, stalled.playback, "round {round}");
            assert_eq!(direct.module, stalled.module, "round {round}");
            assert_eq!(direct.track_controls, stalled.track_controls);
        }
    }

    #[test]
    fn a_waiting_song_change_never_mixes_the_songs() {
        let (producer, mut consumer) = rtrb::RingBuffer::new(BACKLOG_COMMANDS);
        let mut queue = CommandQueue::new(producer);
        for _ in 0..BACKLOG_COMMANDS {
            queue.send(AudioCommand::Pause);
        }
        let new = Module::empty_with_channels(8).unwrap();
        let playback = PlaybackState::start(&new).unwrap();
        queue.send(AudioCommand::Stop);
        queue.send(AudioCommand::PreviewNoteOff);
        queue.send(AudioCommand::UpdateModule(Arc::new(new)));
        queue.send(AudioCommand::SetPlayback(Some(playback)));
        queue.send(AudioCommand::Play);
        while consumer.pop().is_ok() {}
        assert!(queue.flush());

        let mut callback = Callback::new();
        callback.state.playback = Some(PlaybackState::start(&song("old")).unwrap());
        callback.state.transport = PlaybackTransportState::Playing;
        let (mut one, mut one_read) = rtrb::RingBuffer::new(1);
        while let Ok(command) = consumer.pop() {
            assert!(one.push(command).is_ok());
            callback.run(&mut one_read, 2048);
        }
        assert_eq!(callback.state.transport, PlaybackTransportState::Playing);
        assert!(callback.state.playback.is_some());
        assert_eq!(callback.state.module.unwrap().header.channel_count, 8);
    }

    #[test]
    fn commands_are_discarded_when_there_is_no_callback() {
        let (producer, consumer) = rtrb::RingBuffer::new(1);
        let mut queue = CommandQueue::new(producer);
        queue.send(AudioCommand::Play);
        queue.send(AudioCommand::Stop);
        assert!(!queue.flush());
        drop(consumer);
        assert!(queue.flush());
        queue.send(AudioCommand::Play);
        assert!(queue.flush());
    }
}
