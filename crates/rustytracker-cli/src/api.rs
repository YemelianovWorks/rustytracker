use std::io::Read;
use std::process::{Command, Stdio};
use std::time::{SystemTime, UNIX_EPOCH};

use base64::{engine::general_purpose::STANDARD, Engine as _};
use rustytracker_core::{
    EffectCommand, Module, ModuleTitle, Note, Pattern, Sample, SampleData, SampleLoopKind,
    SampleName, DEFAULT_SONG_CHANNELS,
};
use rustytracker_edit::ModuleEditor;
use rustytracker_play::{validate_wav_render, PlaybackMixerMode, PlaybackSettings, PlaybackState};
use rustytracker_xm::parse_xm_module;
use rustytracker_xm::{describe_xm_losses, write_xm_module};
use rustytracker_xm::{XM_HEADER_SIGNATURE, XM_HEADER_SIGNATURE_LENGTH};
use serde::{Deserialize, Serialize};
use serde_json::json;

use crate::{dump_module_to_json, play_state_module_to_json};
use rustytracker_mod::parse_mod_module;
use rustytracker_mod::{count_unsupported_mod_cells, write_mod_module, MOD_31_INSTRUMENT_COUNT};

const API_PROTOCOL_VERSION: u16 = 1;
const API_DEFAULT_SAMPLE_RATE: u32 = 44_100;
const API_DEFAULT_RENDER_SECONDS: u64 = 5;
const API_INLINE_WAV_LIMIT: u64 = 8 * 1024 * 1024;

#[derive(Debug, Serialize)]
pub struct ApiResponse {
    schema_version: u16,
    ok: bool,
    id: Option<String>,
    method: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    result: Option<serde_json::Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<ApiError>,
}

#[derive(Debug, Serialize)]
pub struct ApiError {
    code: String,
    message: String,
}

#[derive(Debug, Serialize, Deserialize, Clone, Copy)]
#[serde(rename_all = "snake_case")]
pub enum ApiMethod {
    #[serde(rename = "ping")]
    Ping,
    #[serde(rename = "module.new")]
    ModuleNew,
    #[serde(rename = "module.load")]
    ModuleLoad,
    #[serde(rename = "module.dump")]
    ModuleDump,
    #[serde(rename = "module.play_state")]
    ModulePlayState,
    #[serde(rename = "module.render_wav")]
    ModuleRenderWav,
    #[serde(rename = "module.launch_ui")]
    ModuleLaunchUi,
    #[serde(rename = "module.write")]
    ModuleWrite,
    #[serde(rename = "module.apply_patch")]
    ModuleApplyPatch,
    #[serde(rename = "module.write_xm")]
    ModuleWriteXm,
    #[serde(rename = "module.write_mod")]
    ModuleWriteMod,
    #[serde(rename = "api.methods")]
    ApiMethods,
}

impl ApiMethod {
    fn as_str(&self) -> &'static str {
        match self {
            Self::Ping => "ping",
            Self::ModuleNew => "module.new",
            Self::ModuleLoad => "module.load",
            Self::ModuleDump => "module.dump",
            Self::ModulePlayState => "module.play_state",
            Self::ModuleRenderWav => "module.render_wav",
            Self::ModuleLaunchUi => "module.launch_ui",
            Self::ModuleWrite => "module.write",
            Self::ModuleApplyPatch => "module.apply_patch",
            Self::ModuleWriteXm => "module.write_xm",
            Self::ModuleWriteMod => "module.write_mod",
            Self::ApiMethods => "api.methods",
        }
    }

    fn requires_module(&self) -> bool {
        !matches!(self, Self::Ping | Self::ApiMethods | Self::ModuleNew)
    }
}

#[derive(Debug, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ApiRequest {
    pub id: Option<String>,
    pub method: ApiMethod,
    #[serde(default)]
    pub params: ApiParams,
}

#[derive(Debug, Serialize, Deserialize)]
#[serde(default, deny_unknown_fields)]
#[derive(Default)]
pub struct ApiParams {
    pub module_path: Option<String>,
    pub module_bytes_b64: Option<String>,
    pub module_format_hint: Option<String>,
    pub module_title: Option<String>,
    pub module_channel_count: Option<u16>,
    pub rows: Option<usize>,
    pub sample_rate: Option<u32>,
    #[serde(default)]
    pub duration_ms: Option<u64>,
    #[serde(default)]
    pub max_frames: Option<u64>,
    pub mixer: Option<String>,
    #[serde(default)]
    pub ui_binary: Option<String>,
    #[serde(default)]
    pub output_format: Option<String>,
    #[serde(default)]
    pub output_path: Option<String>,
    #[serde(default)]
    pub include_wav: Option<bool>,
    #[serde(default)]
    pub patch: Vec<ApiPatch>,
}

#[derive(Debug, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
pub enum ApiPatch {
    InsertTrack {
        index: u16,
    },
    DeleteTrack {
        index: u16,
    },
    CreateInstrument {
        index: Option<usize>,
        name: Option<String>,
        default_sample_index: Option<usize>,
    },
    DeleteInstrument {
        index: usize,
    },
    RenameInstrument {
        index: usize,
        name: String,
    },
    CreatePattern {
        rows: Option<u16>,
    },
    DeletePattern {
        index: usize,
    },
    CreateSample {
        index: Option<usize>,
        sample: ApiSamplePatch,
    },
    AttachSample {
        instrument: usize,
        slot: usize,
        sample: usize,
    },
    DeleteSample {
        index: usize,
    },
    RenameSample {
        index: usize,
        name: String,
    },
    SetNote {
        pattern: usize,
        channel: u16,
        row: u16,
        note: u8,
    },
    SetInstrument {
        pattern: usize,
        channel: u16,
        row: u16,
        instrument: u8,
    },
    SetEffect {
        pattern: usize,
        channel: u16,
        row: u16,
        slot: u8,
        effect: u8,
        operand: u8,
    },
    ClearCell {
        pattern: usize,
        channel: u16,
        row: u16,
    },
    InsertOrder {
        index: usize,
    },
    DeleteOrder {
        index: usize,
    },
    SetOrderPattern {
        index: usize,
        pattern: u8,
    },
    MoveOrder {
        from_index: usize,
        to_index: usize,
    },
    TransposeSelection {
        pattern: usize,
        start_channel: u16,
        end_channel: u16,
        start_row: u16,
        end_row: u16,
        semitones: i8,
    },
    ClearSelection {
        pattern: usize,
        start_channel: u16,
        end_channel: u16,
        start_row: u16,
        end_row: u16,
        clear_notes: bool,
        clear_instruments: bool,
        clear_effects: bool,
    },
    InsertRow {
        pattern: usize,
        row: u16,
    },
    DeleteRow {
        pattern: usize,
        row: u16,
    },
}

