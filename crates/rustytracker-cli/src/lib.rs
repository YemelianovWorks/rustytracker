use std::path::Path;

mod api;
mod error;

use rustytracker_core::{
    EffectCommand, Envelope, FrequencyTable, Module, Pattern, PatternCell, Sample, SampleData,
    SampleLoopKind, DEFAULT_INSTRUMENT_NUMBER,
};
use rustytracker_play::{
    PlaybackChannelState, PlaybackMixerMode, PlaybackRowState, PlaybackSettings, PlaybackState,
    TickAdvance,
};
use rustytracker_xm::{XM_HEADER_SIGNATURE, XM_HEADER_SIGNATURE_LENGTH};
use serde::Serialize;

pub use error::DumpError;

const DUMP_SCHEMA_VERSION: u16 = 1;
const DUMP_COMMAND: &str = "dump";
const PLAY_STATE_SCHEMA_VERSION: u16 = 1;
const PLAY_STATE_FORMAT: &str = "play_state";
const PLAY_STATE_COMMAND: &str = "play-state";
const EXPORT_WAV_COMMAND: &str = "export-wav";
const EXPORT_WAV_SAMPLE_RATE_FLAG: &str = "--sample-rate";
const EXPORT_WAV_MIXER_FLAG: &str = "--mixer";
const API_COMMAND: &str = "api";
const API_REQUEST_FILE_FLAG: &str = "--request-file";
const API_REQUEST_JSON_FLAG: &str = "--request-json";
const EXPORT_WAV_MIN_SAMPLE_RATE: u32 = 1;
const DEFAULT_EXPORT_SAMPLE_RATE: u32 = 44100;
const FORMAT_FLAG: &str = "--format";
const JSON_FORMAT: &str = "json";
const ROWS_FLAG: &str = "--rows";
pub(crate) const USAGE: &str = concat!(
    "usage: rustytracker dump <module.xm|module.mod|module.s3m|module.it> --format json\n",
    "       rustytracker play-state <module.xm|module.mod|module.s3m|module.it> --rows <count>\n",
    "       rustytracker export-wav <module.xm|module.mod|module.s3m|module.it> <output.wav> ",
    "[--sample-rate <rate>] [--mixer <hifi|rustysynth|amiga|protracker>]",
    "\n       rustytracker api [--request-file <path>|--request-json <json>]"
);
const PLAY_STATE_MIN_ROWS: usize = 1;
const FNV_OFFSET: u64 = 0xcbf29ce484222325;
const FNV_PRIME: u64 = 0x100000001b3;
const OPTION_USIZE_CHECKSUM_NONE_TAG: u8 = 0;
const OPTION_USIZE_CHECKSUM_SOME_TAG: u8 = 1;
const SAMPLE_PREFIX_FRAMES: usize = 16;
const JSON_TRAILING_NEWLINE: &str = "\n";
const FREQUENCY_TABLE_AMIGA: &str = "amiga";
const FREQUENCY_TABLE_LINEAR: &str = "linear";
const SAMPLE_LOOP_NONE: &str = "none";
const SAMPLE_LOOP_FORWARD: &str = "forward";
const SAMPLE_LOOP_PING_PONG: &str = "ping_pong";
const SAMPLE_DATA_EMPTY: &str = "empty";
const SAMPLE_DATA_PCM8: &str = "pcm8";
const SAMPLE_DATA_PCM16: &str = "pcm16";

#[derive(Debug, Serialize)]
pub struct ModuleDump {
    schema_version: u16,
    format: &'static str,
    header: HeaderDump,
    orders: Vec<u8>,
    patterns: Vec<PatternDump>,
    instruments: Vec<InstrumentDump>,
    samples: Vec<SampleDump>,
}

#[derive(Debug, Serialize)]
struct HeaderDump {
    title: String,
    channel_count: u16,
    frequency_table: &'static str,
    bpm: u16,
    tick_speed: u16,
    main_volume: u16,
    restart_position: u16,
}

#[derive(Debug, Serialize)]
struct PatternDump {
    index: usize,
    rows: u16,
    channels: u16,
    effect_slots: u8,
    non_empty_cells: usize,
    expanded_cell_checksum: u64,
}

#[derive(Debug, Serialize)]
struct InstrumentDump {
    index: usize,
    name: String,
    sample_slots: Vec<Option<usize>>,
    note_sample_map_checksum: u64,
    volume_envelope: EnvelopeDump,
    panning_envelope: EnvelopeDump,
    vibrato: VibratoDump,
    volume_fadeout: u16,
}

