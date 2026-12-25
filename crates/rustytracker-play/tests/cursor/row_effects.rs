//! Effects that act on rows, note starts and fine pitch. The expected values
//! follow MilkyTracker's `PlayerSTD.cpp`.
use crate::*;

const KEY: u8 = 49;
const PERIOD: u32 = 7680 - 48 * 64;
const SPEED: u16 = 6;

fn fx(effect: u8, operand: u8) -> PatternCell {
    PatternCell {
        effects: vec![EffectCommand::default(), EffectCommand { effect, operand }],
        ..PatternCell::default()
    }
}

fn note_fx(note: u8, instrument: u8, effect: u8, operand: u8) -> PatternCell {
    PatternCell {
        note: Note::Key(note),
        instrument,
        ..fx(effect, operand)
    }
}

/// One channel with a looped sample; cells are given as (row, cell).
fn song(is_mod: bool, cells: &[(u16, PatternCell)]) -> Module {
    let mut module = module_with_orders_and_pattern_rows(vec![0, 1], &[8, 8]);
    module.header.is_mod = is_mod;
    module.header.tick_speed = SPEED;
    let sample = &mut module.samples[0];
    sample.data = SampleData::pcm8(vec![50; 400]);
    sample.length = 400;
    sample.loop_kind = SampleLoopKind::Forward;
    sample.loop_length = 400;
    sample.volume = 200;
    map_instrument_to_sample(&mut module, 0, 0);
    for (row, cell) in cells {
        module.patterns[0].set_cell(0, *row, cell.clone()).unwrap();
    }
    module
}

/// Channel state after each of the first `ticks` ticks.
fn play(module: &Module, ticks: usize) -> Vec<PlaybackChannelState> {
    let mut playback = PlaybackState::start(module).unwrap();
    let mut states = vec![playback.channels()[0].clone()];
    while states.len() < ticks {
        playback.advance_tick(module).unwrap();
        states.push(playback.channels()[0].clone());
    }
    states
}

/// Ticks on which the sample starts.
fn starts(states: &[PlaybackChannelState]) -> Vec<usize> {
    (0..states.len())
        .filter(|tick| states[*tick].triggered.is_some())
        .collect()
}

/// (order, row) played on each row until the song ends.
fn rows(module: &Module) -> Vec<(usize, u16)> {
    let mut playback = PlaybackState::start(module).unwrap();
    let mut rows = vec![(0, 0)];
    loop {
        match playback.advance_tick(module).unwrap() {
            TickAdvance::SongEnd => return rows,
            TickAdvance::SameRow => {}
            _ => {
                let position = playback.clock().position(module).unwrap();
                rows.push((position.order_index, position.row));
            }
        }
    }
}

#[test]
fn tone_portamento_with_volume_slide_does_both() {
    let module = song(
        false,
        &[
            (0, note_fx(KEY, 1, 0, 0)),
            (1, note_fx(KEY + 1, 0, 0x03, 5)),
            (2, fx(0x05, 0x02)),
        ],
    );
    let states = play(&module, 18);
    // Row 1 slides by 5 * 4 on five ticks and stops at the target; the note is not replayed.
    assert_eq!(states[7].base_period, PERIOD - 20);
    assert_eq!(states[12].base_period, PERIOD - 64);
    assert_eq!(starts(&states), [0]);
    assert_eq!(states[12].base_volume, 200);
    assert_eq!(states[17].base_volume, 200 - 5 * 8);
}

#[test]
fn combined_slide_uses_the_last_portamento_speed() {
    let module = song(
        false,
        &[
            (0, note_fx(KEY, 1, 0, 0)),
            (1, fx(0x03, 2)),
            (2, note_fx(KEY + 2, 0, 0x05, 0x10)),
        ],
    );
    let states = play(&module, 14);
    assert_eq!(states[13].base_period, PERIOD - 8);
    assert_eq!(states[13].base_volume, 204);
}

#[test]
fn fine_portamento_runs_once_per_row_and_remembers_its_operand() {
    for (effect, step) in [(0x31, -12), (0x32, 12), (0x41, -3), (0x42, 3)] {
        let module = song(
            false,
            &[(0, note_fx(KEY, 1, effect, 3)), (1, fx(effect, 0))],
        );
        let states = play(&module, 12);
        let after = |rows: i32| (PERIOD as i32 + step * rows) as u32;
        assert_eq!(states[0].period, after(1), "effect {effect:x}");
        assert_eq!(states[5].period, after(1), "effect {effect:x}");
        assert_eq!(states[11].period, after(2), "effect {effect:x}");
    }
}

#[test]
fn finetune_applies_to_the_note_and_to_later_slides() {
    // XM counts from -128 in steps of 16; two finetune units are one period unit.
    let module = song(
        false,
        &[
            (0, note_fx(KEY, 1, 0x35, 0x0a)),
            (1, note_fx(KEY + 1, 0, 0x03, 0xff)),
        ],
    );
    let states = play(&module, 12);
    assert_eq!(states[0].base_period, PERIOD - 16);
    assert_eq!(states[11].base_period, PERIOD - 64 - 16);

    // MOD reads the operand as a signed nibble.
    let module = song(true, &[(0, note_fx(KEY, 1, 0x35, 0x0e))]);
    assert_eq!(play(&module, 1)[0].base_period, PERIOD + 16);
}