#[derive(Debug, Serialize, Deserialize)]
#[serde(default, deny_unknown_fields)]
#[derive(Default)]
pub struct ApiSamplePatch {
    pub name: Option<String>,
    pub length: Option<u32>,
    pub loop_start: Option<u32>,
    pub loop_length: Option<u32>,
    pub loop_kind: Option<String>,
    pub volume: Option<u8>,
    pub panning: Option<u8>,
    pub flags: Option<u8>,
    pub volume_fadeout: Option<u16>,
    pub sample_type: Option<u8>,
    pub finetune: Option<i8>,
    pub relative_note: Option<i8>,
    pub data: Option<ApiSampleDataPatch>,
}

#[derive(Debug, Serialize, Deserialize)]
#[serde(default, deny_unknown_fields)]
#[derive(Default)]
pub struct ApiSampleDataPatch {
    pub kind: Option<String>,
    pub data_b64: Option<String>,
}

#[derive(Debug, Clone, Copy)]
enum OutputFormat {
    Xm,
    Mod,
}

impl OutputFormat {
    fn as_str(&self) -> &'static str {
        match self {
            Self::Xm => "xm",
            Self::Mod => "mod",
        }
    }
}

impl std::str::FromStr for OutputFormat {
    type Err = String;

    fn from_str(value: &str) -> Result<Self, Self::Err> {
        match value.to_ascii_lowercase().as_str() {
            "xm" => Ok(Self::Xm),
            "mod" => Ok(Self::Mod),
            _ => Err(format!("unsupported output format: {value}")),
        }
    }
}

#[derive(Debug)]
enum ApiStatus {
    Ok(serde_json::Value),
    Err(ApiError),
}

impl ApiResponse {
    fn ok(id: Option<String>, method: &str, result: serde_json::Value) -> Self {
        Self {
            schema_version: API_PROTOCOL_VERSION,
            ok: true,
            id,
            method: method.to_string(),
            result: Some(result),
            error: None,
        }
    }

    fn err(id: Option<String>, method: &str, code: &str, message: String) -> Self {
        Self {
            schema_version: API_PROTOCOL_VERSION,
            ok: false,
            id,
            method: method.to_string(),
            result: None,
            error: Some(ApiError {
                code: code.to_string(),
                message,
            }),
        }
    }
}

pub fn api_request_to_json(request_json: &str) -> String {
    let response = match serde_json::from_str::<ApiRequest>(request_json) {
        Ok(request) => handle_api_request(request),
        Err(error) => ApiResponse::err(None, "parse", "invalid_request", error.to_string()),
    };

    let mut output = serde_json::to_string_pretty(&response)
        .unwrap_or_else(|_| "{\"ok\":false,\"error\":\"serialization_error\"}".to_string());
    if !output.ends_with('\n') {
        output.push('\n');
    }

    output
}

pub fn api_request_to_json_file(path: &str) -> std::io::Result<String> {
    let request_json = std::fs::read_to_string(path)?;
    Ok(api_request_to_json(&request_json))
}

pub fn api_request_from_stdin() -> std::io::Result<String> {
    let mut input = String::new();
    std::io::stdin().read_to_string(&mut input)?;
    Ok(api_request_to_json(&input))
}

fn handle_api_request(request: ApiRequest) -> ApiResponse {
    let method = request.method;

    if !method.requires_module() {
        return match method {
            ApiMethod::ModuleNew => handle_new_module_request(request.id, &request.params),
            ApiMethod::Ping => ApiResponse::ok(request.id, method.as_str(), json!({"status":"ok"})),
            ApiMethod::ApiMethods => {
                ApiResponse::ok(request.id, method.as_str(), api_methods_payload())
            }
            _ => ApiResponse::err(
                request.id,
                method.as_str(),
                "invalid_request",
                "unknown non-module method".to_string(),
            ),
        };
    }

    let (module, source_format) = match load_module_from_params(&request.params) {
        Ok(value) => value,
        Err(error) => {
            return ApiResponse::err(request.id, method.as_str(), "module_load_failed", error.1)
        }
    };

    let method_label = method.as_str();
    let result = match dispatch_method(method, &request.params, module, source_format) {
        Ok(value) => ApiStatus::Ok(value),
        Err(error) => ApiStatus::Err(ApiError {
            code: error.0,
            message: error.1,
        }),
    };

    match result {
        ApiStatus::Ok(value) => ApiResponse::ok(request.id, method_label, value),
        ApiStatus::Err(error) => {
            ApiResponse::err(request.id, method_label, &error.code, error.message)
        }
    }
}

