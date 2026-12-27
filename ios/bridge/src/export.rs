//! Songs in the forms other programs take: MOD files, and sound of a known
//! length.

use crate::{read_module, start, write_text, RtEditor, RtSong};
use rustytracker_core::validation::validate_module_for_export;
use rustytracker_core::{
    EffectCommand, Envelope, FrequencyTable, Instrument, Module, Note, PatternCell, SampleData,
    SampleLoopKind, Vibrato, MAX_XM_NOTES, SAMPLE_DEFAULT_PANNING,
};
use rustytracker_play::{
    TickAdvance, EFFECT_PANNING, EFFECT_PATTERN_BREAK, EFFECT_PATTERN_DELAY, EFFECT_PATTERN_LOOP,
    EFFECT_PORTAMENTO_DOWN, EFFECT_PORTAMENTO_UP, EFFECT_POSITION_JUMP, EFFECT_SET_SPEED_BPM,
    EFFECT_TONE_PORTAMENTO, EFFECT_TONE_PORTAMENTO_VOLSLIDE, SPEED_BPM_THRESHOLD,
    WAV_MAX_RENDER_SECONDS,
};
use std::collections::HashSet;
use std::ffi::c_char;

/// A tick lasts this many seconds divided by the tempo.
const TICK_SECONDS_AT_ONE_BPM: f64 = 2.5;

/// What every MOD starts with, and the most patterns it can have.
const MOD_BPM: u16 = 125;
const MOD_SPEED: u16 = 6;
const MOD_PATTERNS: usize = 128;

/// Effects that change which row comes next, or when.
const STEERING: [u8; 5] = [
    EFFECT_POSITION_JUMP,
    EFFECT_PATTERN_BREAK,
    EFFECT_SET_SPEED_BPM,
    EFFECT_PATTERN_LOOP,
    EFFECT_PATTERN_DELAY,
];

/// Seconds until the song ends or gets back to a row it has played, but an
/// hour at most.
fn seconds(module: &Module) -> Result<f64, String> {
    walk(module, |_| {})
}

/// When a row is played for the first time.
#[repr(C)]
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct RtMark {
    pub seconds: f32,
    pub order: u16,
    pub row: u16,
}

/// As `seconds`, and calls `reached` as each row is played for the first time.
fn walk(module: &Module, mut reached: impl FnMut(RtMark)) -> Result<f64, String> {
    let mut marked = HashSet::new();
    let mut playback = start(module)?;
    let mut played = HashSet::new();
    let mut seconds = 0.0;
    let mut last = None;
    let mut starts_row = true;
    while !playback.song_ended() && seconds < WAV_MAX_RENDER_SECONDS as f64 {
        let clock = playback.clock();
        let place = (clock.cursor().order_index(), clock.cursor().row());
        if starts_row {
            if let Some((order, row)) = last {
                // Rows repeated by a pattern loop count as new.
                if place.0 == order && place.1 <= row && loops_after(module, order, row) {
                    (place.1..=row).for_each(|row| {
                        played.remove(&(order, row));
                    });
                }
            }
            if !played.insert(place) {
                break;
            }
            last = Some(place);
            if marked.insert(place) {
                reached(RtMark {
                    seconds: seconds as f32,
                    order: place.0 as u16,
                    row: place.1,
                });
            }
        }
        seconds += TICK_SECONDS_AT_ONE_BPM / f64::from(clock.timing().bpm());
        let advance = playback
            .advance_tick(module)
            .map_err(|error| format!("This song cannot be played ({error:?})"))?;
        starts_row = advance != TickAdvance::SameRow;
    }
    Ok(seconds)
}

fn loops_after(module: &Module, order: usize, row: u16) -> bool {
    let pattern = &module.patterns[usize::from(module.orders[order])];
    (0..pattern.channels()).any(|channel| {
        pattern.cell(channel, row).is_ok_and(|cell| {
            (cell.effects.iter())
                .any(|effect| effect.effect == EFFECT_PATTERN_LOOP && effect.operand != 0)
        })
    })
}