#[test]
fn retrig_replays_the_sample_every_few_ticks() {
    let module = song(
        false,
        &[
            (0, note_fx(KEY, 1, 0x39, 2)),
            (1, fx(0x39, 0)),
            (2, fx(0x39, 3)),
        ],
    );
    // Without a note the first repeat comes a tick later; E90 repeats at once.
    assert_eq!(starts(&play(&module, 18)), [0, 2, 4, 6, 16]);
}

#[test]
fn multi_retrig_changes_the_volume_and_remembers_both_nibbles() {
    let module = song(
        false,
        &[(0, note_fx(KEY, 1, 0x1b, 0x62)), (1, fx(0x1b, 0x00))],
    );
    let states = play(&module, 12);
    assert_eq!(starts(&states), [0, 1, 3, 5, 7, 9, 11]);
    let volumes: Vec<u8> = starts(&states)
        .iter()
        .map(|tick| states[*tick].base_volume)
        .collect();
    assert_eq!(volumes, [200, 133, 88, 58, 38, 25, 16]);
}

#[test]
fn retriggered_voice_keeps_fading() {
    let mut module = song(false, &[(0, note_fx(KEY, 1, 0, 0))]);
    module.patterns[0].set_cell(0, 1, note_off_cell()).unwrap();
    module.patterns[0].set_cell(0, 2, fx(0x1b, 0x02)).unwrap();
    module.instruments[0].volume_fadeout = 2000;
    module.instruments[0].volume_envelope = Envelope {
        points: vec![
            EnvelopePoint {
                frame: 0,
                value: 256,
            },
            EnvelopePoint {
                frame: 100,
                value: 100,
            },
        ],
        point_count: 2,
        flags: 1,
        ..Envelope::default()
    };

    let states = play(&module, 18);
    let retrigger = starts(&states)[1];
    assert!(states[retrigger].fadeout_volume < states[retrigger - 1].fadeout_volume);

    let mut sequencer = Sequencer::start_with_config(&module).unwrap();
    for _ in 0..retrigger {
        sequencer.advance_tick(&module).unwrap();
    }
    let commands: Vec<_> = sequencer.commands().collect();
    assert!(matches!(commands[0], SequencerCommand::Trigger { .. }));
    assert!(matches!(
        commands[1],
        SequencerCommand::Update { fadeout_volume, .. }
            if fadeout_volume == states[retrigger].fadeout_volume
    ));
}

#[test]
fn delayed_note_starts_late_or_not_at_all() {
    let module = song(
        false,
        &[
            (0, note_fx(KEY, 1, 0, 0)),
            (1, note_fx(KEY + 1, 1, 0x3d, 2)),
            (2, note_fx(KEY + 2, 1, 0x3d, 6)),
        ],
    );
    let states = play(&module, 18);
    assert_eq!(starts(&states), [0, 8]);
    assert_eq!(states[7].base_period, PERIOD);
    assert_eq!(states[8].base_period, PERIOD - 64);
    assert_eq!(states[17].base_period, PERIOD - 64);
}

#[test]
fn note_delay_without_a_note_replays_the_last_one_only_in_xm() {
    for (is_mod, expected) in [(false, vec![0, 9]), (true, vec![0])] {
        let mut module = song(is_mod, &[(0, note_fx(KEY, 1, 0x0c, 80)), (1, fx(0x3d, 3))]);
        module.header.frequency_table = FrequencyTable::Linear;
        let states = play(&module, 12);
        assert_eq!(starts(&states), expected);
        assert_eq!(states[11].base_volume, 80);
    }
}

#[test]
fn pattern_delay_holds_the_row_without_replaying_it() {
    let module = song(
        false,
        &[
            (0, note_fx(KEY, 1, 0x3e, 2)),
            (1, note_fx(KEY + 1, 1, 0, 0)),
        ],
    );
    let states = play(&module, 24);
    assert_eq!(starts(&states), [0, 3 * usize::from(SPEED)]);
}

#[test]
fn pattern_loop_repeats_rows_and_moves_the_next_pattern_start_in_xm() {
    let cells = [(2, fx(0x36, 0)), (4, fx(0x36, 2))];
    let looped = [0, 1, 2, 3, 4, 2, 3, 4, 2, 3, 4, 5, 6, 7];
    for (is_mod, next_start) in [(false, 2), (true, 0)] {
        let expected: Vec<_> = looped
            .iter()
            .map(|row| (0, *row))
            .chain((next_start..8).map(|row| (1, row)))
            .collect();
        assert_eq!(rows(&song(is_mod, &cells)), expected, "is_mod {is_mod}");
    }
}

#[test]
fn key_off_effect_ends_the_note_on_its_tick() {
    let module = song(false, &[(0, note_fx(KEY, 1, 0, 0)), (1, fx(0x14, 3))]);
    let states = play(&module, 12);
    assert!(states[8].active);
    assert!(!states[9].active);

    let module = song(false, &[(0, note_fx(KEY, 1, 0, 0)), (1, fx(0x14, 0))]);
    assert!(!play(&module, 7)[6].active);
}

#[test]
fn envelope_position_effect_moves_the_envelope() {
    let mut module = song(false, &[(0, note_fx(KEY, 1, 0x15, 15)), (1, fx(0x15, 200))]);
    module.instruments[0].volume_envelope = Envelope {
        points: [(0, 256), (10, 200), (20, 100)]
            .map(|(frame, value)| EnvelopePoint { frame, value })
            .to_vec(),
        point_count: 3,
        flags: 1,
        ..Envelope::default()
    };
    let states = play(&module, 7);
    assert_eq!(states[0].volume_envelope_val, 150);
    assert_eq!(states[6].volume_envelope_val, 100);
}