fn handle_new_module_request(id: Option<String>, params: &ApiParams) -> ApiResponse {
    let mut module = match Module::empty_with_channels(
        params.module_channel_count.unwrap_or(DEFAULT_SONG_CHANNELS),
    ) {
        Ok(module) => module,
        Err(error) => {
            return ApiResponse::err(
                id,
                "module.new",
                "module_new_failed",
                format!("invalid module initialization: {error:?}"),
            )
        }
    };

    if let Some(title) = params.module_title.as_deref() {
        module.header.title = ModuleTitle::new(title);
    }

    if let Err(error) = normalize_new_module_patterns(&mut module) {
        return ApiResponse::err(id, "module.new", "module_new_failed", error);
    }

    let output_format = match parse_output_format(params.output_format.as_deref(), Some("xm")) {
        Ok(format) => format,
        Err(error) => {
            return ApiResponse::err(id, "module.new", &error.0, error.1);
        }
    };
    module.header.is_mod = matches!(output_format, OutputFormat::Mod);

    let mut editor = ModuleEditor::without_history(module);
    if let Err(error) = apply_patch_batch(&mut editor, &params.patch, output_format) {
        return ApiResponse::err(id, "module.new", &error.0, error.1);
    }
    module = editor.into_module();
    let (bytes, dump, conversion) = match serialize_and_reload(&module, output_format) {
        Ok(value) => value,
        Err(error) => return ApiResponse::err(id, "module.new", &error.0, error.1),
    };
    let losses = match describe_losses(&module, &bytes, output_format) {
        Ok(losses) => losses,
        Err(error) => return ApiResponse::err(id, "module.new", &error.0, error.1),
    };

    ApiResponse::ok(
        id,
        "module.new",
        json!({
            "format": output_format.as_str(),
            "module_bytes_b64": STANDARD.encode(&bytes),
            "module": dump,
            "losses": losses,
            "conversion": conversion,
        }),
    )
}

fn normalize_new_module_patterns(module: &mut Module) -> Result<(), String> {
    let channel_count = module.header.channel_count;
    for pattern in &mut module.patterns {
        if pattern.channels() == channel_count {
            continue;
        }

        let rows = pattern.rows();
        let effect_slots = pattern.effect_slots();
        let mut resized = Pattern::new(rows, channel_count, effect_slots);
        let copy_channels = pattern.channels().min(channel_count);

        for row in 0..rows {
            for channel in 0..copy_channels {
                let source = pattern
                    .cell(channel, row)
                    .map_err(|error| format!("invalid default pattern state: {error:?}"))?;
                resized
                    .set_cell(channel, row, source.clone())
                    .map_err(|error| format!("invalid default pattern state: {error:?}"))?;
            }
        }

        *pattern = resized;
    }

    Ok(())
}

fn dispatch_method(
    method: ApiMethod,
    params: &ApiParams,
    mut module: Module,
    source_format: &'static str,
) -> Result<serde_json::Value, (String, String)> {
    match method {
        ApiMethod::ModuleLoad | ApiMethod::ModuleDump => {
            let dump = parse_module_dump(&module, source_format)?;
            Ok(json!({"format": source_format, "module": dump}))
        }
        ApiMethod::ModulePlayState => {
            let rows = params.rows.ok_or((
                "invalid_request".to_string(),
                "rows is required for module.play_state".to_string(),
            ))?;
            let json = play_state_module_to_json(&module, source_format, rows)
                .map_err(|error| ("play_state_failed".to_string(), error.to_string()))?;
            let value: serde_json::Value = serde_json::from_str(&json).map_err(|error| {
                (
                    "serialization_failed".to_string(),
                    format!("play-state dump deserialization failed: {error}"),
                )
            })?;
            Ok(value)
        }
        ApiMethod::ModuleRenderWav => {
            let sample_rate = params.sample_rate.unwrap_or(API_DEFAULT_SAMPLE_RATE);
            let mixer_mode = params
                .mixer
                .as_deref()
                .map(PlaybackMixerMode::from_name)
                .unwrap_or(Some(PlaybackMixerMode::default()))
                .ok_or((
                    "invalid_request".to_string(),
                    "invalid mixer mode".to_string(),
                ))?;
            let mut playback = PlaybackState::start_with_settings(
                &module,
                PlaybackSettings::with_mixer_mode(mixer_mode),
            )
            .map_err(|error| {
                (
                    "playback_failed".to_string(),
                    format!("failed to initialize playback: {error:?}"),
                )
            })?;
            let max_frames = render_max_frames(params.max_frames, params.duration_ms, sample_rate)?;
            let include_wav = params.include_wav.unwrap_or(true);
            if !include_wav && params.output_path.is_none() {
                return Err((
                    "invalid_request".into(),
                    "include_wav:false requires output_path".into(),
                ));
            }
            if include_wav
                && validate_wav_render(sample_rate, max_frames)
                    .map_err(|e| ("invalid_request".into(), format!("{e:?}")))?
                    > API_INLINE_WAV_LIMIT
            {
                return Err(("invalid_request".into(), "inline WAV exceeds 8 MiB; use explicit bounds, output_path and include_wav:false".into()));
            }
            validate_output_path(params.output_path.as_deref(), "wav")?;
            let mut result = json!({
                "format": source_format, "sample_rate":sample_rate,
                "mixer":mixer_mode.cli_name(), "frame_limit":max_frames,
                "source_format":source_format, "wav_bytes_b64":serde_json::Value::Null,
            });
            let render_error = |e| {
                (
                    "playback_failed".to_string(),
                    format!("failed to render WAV: {e:?}"),
                )
            };
            if include_wav {
                let wav = playback
                    .render_to_wav_bounded(&module, sample_rate, max_frames)
                    .map_err(render_error)?;
                if let Some(path) = &params.output_path {
                    std::fs::write(path, &wav)
                        .map_err(|e| ("render_failed".into(), format!("{e}")))?;
                    result["output_path"] = json!(path);
                }
                result["wav_bytes_b64"] = json!(STANDARD.encode(&wav));
            } else if let Some(path) = &params.output_path {
                let file = std::fs::File::create(path)
                    .map_err(|e| ("render_failed".into(), format!("{e}")))?;
                let mut writer = std::io::BufWriter::new(file);
                playback
                    .render_wav_to(&module, sample_rate, max_frames, &mut writer)
                    .map_err(render_error)?;
                result["output_path"] = json!(path);
            }

            Ok(result)
        }
        ApiMethod::ModuleLaunchUi => {
            let output_format =
                parse_output_format(params.output_format.as_deref(), Some(source_format))?;
            validate_output_path(params.output_path.as_deref(), output_format.as_str())?;
            let output_path = params
                .output_path
                .clone()
                .unwrap_or_else(|| make_temp_module_path(".tracker_api", output_format.as_str()));
            let bytes = write_module_bytes(&module, output_format).map_err(|error| {
                (
                    "module_write_failed".to_string(),
                    format!("failed writing {}: {}", output_format.as_str(), error.1,),
                )
            })?;

            let losses = describe_losses(&module, &bytes, output_format)?;

            std::fs::write(&output_path, &bytes).map_err(|error| {
                (
                    "module_write_failed".to_string(),
                    format!("failed to write module file '{output_path}': {error}"),
                )
            })?;

            let launch_command = params
                .ui_binary
                .clone()
                .unwrap_or_else(|| "rustytracker-ui".to_string());
            let child = Command::new(&launch_command)
                .arg(&output_path)
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::from(
                    std::fs::File::create(format!("{output_path}.ui.log")).map_err(|e| {
                        (
                            "ui_launch_failed".into(),
                            format!("cannot create UI log: {e}"),
                        )
                    })?,
                ))
                .spawn()
                .map_err(|error| {
                    (
                        "ui_launch_failed".to_string(),
                        format!("failed to launch '{launch_command}' for '{output_path}': {error}"),
                    )
                })?;

            let pid = child.id();

            Ok(json!({
                "format": output_format.as_str(),
                "mode": "headed",
                "ui_binary": launch_command,
                "losses": losses,
                "module_path": output_path,
                "pid": pid,
                "log_path":format!("{output_path}.ui.log"),
            }))
        }
        ApiMethod::ModuleWrite => {
            let output_format =
                parse_output_format(params.output_format.as_deref(), Some(source_format))?;
            write_response(&module, output_format)
        }
        ApiMethod::ModuleApplyPatch => {
            let output_format =
                parse_output_format(params.output_format.as_deref(), Some(source_format))?;
            let mut editor = ModuleEditor::without_history(module);
            apply_patch_batch(&mut editor, &params.patch, output_format)?;
            module = editor.into_module();
            let (bytes, dump, conversion) = serialize_and_reload(&module, output_format)?;
            Ok(json!({
                "format": output_format.as_str(), "patch_count": params.patch.len(),
                "losses": describe_losses(&module, &bytes, output_format)?,
                "module_bytes_b64": STANDARD.encode(bytes), "module": dump,
                "conversion": conversion,
            }))
        }

        ApiMethod::ModuleWriteXm => write_response(&module, OutputFormat::Xm),
        ApiMethod::ModuleWriteMod => write_response(&module, OutputFormat::Mod),
        ApiMethod::ModuleNew => unreachable!("module.new is handled before module loading"),
        ApiMethod::ApiMethods => unreachable!("api.methods is handled before module loading"),
        ApiMethod::Ping => unreachable!("ping is handled earlier"),
    }
}

