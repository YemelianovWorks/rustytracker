use rustytracker_core::{EffectCommand, FrequencyTable, Module, Note, SampleData};
use rustytracker_import::{import, ImportError};

/// Reads what has to be an S3M song.
fn parse(file: &[u8]) -> Result<Module, ImportError> {
    import(file).expect("the signature is known")
}

const MIDDLE_C: u8 = 0x40;
const NOTE_CUT: u8 = 254;
const NONE: [u8; 2] = [0, 0];

/// The effect letter and its value as the file has them.
fn effect(letter: char, value: u8) -> [u8; 2] {
    [letter as u8 - b'A' + 1, value]
}

fn command(effect: u8, operand: u8) -> EffectCommand {
    EffectCommand { effect, operand }
}

/// Cells of the first channel, row by row: note, volume, effect.
type Cell = (Option<u8>, Option<u8>, [u8; 2]);

/// A song with one looped sample that plays `cells` in every pattern.
fn song(orders: &[u8], patterns: u8, speed: u8, cells: &[Cell]) -> Vec<u8> {
    const INSTRUMENT: usize = 0x80;
    const PATTERN: usize = 0x100;
    let mut file = vec![0; 0x60];
    file[..4].copy_from_slice(b"Test");
    file[0x1c..0x1e].copy_from_slice(&[0x1a, 16]);
    file[0x20] = orders.len() as u8;
    file[0x22] = 1;
    file[0x24] = patterns;
    file[0x28..0x2c].copy_from_slice(&[0x20, 0x13, 2, 0]);
    file[0x2c..0x30].copy_from_slice(b"SCRM");
    file[0x30..0x34].copy_from_slice(&[64, speed, 125, 0xb0]);
    file[0x40..].fill(255);
    file[0x40] = 0;
    file.extend(orders);
    file.extend(((INSTRUMENT / 16) as u16).to_le_bytes());
    for _ in 0..patterns {
        file.extend(((PATTERN / 16) as u16).to_le_bytes());
    }
    assert!(file.len() <= INSTRUMENT);
    file.resize(INSTRUMENT, 0);

    let mut rows = Vec::new();
    for (note, volume, effect) in cells {
        let used = |yes, bit| if yes { bit } else { 0 };
        rows.push(used(note.is_some(), 32) | used(volume.is_some(), 64) | 128);
        if let Some(note) = note {
            rows.extend([*note, u8::from(*note < NOTE_CUT)]);
        }
        rows.extend(volume);
        rows.extend(effect);
        rows.push(0);
    }
    rows.resize(rows.len() + 64 - cells.len(), 0);

    let sample = (PATTERN + 2 + rows.len()).next_multiple_of(16);
    let mut instrument = [0; 0x50];
    instrument[0] = 1;
    instrument[0x0e..0x10].copy_from_slice(&((sample / 16) as u16).to_le_bytes());
    instrument[0x10] = 32;
    instrument[0x18] = 32;
    instrument[0x1c] = 64;
    instrument[0x1f] = 1;
    instrument[0x20..0x22].copy_from_slice(&8363_u16.to_le_bytes());
    instrument[0x30..0x34].copy_from_slice(b"Lead");
    instrument[0x4c..].copy_from_slice(b"SCRS");
    file.extend(instrument);
    file.resize(PATTERN, 0);
    file.extend((rows.len() as u16 + 2).to_le_bytes());
    file.extend(rows);
    file.resize(sample, 0);
    file.extend((0..32).map(|frame| 128 + frame));
    file
}

fn read(cells: &[Cell]) -> Module {
    parse(&song(&[0], 1, 6, cells)).unwrap()
}

/// Both effects of a row, the one from the volume first.
fn effects(module: &Module, row: u16) -> [EffectCommand; 2] {
    let cell = module.patterns[0].cell(0, row).unwrap();
    [cell.effects[0], cell.effects[1]]
}

#[test]
fn reads_notes_and_samples() {
    let module = read(&[
        (Some(MIDDLE_C), Some(32), NONE),
        (Some(NOTE_CUT), None, NONE),
    ]);
    assert_eq!(module.header.title.as_str(), "Test");
    assert_eq!(module.header.channel_count, 1);
    assert_eq!(module.header.frequency_table, FrequencyTable::Amiga);
    assert_eq!((module.header.tick_speed, module.header.bpm), (6, 125));

    let cell = module.patterns[0].cell(0, 0).unwrap();
    assert_eq!((cell.note, cell.instrument), (Note::Key(49), 1));
    assert_eq!(cell.effects[0], command(0x0c, 128));
    assert_eq!(effects(&module, 1)[0], command(0x0c, 0));

    let sample = &module.samples[0];
    assert_eq!((sample.relative_note, sample.finetune), (0, 0));
    assert_eq!((sample.length, sample.loop_length), (32, 32));
    assert_eq!(sample.data, SampleData::pcm8((0..32).collect()));
    assert_eq!(module.instruments[0].name.as_str(), "Lead");
}