#[derive(Debug, Serialize)]
struct EnvelopeDump {
    point_count: u8,
    sustain_point: u8,
    loop_start_point: u8,
    loop_end_point: u8,
    flags: u8,
    points: Vec<EnvelopePointDump>,
}

#[derive(Debug, Serialize)]
struct EnvelopePointDump {
    frame: u16,
    value: u16,
}

#[derive(Debug, Serialize)]
struct VibratoDump {
    waveform: u8,
    sweep: u8,
    depth: u8,
    rate: u8,
}

#[derive(Debug, Serialize)]
struct SampleDump {
    index: usize,
    name: String,
    length: u32,
    loop_start: u32,
    loop_length: u32,
    loop_kind: &'static str,
    volume: u8,
    panning: u8,
    flags: u8,
    volume_fadeout: u16,
    sample_type: u8,
    finetune: i8,
    relative_note: i8,
    data: SampleDataDump,
}

#[derive(Debug, Serialize)]
struct SampleDataDump {
    kind: &'static str,
    frames: usize,
    checksum: u64,
    prefix_i8: Vec<i8>,
    prefix_i16: Vec<i16>,
}

#[derive(Debug, Serialize)]
pub struct PlayStateDump {
    schema_version: u16,
    format: &'static str,
    requested_rows: usize,
    completed: bool,
    timing: PlayStateTimingDump,
    rows: Vec<PlayStateRowDump>,
}

#[derive(Debug, Serialize)]
struct PlayStateTimingDump {
    bpm: u16,
    ticks_per_row: u16,
    tick_duration_nanos: u64,
    row_duration_nanos: u64,
}

#[derive(Debug, Serialize)]
struct PlayStateRowDump {
    order_index: usize,
    pattern_index: usize,
    row: u16,
    tick: u16,
    channels: Vec<PlayStateChannelDump>,
}

#[derive(Debug, Serialize)]
struct PlayStateChannelDump {
    channel: u16,
    note: u8,
    instrument: u8,
    non_empty: bool,
    effects: Vec<PlayStateEffectDump>,
    state: PlayStateChannelStateDump,
}

#[derive(Debug, Serialize)]
struct PlayStateEffectDump {
    slot: usize,
    effect: u8,
    operand: u8,
}

#[derive(Debug, Serialize)]
struct PlayStateChannelStateDump {
    active: bool,
    note: u8,
    instrument: u8,
    instrument_index: Option<usize>,
    sample_index: Option<usize>,
    sample_frame: usize,
    volume: u8,
    panning: u8,
}

pub fn load_module_from_file(path: &Path) -> Result<(Module, &'static str), DumpError> {
    let bytes = std::fs::read(path)?;
    if bytes.len() >= XM_HEADER_SIGNATURE_LENGTH
        && &bytes[..XM_HEADER_SIGNATURE_LENGTH] == XM_HEADER_SIGNATURE
    {
        let module = rustytracker_xm::parse_xm_module(&bytes)?;
        Ok((module, "xm"))
    } else if let Some(imported) = rustytracker_import::import(&bytes) {
        // Converted while reading, so it is an XM from here on.
        Ok((imported?, "xm"))
    } else {
        let module = rustytracker_mod::parse_mod_module(&bytes)?;
        Ok((module, "mod"))
    }
}

pub fn dump_xm_file_to_json(path: &Path) -> Result<String, DumpError> {
    let (module, format) = load_module_from_file(path)?;
    dump_module_to_json(&module, format)
}

pub fn dump_module_to_json(module: &Module, format: &'static str) -> Result<String, DumpError> {
    let mut json = serde_json::to_string_pretty(&module_dump(module, format))?;
    json.push_str(JSON_TRAILING_NEWLINE);
    Ok(json)
}

pub fn play_state_xm_file_to_json(path: &Path, requested_rows: usize) -> Result<String, DumpError> {
    let (module, format) = load_module_from_file(path)?;
    play_state_module_to_json(&module, format, requested_rows)
}

pub fn play_state_module_to_json(
    module: &Module,
    format: &'static str,
    requested_rows: usize,
) -> Result<String, DumpError> {
    validate_requested_rows(requested_rows, requested_rows.to_string())?;

    let use_pal_clock = format == "mod";
    let mut json =
        serde_json::to_string_pretty(&play_state_dump(module, use_pal_clock, requested_rows)?)?;
    json.push_str(JSON_TRAILING_NEWLINE);
    Ok(json)
}

