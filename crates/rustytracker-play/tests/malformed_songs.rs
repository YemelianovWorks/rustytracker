//! Songs whose order jumps, envelopes or instruments leave the declared data.
use rustytracker_core::{
    EffectCommand, Envelope, EnvelopePoint, Module, Note, Pattern, PatternCell, SampleData,
    SampleLoopKind,
};
use rustytracker_play::{PlaybackState, TickAdvance, EFFECT_PATTERN_BREAK, EFFECT_POSITION_JUMP};

const CHANNELS: u16 = 1;
const ROWS: u16 = 4;

fn song(orders: usize, restart: u16) -> Module {
    let mut module = Module::empty_with_channels(CHANNELS).unwrap();
    module.orders = vec![0; orders];
    module.patterns = vec![Pattern::new(ROWS, CHANNELS, 2)];
    module.header.restart_position = restart;
    module.header.tick_speed = 1;
    module
}

fn effect_cell(effect: u8, operand: u8) -> PatternCell {
    PatternCell {
        effects: vec![EffectCommand { effect, operand }, EffectCommand::default()],
        ..PatternCell::default()
    }
}

/// Order reached from the last order after its first row runs `effect`.
fn order_after(effect: u8, operand: u8, restart: u16) -> usize {
    let mut module = song(3, restart);
    module.patterns.push(module.patterns[0].clone());
    module.orders[2] = 1;
    module.patterns[1]
        .set_cell(0, 0, effect_cell(effect, operand))
        .unwrap();
    let mut playback = PlaybackState::start(&module).unwrap();
    while playback.clock().position(&module).unwrap().order_index != 2 {
        playback.advance_tick(&module).unwrap();
    }
    assert_eq!(
        playback.advance_tick(&module).unwrap(),
        TickAdvance::NextOrder
    );
    playback.clock().position(&module).unwrap().order_index
}

#[test]
fn position_jump_past_the_last_order_goes_to_the_restart_position() {
    assert_eq!(order_after(EFFECT_POSITION_JUMP, 3, 1), 1);
    assert_eq!(order_after(EFFECT_POSITION_JUMP, 255, 1), 1);
}

#[test]
fn invalid_restart_position_falls_back_to_the_first_order() {
    assert_eq!(order_after(EFFECT_PATTERN_BREAK, 0, 127), 0);
    assert_eq!(order_after(EFFECT_POSITION_JUMP, 200, 127), 0);
}

#[test]
fn valid_jump_and_restart_targets_are_unchanged() {
    assert_eq!(order_after(EFFECT_POSITION_JUMP, 1, 0), 1);
    assert_eq!(order_after(EFFECT_PATTERN_BREAK, 0, 1), 1);
}

/// XM files store twelve points regardless of how many are in use.
fn padded(active: &[(u16, u16)]) -> Envelope {
    let mut points: Vec<_> = active
        .iter()
        .map(|&(frame, value)| EnvelopePoint { frame, value })
        .collect();
    points.resize(12, EnvelopePoint { frame: 0, value: 0 });
    Envelope {
        points,
        point_count: active.len() as u8,
        flags: 1,
        ..Envelope::default()
    }
}

fn envelope_song(volume: Envelope, panning: Envelope) -> Module {
    let mut module = song(1, 0);
    module.header.tick_speed = 200;
    module.samples[0].data = SampleData::pcm8(vec![1; 64]);
    module.instruments[0].volume_envelope = volume;
    module.instruments[0].panning_envelope = panning;
    let cell = PatternCell {
        note: Note::Key(49),
        instrument: 1,
        ..PatternCell::default()
    };
    module.patterns[0].set_cell(0, 0, cell).unwrap();
    module
}

#[test]
fn envelopes_hold_their_last_active_point() {
    let module = envelope_song(
        padded(&[(0, 128), (10, 200)]),
        padded(&[(0, 128), (10, 40)]),
    );
    let mut playback = PlaybackState::start(&module).unwrap();
    for tick in 1..150 {
        playback.advance_tick(&module).unwrap();
        let channel = &playback.channels()[0];
        assert!(channel.volume_envelope_val <= 200, "tick {tick}");
        if tick > 10 {
            assert_eq!(channel.volume_envelope_val, 200, "tick {tick}");
            assert_eq!(channel.panning_envelope_val, 40, "tick {tick}");
        }
    }
}

#[test]
fn enabled_envelope_without_active_points_is_neutral() {
    let module = envelope_song(padded(&[]), padded(&[]));
    let playback = PlaybackState::start(&module).unwrap();
    let channel = &playback.channels()[0];
    assert!(channel.active);
    assert_eq!(channel.volume_envelope_val, 256);
    assert_eq!(channel.panning_envelope_val, 128);
}

const PLAYING: Option<(Note, u8, u8)> = Some((Note::Key(49), 1, 0));

/// Plays a looped sample on row 0 and `second` (note, instrument, effect) on row
/// 1. Returns whether the channel is active and audible during row 1.
fn plays_after(is_mod: bool, second: Option<(Note, u8, u8)>) -> (bool, bool) {
    let mut module = Module::empty_with_channels(1).unwrap();
    module.header.is_mod = is_mod;
    module.instruments.truncate(7);
    let length = 4096;
    module.instruments[0].note_sample_map.fill(Some(0));
    module.samples[0].volume = 255;
    module.samples[0].length = length;
    module.samples[0].loop_length = length;
    module.samples[0].loop_kind = SampleLoopKind::Forward;
    module.samples[0].data = SampleData::pcm8(vec![100; length as usize]);
    module.patterns = vec![Pattern::new(64, 1, 2)];
    for (row, cell) in (0..).zip([PLAYING, second]) {
        let Some((note, instrument, effect)) = cell else {
            continue;
        };
        let effects = vec![
            EffectCommand { effect, operand: 0 },
            EffectCommand::default(),
        ];
        let cell = PatternCell {
            note,
            instrument,
            effects,
        };
        module.patterns[0].set_cell(0, row, cell).unwrap();
    }

    let mut playback = PlaybackState::start(&module).unwrap();
    while playback.advance_tick(&module).unwrap() != TickAdvance::NextRow {}
    let active = playback.channels()[0].active;
    let pcm = playback.render_raw_mono_pcm(&module, 44_100, 64).unwrap();
    assert!(!playback.song_ended());
    (active, pcm.iter().any(|frame| *frame != 0))
}

#[test]
fn missing_instruments_never_stop_the_song() {
    const PLAYS_ON: (bool, bool) = (true, true);
    const SILENT: (bool, bool) = (false, false);
    let tone_portamento = 3;

    assert_eq!(plays_after(false, None), PLAYS_ON);
    for instrument in [8, 255] {
        let note = |effect| Some((Note::Key(52), instrument, effect));
        let no_note = Some((Note::Empty, instrument, 0));
        assert_eq!(plays_after(false, note(0)), SILENT);
        assert_eq!(plays_after(false, note(tone_portamento)), PLAYS_ON);
        assert_eq!(plays_after(false, no_note), PLAYS_ON);
        // ProTracker cuts the voice in every case.
        assert_eq!(plays_after(true, note(0)), SILENT);
        assert_eq!(plays_after(true, note(tone_portamento)), SILENT);
        assert_eq!(plays_after(true, no_note), SILENT);
    }
}
