use rustytracker_core::{EffectCommand, FrequencyTable, Module, Note, SampleData, SampleLoopKind};
use rustytracker_import::{import, ImportError};

const MIDDLE_C: u8 = 60;
const NOTE_OFF: u8 = 255;
const NONE: [u8; 2] = [0, 0];
const CUT: u8 = 0;
const CONTINUE: u8 = 1;
const VOLUME: u8 = 0x0c;

/// Note, volume, effect. Every note has instrument 1.
type Cell = (Option<u8>, Option<u8>, [u8; 2]);

struct Song {
    flags: u16,
    /// What happens to a note when the next one starts.
    new_note: u8,
    channel_volume: u8,
    orders: Vec<u8>,
    cells: Vec<Cell>,
    /// Bytes put over those of the instrument.
    instrument: Vec<(usize, Vec<u8>)>,
}

impl Default for Song {
    fn default() -> Self {
        Self {
            // Stereo, with instruments and linear slides.
            flags: 0x0d,
            new_note: CUT,
            channel_volume: 64,
            orders: vec![0],
            cells: Vec::new(),
            instrument: Vec::new(),
        }
    }
}

impl Song {
    /// A song with one looped sample that plays the cells in its first channel.
    fn file(&self) -> Vec<u8> {
        const OFFSETS: usize = 0xc0;
        const INSTRUMENT: usize = 0x200;
        const SAMPLE: usize = 0x500;
        const PATTERN: usize = 0x600;
        let mut file = vec![0; PATTERN];
        let mut put = |offset: usize, bytes: &[u8]| {
            file[offset..offset + bytes.len()].copy_from_slice(bytes);
        };
        put(0, b"IMPMTest");
        put(0x20, &[self.orders.len() as u8, 0, 1, 0, 1, 0, 1, 0]);
        put(0x28, &[0x14, 2, 0x14, 2]);
        put(0x2c, &self.flags.to_le_bytes());
        put(0x30, &[128, 48, 6, 125]);
        put(0x40, &[32; 64]);
        put(0x80, &[self.channel_volume; 64]);
        put(OFFSETS, &self.orders);
        let offsets = [INSTRUMENT, SAMPLE, PATTERN].map(|offset| (offset as u32).to_le_bytes());
        put(OFFSETS + self.orders.len(), offsets.as_flattened());

        put(INSTRUMENT, b"IMPI");
        put(
            INSTRUMENT + 0x11,
            &[self.new_note, 0, 0, 64, 0, 0, 60, 128, 128],
        );
        put(INSTRUMENT + 0x20, b"Lead");
        for note in 0..120 {
            put(INSTRUMENT + 0x40 + usize::from(note) * 2, &[note, 1]);
        }

        for (offset, bytes) in &self.instrument {
            put(INSTRUMENT + offset, bytes);
        }

        let mut rows = Vec::new();
        for (note, volume, effect) in &self.cells {
            let used = |yes, bits| if yes { bits } else { 0 };
            let mask = used(note.is_some(), 3) | used(volume.is_some(), 4) | 8;
            rows.extend([0x81, mask]);
            rows.extend(note.iter().flat_map(|&note| [note, 1]));
            rows.extend(volume);
            rows.extend(effect);
            rows.push(0);
        }
        rows.resize(rows.len() + 64 - self.cells.len(), 0);
        let data = PATTERN + 8 + rows.len();

        put(SAMPLE, b"IMPS");
        put(SAMPLE + 0x11, &[64, 0x11, 48]);
        put(SAMPLE + 0x2e, &[1, 0]);
        let numbers = [32, 0, 32, 8363, 0, 0, data as u32].map(u32::to_le_bytes);
        put(SAMPLE + 0x30, numbers.as_flattened());
        file.extend((rows.len() as u16).to_le_bytes());
        file.extend([64, 0, 0, 0, 0, 0]);
        file.extend(rows);
        file.extend(0..32);
        file
    }

    fn read(&self) -> Module {
        import(&self.file()).unwrap().unwrap()
    }
}

fn read(cells: &[Cell]) -> Module {
    let cells = cells.to_vec();
    Song {
        cells,
        ..Song::default()
    }
    .read()
}

/// The effect letter and its value as the file has them.
fn effect(letter: char, value: u8) -> [u8; 2] {
    [letter as u8 - b'A' + 1, value]
}

fn command(effect: u8, operand: u8) -> EffectCommand {
    EffectCommand { effect, operand }
}

fn note(module: &Module, channel: u16, row: u16) -> Note {
    module.patterns[0].cell(channel, row).unwrap().note
}

/// Both effects of a row, the one for the volume column first.
fn effects(module: &Module, row: u16) -> [EffectCommand; 2] {
    let cell = module.patterns[0].cell(0, row).unwrap();
    [cell.effects[0], cell.effects[1]]
}