pub fn run_cli<I>(args: I) -> Result<String, DumpError>
where
    I: IntoIterator<Item = String>,
{
    let mut args = args.into_iter();
    let command = args.next().ok_or(DumpError::InvalidArguments)?;

    match command.as_str() {
        DUMP_COMMAND => run_dump_command(args),
        PLAY_STATE_COMMAND => run_play_state_command(args),
        EXPORT_WAV_COMMAND => run_export_wav_command(args),
        API_COMMAND => run_api_command(args),
        _ => Err(DumpError::InvalidArguments),
    }
}

fn run_api_command<I>(mut args: I) -> Result<String, DumpError>
where
    I: Iterator<Item = String>,
{
    let mut file_path: Option<String> = None;
    let mut request_json: Option<String> = None;

    while let Some(arg) = args.next() {
        match arg.as_str() {
            API_REQUEST_FILE_FLAG => {
                if file_path.is_some() {
                    return Err(DumpError::InvalidArguments);
                }

                file_path = Some(args.next().ok_or(DumpError::InvalidArguments)?);
            }
            API_REQUEST_JSON_FLAG => {
                if request_json.is_some() {
                    return Err(DumpError::InvalidArguments);
                }

                request_json = Some(args.next().ok_or(DumpError::InvalidArguments)?);
            }
            _ => return Err(DumpError::InvalidArguments),
        }
    }

    if let Some(path) = file_path {
        if request_json.is_some() {
            return Err(DumpError::InvalidArguments);
        }
        let output = api::api_request_to_json_file(&path).map_err(DumpError::from)?;
        return Ok(output);
    }

    if let Some(json) = request_json {
        return Ok(api::api_request_to_json(&json));
    }

    api::api_request_from_stdin().map_err(DumpError::from)
}

fn run_dump_command<I>(mut args: I) -> Result<String, DumpError>
where
    I: Iterator<Item = String>,
{
    let path = args.next().ok_or(DumpError::InvalidArguments)?;
    let format_flag = args.next().ok_or(DumpError::InvalidArguments)?;
    let format = args.next().ok_or(DumpError::InvalidArguments)?;

    if args.next().is_some() || format_flag != FORMAT_FLAG {
        return Err(DumpError::InvalidArguments);
    }

    if format != JSON_FORMAT {
        return Err(DumpError::UnsupportedFormat(format));
    }

    dump_xm_file_to_json(Path::new(&path))
}

fn run_play_state_command<I>(mut args: I) -> Result<String, DumpError>
where
    I: Iterator<Item = String>,
{
    let path = args.next().ok_or(DumpError::InvalidArguments)?;
    let rows_flag = args.next().ok_or(DumpError::InvalidArguments)?;
    let rows = args.next().ok_or(DumpError::InvalidArguments)?;

    if args.next().is_some() || rows_flag != ROWS_FLAG {
        return Err(DumpError::InvalidArguments);
    }

    let requested_rows = parse_requested_rows(rows)?;
    play_state_xm_file_to_json(Path::new(&path), requested_rows)
}

fn run_export_wav_command<I>(mut args: I) -> Result<String, DumpError>
where
    I: Iterator<Item = String>,
{
    let input_path = args.next().ok_or(DumpError::InvalidArguments)?;
    let output_path = args.next().ok_or(DumpError::InvalidArguments)?;

    let mut sample_rate = DEFAULT_EXPORT_SAMPLE_RATE;
    let mut mixer_mode = PlaybackMixerMode::default();

    while let Some(arg) = args.next() {
        match arg.as_str() {
            EXPORT_WAV_SAMPLE_RATE_FLAG => {
                let rate_str = args.next().ok_or(DumpError::InvalidArguments)?;
                sample_rate = parse_export_sample_rate(rate_str)?;
            }
            EXPORT_WAV_MIXER_FLAG => {
                let mixer_str = args.next().ok_or(DumpError::InvalidArguments)?;
                mixer_mode = parse_export_mixer_mode(mixer_str)?;
            }
            _ => return Err(DumpError::InvalidArguments),
        }
    }

    export_wav_file_with_mixer(
        Path::new(&input_path),
        Path::new(&output_path),
        sample_rate,
        mixer_mode,
    )?;

    Ok(format!(
        "Successfully exported WAV to {output_path} (sample rate: {sample_rate} Hz, mixer: {})\n",
        mixer_mode.cli_name()
    ))
}