/// Writes the tuning of samples into the notes, because MOD has none beyond a
/// finetune. Returns how many notes had to go.
fn bake_tuning(module: &mut Module) -> usize {
    let tuning: Vec<i16> = (module.instruments.iter())
        .map(|instrument| {
            let slot = instrument.sample_slots.first().copied().flatten();
            let sample = slot.and_then(|index| module.samples.get(index));
            sample.map_or(0, |sample| i16::from(sample.relative_note))
        })
        .collect();
    let mut lost = 0;
    let mut done = HashSet::new();
    // Notes without an instrument go on with the channel's last one.
    let mut instruments = vec![0; usize::from(module.header.channel_count)];
    let order: Vec<_> = module.orders.iter().map(|&index| index.into()).collect();
    let others = 0..module.patterns.len();
    for index in order.into_iter().chain(others) {
        let Some(pattern) = module
            .patterns
            .get_mut(index)
            .filter(|_| done.insert(index))
        else {
            continue;
        };
        for row in 0..pattern.rows() {
            for (channel, last) in (0..pattern.channels()).zip(&mut instruments) {
                let Ok(mut cell) = pattern.cell(channel, row).cloned() else {
                    continue;
                };
                if cell.instrument != 0 {
                    *last = usize::from(cell.instrument);
                }
                let Note::Key(note) = cell.note else { continue };
                let shift = last.checked_sub(1).and_then(|index| tuning.get(index));
                let tuned = i16::from(note) + shift.copied().unwrap_or(0);
                cell.note = match u8::try_from(tuned) {
                    Ok(note @ 1..=MAX_XM_NOTES) => Note::Key(note),
                    _ => {
                        lost += 1;
                        Note::Empty
                    }
                };
                // The cell came from this place.
                let _ = pattern.set_cell(channel, row, cell);
            }
        }
    }
    for sample in &mut module.samples {
        sample.relative_note = 0;
    }
    lost
}

/// Writes the starting tempo and speed as effects into the first row, because a
/// MOD always starts at 125 BPM and 6 ticks. Effects
/// make way for them if they must. Returns how many did, or `None` if there is no
/// room even so.
fn bake_tempo(module: &mut Module) -> Option<usize> {
    let (bpm, speed) = (module.header.bpm, module.header.tick_speed);
    let mut wanted = Vec::new();
    if speed != MOD_SPEED {
        wanted.push(speed);
    }
    if bpm != MOD_BPM {
        wanted.push(bpm);
    }
    let first = *module.orders.first()?;
    let mut index = usize::from(first);
    let mut pattern = module.patterns.get(index)?.clone();
    let (mut free, mut taken) = (Vec::new(), Vec::new());
    for channel in 0..module.header.channel_count.min(pattern.channels()) {
        let Ok(cell) = pattern.cell(channel, 0) else {
            continue;
        };
        for effect in &cell.effects {
            // The song sets this one itself.
            if effect.effect == EFFECT_SET_SPEED_BPM && effect.operand != 0 {
                let is_speed = effect.operand < SPEED_BPM_THRESHOLD;
                wanted.retain(|&value| (value < SPEED_BPM_THRESHOLD.into()) != is_speed);
            }
        }
        if cell.effects.iter().all(|e| *e == EffectCommand::default()) {
            free.push(channel);
        } else if !cell.effects.iter().any(|e| STEERING.contains(&e.effect)) {
            taken.push(channel);
        }
    }
    if wanted.is_empty() {
        return Some(0);
    }
    free.append(&mut taken);
    if wanted.len() > free.len() {
        return None;
    }
    let mut lost = 0;
    for (&value, channel) in wanted.iter().zip(free) {
        let Ok(mut cell) = pattern.cell(channel, 0).cloned() else {
            return None;
        };
        let (Ok(operand), Some(last)) = (u8::try_from(value), cell.effects.last_mut()) else {
            return None;
        };
        lost += usize::from(*last != EffectCommand::default());
        *last = EffectCommand {
            effect: EFFECT_SET_SPEED_BPM,
            operand,
        };
        if pattern.set_cell(channel, 0, cell).is_err() {
            return None;
        }
    }
    // Played again later, the pattern should not reset the tempo.
    if module.orders[1..].contains(&first) && module.patterns.len() < MOD_PATTERNS {
        index = module.patterns.len();
        module.patterns.push(pattern);
        module.orders[0] = index as u8;
    } else {
        module.patterns[index] = pattern;
    }
    Some(lost)
}