#[test]
fn reads_notes_and_samples() {
    let module = read(&[
        (Some(MIDDLE_C), Some(32), NONE),
        (Some(NOTE_OFF), None, NONE),
    ]);
    assert_eq!(module.header.title.as_str(), "Test");
    assert_eq!(module.header.channel_count, 1);
    assert_eq!(module.header.frequency_table, FrequencyTable::Linear);
    assert_eq!((module.header.tick_speed, module.header.bpm), (6, 125));

    let cell = module.patterns[0].cell(0, 0).unwrap();
    assert_eq!((cell.note, cell.instrument), (Note::Key(49), 1));
    assert_eq!(cell.effects[0], command(VOLUME, 128));
    assert_eq!(note(&module, 0, 1), Note::Off);

    let sample = &module.samples[0];
    assert_eq!((sample.relative_note, sample.finetune), (0, 0));
    assert_eq!((sample.length, sample.loop_length), (32, 32));
    assert_eq!(sample.loop_kind, SampleLoopKind::Forward);
    assert_eq!(sample.data, SampleData::pcm8((0..32).collect()));
    assert_eq!(module.instruments[0].name.as_str(), "Lead");
}

#[test]
fn a_note_that_goes_on_moves_the_next_one_to_another_channel() {
    let cells = vec![
        (Some(MIDDLE_C), None, NONE),
        (Some(MIDDLE_C + 2), None, NONE),
    ];
    let module = Song {
        new_note: CONTINUE,
        cells: cells.clone(),
        ..Song::default()
    }
    .read();
    assert_eq!(module.header.channel_count, 2);
    assert_eq!(note(&module, 0, 1), Note::Empty);
    assert_eq!(note(&module, 1, 1), Note::Key(51));

    let module = read(&cells);
    assert_eq!(module.header.channel_count, 1);
    assert_eq!(note(&module, 0, 1), Note::Key(51));
}

#[test]
fn channel_volumes_turn_notes_down() {
    let module = Song {
        channel_volume: 32,
        cells: vec![
            (Some(MIDDLE_C), Some(64), NONE),
            (None, None, effect('M', 16)),
        ],
        ..Song::default()
    }
    .read();
    assert_eq!(effects(&module, 0)[0], command(VOLUME, 128));
    assert_eq!(effects(&module, 1)[0], command(VOLUME, 64));
}

#[test]
fn effects_without_a_value_repeat_their_own_last_one() {
    let module = read(&[
        (Some(MIDDLE_C), None, effect('D', 0x02)),
        (None, None, effect('E', 0x05)),
        (None, None, effect('D', 0)),
        (None, None, effect('F', 0)),
        (None, None, effect('C', 0x10)),
    ]);
    assert_eq!(effects(&module, 2)[0], command(0x0a, 0x02));
    assert_eq!(effects(&module, 3)[1], command(0x01, 0x05));
    assert_eq!(effects(&module, 4)[1], command(0x0d, 0x16));
}

const FILTER: u8 = 0x23;

#[test]
fn reads_filters_and_pitch_envelopes() {
    const FILTER_OFFSET: usize = 0x3a;
    const PITCH_ENVELOPE: usize = 0x1d4;
    let read = |flags: u8| {
        let song = Song {
            cells: vec![(Some(MIDDLE_C), None, NONE)],
            instrument: vec![
                (FILTER_OFFSET, vec![0x80 | 90, 20]),
                // On, looped between its two points and going on.
                (PITCH_ENVELOPE, vec![flags | 0x0b, 2, 0, 1, 0, 0]),
                (PITCH_ENVELOPE + 6, vec![0, 0, 0, 0xf8, 10, 0]),
            ],
            ..Song::default()
        };
        song.read().instruments[0].clone()
    };
    let instrument = read(0);
    let filter = instrument.filter.unwrap();
    assert_eq!((filter.cutoff, filter.resonance), (Some(90), None));
    assert!(!filter.has_envelope);
    let envelope = instrument.pitch_envelope;
    let points = envelope
        .points
        .iter()
        .map(|point| (point.frame, point.value));
    // The end of the loop lasts a tick.
    assert_eq!(points.collect::<Vec<_>>(), [(0, 128), (10, 96), (11, 128)]);
    assert_eq!((envelope.loop_start_point, envelope.loop_end_point), (0, 2));
    assert_eq!(
        envelope.flags,
        1 | 4 | rustytracker_core::ENVELOPE_CARRY_FLAG
    );
    assert!(read(0x80).filter.unwrap().has_envelope);
}

#[test]
fn filter_effects_take_no_others_place() {
    let module = read(&[
        (Some(MIDDLE_C), Some(32), effect('Z', 0x40)),
        (None, None, effect('Z', 0x40)),
        (None, None, effect('Z', 0x85)),
        (None, None, effect('E', 0x05)),
    ]);
    assert!(module.instruments[0].filter.is_some());
    assert_eq!(effects(&module, 0)[0].effect, VOLUME);
    assert_eq!(effects(&module, 0)[1], command(FILTER, 0x40));
    // Nothing changes, so there is nothing to write.
    assert_eq!(effects(&module, 1)[1], command(0, 0));
    assert_eq!(effects(&module, 2)[1], command(FILTER, 0x85));
    assert_eq!(effects(&module, 3)[1], command(0x02, 0x05));

    let plain = Song {
        cells: vec![(Some(MIDDLE_C), None, NONE)],
        ..Song::default()
    };
    assert_eq!(plain.read().instruments[0].filter, None);
}

