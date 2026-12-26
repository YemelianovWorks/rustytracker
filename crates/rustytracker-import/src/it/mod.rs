//! Impulse Tracker songs. Filters, pitch envelopes and MIDI are left out.

mod compress;
mod convert;
mod instruments;

use crate::effects::{off_center, PAN_CENTER};
use crate::reader::{text, Reader};
use crate::s3m::sample::{read_data, ADPCM, STEREO_FLAG, UNPACKED, WIDE_FLAG};
use crate::ImportError;
use rustytracker_core::{
    Envelope, EnvelopePoint, Module, SampleData, SampleLoopKind, Vibrato, DEFAULT_INSTRUMENTS,
    MAX_PATTERNS,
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
    volumes: [u8; FILE_CHANNELS],
    instruments: Vec<Instrument>,
    samples: Vec<Sample>,
    patterns: Vec<Pattern>,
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
    let [_, format, flags, _] = [head.u16()?, head.u16()?, head.u16()?, head.u16()?];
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

    let read_instrument = if format < NEW_INSTRUMENTS {
        read_old_instrument
    } else {
        read_new_instrument
    };
    Ok(Song {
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
    })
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
    const NAME_OFFSET: usize = 0x20;
    const KEYS_OFFSET: usize = 0x40;
    let mut head = Reader::at(bytes, offset + 0x11);
    let [action, duplicate_check, duplicate_action] = head.array()?;
    let fadeout = head.u16()?;
    let [_, _, volume, place] = head.array()?;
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
        volume_envelope: read_envelope(&mut data, 0)?,
        pan_envelope: read_envelope(&mut data, 32)?,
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
        volume_envelope: envelope(
            flags,
            [loop_start, loop_end],
            [sustain_start, sustain_end],
            points,
        ),
        pan_envelope: Envelope::default(),
    })
}

fn read_envelope(data: &mut Reader, center: i8) -> Result<Envelope, ImportError> {
    let [flags, count, loop_start, loop_end, sustain_start, sustain_end] = data.array()?;
    let mut points = Vec::new();
    for _ in 0..ENVELOPE_POINTS {
        let value = (data.u8()? as i8).saturating_add(center);
        points.push((data.u16()?, value.max(0) as u8));
    }
    let _unused = data.u8()?;
    points.truncate(count.into());
    Ok(envelope(
        flags,
        [loop_start, loop_end],
        [sustain_start, sustain_end],
        points,
    ))
}

fn envelope(flags: u8, looped: [u8; 2], sustained: [u8; 2], points: Vec<(u16, u8)>) -> Envelope {
    const IS_ON: u8 = 1;
    const LOOPS: u8 = 2;
    const SUSTAINS: u8 = 4;
    const VALUE_SCALE: u16 = 4;
    if flags & IS_ON == 0 || points.is_empty() {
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
        flags: instruments::ENVELOPE_ON,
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
        (envelope.loop_start_point, envelope.loop_end_point) = (start, end);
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
    let [vibrato_speed, vibrato_depth, vibrato_rate, vibrato_wave] = head.array()?;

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
            sweep: (u8::MAX - vibrato_rate) / 2,
            depth: (vibrato_depth / 2).min(15),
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
