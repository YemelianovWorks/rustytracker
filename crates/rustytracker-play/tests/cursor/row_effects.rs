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
fn key_off_effect_silences_the_note_on_its_tick() {
    let module = song(false, &[(0, note_fx(KEY, 1, 0, 0)), (1, fx(0x14, 3))]);
    let states = play(&module, 12);
    assert_eq!((states[8].keyon, states[8].volume), (true, 200));
    assert_eq!((states[9].keyon, states[9].volume), (false, 0));

    let module = song(false, &[(0, note_fx(KEY, 1, 0, 0)), (1, fx(0x14, 0))]);
    assert_eq!(play(&module, 7)[6].volume, 0);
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

fn with_instrument(instrument: u8, cell: PatternCell) -> PatternCell {
    PatternCell { instrument, ..cell }
}

/// Volume and envelope position on the first tick of each of the first rows.
fn row_starts(module: &Module, rows: usize) -> Vec<(u8, u16)> {
    play(module, rows * usize::from(SPEED))
        .iter()
        .step_by(usize::from(SPEED))
        .map(|state| (state.base_volume, state.volume_envelope_state.step))
        .collect()
}

/// `song` with a rising volume envelope of 100 ticks.
fn enveloped_song(is_mod: bool, cells: &[(u16, PatternCell)]) -> Module {
    let mut module = song(is_mod, cells);
    module.instruments[0].volume_envelope = Envelope {
        points: vec![
            EnvelopePoint {
                frame: 0,
                value: 64,
            },
            EnvelopePoint {
                frame: 100,
                value: 256,
            },
        ],
        point_count: 2,
        flags: 1,
        ..Envelope::default()
    };
    module
}

#[test]
fn only_an_instrument_number_restores_volume_and_envelope() {
    for is_mod in [false, true] {
        let module = enveloped_song(
            is_mod,
            &[
                (0, note_fx(KEY, 1, 0x0c, 40)),
                (1, note_only_cell(KEY + 2)),
                (2, with_instrument(1, PatternCell::default())),
                (3, fx(0x0c, 30)),
                (4, note_fx(KEY, 1, 0x03, 4)),
            ],
        );
        let rows = row_starts(&module, 5);
        // The first tick already moves the envelope one step.
        let volumes: Vec<u8> = rows.iter().map(|row| row.0).collect();
        assert_eq!(volumes, [40, 40, 200, 30, 200], "is_mod {is_mod}");
        let fresh = rows[0].1;
        assert_eq!(rows[1].1, fresh + SPEED);
        assert_eq!(rows[2].1, fresh);
        assert_eq!(rows[3].1, fresh + SPEED);
        assert_eq!(rows[4].1, fresh);
    }
}

#[test]
fn an_instrument_without_a_note_does_not_restart_the_sample() {
    let module = song(
        false,
        &[
            (0, note_fx(KEY, 1, 0, 0)),
            (1, with_instrument(1, PatternCell::default())),
        ],
    );
    assert_eq!(starts(&play(&module, 12)), [0]);
}

#[test]
fn a_silenced_note_comes_back_with_a_volume_or_instrument() {
    for revive in [fx(0x0c, 90), with_instrument(1, PatternCell::default())] {
        let expected = if revive.instrument == 0 { 90 } else { 200 };
        let module = song(
            false,
            &[
                (0, note_fx(KEY, 1, 0, 0)),
                (1, note_off_cell()),
                (2, revive),
            ],
        );
        let states = play(&module, 13);
        assert_eq!(states[6].volume, 0);
        assert!(states[12].active);
        assert_eq!(states[12].volume, expected);
        assert_eq!(starts(&states), [0]);
    }
}

const SQUARE_VIBRATO: Vibrato = Vibrato {
    waveform: 1,
    sweep: 0,
    depth: 16,
    rate: 64,
};

#[test]
fn instrument_vibrato_moves_the_heard_pitch_only() {
    let mut module = song(
        false,
        &[(0, note_fx(KEY, 1, 0, 0)), (1, note_fx(KEY, 1, 0, 0))],
    );
    module.instruments[0].vibrato = SQUARE_VIBRATO;
    let states = play(&module, 12);
    let offsets: Vec<_> = states.iter().map(|state| state.period_offset).collect();
    // Two ticks down, two up; the next note starts over.
    let row = [2_040, 2_040, -2_040, -2_040, 2_040, 2_040];
    assert_eq!(offsets, [row, row].concat());
    assert!(states.iter().all(|state| state.period == PERIOD));
}

#[test]
fn a_note_without_an_instrument_keeps_the_vibrato_going() {
    let mut module = song(
        false,
        &[(0, note_fx(KEY, 1, 0, 0)), (1, note_fx(KEY, 0, 0, 0))],
    );
    module.instruments[0].vibrato = SQUARE_VIBRATO;
    let states = play(&module, 8);
    assert_eq!(states[6].period_offset, -2_040);
}

#[test]
fn instrument_vibrato_changes_the_sound() {
    let plain = {
        let mut module = song(false, &[(0, note_fx(KEY, 1, 0, 0))]);
        module.samples[0].data = SampleData::pcm8((0..400).map(|i| (i % 100) as i8).collect());
        module
    };
    let mut vibrating = plain.clone();
    vibrating.instruments[0].vibrato = SQUARE_VIBRATO;
    let render = |module: &Module| {
        let mut playback = PlaybackState::start(module).unwrap();
        playback
            .render_raw_stereo_pcm(module, 44_100, 4_000)
            .unwrap()
    };
    assert_ne!(render(&plain), render(&vibrating));
}

/// Semitones above the note on each tick of the first row.
fn arpeggio(is_mod: bool, speed: u16) -> Vec<u32> {
    let mut module = song(is_mod, &[(0, note_fx(KEY, 1, 0x20, 0x37))]);
    module.header.tick_speed = speed;
    play(&module, usize::from(speed))
        .iter()
        .map(|state| (PERIOD - state.period) / 64)
        .collect()
}

#[test]
fn ft2_counts_the_arpeggio_from_the_end_of_the_row() {
    assert_eq!(arpeggio(false, 3), [0, 7, 3]);
    assert_eq!(arpeggio(false, 4), [0, 0, 7, 3]);
    assert_eq!(arpeggio(false, 6), [0, 7, 3, 0, 7, 3]);
    // Past 16 ticks FT2 reads behind its table.
    assert_eq!(arpeggio(false, 19)[..6], [0, 7, 7, 0, 0, 7]);
    assert_eq!(arpeggio(true, 6), [0, 3, 7, 0, 3, 7]);
}

#[test]
fn arpeggio_follows_the_amiga_periods_and_stops_at_the_highest_ft2_note() {
    let mut module = song(true, &[(0, note_fx(KEY, 1, 0x20, 0xc0))]);
    module.header.frequency_table = FrequencyTable::Amiga;
    let states = play(&module, 2);
    // An octave up halves the period.
    assert_eq!(states[1].period, states[0].period / 2);

    let high = song(false, &[(0, note_fx(95, 1, 0x20, 0x77))]);
    let states = play(&high, 2);
    assert_eq!(states[0].period - states[1].period, 2 * 64);
}

#[test]
fn an_instrument_number_restarts_the_vibrato_and_a_note_does_not() {
    let module = song(
        false,
        &[
            (0, note_fx(KEY, 1, 0x04, 0x44)),
            (1, note_fx(KEY, 0, 0x04, 0)),
            (
                2,
                PatternCell {
                    instrument: 1,
                    ..fx(0x04, 0)
                },
            ),
        ],
    );
    let states = play(&module, 13);
    assert_eq!(states[6].period - PERIOD, ((VIB_TAB[20] * 4) >> 5) as u32);
    assert_eq!(states[12].period, PERIOD);
}

fn volume_vibrato(operand: u8) -> PatternCell {
    PatternCell {
        effects: vec![
            EffectCommand {
                effect: 0x04,
                operand,
            },
            EffectCommand::default(),
        ],
        ..PatternCell::default()
    }
}

#[test]
fn volume_column_vibrato_shares_its_speed_and_leaves_the_pitch_where_it_was() {
    let module = song(
        false,
        &[
            (0, note_fx(KEY, 1, 0x04, 0x41)),
            (1, volume_vibrato(0x08)),
            (3, fx(0x42, 1)),
        ],
    );
    let states = play(&module, 19);
    let left_at = states[11].period;
    assert_ne!(left_at, PERIOD);
    assert!(states[12..18].iter().all(|state| state.period == left_at));
    assert_eq!(states[18].period, PERIOD + 1);
}

/// `song` as a file of four channels, like the MODs of ProTracker.
fn four_channel_song(is_mod: bool, cells: &[(u16, PatternCell)]) -> Module {
    let narrow = song(is_mod, cells);
    let mut module = Module::empty_with_channels(4).unwrap();
    module.header.is_mod = is_mod;
    module.header.tick_speed = SPEED;
    module.orders = vec![0];
    module.samples = narrow.samples;
    module.instruments = narrow.instruments;
    let mut pattern = Pattern::new(8, 4, 2);
    for (row, cell) in cells {
        pattern.set_cell(0, *row, cell.clone()).unwrap();
    }
    module.patterns = vec![pattern];
    module
}

#[test]
fn slides_stop_at_the_ends_of_the_scale() {
    let slide = |is_mod, effect| {
        let mut cells = vec![(0, note_fx(KEY, 1, effect, 0xff))];
        cells.extend((1..8).map(|row| (row, fx(effect, 0xff))));
        let mut module = four_channel_song(is_mod, &cells);
        module.header.frequency_table = FrequencyTable::Amiga;
        play(&module, 40).last().unwrap().base_period
    };
    assert_eq!(slide(true, 0x01), 113 * 4);
    assert_eq!(slide(true, 0x02), 856 * 4);
    assert_eq!(slide(false, 0x01), 50);
}

/// 128 is the middle, and 8 are a semitone.
fn pitch_envelope(points: &[(u16, u16)], flags: u8) -> Envelope {
    let point = |&(frame, value): &(u16, u16)| EnvelopePoint { frame, value };
    Envelope {
        point_count: points.len() as u8,
        points: points.iter().map(point).collect(),
        flags,
        ..Envelope::default()
    }
}

#[test]
fn a_pitch_envelope_bends_the_heard_pitch_only() {
    let mut module = song(false, &[(0, note_fx(KEY, 1, 0, 0))]);
    module.instruments[0].pitch_envelope = pitch_envelope(&[(0, 128), (4, 136)], 1);
    let semitone = 64 * 256;
    let offsets = |module: &Module| -> Vec<_> {
        let states = play(module, 6);
        assert!(states.iter().all(|state| state.period == states[0].period));
        states.iter().map(|state| state.period_offset).collect()
    };
    assert_eq!(
        offsets(&module),
        [0, 1, 2, 3, 4, 4].map(|quarters| -semitone / 4 * quarters)
    );
    // Amiga periods are twice as short an octave higher.
    module.header.frequency_table = FrequencyTable::Amiga;
    module.instruments[0].pitch_envelope = pitch_envelope(&[(0, 224)], 1);
    let states = play(&module, 1);
    assert_eq!(states[0].period_offset, -(states[0].period as i32) * 128);
}

#[test]
fn a_pitch_envelope_can_go_on_from_note_to_note() {
    let cells = [(0, note_fx(KEY, 1, 0, 0)), (1, note_fx(KEY, 1, 0, 0))];
    let mut module = song(false, &cells);
    let mut offset_of_second_note = |flags| {
        module.instruments[0].pitch_envelope = pitch_envelope(&[(0, 128), (64, 192)], flags);
        play(&module, 7)[6].period_offset
    };
    assert_eq!(offset_of_second_note(1), 0);
    assert_eq!(
        offset_of_second_note(1 | rustytracker_core::ENVELOPE_CARRY_FLAG),
        -6 * 8 * 256
    );
}

#[test]
fn notes_effects_and_envelopes_set_the_filter() {
    let mut module = song(
        false,
        &[
            (0, note_fx(KEY, 1, 0, 0)),
            (1, fx(0x23, 0x20)),
            (2, fx(0x23, 0x84)),
        ],
    );
    let settings = |module: &Module| -> Vec<_> {
        let states = play(module, 13);
        let settings = |tick: usize| states[tick].filter_settings;
        [0, 6, 12]
            .map(|tick| settings(tick).map(|filter| (filter.cutoff, filter.resonance)))
            .to_vec()
    };
    // The effect means nothing to an instrument without a filter.
    assert_eq!(settings(&module), [None; 3]);
    module.instruments[0].filter = Some(rustytracker_core::Filter {
        cutoff: Some(100),
        ..Default::default()
    });
    assert_eq!(
        settings(&module),
        [Some((200, 0)), Some((64, 0)), Some((64, 32))]
    );
    module.instruments[0].filter = Some(rustytracker_core::Filter {
        has_envelope: true,
        ..Default::default()
    });
    module.instruments[0].pitch_envelope = pitch_envelope(&[(0, 128)], 1);
    assert_eq!(
        settings(&module),
        [Some((127, 0)), Some((32, 0)), Some((32, 32))]
    );
}

#[test]
fn a_filter_changes_the_sound() {
    let mut module = song(false, &[(0, note_fx(KEY, 1, 0, 0))]);
    let render = |module: &Module| -> Vec<_> {
        let mut state = PlaybackState::start(module).unwrap();
        (0..2_000)
            .map(|_| state.render_raw_stereo_frame(module, 44_100).unwrap())
            .collect()
    };
    let plain = render(&module);
    module.instruments[0].filter = Some(rustytracker_core::Filter::default());
    assert_eq!(render(&module), plain);
    module.instruments[0].filter = Some(rustytracker_core::Filter {
        cutoff: Some(30),
        ..Default::default()
    });
    assert_ne!(render(&module), plain);
}

#[test]
fn a_kept_note_goes_on_in_the_background() {
    const KEEP_NOTE: u8 = 0xf0;
    const SAME_KEY_ENDS: u8 = 0x10;
    let start = |operand: u8| {
        let mut module = song(false, &[]);
        module.header.tick_speed = 1;
        module.patterns[0] = Pattern::new(8, PLAY_TEST_CHANNELS, 4);
        for (row, key) in [49, 52, 49].into_iter().enumerate() {
            let mut cell = PatternCell {
                note: Note::Key(key),
                instrument: 1,
                effects: vec![EffectCommand::default(); 4],
            };
            if row > 0 {
                cell.effects[3] = EffectCommand {
                    effect: KEEP_NOTE,
                    operand,
                };
            }
            module.patterns[0].set_cell(0, row as u16, cell).unwrap();
        }
        let playback = PlaybackState::start(&module).unwrap();
        (module, playback)
    };
    let kept = |playback: &PlaybackState| {
        let notes = playback.background().iter().filter(|note| note.active);
        notes.filter_map(|note| note.key).collect::<Vec<_>>()
    };

    let (module, mut playback) = start(0);
    assert!(kept(&playback).is_empty());
    playback.advance_tick(&module).unwrap();
    assert_eq!(kept(&playback), [49]);
    playback.advance_tick(&module).unwrap();
    assert_eq!(kept(&playback), [49, 52]);

    // The first note is like the third one, so it makes room.
    let (module, mut playback) = start(SAME_KEY_ENDS);
    playback.advance_tick(&module).unwrap();
    playback.advance_tick(&module).unwrap();
    assert_eq!(kept(&playback), [52]);
}

#[test]
fn panbrello_moves_the_panning_until_the_next_note() {
    let note = note_fx(KEY, 1, 0, 0);
    let module = song(false, &[(0, fx(0x22, 0x4f)), (2, note)]);
    let states = play(&module, 13);
    let offsets: Vec<_> = states.iter().map(|state| state.panning_offset).collect();
    assert_eq!(offsets[0], 0);
    let rises = offsets[..6].windows(2).all(|pair| pair[0] < pair[1]);
    assert!(rises, "{offsets:?}");
    assert!(offsets[6..12].iter().all(|offset| *offset == offsets[5]));
    assert_eq!(offsets[12], 0);
}

#[test]
fn surround_sound_puts_the_sides_out_of_phase() {
    let frames = |module: &Module, plays_surround: bool| {
        let mut playback = PlaybackState::start(module).unwrap();
        playback.set_surround(plays_surround);
        (0..2000)
            .map(|_| playback.render_raw_stereo_frame(module, 8000).unwrap())
            .collect::<Vec<_>>()
    };
    let on = song(false, &[(0, note_fx(KEY, 1, 0x49, 1))]);
    let heard = frames(&on, true);
    assert!(heard.iter().any(|(left, _)| left.abs() > 1000));
    // The middle is not a whole number, so the sides differ a little.
    assert!(heard.iter().all(|(l, r)| (l + r).abs() <= l.abs() / 50 + 1));

    // One speaker would cancel it out, so without it the sound is in the middle.
    let middle = song(false, &[(0, note_fx(KEY, 1, 0x08, 128))]);
    assert_eq!(frames(&on, false), frames(&middle, true));

    // A panning ends it, and so does the next note.
    let moved = [(0, note_fx(KEY, 1, 0x49, 1)), (1, fx(0x08, 128))];
    let again = [(0, note_fx(KEY, 1, 0x49, 1)), (1, note_fx(KEY, 1, 0, 0))];
    for cells in [moved, again] {
        let module = song(false, &cells);
        let mut playback = PlaybackState::start(&module).unwrap();
        assert!(playback.channels()[0].is_surround);
        while playback.clock().position(&module).unwrap().row == 0 {
            playback.render_raw_stereo_frame(&module, 8000).unwrap();
        }
        assert!(!playback.channels()[0].is_surround);
    }
}

#[test]
fn an_effect_turns_envelopes_off_and_on_for_one_note() {
    let panning = |flags: u8, effect: PatternCell| {
        let mut module = song(false, &[(0, effect), (1, note_fx(KEY, 1, 0, 0))]);
        module.instruments[0].panning_envelope = Envelope {
            points: vec![EnvelopePoint {
                frame: 0,
                value: 200,
            }],
            point_count: 1,
            flags,
            ..Envelope::default()
        };
        let mut playback = PlaybackState::start(&module).unwrap();
        let first = playback.channels()[0].panning_envelope_val;
        while playback.clock().position(&module).unwrap().row == 0 {
            playback.render_raw_stereo_frame(&module, 8000).unwrap();
        }
        (first, playback.channels()[0].panning_envelope_val)
    };
    assert_eq!(panning(1, note_fx(KEY, 1, 0x47, 0x9)), (128, 200));
    assert_eq!(panning(0, note_fx(KEY, 1, 0x47, 0xa)), (200, 128));
}