fn apply_patch_batch(
    editor: &mut ModuleEditor,
    patches: &[ApiPatch],
    format: OutputFormat,
) -> Result<(), (String, String)> {
    let mut created = Vec::<usize>::new();
    for patch in patches {
        match patch {
            ApiPatch::CreateSample { index, .. } => {
                let index = index.unwrap_or(editor.module().samples.len());
                for existing in &mut created {
                    if *existing >= index {
                        *existing += 1;
                    }
                }
                created.push(index);
            }
            ApiPatch::DeleteSample { index } => {
                created.retain(|existing| existing != index);
                for existing in &mut created {
                    if *existing > *index {
                        *existing -= 1;
                    }
                }
            }
            _ => {}
        }
        apply_patch(editor, patch)?;
    }
    let module = editor.module();
    for index in created {
        if module.samples[index] == Sample::default() {
            continue;
        }
        let attached =
            module
                .instruments
                .iter()
                .enumerate()
                .any(|(instrument_index, instrument)| {
                    instrument
                        .sample_slots
                        .iter()
                        .enumerate()
                        .any(|(slot, sample)| {
                            *sample == Some(index)
                                && match format {
                                    OutputFormat::Xm => true,
                                    OutputFormat::Mod => {
                                        instrument_index < MOD_31_INSTRUMENT_COUNT && slot == 0
                                    }
                                }
                        })
                });
        if !attached {
            return Err(("sample_not_persisted".into(), format!("sample {index} cannot be persisted as {}; add attach_sample with an instrument and supported slot", format.as_str())));
        }
    }
    Ok(())
}

fn write_response(
    module: &Module,
    format: OutputFormat,
) -> Result<serde_json::Value, (String, String)> {
    let (bytes, _, conversion) = serialize_and_reload(module, format)?;
    Ok(json!({
        "format": format.as_str(),
        "losses": describe_losses(module, &bytes, format)?,
        "module_bytes_b64": STANDARD.encode(bytes),
        "conversion": conversion,
    }))
}

/// What the file cannot store, a line for each kind of loss.
fn describe_losses(
    module: &Module,
    bytes: &[u8],
    format: OutputFormat,
) -> Result<Vec<String>, (String, String)> {
    match format {
        OutputFormat::Xm => describe_xm_losses(module, bytes)
            .map_err(|error| ("module_reload_failed".into(), format!("{error:?}"))),
        OutputFormat::Mod => {
            let cells = count_unsupported_mod_cells(module);
            let loss = format!("Notes or effects in {cells} cells that MOD does not have");
            Ok((cells > 0).then_some(loss).into_iter().collect())
        }
    }
}

