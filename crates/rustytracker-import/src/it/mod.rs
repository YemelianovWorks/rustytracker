//! Impulse Tracker songs. Of the MIDI messages only those to the filter are kept.

mod compress;
mod convert;
mod instruments;
mod macros;

use crate::effects::{off_center, PAN_CENTER};
use crate::reader::{text, Reader};
use crate::s3m::sample::{read_data, ADPCM, STEREO_FLAG, UNPACKED, WIDE_FLAG};
use crate::ImportError;
use macros::Macros;
use rustytracker_core::{
    Envelope, EnvelopePoint, Filter, Module, SampleData, SampleLoopKind, Vibrato,
    DEFAULT_INSTRUMENTS, ENVELOPE_CARRY_FLAG, MAX_PATTERNS,
};

const SIGNATURE: &[u8] = b"IMPM";
const TITLE_OFFSET: usize = 4;
const COUNTS_OFFSET: usize = 0x20;
const VOLUMES_OFFSET: usize = 0x30;
const CHANNELS_OFFSET: usize = 0x40;
const NAME_LEN: usize = 26;
pub(crate) const FILE_CHANNELS: usize = 64;
const MAX_ROWS: usize = 256;
/// What a pattern that is not in the file has.
const EMPTY_ROWS: usize = 64;

const IS_STEREO: u16 = 0x01;
/// The effects `Zxx` and `\\xx`.
pub(crate) const MACRO: u8 = 26;
pub(crate) const SMOOTH_MACRO: u8 = 28;

const HAS_INSTRUMENTS: u16 = 0x04;
const IS_LINEAR: u16 = 0x08;
const OLD_EFFECTS: u16 = 0x10;
const LINKED_SLIDES: u16 = 0x20;
/// Files before this version have another kind of instruments.
const NEW_INSTRUMENTS: u16 = 0x200;

pub(crate) const NOTES: usize = 120;
/// The note that plays a sample at its own rate.
pub(crate) const MIDDLE_C: u8 = 60;
const MAX_PLACE: u8 = 64;
const SURROUND: u8 = 100;
const ENVELOPE_POINTS: usize = 25;

/// A song as the file has it.
pub(crate) struct Song {
    title: String,
    orders: Vec<u8>,
    is_linear: bool,
    is_stereo: bool,
    has_instruments: bool,
    old_effects: bool,
    linked_slides: bool,
    global_volume: u8,
    speed: u8,
    tempo: u8,
    /// Channels that are off have no place.
    places: [Option<u8>; FILE_CHANNELS],
    /// Channels that start with surround sound.
    surround: [bool; FILE_CHANNELS],
    volumes: [u8; FILE_CHANNELS],
    instruments: Vec<Instrument>,
    samples: Vec<Sample>,
    patterns: Vec<Pattern>,
    macros: Macros,
    /// Something in the song sets the filter.
    has_filter: bool,
}

#[derive(Clone, Default)]
pub(crate) struct Instrument {
    name: String,
    /// What happens to a note when the next one starts.
    new_note: NewNote,
    duplicate_check: u8,
    duplicate_action: NewNote,
    /// How much of the volume a released note loses in a tick, of 1024.
    fadeout: u16,
    volume: u8,
    pan: Option<u8>,
    /// For every note the one it plays, and the number of the sample.
    keys: Vec<(u8, u8)>,
    volume_envelope: Envelope,
    pan_envelope: Envelope,
    pitch_envelope: Envelope,
    filter: Filter,
}

#[derive(Clone, Copy, Default, PartialEq, Eq)]
pub(crate) enum NewNote {
    #[default]
    Cut,
    Continue,
    Release,
}

#[derive(Clone, Default)]
pub(crate) struct Sample {
    name: String,
    volume: u8,
    global_volume: u8,
    pan: Option<u8>,
    data: SampleData,
    loop_start: u32,
    loop_length: u32,
    loop_kind: SampleLoopKind,
    rate: u32,
    vibrato: Vibrato,
}

