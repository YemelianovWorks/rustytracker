//! Songs whose order jumps or envelopes leave the declared data.
use rustytracker_core::{
    EffectCommand, Envelope, EnvelopePoint, Module, Note, Pattern, PatternCell, SampleData,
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