#[test]
fn drops_order_markers_and_keeps_jumps_right() {
    let jump = [(None, None, effect('B', 2))];
    let module = parse(&song(&[0, 254, 1, 255, 0], 2, 6, &jump)).unwrap();
    assert_eq!(module.orders, [0, 1]);
    assert_eq!(effects(&module, 0)[1], command(0x0b, 1));
}

#[test]
fn effects_without_a_value_repeat_the_last_one() {
    let module = read(&[
        (Some(MIDDLE_C), None, effect('D', 0x02)),
        (None, None, effect('D', 0)),
        (None, None, effect('E', 0)),
        (None, None, effect('D', 0x3f)),
    ]);
    assert_eq!(effects(&module, 1)[1], command(0x0a, 0x02));
    assert_eq!(effects(&module, 2)[1], command(0x02, 0x02));
    assert_eq!(effects(&module, 3)[1], command(0x3a, 0x03));
}

#[test]
fn arpeggios_play_their_notes_in_order_at_any_speed() {
    let module = read(&[
        (Some(MIDDLE_C), None, effect('J', 0x47)),
        (None, None, effect('A', 4)),
        (None, None, effect('J', 0x47)),
    ]);
    assert_eq!(effects(&module, 0)[1], command(0x20, 0x74));
    assert_eq!(effects(&module, 2)[1], command(0x20, 0x47));
}

#[test]
fn surround_sound_lasts_until_a_panning() {
    let on = command(rustytracker_core::INTERNAL_EFFECT_SOUND_CONTROL, 1);
    let module = read(&[
        (Some(MIDDLE_C), None, effect('X', 0xa4)),
        (None, None, NONE),
        (Some(MIDDLE_C), None, effect('F', 0x05)),
        (None, None, NONE),
        (Some(MIDDLE_C), None, NONE),
        (None, None, effect('X', 0x40)),
        (Some(MIDDLE_C), None, NONE),
    ]);
    assert_eq!(effects(&module, 0)[1], on);
    assert_eq!(effects(&module, 1)[1], command(0, 0));
    assert_eq!(
        effects(&module, 2)[1],
        command(0x01, 0x05),
        "there is no room"
    );
    assert_eq!(effects(&module, 3)[1], on, "it follows when there is");
    assert_eq!(effects(&module, 4)[1], on, "every note says it again");
    assert_eq!(effects(&module, 5)[1].effect, 0x08);
    assert_ne!(effects(&module, 6)[1], on);
}

#[test]
fn songs_stay_the_same_when_saved_as_xm() {
    let module = read(&[
        (Some(MIDDLE_C), Some(40), effect('H', 0x46)),
        (Some(0x90), None, effect('X', 0x40)),
        (Some(MIDDLE_C), Some(64), effect('S', 0x84)),
    ]);
    let saved = rustytracker_xm::write_xm_module(&module).unwrap();
    let saved = rustytracker_xm::parse_xm_module(&saved).unwrap();
    assert_eq!(saved.header, module.header);
    assert_eq!(saved.orders, module.orders);
    for row in 0..64 {
        assert_eq!(
            saved.patterns[0].cell(0, row).unwrap(),
            module.patterns[0].cell(0, row).unwrap(),
            "row {row}"
        );
    }
}

#[test]
fn damaged_files_do_not_panic() {
    let file = song(&[0], 1, 6, &[(Some(MIDDLE_C), Some(32), effect('D', 1))]);
    assert_eq!(import(b"not a song"), None);
    assert_eq!(parse(&file[..0x50]), Err(ImportError::Truncated));
    for length in 0..file.len() {
        let _ = import(&file[..length]);
    }
    for index in 0..file.len() {
        let mut damaged = file.clone();
        damaged[index] = 255;
        let _ = import(&damaged);
    }
    let mut large = file;
    large[0x25] = 2;
    assert_eq!(parse(&large), Err(ImportError::TooLarge));
}