/// Whether nothing of `cell` is missing in `saved`. Effects may change places,
/// and the volume column rounds a panning.
fn keeps_cell(saved: &PatternCell, cell: &PatternCell) -> bool {
    let rounded = |effect: &EffectCommand| match effect.effect {
        EFFECT_PANNING => (effect.effect, effect.operand >> 4),
        _ => (effect.effect, effect.operand),
    };
    let kept = |effect: &EffectCommand| {
        *effect == EffectCommand::default()
            || (saved.effects.iter()).any(|other| rounded(other) == rounded(effect))
    };
    saved.note == cell.note && saved.instrument == cell.instrument && cell.effects.iter().all(kept)
}

fn count_changed_cells(module: &Module, saved: &Module) -> usize {
    let channels = module.header.channel_count;
    (module.patterns.iter().zip(&saved.patterns))
        .flat_map(|(old, new)| {
            (0..old.rows())
                .flat_map(move |row| (0..channels).map(move |channel| (channel, row)))
                .filter(|(channel, row)| {
                    match (old.cell(*channel, *row), new.cell(*channel, *row)) {
                        (Ok(old), Ok(new)) => !keeps_cell(new, old),
                        (old, _) => old.is_ok(),
                    }
                })
        })
        .count()
}

fn keeps_envelope(saved: &Envelope, envelope: &Envelope) -> bool {
    let count = usize::from(envelope.point_count);
    let used = |envelope: &Envelope| {
        let points: Vec<_> = envelope.points.iter().take(count).copied().collect();
        let marks = (
            envelope.sustain_point,
            envelope.loop_start_point,
            envelope.loop_end_point,
        );
        (points, envelope.point_count, envelope.flags, marks)
    };
    count == 0 || used(saved) == used(envelope)
}

/// A cutoff that is all the way open lets everything through.
fn filters(instrument: &Instrument) -> bool {
    instrument.filter.is_some_and(|filter| {
        filter.has_envelope
            || filter.cutoff.is_some_and(|cutoff| cutoff < 127)
            || filter.resonance.is_some_and(|resonance| resonance > 0)
    })
}

/// The song as an XM file, and what is missing when that is read again, a line
/// for each.
fn to_xm(module: &Module) -> Result<(Vec<u8>, String), String> {
    let checked = validate_module_for_export(module, "xm");
    if !checked.is_valid() {
        return Err(checked.errors.join("; "));
    }
    let bytes = rustytracker_xm::write_xm_module(module)
        .map_err(|error| format!("This song cannot be stored as XM ({error:?})"))?;
    let saved = read_module(&bytes)?;

    let cells = count_changed_cells(module, &saved);
    let instruments = || module.instruments.iter().zip(&saved.instruments);
    let losses = [
        (
            cells > 0,
            format!("Notes or effects in {cells} cells that XM does not have"),
        ),
        (
            instruments().any(|(old, _)| old.pitch_envelope.point_count > 0 || filters(old)),
            "Filters and pitch envelopes of instruments".to_owned(),
        ),
        (
            instruments().any(|(old, new)| {
                !keeps_envelope(&new.volume_envelope, &old.volume_envelope)
                    || !keeps_envelope(&new.panning_envelope, &old.panning_envelope)
            }),
            "Parts of volume or panning envelopes".to_owned(),
        ),
    ];
    Ok((bytes, lines(losses)))
}

fn lines(losses: impl IntoIterator<Item = (bool, String)>) -> String {
    let losses: Vec<_> = (losses.into_iter())
        .filter_map(|(is_lost, text)| is_lost.then_some(text))
        .collect();
    losses.join("\n")
}