pub fn export_wav_file(
    input_path: &Path,
    output_path: &Path,
    sample_rate: u32,
) -> Result<(), DumpError> {
    export_wav_file_with_mixer(
        input_path,
        output_path,
        sample_rate,
        PlaybackMixerMode::default(),
    )
}

pub fn export_wav_file_with_mixer(
    input_path: &Path,
    output_path: &Path,
    sample_rate: u32,
    mixer_mode: PlaybackMixerMode,
) -> Result<(), DumpError> {
    let path_val = rustytracker_core::validation::validate_export_path(output_path, "wav");
    if !path_val.is_valid() {
        return Err(DumpError::ValidationError(path_val.errors.join("; ")));
    }
    let (module, _format) = load_module_from_file(input_path)?;
    let mut playback =
        PlaybackState::start_with_settings(&module, PlaybackSettings::with_mixer_mode(mixer_mode))?;
    let wav_bytes = playback.render_to_wav(&module, sample_rate)?;
    std::fs::write(output_path, wav_bytes)?;
    Ok(())
}

fn parse_requested_rows(rows: String) -> Result<usize, DumpError> {
    let requested_rows = rows
        .parse::<usize>()
        .map_err(|_| DumpError::InvalidRowCount(rows.clone()))?;

    validate_requested_rows(requested_rows, rows)
}

fn parse_export_sample_rate(sample_rate: String) -> Result<u32, DumpError> {
    let parsed = sample_rate
        .parse::<u32>()
        .map_err(|_| DumpError::InvalidSampleRate(sample_rate.clone()))?;

    if parsed < EXPORT_WAV_MIN_SAMPLE_RATE {
        return Err(DumpError::InvalidSampleRate(sample_rate));
    }

    Ok(parsed)
}

fn parse_export_mixer_mode(mixer_mode: String) -> Result<PlaybackMixerMode, DumpError> {
    PlaybackMixerMode::from_name(&mixer_mode)
        .ok_or_else(|| DumpError::InvalidMixerMode(mixer_mode.clone()))
}

fn validate_requested_rows(requested_rows: usize, source: String) -> Result<usize, DumpError> {
    if requested_rows < PLAY_STATE_MIN_ROWS {
        return Err(DumpError::InvalidRowCount(source));
    }

    Ok(requested_rows)
}

fn module_dump(module: &Module, format: &'static str) -> ModuleDump {
    ModuleDump {
        schema_version: DUMP_SCHEMA_VERSION,
        format,
        header: HeaderDump {
            title: module.header.title.as_str().to_owned(),
            channel_count: module.header.channel_count,
            frequency_table: frequency_table_name(module.header.frequency_table),
            bpm: module.header.bpm,
            tick_speed: module.header.tick_speed,
            main_volume: module.header.main_volume,
            restart_position: module.header.restart_position,
        },
        orders: module.orders.clone(),
        patterns: module
            .patterns
            .iter()
            .enumerate()
            .map(pattern_dump)
            .collect(),
        instruments: module
            .instruments
            .iter()
            .enumerate()
            .map(|(index, instrument)| InstrumentDump {
                index,
                name: instrument.name.as_str().to_owned(),
                sample_slots: instrument.sample_slots.clone(),
                note_sample_map_checksum: option_usize_checksum(&instrument.note_sample_map),
                volume_envelope: envelope_dump(&instrument.volume_envelope),
                panning_envelope: envelope_dump(&instrument.panning_envelope),
                vibrato: VibratoDump {
                    waveform: instrument.vibrato.waveform,
                    sweep: instrument.vibrato.sweep,
                    depth: instrument.vibrato.depth,
                    rate: instrument.vibrato.rate,
                },
                volume_fadeout: instrument.volume_fadeout,
            })
            .collect(),
        samples: module.samples.iter().enumerate().map(sample_dump).collect(),
    }
}

