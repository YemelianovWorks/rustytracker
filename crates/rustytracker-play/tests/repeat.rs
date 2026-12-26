//! What follows the last row of a song or pattern.

use rustytracker_core::{EffectCommand, Module, Note, Pattern, PatternCell};
use rustytracker_play::{
    PlaybackSettings, PlaybackState, Repeat, EFFECT_PATTERN_BREAK, EFFECT_PATTERN_LOOP,
    EFFECT_POSITION_JUMP, EFFECT_SET_SPEED_BPM,
};

/// Three positions with patterns of four rows, one tick each.
fn song(restart: u16) -> Module {
    let mut module = Module::empty_with_channels(2).unwrap();
    module.patterns = vec![Pattern::new(4, 2, 2); 3];
    module.orders = vec![0, 1, 2];
    module.header.restart_position = restart;
    module.header.tick_speed = 1;
    module
}

fn put(module: &mut Module, pattern: usize, channel: u16, row: u16, effect: u8, operand: u8) {
    let cell = PatternCell {
        note: Note::Empty,
        effects: vec![EffectCommand::default(), EffectCommand { effect, operand }],
        ..PatternCell::default()
    };
    module.patterns[pattern]
        .set_cell(channel, row, cell)
        .unwrap();
}

/// The positions and rows played from the start of the song.
fn rows(module: &Module, repeat: Repeat, count: usize) -> Vec<(usize, u16)> {
    let mut playback = PlaybackState::start(module).unwrap();
    playback.set_repeat(repeat);
    let mut rows = Vec::new();
    while rows.len() < count && !playback.song_ended() {
        let cursor = playback.clock().cursor();
        rows.push((cursor.order_index(), cursor.row()));
        playback.advance_tick(module).unwrap();
    }
    rows
}

#[test]
fn a_song_plays_once_or_goes_on_from_its_restart_position() {
    assert_eq!(rows(&song(1), Repeat::Off, 99).len(), 12);
    let repeated = rows(&song(1), Repeat::Song, 21);
    assert_eq!(repeated[11..13], [(2, 3), (1, 0)]);
    assert_eq!(repeated[19..], [(2, 3), (1, 0)]);
    let invalid = rows(&song(9), Repeat::Song, 13);
    assert_eq!(invalid[12], (0, 0));
}

#[test]
fn a_song_of_one_position_repeats() {
    let mut module = song(0);
    module.orders = vec![1];
    let repeated = rows(&module, Repeat::Song, 9);
    assert_eq!(repeated[3..5], [(0, 3), (0, 0)]);
    assert_eq!(repeated.len(), 9);
}

#[test]
fn a_song_told_to_stop_does_not_repeat() {
    let mut module = song(0);
    put(&mut module, 1, 0, 2, EFFECT_SET_SPEED_BPM, 0);
    assert!(rows(&module, Repeat::Song, 99).len() < 12);
}

#[test]
fn a_repeated_pattern_ignores_where_it_leads() {
    let plain = rows(&song(1), Repeat::Pattern, 9);
    assert_eq!(plain[3..5], [(0, 3), (0, 0)]);
    assert_eq!(plain[8], (0, 0));
    for (effect, operand) in [(EFFECT_POSITION_JUMP, 2), (EFFECT_PATTERN_BREAK, 3)] {
        let mut module = song(1);
        put(&mut module, 0, 0, 1, effect, operand);
        let expected = [(0, 0), (0, 1), (0, 0), (0, 1), (0, 0)];
        assert_eq!(rows(&module, Repeat::Pattern, 5), expected);
    }
}

#[test]
fn loops_inside_a_repeated_pattern_play_every_time() {
    let mut module = song(0);
    put(&mut module, 0, 0, 1, EFFECT_PATTERN_LOOP, 0);
    put(&mut module, 0, 0, 2, EFFECT_PATTERN_LOOP, 1);
    let played: Vec<_> = rows(&module, Repeat::Pattern, 12)
        .into_iter()
        .map(|(_, row)| row)
        .collect();
    assert_eq!(played, [0, 1, 2, 1, 2, 3, 0, 1, 2, 1, 2, 3]);
}

#[test]
fn a_row_the_song_never_plays_can_be_the_start() {
    let mut module = song(0);
    put(&mut module, 0, 0, 0, EFFECT_POSITION_JUMP, 2);
    let start = |order, row| {
        PlaybackState::start_at(&module, PlaybackSettings::default(), order, row)
            .map(|playback| playback.clock().cursor())
            .map(|cursor| (cursor.order_index(), cursor.row()))
    };
    assert_eq!(start(1, 2), Ok((1, 2)));
    assert!(start(3, 0).is_err());
    assert!(start(1, 4).is_err());
}