fn serialize_and_reload(
    module: &Module,
    format: OutputFormat,
) -> Result<(Vec<u8>, serde_json::Value, serde_json::Value), (String, String)> {
    let bytes = write_module_bytes(module, format)?;
    let persisted = match format {
        OutputFormat::Xm => parse_xm_module(&bytes).map_err(|e| format!("{e:?}")),
        OutputFormat::Mod => parse_mod_module(&bytes).map_err(|e| format!("{e:?}")),
    }
    .map_err(|e| ("module_reload_failed".into(), e))?;
    let dump = parse_module_dump(&persisted, format.as_str())?;
    let before = semantic_dump(module, format.as_str())?;
    let after = semantic_dump(&persisted, format.as_str())?;
    let mut conversion = Vec::new();
    describe_changes("", &before, &after, &mut conversion);
    describe_cell_changes(module, &persisted, &mut conversion);
    if module.samples.len() != persisted.samples.len()
        || module.instruments.len() != persisted.instruments.len()
        || module
            .instruments
            .iter()
            .zip(&persisted.instruments)
            .any(|(a, b)| a.sample_slots != b.sample_slots)
    {
        conversion.push(json!({"kind":"normalization", "field":"pool_layout", "message":"sample indexes and placeholder pools normalized by the target format"}));
    }
    Ok((bytes, dump, json!(conversion)))
}