fn play_state_dump(
    module: &Module,
    use_pal_clock: bool,
    requested_rows: usize,
) -> Result<PlayStateDump, DumpError> {
    let mut playback = PlaybackState::start_with_config(module, use_pal_clock)?;
    let timing = playback.clock().timing();
    let mut rows = Vec::with_capacity(requested_rows);
    let mut completed = false;

    for _ in 0..requested_rows {
        rows.push(play_state_row_dump(
            &playback.row_state(module)?,
            playback.clock().tick(),
            playback.channels(),
        ));

        if !advance_to_next_row(&mut playback, module)? {
            completed = true;
            break;
        }
    }

    Ok(PlayStateDump {
        schema_version: PLAY_STATE_SCHEMA_VERSION,
        format: PLAY_STATE_FORMAT,
        requested_rows,
        completed,
        timing: PlayStateTimingDump {
            bpm: timing.bpm(),
            ticks_per_row: timing.ticks_per_row(),
            tick_duration_nanos: timing.tick_duration_nanos(),
            row_duration_nanos: timing.row_duration_nanos(),
        },
        rows,
    })
}

fn advance_to_next_row(playback: &mut PlaybackState, module: &Module) -> Result<bool, DumpError> {
    loop {
        match playback.advance_tick(module)? {
            TickAdvance::SameRow => {}
            TickAdvance::NextRow | TickAdvance::NextOrder => return Ok(true),
            TickAdvance::SongEnd => return Ok(false),
        }
    }
}

fn play_state_row_dump(
    row_state: &PlaybackRowState,
    tick: u16,
    playback_channels: &[PlaybackChannelState],
) -> PlayStateRowDump {
    PlayStateRowDump {
        order_index: row_state.position.order_index,
        pattern_index: row_state.position.pattern_index,
        row: row_state.position.row,
        tick,
        channels: row_state
            .channels
            .iter()
            .map(|channel| PlayStateChannelDump {
                channel: channel.channel,
                note: channel.cell.note.raw(),
                instrument: channel.cell.instrument,
                non_empty: !cell_is_empty(&channel.cell),
                effects: channel
                    .cell
                    .effects
                    .iter()
                    .enumerate()
                    .map(|(slot, effect)| PlayStateEffectDump {
                        slot,
                        effect: effect.effect,
                        operand: effect.operand,
                    })
                    .collect(),
                state: play_state_channel_state_dump(
                    playback_channels
                        .get(usize::from(channel.channel))
                        .expect("playback state channels are initialized from row channels"),
                ),
            })
            .collect(),
    }
}

fn play_state_channel_state_dump(channel: &PlaybackChannelState) -> PlayStateChannelStateDump {
    PlayStateChannelStateDump {
        active: channel.active,
        note: channel.note.raw(),
        instrument: channel.instrument,
        instrument_index: channel.instrument_index,
        sample_index: channel.sample_index,
        sample_frame: channel.sample_frame,
        volume: channel.volume,
        panning: channel.panning,
    }
}

fn cell_is_empty(cell: &PatternCell) -> bool {
    cell.note.raw() == rustytracker_core::EMPTY_NOTE_VALUE
        && cell.instrument == DEFAULT_INSTRUMENT_NUMBER
        && cell
            .effects
            .iter()
            .all(|effect| *effect == EffectCommand::default())
}

fn pattern_dump((index, pattern): (usize, &Pattern)) -> PatternDump {
    let mut non_empty_cells = 0;
    let mut checksum = FNV_OFFSET;

    for row in 0..pattern.rows() {
        for channel in 0..pattern.channels() {
            let cell = pattern
                .cell(channel, row)
                .expect("dump walks cells inside pattern bounds");

            if !cell_is_empty(cell) {
                non_empty_cells += 1;
            }

            checksum = fnv_byte(checksum, cell.note.raw());
            checksum = fnv_byte(checksum, cell.instrument);
            for effect in &cell.effects {
                checksum = fnv_byte(checksum, effect.effect);
                checksum = fnv_byte(checksum, effect.operand);
            }
        }
    }

    PatternDump {
        index,
        rows: pattern.rows(),
        channels: pattern.channels(),
        effect_slots: pattern.effect_slots(),
        non_empty_cells,
        expanded_cell_checksum: checksum,
    }
}

fn envelope_dump(envelope: &Envelope) -> EnvelopeDump {
    EnvelopeDump {
        point_count: envelope.point_count,
        sustain_point: envelope.sustain_point,
        loop_start_point: envelope.loop_start_point,
        loop_end_point: envelope.loop_end_point,
        flags: envelope.flags,
        points: envelope
            .points
            .iter()
            .map(|point| EnvelopePointDump {
                frame: point.frame,
                value: point.value,
            })
            .collect(),
    }
}

