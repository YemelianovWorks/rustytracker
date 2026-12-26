//! Reads Scream Tracker 3 songs as modules that can be played, edited and
//! saved as XM. Effects become the FastTracker ones that sound the same.
//! AdLib instruments are left out.

mod convert;
mod error;
mod reader;
mod sample;

use convert::{Converter, RawCell};
use reader::Reader;
use rustytracker_core::{
    FrequencyTable, Instrument, InstrumentName, Module, ModuleHeader, ModuleTitle, Sample,
    DEFAULT_BPM, DEFAULT_INSTRUMENTS, DEFAULT_MAIN_VOLUME, DEFAULT_SAMPLE_COUNT,
    DEFAULT_TICK_SPEED, MAX_ACTIVE_ORDERS, MAX_PATTERNS, SAMPLES_PER_INSTRUMENT,
};

pub use error::S3mParseError;

const SIGNATURE_OFFSET: usize = 0x2c;
const SIGNATURE: &[u8] = b"SCRM";
const TITLE_LEN: usize = 28;
const COUNTS_OFFSET: usize = 0x20;
const FLAGS_OFFSET: usize = 0x26;
const GLOBAL_VOLUME_OFFSET: usize = 0x30;
const DEFAULT_PANNING_OFFSET: usize = 0x35;
const HAS_DEFAULT_PANNING: u8 = 252;
const CHANNELS_OFFSET: usize = 0x40;
const FILE_CHANNELS: usize = 32;
const FAST_SLIDES_FLAG: u16 = 0x40;
/// This version always slides that way.
const FAST_SLIDES_VERSION: u16 = 0x1300;
const UNSIGNED_SAMPLES: u16 = 2;
const STEREO_FLAG: u8 = 0x80;
const ORDER_MARKER: u8 = 254;
const ORDER_END: u8 = 255;
const PARAGRAPH: usize = 16;
pub(crate) const ROWS: usize = 64;
/// Just off the center, which would mean the panning of a MOD channel.
const PAN_CENTER: u8 = 0x7f;
/// As in the volume column of an XM.
const PAN_NIBBLE_SCALE: u8 = 16;
const MIN_BPM: u8 = 33;

/// Whether `bytes` look like a Scream Tracker 3 song.
pub fn is_s3m(bytes: &[u8]) -> bool {
    bytes.get(SIGNATURE_OFFSET..SIGNATURE_OFFSET + SIGNATURE.len()) == Some(SIGNATURE)
}

pub fn parse_s3m_module(bytes: &[u8]) -> Result<Module, S3mParseError> {
    if !is_s3m(bytes) {
        return Err(S3mParseError::NotS3m);
    }
    let mut counts = Reader::at(bytes, COUNTS_OFFSET);
    let [order_count, instrument_count, pattern_count] =
        [counts.u16()?, counts.u16()?, counts.u16()?].map(usize::from);
    if pattern_count > MAX_PATTERNS || instrument_count > DEFAULT_INSTRUMENTS {
        return Err(S3mParseError::TooLarge);
    }
    let mut flags = Reader::at(bytes, FLAGS_OFFSET);
    let (flags, version, sample_format) = (flags.u16()?, flags.u16()?, flags.u16()?);
    let mut settings = Reader::at(bytes, GLOBAL_VOLUME_OFFSET);
    let [global_volume, speed, tempo, master] = settings.array()?;

    let mut lists = Reader::at(bytes, CHANNELS_OFFSET);
    let channel_settings: [u8; FILE_CHANNELS] = lists.array()?;
    let file_orders = lists.bytes(order_count)?;
    let instrument_offsets = offsets(&mut lists, instrument_count)?;
    let pattern_offsets = offsets(&mut lists, pattern_count)?;
    let panning = if Reader::at(bytes, DEFAULT_PANNING_OFFSET).u8()? == HAS_DEFAULT_PANNING {
        lists.array().unwrap_or_default()
    } else {
        [0; FILE_CHANNELS]
    };

    let cells = pattern_offsets
        .iter()
        .map(|&offset| read_pattern(bytes, offset))
        .collect::<Vec<_>>();
    let (orders, order_map) = playable_orders(file_orders, pattern_count);

    // Channels that are off do nothing, not even set the tempo.
    let channels = (0..FILE_CHANNELS)
        .filter(|&channel| channel_settings[channel] < STEREO_FLAG)
        .filter(|&channel| cells.iter().any(|pattern| is_used(pattern, channel)))
        .collect::<Vec<_>>();
    let channels = if channels.is_empty() {
        vec![0]
    } else {
        channels
    };
    let pans = channels
        .iter()
        .map(|&channel| channel_pan(channel_settings[channel], panning[channel], master))
        .collect();

    let mut instruments = (0..DEFAULT_INSTRUMENTS)
        .map(Instrument::empty)
        .collect::<Vec<_>>();
    let mut samples = vec![Sample::default(); DEFAULT_SAMPLE_COUNT];
    for (index, &offset) in instrument_offsets.iter().enumerate() {
        if let Ok((name, sample)) =
            sample::read_instrument(bytes, offset, sample_format == UNSIGNED_SAMPLES)
        {
            instruments[index].name = InstrumentName::new(&name);
            samples[index * SAMPLES_PER_INSTRUMENT] = sample;
        }
    }

    let mut converter = Converter {
        pans,
        channels,
        order_map,
        speed,
        fast_slides: flags & FAST_SLIDES_FLAG != 0 || version == FAST_SLIDES_VERSION,
        next_instrument: instrument_count,
        instruments,
        samples,
        copies: Default::default(),
    };
    let patterns = converter.patterns(&cells, &orders);
    let mut module = Module {
        header: ModuleHeader {
            title: ModuleTitle::new(&reader::text(&bytes[..TITLE_LEN])),
            channel_count: converter.channels.len() as u16,
            frequency_table: FrequencyTable::Amiga,
            bpm: if tempo >= MIN_BPM {
                tempo.into()
            } else {
                DEFAULT_BPM
            },
            tick_speed: match speed {
                1..=convert::MAX_SPEED => speed.into(),
                _ => DEFAULT_TICK_SPEED,
            },
            main_volume: DEFAULT_MAIN_VOLUME,
            restart_position: 0,
            is_mod: false,
        },
        orders,
        patterns,
        instruments: converter.instruments,
        samples: converter.samples,
    };
    convert::set_global_volume(&mut module, global_volume);
    Ok(module)
}