// Pattern dumps only hold checksums, so list changed cell values here. Equal
// changes share one entry to keep the report small.
fn describe_cell_changes(before: &Module, after: &Module, changes: &mut Vec<serde_json::Value>) {
    // (field, before, after) -> (count, first pattern, row, channel), with
    // values as (slot, value, operand).
    type Value = Option<(usize, u8, u8)>;
    type Change = (&'static str, Value, Value);
    let mut found = std::collections::BTreeMap::<Change, (usize, usize, u16, u16)>::new();
    let channels = before.header.channel_count.min(after.header.channel_count);
    for (index, (old, new)) in before.patterns.iter().zip(&after.patterns).enumerate() {
        for row in 0..old.rows().min(new.rows()) {
            for channel in 0..channels {
                let (Ok(a), Ok(b)) = (old.cell(channel, row), new.cell(channel, row)) else {
                    continue;
                };
                let mut record = |field, before: Value, after: Value| {
                    if before != after {
                        found
                            .entry((field, before, after))
                            .or_insert((0, index, row, channel))
                            .0 += 1;
                    }
                };
                let scalar = |value: u8| (value != 0).then_some((0, value, 0));
                record("note", scalar(a.note.raw()), scalar(b.note.raw()));
                record("instrument", scalar(a.instrument), scalar(b.instrument));

                // Moving an effect to another slot keeps it, so match by value,
                // then by command for effects whose operand was converted.
                let used = |cell: &rustytracker_core::PatternCell| -> Vec<(usize, u8, u8)> {
                    cell.effects
                        .iter()
                        .enumerate()
                        .filter(|(_, e)| **e != rustytracker_core::EffectCommand::default())
                        .map(|(slot, e)| (slot, e.effect, e.operand))
                        .collect()
                };
                let (mut lost, mut added) = (used(a), used(b));
                lost.retain(|x| {
                    let kept = added.iter().position(|y| (x.1, x.2) == (y.1, y.2));
                    kept.map(|index| added.remove(index)).is_none()
                });
                for x in lost {
                    let converted = added.iter().position(|y| x.1 == y.1);
                    record(
                        "effect",
                        Some(x),
                        converted.map(|index| added.remove(index)),
                    );
                }
                for y in added {
                    record("effect", None, Some(y));
                }
            }
        }
    }
    for ((field, old, new), (count, pattern, row, channel)) in found {
        let value = |value: Value| match value {
            None => serde_json::Value::Null,
            Some((slot, effect, operand)) if field == "effect" => {
                json!({"slot": slot, "effect": effect, "operand": operand})
            }
            Some((_, value, _)) => json!(value),
        };
        changes.push(json!({
            "kind": if new.is_none() { "omission" } else { "conversion" },
            "field": format!("cells.{field}"),
            "before": value(old),
            "after": value(new),
            "count": count,
            "first": {"pattern": pattern, "row": row, "channel": channel},
        }));
    }
}

// Compare meaningful state by instrument-local slots, independent of pool padding.
fn semantic_dump(module: &Module, format: &str) -> Result<serde_json::Value, (String, String)> {
    let mut dump = parse_module_dump(module, format)?;
    let sample_dump = dump.as_object_mut().unwrap().remove("samples").unwrap();
    let attached: std::collections::BTreeSet<_> = module
        .instruments
        .iter()
        .flat_map(|instrument| instrument.sample_slots.iter().flatten().copied())
        .collect();
    dump["unattached_samples"] = json!(module
        .samples
        .iter()
        .enumerate()
        .filter(|(index, sample)| !attached.contains(index) && **sample != Sample::default())
        .map(|(index, _)| sample_dump[index].clone())
        .collect::<Vec<_>>());
    let mut instruments = Vec::new();
    for (index, instrument) in module.instruments.iter().enumerate() {
        let mut value = dump["instruments"][index].clone();
        let object = value.as_object_mut().unwrap();
        object.remove("index");
        object.remove("sample_slots");
        object.remove("note_sample_map_checksum");
        let samples: Vec<_> = instrument
            .sample_slots
            .iter()
            .map(|slot| {
                slot.and_then(|i| module.samples.get(i))
                    .filter(|s| **s != Sample::default())
                    .map(|_sample| {
                        let i = slot.unwrap();
                        let mut sample_value = sample_dump[i].clone();
                        sample_value.as_object_mut().unwrap().remove("index");
                        sample_value
                    })
            })
            .collect();
        let meaningful = samples.iter().any(Option::is_some);
        if meaningful {
            object.insert(
                "note_sample_map".into(),
                json!(instrument
                    .note_sample_map
                    .iter()
                    .map(|s| s.and_then(|sample| instrument
                        .sample_slots
                        .iter()
                        .position(|slot| *slot == Some(sample))))
                    .collect::<Vec<_>>()),
            );
        }
        object.insert("samples".into(), json!(samples));
        instruments.push(value);
    }
    while let Some(value) = instruments.last() {
        let index = instruments.len() - 1;
        let instrument = &module.instruments[index];
        let mut metadata = instrument.clone();
        metadata.sample_slots.fill(None);
        metadata.note_sample_map.fill(None);
        if metadata != rustytracker_core::Instrument::empty_without_instrument_samples()
            || value["samples"]
                .as_array()
                .unwrap()
                .iter()
                .any(|s| !s.is_null())
        {
            break;
        }
        instruments.pop();
    }
    dump["instruments"] = json!(instruments);
    Ok(dump)
}

fn describe_changes(
    path: &str,
    before: &serde_json::Value,
    after: &serde_json::Value,
    changes: &mut Vec<serde_json::Value>,
) {
    if before == after {
        return;
    }
    if let (Some(a), Some(b)) = (before.as_object(), after.as_object()) {
        let keys: std::collections::BTreeSet<_> = a.keys().chain(b.keys()).collect();
        for key in keys {
            let next = if path.is_empty() {
                key.clone()
            } else {
                format!("{path}.{key}")
            };
            describe_changes(&next, &before[key], &after[key], changes);
        }
    } else if let (Some(a), Some(b)) = (before.as_array(), after.as_array()) {
        for index in 0..a.len().max(b.len()) {
            describe_changes(
                &format!("{path}[{index}]"),
                &before[index],
                &after[index],
                changes,
            );
        }
    } else {
        changes.push(json!({"kind": if after.is_null() { "omission" } else { "conversion" }, "field":path, "before":before, "after":after}));
    }
}

fn parse_module_dump(module: &Module, format: &str) -> Result<serde_json::Value, (String, String)> {
    let format = match format {
        "xm" => "xm",
        "mod" => "mod",
        _ => {
            return Err((
                "invalid_request".to_string(),
                "invalid module format".to_string(),
            ))
        }
    };

    let dump = dump_module_to_json(module, format)
        .map_err(|error| ("dump_failed".to_string(), error.to_string()))?;
    serde_json::from_str(&dump).map_err(|error| {
        (
            "serialization_failed".to_string(),
            format!("module dump deserialization failed: {error}"),
        )
    })
}

fn api_methods_payload() -> serde_json::Value {
    json!({
        "api_version": API_PROTOCOL_VERSION,
        "request_id_type":"string",
        "render_limits":{"default_seconds":API_DEFAULT_RENDER_SECONDS,"inline_wav_bytes":API_INLINE_WAV_LIMIT,"max_sample_rate":rustytracker_play::WAV_MAX_SAMPLE_RATE,"max_seconds":rustytracker_play::WAV_MAX_RENDER_SECONDS},
        "sample_loop_kinds":["none","forward","ping_pong"],
        "methods": [
            "ping",
            "module.new",
            "api.methods",
            "module.load",
            "module.dump",
            "module.play_state",
            "module.render_wav",
            "module.launch_ui",
            "module.apply_patch",
            "module.write",
            "module.write_xm",
            "module.write_mod",
        ],
        "formats": ["xm", "mod"],
        "sample_data_kinds": [
            crate::SAMPLE_DATA_EMPTY,
            crate::SAMPLE_DATA_PCM8,
            crate::SAMPLE_DATA_PCM16,
        ],
        "patch_ops": [
            "insert_track",
            "delete_track",
            "create_instrument",
            "delete_instrument",
            "rename_instrument",
            "create_pattern",
            "delete_pattern",
            "create_sample",
            "attach_sample",
            "delete_sample",
            "rename_sample",
            "set_note",
            "set_instrument",
            "set_effect",
            "clear_cell",
            "insert_order",
            "delete_order",
            "set_order_pattern",
            "move_order",
            "transpose_selection",
            "clear_selection",
            "insert_row",
            "delete_row",
        ],
        "mixer_modes": [
            "hifi",
            "rustysynth",
            "amiga",
            "protracker"
        ],
        "headless": [
            "module.new",
            "module.load",
            "module.dump",
            "module.play_state",
            "module.render_wav",
            "module.apply_patch",
            "module.write",
            "module.write_xm",
            "module.write_mod",
        ],
        "headed": ["module.launch_ui"],
    })
}

fn render_max_frames(
    explicit_max_frames: Option<u64>,
    duration_ms: Option<u64>,
    sample_rate: u32,
) -> Result<u64, (String, String)> {
    if explicit_max_frames.is_some() && duration_ms.is_some() {
        return Err((
            "invalid_request".into(),
            "choose max_frames or duration_ms".into(),
        ));
    }
    let frames = if let Some(frames) = explicit_max_frames {
        frames
    } else if let Some(ms) = duration_ms {
        ms.checked_mul(u64::from(sample_rate))
            .ok_or(("invalid_request".into(), "duration overflow".into()))?
            / 1000
    } else {
        u64::from(sample_rate)
            .checked_mul(API_DEFAULT_RENDER_SECONDS)
            .ok_or(("invalid_request".into(), "frame count overflow".into()))?
    };
    validate_wav_render(sample_rate, frames).map_err(|e| {
        (
            "invalid_request".into(),
            format!("invalid WAV bounds: {e:?}"),
        )
    })?;
    Ok(frames)
}

fn validate_output_path(path: Option<&str>, format: &str) -> Result<(), (String, String)> {
    if let Some(path) = path {
        if path.is_empty()
            || std::path::Path::new(path)
                .extension()
                .and_then(|e| e.to_str())
                .is_none_or(|e| !e.eq_ignore_ascii_case(format))
        {
            return Err((
                "invalid_request".into(),
                format!("output_path must have a .{format} extension"),
            ));
        }
    }
    Ok(())
}

fn make_temp_module_path(prefix: &str, extension: &str) -> String {
    let suffix = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|time| time.as_nanos())
        .unwrap_or_default();
    let file_name = format!("{prefix}_{suffix}.{extension}");
    std::env::temp_dir()
        .join(file_name)
        .to_string_lossy()
        .into_owned()
}