/// The song as a MOD file, and what it loses, a line for each.
fn to_mod(module: &Module) -> Result<(Vec<u8>, String), String> {
    let checked = validate_module_for_export(module, "mod");
    if !checked.is_valid() {
        return Err(checked.errors.join("; "));
    }
    let mut module = module.clone();
    let out_of_range = bake_tuning(&mut module);
    let replaced = bake_tempo(&mut module);
    let bytes = rustytracker_mod::write_mod_module(&module).map_err(|error| error.to_string())?;

    let cells = out_of_range
        + replaced.unwrap_or(0)
        + rustytracker_mod::count_unsupported_mod_cells(&module);
    let instruments = &module.instruments;
    let samples = || {
        (instruments.iter())
            .filter_map(|instrument| *instrument.sample_slots.first()?)
            .filter_map(|index| module.samples.get(index))
    };
    let slides = [
        EFFECT_PORTAMENTO_UP,
        EFFECT_PORTAMENTO_DOWN,
        EFFECT_TONE_PORTAMENTO,
        EFFECT_TONE_PORTAMENTO_VOLSLIDE,
    ];
    let has_slides = module.patterns.iter().any(|pattern| {
        (0..pattern.rows()).any(|row| {
            (0..pattern.channels()).any(|channel| {
                pattern.cell(channel, row).is_ok_and(|cell| {
                    (cell.effects.iter()).any(|effect| slides.contains(&effect.effect))
                })
            })
        })
    });
    let losses = [
        (replaced.is_none(), "The starting tempo".to_owned()),
        (
            cells > 0,
            format!("Notes or effects in {cells} cells that MOD does not have"),
        ),
        (
            (instruments.iter()).any(|instrument| {
                instrument.volume_envelope.point_count > 0
                    || instrument.panning_envelope.point_count > 0
                    || instrument.vibrato != Vibrato::default()
            }),
            "Envelopes and vibrato of instruments".to_owned(),
        ),
        (
            (instruments.iter()).any(|instrument| {
                instrument.pitch_envelope.point_count > 0 || instrument.filter.is_some()
            }),
            "Filters and pitch envelopes of instruments".to_owned(),
        ),
        (
            (instruments.iter()).any(|instrument| {
                instrument.sample_slots.iter().flatten().any(|index| {
                    // MOD files read by the engine have the same one in each slot.
                    Some(index) != instrument.sample_slots[0].as_ref()
                        && (module.samples.get(*index))
                            .is_some_and(|sample| !matches!(sample.data, SampleData::Empty))
                })
            }),
            "All but the first sample of an instrument".to_owned(),
        ),
        (
            samples().any(|sample| matches!(sample.data, SampleData::Pcm16(_))),
            "Sound quality: samples become 8-bit".to_owned(),
        ),
        (
            samples().any(|sample| sample.loop_kind == SampleLoopKind::PingPong),
            "Loops that play back and forth".to_owned(),
        ),
        (
            samples().any(|sample| sample.panning != SAMPLE_DEFAULT_PANNING),
            "Panning of samples".to_owned(),
        ),
        (
            has_slides && module.header.frequency_table == FrequencyTable::Linear,
            "The exact speed of pitch slides".to_owned(),
        ),
    ];
    Ok((bytes, lines(losses)))
}

/// Hands a file and what it lost, or the reason there is none, to C.
unsafe fn give(
    file: Result<(Vec<u8>, String), String>,
    length: *mut usize,
    (losses, losses_capacity): (*mut c_char, usize),
    (error, error_capacity): (*mut c_char, usize),
) -> *mut u8 {
    match file {
        Ok((bytes, lost)) => {
            *length = bytes.len();
            write_text(&lost, losses, losses_capacity);
            Box::into_raw(bytes.into_boxed_slice()).cast()
        }
        Err(message) => {
            *length = 0;
            write_text(&message, error, error_capacity);
            std::ptr::null_mut()
        }
    }
}

/// # Safety
/// `editor` must be a live editor and `length` must be writable. `losses` and
/// `error` must each be null or point to as many writable bytes as given.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_write_xm(
    editor: *const RtEditor,
    length: *mut usize,
    losses: *mut c_char,
    losses_capacity: usize,
    error: *mut c_char,
    error_capacity: usize,
) -> *mut u8 {
    let file = to_xm((*editor).module());
    give(
        file,
        length,
        (losses, losses_capacity),
        (error, error_capacity),
    )
}

/// # Safety
/// As for `rt_editor_write_xm`.
#[no_mangle]
pub unsafe extern "C" fn rt_editor_write_mod(
    editor: *const RtEditor,
    length: *mut usize,
    losses: *mut c_char,
    losses_capacity: usize,
    error: *mut c_char,
    error_capacity: usize,
) -> *mut u8 {
    let file = to_mod((*editor).module());
    give(
        file,
        length,
        (losses, losses_capacity),
        (error, error_capacity),
    )
}

/// # Safety
/// `song` must be a live song that nothing updates during this call.
#[no_mangle]
pub unsafe extern "C" fn rt_song_seconds(song: *const RtSong) -> f64 {
    seconds(&*(*song).module.get()).unwrap_or(0.0)
}