fn offsets(lists: &mut Reader, count: usize) -> Result<Vec<usize>, S3mParseError> {
    (0..count)
        .map(|_| Ok(usize::from(lists.u16()?) * PARAGRAPH))
        .collect()
}

/// The orders without markers, and where each one in the file went.
fn playable_orders(file: &[u8], pattern_count: usize) -> (Vec<u8>, Vec<u8>) {
    let mut orders = Vec::new();
    let mut map = Vec::new();
    for &order in file {
        if order == ORDER_END || orders.len() == MAX_ACTIVE_ORDERS {
            break;
        }
        map.push(orders.len() as u8);
        if order != ORDER_MARKER && usize::from(order) < pattern_count {
            orders.push(order);
        }
    }
    // A jump to a marker at the end starts over.
    for target in &mut map {
        if usize::from(*target) >= orders.len() {
            *target = 0;
        }
    }
    if orders.is_empty() {
        orders.push(0);
    }
    (orders, map)
}

fn channel_pan(setting: u8, panning: u8, master: u8) -> u8 {
    const HAS_PAN: u8 = 0x20;
    const FIRST_RIGHT: u8 = 8;
    const FIRST_ADLIB: u8 = 16;
    if master & STEREO_FLAG == 0 || setting >= FIRST_ADLIB {
        PAN_CENTER
    } else if panning & HAS_PAN != 0 {
        convert::pan(panning & 0x0f)
    } else if setting < FIRST_RIGHT {
        convert::pan(0x3)
    } else {
        convert::pan(0xc)
    }
}

fn is_used(pattern: &[RawCell], channel: usize) -> bool {
    pattern
        .iter()
        .skip(channel)
        .step_by(FILE_CHANNELS)
        .any(|cell| *cell != RawCell::default())
}

/// The cells of a pattern, or as many as the file has.
fn read_pattern(bytes: &[u8], offset: usize) -> Vec<RawCell> {
    const CHANNEL: u8 = 31;
    const NOTE: u8 = 32;
    const VOLUME: u8 = 64;
    const EFFECT: u8 = 128;
    let mut cells = vec![RawCell::default(); ROWS * FILE_CHANNELS];
    if offset == 0 {
        return cells;
    }
    // The length before the data is wrong in some files.
    let mut data = Reader::at(bytes, offset + 2);
    let mut row = 0;
    while row < ROWS {
        let Ok(what) = data.u8() else { break };
        if what == 0 {
            row += 1;
            continue;
        }
        let cell = &mut cells[row * FILE_CHANNELS + usize::from(what & CHANNEL)];
        let mut next = || data.u8().unwrap_or_default();
        if what & NOTE != 0 {
            (cell.note, cell.instrument) = (Some(next()), next());
        }
        if what & VOLUME != 0 {
            cell.volume = Some(next());
        }
        if what & EFFECT != 0 {
            (cell.effect, cell.operand) = (next(), next());
        }
    }
    cells
}