fn parse_output_format(
    requested: Option<&str>,
    source_format: Option<&str>,
) -> Result<OutputFormat, (String, String)> {
    if let Some(format) = requested {
        format
            .parse::<OutputFormat>()
            .map_err(|error| ("invalid_request".to_string(), error))
    } else if let Some(source_format) = source_format {
        source_format
            .parse::<OutputFormat>()
            .or(Ok(OutputFormat::Xm))
    } else {
        Ok(OutputFormat::Xm)
    }
}

fn write_module_bytes(module: &Module, format: OutputFormat) -> Result<Vec<u8>, (String, String)> {
    match format {
        OutputFormat::Xm => write_xm_module(module).map_err(|error| {
            (
                "module_write_failed".to_string(),
                format!("xm write failed: {error:?}"),
            )
        }),
        OutputFormat::Mod => write_mod_module(module).map_err(|error| {
            (
                "module_write_failed".to_string(),
                format!("mod write failed: {error:?}"),
            )
        }),
    }
}

fn apply_patch(editor: &mut ModuleEditor, patch: &ApiPatch) -> Result<(), (String, String)> {
    match patch {
        ApiPatch::InsertTrack { index } => editor.insert_track(*index).map(|_| ()),
        ApiPatch::DeleteTrack { index } => editor.delete_track(*index),
        ApiPatch::CreateInstrument {
            index,
            name,
            default_sample_index,
        } => editor
            .create_instrument(*index, name.clone(), *default_sample_index)
            .map(|_| ()),
        ApiPatch::DeleteInstrument { index } => editor.delete_instrument(*index),
        ApiPatch::RenameInstrument { index, name } => {
            editor.rename_instrument(*index, name.clone())
        }
        ApiPatch::CreatePattern { rows } => editor.create_pattern(*rows).map(|_| ()),
        ApiPatch::DeletePattern { index } => editor.delete_pattern(*index),
        ApiPatch::CreateSample { index, sample } => editor
            .create_sample(*index, parse_sample_patch(sample)?)
            .map(|_| ()),
        ApiPatch::AttachSample {
            instrument,
            slot,
            sample,
        } => editor.attach_sample(*instrument, *slot, *sample),
        ApiPatch::DeleteSample { index } => editor.delete_sample(*index),
        ApiPatch::RenameSample { index, name } => editor.rename_sample(*index, name.clone()),
        ApiPatch::SetNote {
            pattern,
            channel,
            row,
            note,
        } => editor.set_note(*pattern, *channel, *row, note_to_enum(*note)?),
        ApiPatch::SetInstrument {
            pattern,
            channel,
            row,
            instrument,
        } => editor.set_instrument(*pattern, *channel, *row, *instrument),
        ApiPatch::SetEffect {
            pattern,
            channel,
            row,
            slot,
            effect,
            operand,
        } => editor.set_effect(
            *pattern,
            *channel,
            *row,
            *slot,
            EffectCommand {
                effect: *effect,
                operand: *operand,
            },
        ),
        ApiPatch::ClearCell {
            pattern,
            channel,
            row,
        } => editor.clear_cell(*pattern, *channel, *row),
        ApiPatch::InsertOrder { index } => editor.insert_duplicate_order(*index),
        ApiPatch::DeleteOrder { index } => editor.delete_order(*index),
        ApiPatch::SetOrderPattern { index, pattern } => editor.set_order_pattern(*index, *pattern),
        ApiPatch::MoveOrder {
            from_index,
            to_index,
        } => editor.move_order(*from_index, *to_index),
        ApiPatch::TransposeSelection {
            pattern,
            start_channel,
            end_channel,
            start_row,
            end_row,
            semitones,
        } => editor.transpose_selection(
            *pattern,
            rustytracker_edit::Selection {
                start_channel: *start_channel,
                end_channel: *end_channel,
                start_row: *start_row,
                end_row: *end_row,
            },
            *semitones,
        ),
        ApiPatch::ClearSelection {
            pattern,
            start_channel,
            end_channel,
            start_row,
            end_row,
            clear_notes,
            clear_instruments,
            clear_effects,
        } => editor.clear_selection(
            *pattern,
            rustytracker_edit::Selection {
                start_channel: *start_channel,
                end_channel: *end_channel,
                start_row: *start_row,
                end_row: *end_row,
            },
            *clear_notes,
            *clear_instruments,
            *clear_effects,
        ),
        ApiPatch::InsertRow { pattern, row } => editor.insert_row(*pattern, *row),
        ApiPatch::DeleteRow { pattern, row } => editor.delete_row(*pattern, *row),
    }
    .map_err(|error| ("patch_failed".to_string(), format!("{error:?}")))
}

fn parse_sample_patch(sample: &ApiSamplePatch) -> Result<Sample, (String, String)> {
    let mut data = Sample::default();

    if let Some(name) = &sample.name {
        data.name = SampleName::new(name);
    }
    if let Some(value) = sample.length {
        data.length = value;
    }
    if let Some(value) = sample.loop_start {
        data.loop_start = value;
    }
    if let Some(value) = sample.loop_length {
        data.loop_length = value;
    }
    if let Some(value) = sample.volume {
        data.volume = value;
    }
    if let Some(value) = sample.panning {
        data.panning = value;
    }
    if let Some(value) = sample.flags {
        data.flags = value;
    }
    if let Some(value) = sample.volume_fadeout {
        data.volume_fadeout = value;
    }
    if let Some(value) = sample.sample_type {
        data.sample_type = value;
    }
    if let Some(value) = sample.finetune {
        data.finetune = value;
    }
    if let Some(value) = sample.relative_note {
        data.relative_note = value;
    }
    if let Some(value) = &sample.loop_kind {
        data.loop_kind = parse_sample_loop_kind(value.as_str())?;
    }
    if let Some(sample_data) = &sample.data {
        data.data = parse_sample_data(sample_data)?;
    }

    if data.length == 0 {
        data.length = data.data.frame_count() as u32;
    }

    Ok(data)
}