#[test]
fn surround_sound_lasts_until_a_panning() {
    let on = command(rustytracker_core::INTERNAL_EFFECT_SOUND_CONTROL, 1);
    let module = read(&[
        (Some(MIDDLE_C), None, effect('S', 0x91)),
        (None, None, NONE),
        (Some(MIDDLE_C), None, NONE),
        (None, None, effect('X', 0x80)),
        (Some(MIDDLE_C), None, NONE),
    ]);
    assert_eq!(effects(&module, 0)[1], on);
    assert_eq!(effects(&module, 1)[1], command(0, 0));
    assert_eq!(effects(&module, 2)[1], on, "every note says it again");
    assert_eq!(effects(&module, 3)[1].effect, 0x08, "even to the middle");
    assert_ne!(effects(&module, 4)[1], on);
}

#[test]
fn envelopes_are_turned_off_and_on() {
    let module = read(&[(Some(MIDDLE_C), None, effect('S', 0x7a))]);
    let turns_on = command(rustytracker_core::INTERNAL_EFFECT_ENVELOPES, 0xa);
    assert_eq!(effects(&module, 0)[1], turns_on);
}

#[test]
fn songs_stay_the_same_when_saved_as_xm() {
    let module = Song {
        new_note: CONTINUE,
        orders: vec![0, 254, 0, 255],
        cells: vec![
            (Some(MIDDLE_C), Some(40), effect('H', 0x46)),
            (Some(MIDDLE_C + 12), None, effect('X', 0x40)),
            (Some(MIDDLE_C), Some(64), effect('S', 0x84)),
            (Some(MIDDLE_C), None, effect('S', 0x91)),
            (None, None, effect('S', 0x7a)),
            (None, None, effect('X', 0x80)),
        ],
        ..Song::default()
    }
    .read();
    assert_eq!(module.orders.len(), 2);
    let saved = rustytracker_xm::write_xm_module(&module).unwrap();
    let saved = rustytracker_xm::parse_xm_module(&saved).unwrap();
    assert_eq!(saved.header, module.header);
    assert_eq!(saved.orders, module.orders);
    for (saved, pattern) in saved.patterns.iter().zip(&module.patterns) {
        for row in 0..64 {
            for channel in 0..module.header.channel_count {
                assert_eq!(saved.cell(channel, row), pattern.cell(channel, row));
            }
        }
    }
}

#[test]
fn damaged_files_do_not_panic() {
    let song = Song {
        cells: vec![(Some(MIDDLE_C), Some(32), effect('D', 1))],
        ..Song::default()
    };
    let file = song.file();
    assert_eq!(import(&file[..0x50]), Some(Err(ImportError::Truncated)));
    for length in 0..file.len() {
        let _ = import(&file[..length]);
    }
    for index in 0..file.len() {
        let mut damaged = file.clone();
        damaged[index] = 255;
        let _ = import(&damaged);
    }
    let mut large = file;
    large[0x23] = 2;
    assert_eq!(import(&large), Some(Err(ImportError::TooLarge)));
}

#[test]
fn a_third_effect_has_a_place_of_its_own() {
    // The volume of the channel, a slide to the note and a vibrato.
    const SLIDE_TO_NOTE: u8 = 195;
    let module = Song {
        channel_volume: 32,
        cells: vec![
            (Some(MIDDLE_C), None, NONE),
            (Some(MIDDLE_C + 2), Some(SLIDE_TO_NOTE), effect('H', 0x42)),
        ],
        ..Song::default()
    }
    .read();
    let cell = module.patterns[0].cell(0, 1).unwrap();
    let mut ids: Vec<_> = cell.effects.iter().map(|effect| effect.effect).collect();
    ids.sort_unstable();
    assert_eq!(ids, [0x03, 0x04, VOLUME]);
}

#[test]
fn panbrello_keeps_the_half_that_is_not_given() {
    const PANBRELLO: u8 = 0x22;
    let module = read(&[
        (Some(MIDDLE_C), None, effect('Y', 0x48)),
        (None, None, effect('Y', 0x02)),
    ]);
    assert!(effects(&module, 0).contains(&command(PANBRELLO, 0x48)));
    assert!(effects(&module, 1).contains(&command(PANBRELLO, 0x42)));
}

#[test]
fn a_note_without_a_free_channel_goes_on_in_the_background() {
    const KEEP: u8 = 0xf0;
    let cells = vec![(Some(MIDDLE_C), None, NONE); 40];
    let module = Song {
        new_note: CONTINUE,
        cells,
        ..Song::default()
    }
    .read();
    let kept = (0..40).filter(|&row| {
        (0..module.header.channel_count).any(|channel| {
            let cell = module.patterns[0].cell(channel, row).unwrap();
            cell.effects.iter().any(|effect| effect.effect == KEEP)
        })
    });
    assert_eq!(kept.count(), 40 - usize::from(module.header.channel_count));
}