pub(crate) struct Pattern {
    rows: usize,
    cells: Vec<Cell>,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub(crate) struct Cell {
    note: Option<u8>,
    instrument: u8,
    volume: Option<u8>,
    effect: u8,
    operand: u8,
}

pub(crate) fn is_it(bytes: &[u8]) -> bool {
    bytes.starts_with(SIGNATURE)
}

pub(crate) fn parse(bytes: &[u8]) -> Result<Module, ImportError> {
    Ok(convert::convert(&read_song(bytes)?))
}

fn read_song(bytes: &[u8]) -> Result<Song, ImportError> {
    let mut head = Reader::at(bytes, COUNTS_OFFSET);
    let [orders, instruments, samples, patterns] =
        [head.u16()?, head.u16()?, head.u16()?, head.u16()?].map(usize::from);
    let [_, format, flags, special] = [head.u16()?, head.u16()?, head.u16()?, head.u16()?];
    let has_instruments = flags & HAS_INSTRUMENTS != 0;
    let played = if has_instruments {
        instruments
    } else {
        samples
    };
    if patterns > MAX_PATTERNS || played > DEFAULT_INSTRUMENTS {
        return Err(ImportError::TooLarge);
    }
    let [global_volume, _, speed, tempo] = Reader::at(bytes, VOLUMES_OFFSET).array()?;

    let mut lists = Reader::at(bytes, CHANNELS_OFFSET);
    let places = lists.array::<FILE_CHANNELS>()?;
    let volumes = lists.array::<FILE_CHANNELS>()?;
    let orders = lists.bytes(orders)?.to_vec();
    let mut offsets = |count| {
        (0..count)
            .map(|_| Ok(lists.u32()? as usize))
            .collect::<Result<Vec<_>, ImportError>>()
    };
    let (instruments, samples, patterns) =
        (offsets(instruments)?, offsets(samples)?, offsets(patterns)?);
    let macros = read_macros(&mut lists, special).unwrap_or_default();

    let read_instrument = if format < NEW_INSTRUMENTS {
        read_old_instrument
    } else {
        read_new_instrument
    };
    let mut song = Song {
        title: text(Reader::at(bytes, TITLE_OFFSET).bytes(NAME_LEN)?),
        orders,
        is_linear: flags & IS_LINEAR != 0,
        is_stereo: flags & IS_STEREO != 0,
        has_instruments,
        old_effects: flags & OLD_EFFECTS != 0,
        linked_slides: flags & LINKED_SLIDES != 0,
        global_volume: global_volume.min(128),
        speed,
        tempo,
        places: places.map(|place| match place {
            128.. => None,
            _ if flags & IS_STEREO == 0 => Some(PAN_CENTER),
            SURROUND => Some(PAN_CENTER),
            _ => Some(place_to_pan(place)),
        }),
        surround: places.map(|place| place == SURROUND && flags & IS_STEREO != 0),
        volumes: volumes.map(|volume| volume.min(MAX_PLACE)),
        // What cannot be read stays silent, so that the rest can be heard.
        instruments: instruments
            .iter()
            .filter(|_| has_instruments)
            .map(|&offset| read_instrument(bytes, offset).unwrap_or_default())
            .collect(),
        samples: samples
            .iter()
            .map(|&offset| read_sample(bytes, offset).unwrap_or_default())
            .collect(),
        patterns: patterns
            .iter()
            .map(|&offset| read_pattern(bytes, offset))
            .collect(),
        macros,
        has_filter: false,
    };
    song.has_filter = sets_filter(&song);
    Ok(song)
}

/// The messages after the lists of offsets, if the song has its own.
fn read_macros(data: &mut Reader, special: u16) -> Option<Macros> {
    const HAS_HISTORY: u16 = 0x02;
    const HISTORY_ENTRY_LEN: usize = 8;
    const HAS_MACROS: u16 = 0x08;
    if special & HAS_MACROS == 0 {
        return None;
    }
    if special & HAS_HISTORY != 0 {
        let entries = usize::from(data.u16().ok()?);
        data.bytes(entries * HISTORY_ENTRY_LEN).ok()?;
    }
    Macros::read(data)
}

/// Whether anything sets the filter, so that the others need not have one.
fn sets_filter(song: &Song) -> bool {
    let is_set = |instrument: &Instrument| instrument.filter != Filter::default();
    let has_effect = |cell: &Cell| matches!(cell.effect, MACRO | SMOOTH_MACRO);
    song.instruments.iter().any(is_set)
        || (song.patterns.iter()).any(|pattern| pattern.cells.iter().any(has_effect))
}

/// From the 64 places between the sides to 255.
fn place_to_pan(place: u8) -> u8 {
    off_center(place.min(MAX_PLACE).saturating_mul(4))
}

fn read_keys(data: &mut Reader) -> Result<Vec<(u8, u8)>, ImportError> {
    (0..NOTES)
        .map(|_| Ok((data.u8()?.min(NOTES as u8 - 1), data.u8()?)))
        .collect()
}

fn new_note(action: u8) -> NewNote {
    match action {
        0 => NewNote::Cut,
        1 => NewNote::Continue,
        _ => NewNote::Release,
    }
}

fn read_new_instrument(bytes: &[u8], offset: usize) -> Result<Instrument, ImportError> {
    const FILTER_OFFSET: usize = 0x3a;
    const IS_SET: u8 = 0x80;
    const MOVES_FILTER: u8 = 0x80;
    const NAME_OFFSET: usize = 0x20;
    const KEYS_OFFSET: usize = 0x40;
    let mut head = Reader::at(bytes, offset + 0x11);
    let [action, duplicate_check, duplicate_action] = head.array()?;
    let fadeout = head.u16()?;
    let [_, _, volume, place] = head.array()?;
    let setting = |value: u8| (value & IS_SET != 0).then_some(value & !IS_SET);
    let [cutoff, resonance] = Reader::at(bytes, offset + FILTER_OFFSET)
        .array()?
        .map(setting);
    let mut filter = Filter {
        cutoff,
        resonance,
        has_envelope: false,
    };
    let mut data = Reader::at(bytes, offset + KEYS_OFFSET);
    Ok(Instrument {
        name: text(Reader::at(bytes, offset + NAME_OFFSET).bytes(NAME_LEN)?),
        new_note: new_note(action),
        duplicate_check,
        duplicate_action: match duplicate_action {
            0 => NewNote::Cut,
            _ => NewNote::Release,
        },
        fadeout,
        volume: volume.min(128),
        pan: (place < 128).then(|| place_to_pan(place)),
        keys: read_keys(&mut data)?,
        volume_envelope: if_on(read_envelope(&mut data, 0)?.0),
        pan_envelope: read_envelope(&mut data, 32)?.0,
        pitch_envelope: {
            let (mut envelope, flags) = read_envelope(&mut data, 32)?;
            envelope = if_on(envelope);
            envelope.flags |= flags & ENVELOPE_CARRY_FLAG;
            filter.has_envelope = flags & MOVES_FILTER != 0;
            envelope
        },
        filter,
    })
}

fn read_old_instrument(bytes: &[u8], offset: usize) -> Result<Instrument, ImportError> {
    const NAME_OFFSET: usize = 0x20;
    const KEYS_OFFSET: usize = 0x40;
    const POINTS_OFFSET: usize = 0x1f8;
    const NO_POINT: u8 = 255;
    let mut head = Reader::at(bytes, offset + 0x11);
    let [flags, loop_start, loop_end, sustain_start, sustain_end, _, _] = head.array()?;
    let fadeout = head.u16()?;
    let [action, duplicate_check] = head.array()?;
    let points = Reader::at(bytes, offset + POINTS_OFFSET).array::<{ ENVELOPE_POINTS * 2 }>()?;
    let points = points.as_chunks::<2>().0.iter();
    let points = points
        .take_while(|[frame, _]| *frame != NO_POINT)
        .map(|&[frame, value]| (frame.into(), value))
        .collect();
    Ok(Instrument {
        name: text(Reader::at(bytes, offset + NAME_OFFSET).bytes(NAME_LEN)?),
        new_note: new_note(action),
        duplicate_check: duplicate_check.min(1),
        duplicate_action: NewNote::Cut,
        fadeout: fadeout.saturating_mul(2),
        volume: 128,
        pan: None,
        keys: read_keys(&mut Reader::at(bytes, offset + KEYS_OFFSET))?,
        volume_envelope: if_on(envelope(
            flags,
            [loop_start, loop_end],
            [sustain_start, sustain_end],
            points,
        )),
        pan_envelope: Envelope::default(),
        pitch_envelope: Envelope::default(),
        filter: Filter::default(),
    })
}

/// The envelope and its flags.
fn read_envelope(data: &mut Reader, center: i8) -> Result<(Envelope, u8), ImportError> {
    let [flags, count, loop_start, loop_end, sustain_start, sustain_end] = data.array()?;
    let mut points = Vec::new();
    for _ in 0..ENVELOPE_POINTS {
        let value = (data.u8()? as i8).saturating_add(center);
        points.push((data.u16()?, value.max(0) as u8));
    }
    let _unused = data.u8()?;
    points.truncate(count.into());
    let envelope = envelope(
        flags,
        [loop_start, loop_end],
        [sustain_start, sustain_end],
        points,
    );
    Ok((envelope, flags))
}

/// Only a panning envelope that is off is worth keeping, for songs that turn it on.
fn if_on(envelope: Envelope) -> Envelope {
    if envelope.flags & instruments::ENVELOPE_ON == 0 {
        return Envelope::default();
    }
    envelope
}

fn envelope(flags: u8, looped: [u8; 2], sustained: [u8; 2], points: Vec<(u16, u8)>) -> Envelope {
    const IS_ON: u8 = 1;
    const LOOPS: u8 = 2;
    const SUSTAINS: u8 = 4;
    const VALUE_SCALE: u16 = 4;
    if points.is_empty() {
        return Envelope::default();
    }
    let last = points.len() as u8 - 1;
    let mut envelope = Envelope {
        point_count: last + 1,
        points: points
            .into_iter()
            .map(|(frame, value)| EnvelopePoint {
                frame,
                value: u16::from(value.min(MAX_PLACE)) * VALUE_SCALE,
            })
            .collect(),
        flags: if flags & IS_ON == 0 {
            0
        } else {
            instruments::ENVELOPE_ON
        },
        ..Envelope::default()
    };
    let is_valid = |[start, end]: [u8; 2]| start <= end && end <= last;
    let mut looped = Some(looped).filter(|&l| flags & LOOPS != 0 && is_valid(l));
    if flags & SUSTAINS != 0 && is_valid(sustained) {
        if sustained[0] == sustained[1] {
            envelope.sustain_point = sustained[0];
            envelope.flags |= instruments::ENVELOPE_SUSTAINS;
        } else {
            // An XM holds a single point, so a held loop goes on for good.
            looped = Some(sustained);
        }
    }
    if let Some([start, end]) = looped {
        // The end lasts a tick of its own, while an XM is back at the start by
        // then. No note comes to the points after it.
        let end = usize::from(end);
        envelope.points.truncate(end + 1);
        envelope.points.push(EnvelopePoint {
            frame: envelope.points[end].frame.saturating_add(1),
            value: envelope.points[usize::from(start)].value,
        });
        if usize::from(envelope.sustain_point) > end {
            envelope.sustain_point = 0;
            envelope.flags &= !instruments::ENVELOPE_SUSTAINS;
        }
        (envelope.loop_start_point, envelope.loop_end_point) = (start, end as u8 + 1);
        envelope.point_count = envelope.points.len() as u8;
        envelope.flags |= instruments::ENVELOPE_LOOPS;
    }
    envelope
}

fn read_sample(bytes: &[u8], offset: usize) -> Result<Sample, ImportError> {
    const NAME_OFFSET: usize = 0x14;
    const HAS_DATA: u8 = 0x01;
    const IS_WIDE: u8 = 0x02;
    const IS_STEREO: u8 = 0x04;
    const IS_PACKED: u8 = 0x08;
    const LOOPS: u8 = 0x10;
    const LOOP_TURNS: u8 = 0x40;
    const SUSTAINS: u8 = 0x20;
    const SUSTAIN_TURNS: u8 = 0x80;
    const IS_SIGNED: u8 = 1;
    const IS_DOUBLE: u8 = 4;
    const ADPCM_FORMAT: u8 = 0xff;

    let [global_volume, flags, volume] = Reader::at(bytes, offset + 0x11).array()?;
    let mut head = Reader::at(bytes, offset + NAME_OFFSET);
    let name = text(head.bytes(NAME_LEN)?);
    let [format, place] = head.array()?;
    let [length, loop_start, loop_end, rate] = [head.u32()?, head.u32()?, head.u32()?, head.u32()?];
    let [held_start, held_end, data_offset] = [head.u32()?, head.u32()?, head.u32()?];
    let [vibrato_speed, mut vibrato_depth, vibrato_rate, vibrato_wave] = head.array()?;
    // Every tick adds the rate in 256ths until the depth is reached.
    let sweep = (u16::from(vibrato_depth) * 256).checked_div(vibrato_rate.into());
    if sweep.is_none() {
        vibrato_depth = 0;
    }
    let sweep = sweep.unwrap_or_default();

    let mut data = Reader::at(bytes, data_offset as usize);
    let (is_wide, is_stereo) = (flags & IS_WIDE != 0, flags & IS_STEREO != 0);
    let data = if flags & HAS_DATA == 0 {
        SampleData::Empty
    } else if flags & IS_PACKED != 0 {
        // Only the left side of a stereo sample.
        let is_double = format & IS_DOUBLE != 0;
        let length = length as usize;
        if is_wide {
            SampleData::pcm16(compress::unpack16(&mut data, length, is_double))
        } else {
            SampleData::pcm8(compress::unpack8(&mut data, length, is_double))
        }
    } else {
        let flags = if is_wide { WIDE_FLAG } else { 0 } | if is_stereo { STEREO_FLAG } else { 0 };
        let packing = if format == ADPCM_FORMAT {
            ADPCM
        } else {
            UNPACKED
        };
        read_data(
            &mut data,
            length as usize,
            flags,
            packing,
            format & IS_SIGNED == 0,
        )
    };
    let data = if data.frame_count() == 0 {
        SampleData::Empty
    } else {
        data
    };

    let length = data.frame_count() as u32;
    // An XM has no loop that ends when the key is released.
    let (start, end, turns) = if flags & SUSTAINS != 0 {
        (held_start, held_end, flags & SUSTAIN_TURNS != 0)
    } else {
        (loop_start, loop_end, flags & LOOP_TURNS != 0)
    };
    let end = end.min(length);
    let loops = flags & (LOOPS | SUSTAINS) != 0 && start < end;
    Ok(Sample {
        name,
        volume: volume.min(MAX_PLACE),
        global_volume: global_volume.min(MAX_PLACE),
        pan: (place & 0x80 != 0).then(|| place_to_pan(place & 0x7f)),
        data,
        loop_start: if loops { start } else { 0 },
        loop_length: if loops { end - start } else { 0 },
        loop_kind: match (loops, turns) {
            (false, _) => SampleLoopKind::None,
            (true, false) => SampleLoopKind::Forward,
            (true, true) => SampleLoopKind::PingPong,
        },
        rate,
        vibrato: Vibrato {
            waveform: match vibrato_wave {
                1 => 2,
                2 => 1,
                _ => 0,
            },
            sweep: sweep.min(255) as u8,
            // In halves of a 64th of a semitone.
            depth: vibrato_depth.min(64) * 2,
            rate: vibrato_speed.min(63),
        },
    })
}

/// The cells of a pattern, or as many as the file has.
fn read_pattern(bytes: &[u8], offset: usize) -> Pattern {
    let mut head = Reader::at(bytes, offset);
    let (length, rows) = match (head.u16(), head.u16()) {
        (Ok(length), Ok(rows)) if offset != 0 => (length, usize::from(rows)),
        _ => (0, EMPTY_ROWS),
    };
    let rows = rows.clamp(1, MAX_ROWS);
    let mut pattern = Pattern {
        rows,
        cells: vec![Cell::default(); rows * FILE_CHANNELS],
    };
    let data = Reader::at(bytes, offset + 8).up_to(length.into());
    // Whatever ends early keeps the cells before.
    let _ = read_cells(&mut Reader::at(data, 0), &mut pattern);
    pattern
}

fn read_cells(data: &mut Reader, pattern: &mut Pattern) -> Result<(), ImportError> {
    const NEW_MASK: u8 = 0x80;
    let mut masks = [0; FILE_CHANNELS];
    let mut last = [Cell::default(); FILE_CHANNELS];
    let mut row = 0;
    while row < pattern.rows {
        let what = data.u8()?;
        if what == 0 {
            row += 1;
            continue;
        }
        let channel = usize::from(what.wrapping_sub(1)) % FILE_CHANNELS;
        if what & NEW_MASK != 0 {
            masks[channel] = data.u8()?;
        }
        let (mask, last) = (masks[channel], &mut last[channel]);
        // The low bits bring a value, the high ones repeat the last.
        if mask & 0x01 != 0 {
            last.note = Some(data.u8()?);
        }
        if mask & 0x02 != 0 {
            last.instrument = data.u8()?;
        }
        if mask & 0x04 != 0 {
            last.volume = Some(data.u8()?);
        }
        if mask & 0x08 != 0 {
            [last.effect, last.operand] = data.array()?;
        }
        let cell = &mut pattern.cells[row * FILE_CHANNELS + channel];
        if mask & 0x11 != 0 {
            cell.note = last.note;
        }
        if mask & 0x22 != 0 {
            cell.instrument = last.instrument;
        }
        if mask & 0x44 != 0 {
            cell.volume = last.volume;
        }
        if mask & 0x88 != 0 {
            (cell.effect, cell.operand) = (last.effect, last.operand);
        }
    }
    Ok(())
}