fn parse_sample_data(sample_data: &ApiSampleDataPatch) -> Result<SampleData, (String, String)> {
    let kind = sample_data
        .kind
        .as_deref()
        .unwrap_or("pcm8")
        .to_ascii_lowercase();
    match kind.as_str() {
        crate::SAMPLE_DATA_EMPTY => Ok(SampleData::default()),
        crate::SAMPLE_DATA_PCM8 | crate::SAMPLE_DATA_PCM16 => {
            let data_b64 = sample_data.data_b64.as_deref().ok_or_else(|| {
                (
                    "invalid_request".to_string(),
                    "sample.data_b64 is required for pcm8/pcm16".to_string(),
                )
            })?;

            if kind == crate::SAMPLE_DATA_PCM8 {
                parse_pcm8_frames(data_b64)
            } else {
                parse_pcm16_frames(data_b64)
            }
        }
        other => Err((
            "invalid_request".to_string(),
            format!("unsupported sample kind: {other}"),
        )),
    }
}

fn parse_pcm8_frames(data_b64: &str) -> Result<SampleData, (String, String)> {
    let bytes = STANDARD.decode(data_b64).map_err(|error| {
        (
            "invalid_request".to_string(),
            format!("failed to decode sample data_b64: {error}"),
        )
    })?;
    Ok(SampleData::pcm8(
        bytes.into_iter().map(|value| value as i8).collect(),
    ))
}

fn parse_pcm16_frames(data_b64: &str) -> Result<SampleData, (String, String)> {
    let bytes = STANDARD.decode(data_b64).map_err(|error| {
        (
            "invalid_request".to_string(),
            format!("failed to decode sample data_b64: {error}"),
        )
    })?;

    if bytes.len() % 2 != 0 {
        return Err((
            "invalid_request".to_string(),
            "pcm16 sample data must contain an even number of bytes".to_string(),
        ));
    }

    let values = bytes
        .as_chunks::<2>()
        .0
        .iter()
        .map(|chunk| i16::from_le_bytes(*chunk))
        .collect();
    Ok(SampleData::pcm16(values))
}

fn parse_sample_loop_kind(value: &str) -> Result<SampleLoopKind, (String, String)> {
    match value.to_ascii_lowercase().as_str() {
        "none" => Ok(SampleLoopKind::None),
        "forward" => Ok(SampleLoopKind::Forward),
        "ping_pong" | "ping-pong" | "pingpong" => Ok(SampleLoopKind::PingPong),
        _ => Err((
            "invalid_request".to_string(),
            format!("invalid loop_kind: {value}. expected one of none, forward, ping_pong"),
        )),
    }
}

fn note_to_enum(raw: u8) -> Result<Note, (String, String)> {
    match raw {
        0 => Ok(Note::Empty),
        1..=96 => Ok(Note::Key(raw)),
        121 => Ok(Note::Off),
        _ => Err((
            "invalid_request".to_string(),
            "note must be 0 (empty), 1..96, or 121 (note-off)".to_string(),
        )),
    }
}

fn load_module_from_params(params: &ApiParams) -> Result<(Module, &'static str), (String, String)> {
    let bytes = if let Some(path) = &params.module_path {
        std::fs::read(path).map_err(|error| {
            (
                "module_load_failed".to_string(),
                format!("failed reading module file: {error}"),
            )
        })?
    } else if let Some(base64) = &params.module_bytes_b64 {
        STANDARD.decode(base64).map_err(|error| {
            (
                "module_load_failed".to_string(),
                format!("failed to decode module_bytes_b64: {error}"),
            )
        })?
    } else {
        return Err((
            "module_load_failed".to_string(),
            "module_path or module_bytes_b64 is required".to_string(),
        ));
    };

    let format_hint = params
        .module_format_hint
        .as_ref()
        .map(|format| format.to_ascii_lowercase());

    let (module, format) = match format_hint.as_deref() {
        Some("xm") => parse_module_xm(&bytes)?,
        Some("mod") => parse_module_mod(&bytes)?,
        Some("s3m" | "it") => parse_module_import(&bytes)?,
        Some(other) => {
            return Err((
                "invalid_request".to_string(),
                format!("unsupported module_format_hint: {other}"),
            ))
        }
        None => {
            if bytes.len() >= XM_HEADER_SIGNATURE_LENGTH
                && &bytes[..XM_HEADER_SIGNATURE_LENGTH] == XM_HEADER_SIGNATURE
            {
                parse_module_xm(&bytes)?
            } else if rustytracker_import::import(&bytes).is_some() {
                parse_module_import(&bytes)?
            } else {
                parse_module_mod(&bytes).map_err(|(code, message)| {
                    (code, format!("no XM signature, so read as MOD: {message}"))
                })?
            }
        }
    };

    Ok((module, format))
}

fn parse_module_xm(bytes: &[u8]) -> Result<(Module, &'static str), (String, String)> {
    parse_xm_module(bytes)
        .map(|module| (module, "xm"))
        .map_err(|error| {
            (
                "module_load_failed".to_string(),
                format!("xm parse failed: {error:?}"),
            )
        })
}

/// Converted while reading, so it is an XM from here on.
fn parse_module_import(bytes: &[u8]) -> Result<(Module, &'static str), (String, String)> {
    rustytracker_import::import(bytes)
        .ok_or_else(|| {
            (
                "module_load_failed".to_string(),
                "neither an S3M nor an IT song".to_string(),
            )
        })?
        .map(|module| (module, "xm"))
        .map_err(|error| {
            (
                "module_load_failed".to_string(),
                format!("import failed: {error}"),
            )
        })
}

fn parse_module_mod(bytes: &[u8]) -> Result<(Module, &'static str), (String, String)> {
    parse_mod_module(bytes)
        .map(|module| (module, "mod"))
        .map_err(|error| {
            (
                "module_load_failed".to_string(),
                format!("mod parse failed: {error:?}"),
            )
        })
}