/// As `rt_song_seconds`, and writes when each row is played for the first time,
/// in the order they are played. Returns how many were written.
///
/// # Safety
/// `song` must be a live song that nothing updates during this call, `marks`
/// must point to `capacity` writable marks and `length` to a writable number.
#[no_mangle]
pub unsafe extern "C" fn rt_song_timeline(
    song: *const RtSong,
    marks: *mut RtMark,
    capacity: usize,
    length: *mut f64,
) -> usize {
    let marks = std::slice::from_raw_parts_mut(marks, capacity);
    let mut count = 0;
    let seconds = walk(&*(*song).module.get(), |mark| {
        if let Some(place) = marks.get_mut(count) {
            *place = mark;
            count += 1;
        }
    });
    *length = seconds.unwrap_or(0.0);
    count
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::new_song::new_song;
    use crate::tests::tiny_mod;
    use rustytracker_core::{Filter, Pattern};

    #[test]
    fn the_timeline_has_every_row_once() {
        let module = read_module(&tiny_mod()).unwrap();
        let mut marks = Vec::new();
        let length = walk(&module, |mark| marks.push(mark)).unwrap();
        assert_eq!(length, seconds(&module).unwrap());
        assert_eq!(
            (marks[0].seconds, marks[0].order, marks[0].row),
            (0.0, 0, 0)
        );
        assert!(marks.windows(2).all(|two| two[0].seconds < two[1].seconds));
        assert!(f64::from(marks.last().unwrap().seconds) < length);
        let rows: HashSet<_> = marks.iter().map(|mark| (mark.order, mark.row)).collect();
        assert_eq!(rows.len(), marks.len());
    }

    /// Rows of 0.12 seconds.
    fn song(rows: u16, orders: &[u8], effects: &[(u16, u8, u8)]) -> Module {
        let mut module = new_song();
        module.patterns = vec![Pattern::new(rows, 8, 2); 2];
        module.orders = orders.to_vec();
        for &(row, effect, operand) in effects {
            put(&mut module, row, Note::Empty, 0, effect, operand);
        }
        module
    }

    fn put(module: &mut Module, row: u16, note: Note, instrument: u8, effect: u8, operand: u8) {
        let cell = PatternCell {
            note,
            instrument,
            effects: vec![EffectCommand::default(), EffectCommand { effect, operand }],
        };
        module.patterns[0].set_cell(0, row, cell).unwrap();
    }

    fn rows(module: &Module) -> u32 {
        (seconds(module).unwrap() / 0.12).round() as u32
    }

    #[test]
    fn songs_that_lead_back_are_played_once() {
        assert_eq!(rows(&song(16, &[0, 1, 0], &[])), 48);
        assert_eq!(
            rows(&song(16, &[1, 0], &[(7, EFFECT_POSITION_JUMP, 0)])),
            24
        );
        assert_eq!(
            rows(&song(16, &[1, 0], &[(7, EFFECT_POSITION_JUMP, 1)])),
            24
        );
        assert_eq!(rows(&song(1, &[0], &[(0, EFFECT_POSITION_JUMP, 0)])), 1);
        assert_eq!(
            rows(&song(16, &[0, 1], &[(3, EFFECT_PATTERN_BREAK, 0)])),
            20
        );
        let twice = [(4, EFFECT_PATTERN_LOOP, 0), (7, EFFECT_PATTERN_LOOP, 2)];
        assert_eq!(rows(&song(16, &[0], &twice)), 16 + 2 * 4);
        let one_row = [(4, EFFECT_PATTERN_LOOP, 0), (4, EFFECT_PATTERN_LOOP, 3)];
        assert!(rows(&song(16, &[0], &one_row)) >= 16);
    }

    #[test]
    fn a_length_covers_the_song() {
        let module = read_module(&tiny_mod()).unwrap();
        let frames = (seconds(&module).unwrap() * 48_000.0) as usize;
        let mut playback = start(&module).unwrap();
        let mut played = 0usize;
        while !playback.song_ended() {
            playback.render_raw_stereo_frame(&module, 48_000).unwrap();
            played += 1;
        }
        assert!(played.abs_diff(frames) < 32, "{played} {frames}");
    }

    /// How often the sound swings up in a second.
    fn swings(module: &Module) -> usize {
        let mut playback = start(module).unwrap();
        let mut sound = (0..48_000).map(|_| {
            let frame = playback.render_raw_stereo_frame(module, 48_000).unwrap();
            frame.0
        });
        let mut last = sound.next().unwrap();
        sound
            .filter(|&now| std::mem::replace(&mut last, now) < 0 && now >= 0)
            .count()
    }

    #[test]
    fn mod_files_play_at_the_same_pitch() {
        let mut module = song(64, &[0], &[]);
        put(&mut module, 0, Note::Key(49), 5, 0, 0);
        put(&mut module, 4, Note::Key(52), 0, 0, 0);
        let (bytes, losses) = to_mod(&module).unwrap();
        assert_eq!(losses, "Sound quality: samples become 8-bit");
        let read = read_module(&bytes).unwrap();
        assert_eq!(read.header.channel_count, 8);
        assert_eq!(read.header.title.as_str(), "New song");
        let (xm, saved) = (swings(&module), swings(&read));
        assert!(xm > 250 && xm.abs_diff(saved) <= 3, "{xm} {saved}");
    }

    #[test]
    fn mod_files_keep_the_starting_tempo() {
        let length = |module: &Module| (seconds(module).unwrap() * 100.0).round();
        let saved = |module: &Module| {
            let (bytes, losses) = to_mod(module).unwrap();
            (read_module(&bytes).unwrap(), losses)
        };
        // The first pattern comes again after a change of tempo.
        let mut module = song(64, &[0, 1, 0], &[(9, EFFECT_SET_SPEED_BPM, 4)]);
        (module.header.bpm, module.header.tick_speed) = (150, 3);
        let (read, losses) = saved(&module);
        assert_eq!(length(&read), length(&module));
        assert_eq!(read.orders, [2, 1, 0]);
        assert!(!losses.contains("tempo"), "{losses}");

        // The song sets one itself, and other effects make way.
        put(&mut module, 0, Note::Empty, 0, EFFECT_SET_SPEED_BPM, 200);
        assert_eq!(length(&saved(&module).0), length(&module));
        let mut fill = |effect, operand| {
            for channel in 0..8 {
                let effect = EffectCommand { effect, operand };
                let cell = PatternCell {
                    effects: vec![EffectCommand::default(), effect],
                    ..PatternCell::default()
                };
                module.patterns[0].set_cell(channel, 0, cell).unwrap();
            }
            (length(&module), saved(&module))
        };
        let (xm, (read, losses)) = fill(8, 9);
        assert_eq!(length(&read), xm);
        assert!(
            losses.starts_with("Notes or effects in 2 cells"),
            "{losses}"
        );
        let (_, (_, losses)) = fill(EFFECT_PATTERN_DELAY, 1);
        assert!(losses.contains("The starting tempo"), "{losses}");
    }

    #[test]
    fn losses_of_xm_files_are_told() {
        let mut module = read_module(&tiny_mod()).unwrap();
        assert_eq!(to_xm(&module).unwrap().1, "", "effects only change columns");
        assert_eq!(to_xm(&new_song()).unwrap().1, "");

        let open = Filter {
            cutoff: Some(127),
            ..Filter::default()
        };
        module.instruments[0].filter = Some(open);
        assert_eq!(to_xm(&module).unwrap().1, "", "an open filter is not heard");
        module.instruments[0].filter = Some(Filter {
            cutoff: Some(60),
            ..open
        });
        // The filter effect of Impulse Tracker.
        put(&mut module, 0, Note::Key(49), 1, 0x23, 40);
        let losses = to_xm(&module).unwrap().1;
        for text in ["in 1 cells", "Filters"] {
            assert!(losses.contains(text), "{text}: {losses}");
        }
        assert!(!losses.contains("envelopes\n"), "{losses}");
    }

    #[test]
    fn losses_of_mod_files_are_told() {
        let mut module = song(64, &[0], &[(0, 0x1b, 0x12), (1, EFFECT_PORTAMENTO_UP, 4)]);
        put(&mut module, 2, Note::Key(96), 1, 0, 0);
        module.instruments[0].volume_envelope.point_count = 2;
        module.samples[0].loop_kind = SampleLoopKind::PingPong;
        module.samples[0].panning = 3;
        let losses = to_mod(&module).unwrap().1;
        for text in [
            "in 2 cells",
            "Envelopes",
            "back and forth",
            "Panning",
            "slides",
        ] {
            assert!(losses.contains(text), "{text}: {losses}");
        }
        assert_eq!(to_mod(&read_module(&tiny_mod()).unwrap()).unwrap().1, "");
        assert!(to_mod(&song(65, &[0], &[])).is_err());
    }
}