fn sample_dump((index, sample): (usize, &Sample)) -> SampleDump {
    SampleDump {
        index,
        name: sample.name.as_str().to_owned(),
        length: sample.length,
        loop_start: sample.loop_start,
        loop_length: sample.loop_length,
        loop_kind: sample_loop_kind_name(sample.loop_kind),
        volume: sample.volume,
        panning: sample.panning,
        flags: sample.flags,
        volume_fadeout: sample.volume_fadeout,
        sample_type: sample.sample_type,
        finetune: sample.finetune,
        relative_note: sample.relative_note,
        data: sample_data_dump(&sample.data),
    }
}

fn sample_data_dump(data: &SampleData) -> SampleDataDump {
    match data {
        SampleData::Empty => SampleDataDump {
            kind: SAMPLE_DATA_EMPTY,
            frames: data.frame_count(),
            checksum: FNV_OFFSET,
            prefix_i8: Vec::new(),
            prefix_i16: Vec::new(),
        },
        SampleData::Pcm8(values) => SampleDataDump {
            kind: SAMPLE_DATA_PCM8,
            frames: values.len(),
            checksum: checksum_i8(values),
            prefix_i8: values.iter().take(SAMPLE_PREFIX_FRAMES).copied().collect(),
            prefix_i16: Vec::new(),
        },
        SampleData::Pcm16(values) => SampleDataDump {
            kind: SAMPLE_DATA_PCM16,
            frames: values.len(),
            checksum: checksum_i16(values),
            prefix_i8: Vec::new(),
            prefix_i16: values.iter().take(SAMPLE_PREFIX_FRAMES).copied().collect(),
        },
    }
}

fn option_usize_checksum(values: &[Option<usize>]) -> u64 {
    let mut checksum = FNV_OFFSET;

    for value in values {
        match value {
            Some(value) => {
                checksum = fnv_byte(checksum, OPTION_USIZE_CHECKSUM_SOME_TAG);
                for byte in (*value as u64).to_le_bytes() {
                    checksum = fnv_byte(checksum, byte);
                }
            }
            None => {
                checksum = fnv_byte(checksum, OPTION_USIZE_CHECKSUM_NONE_TAG);
            }
        }
    }

    checksum
}

fn checksum_i8(values: &[i8]) -> u64 {
    values.iter().fold(FNV_OFFSET, |checksum, value| {
        fnv_byte(checksum, *value as u8)
    })
}

fn checksum_i16(values: &[i16]) -> u64 {
    let mut checksum = FNV_OFFSET;

    for value in values {
        for byte in value.to_le_bytes() {
            checksum = fnv_byte(checksum, byte);
        }
    }

    checksum
}

fn fnv_byte(checksum: u64, byte: u8) -> u64 {
    (checksum ^ byte as u64).wrapping_mul(FNV_PRIME)
}

fn frequency_table_name(frequency_table: FrequencyTable) -> &'static str {
    match frequency_table {
        FrequencyTable::Amiga => FREQUENCY_TABLE_AMIGA,
        FrequencyTable::Linear => FREQUENCY_TABLE_LINEAR,
    }
}

fn sample_loop_kind_name(loop_kind: SampleLoopKind) -> &'static str {
    match loop_kind {
        SampleLoopKind::None => SAMPLE_LOOP_NONE,
        SampleLoopKind::Forward => SAMPLE_LOOP_FORWARD,
        SampleLoopKind::PingPong => SAMPLE_LOOP_PING_PONG,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::Path;

    #[test]
    fn test_export_wav_path_rejections() {
        let input_path = Path::new("test_resources/test.xm");
        let output_mismatched = Path::new("output.xm");
        let result = export_wav_file_with_mixer(
            input_path,
            output_mismatched,
            44100,
            PlaybackMixerMode::default(),
        );
        assert!(result.is_err());
        let err_msg = format!("{}", result.unwrap_err());
        assert!(err_msg.contains("validation error"));
        assert!(err_msg.contains("mismatched extension"));

        let output_no_ext = Path::new("output");
        let result = export_wav_file_with_mixer(
            input_path,
            output_no_ext,
            44100,
            PlaybackMixerMode::default(),
        );
        assert!(result.is_err());
        let err_msg = format!("{}", result.unwrap_err());
        assert!(err_msg.contains("validation error"));
        assert!(err_msg.contains("missing a file extension"));
    }
}
