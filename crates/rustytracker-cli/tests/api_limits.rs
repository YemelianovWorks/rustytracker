use base64::{engine::general_purpose::STANDARD, Engine as _};
use rustytracker_cli::run_cli;
use rustytracker_core::{EffectCommand, Module, Pattern, PatternCell};
use rustytracker_xm::write_xm_module;
use serde_json::{json, Value};
fn request(v: Value) -> Value {
    serde_json::from_str(
        &run_cli(vec!["api".into(), "--request-json".into(), v.to_string()]).unwrap(),
    )
    .unwrap()
}
fn bytes() -> String {
    let mut m = Module::empty_with_channels(1).unwrap();
    m.patterns = vec![Pattern::new(1, 1, 2)];
    m.patterns[0]
        .set_cell(
            0,
            0,
            PatternCell {
                effects: vec![
                    EffectCommand::default(),
                    EffectCommand {
                        effect: 11,
                        operand: 0,
                    },
                ],
                ..Default::default()
            },
        )
        .unwrap();
    STANDARD.encode(write_xm_module(&m).unwrap())
}
#[test]
fn unknown_bounds_and_missing_destinations_are_rejected() {
    for extra in [
        json!({"max_frame":1}),
        json!({"include_wav":false}),
        json!({"sample_rate":0}),
        json!({"max_frames":0}),
        json!({"duration_ms":0}),
    ] {
        let mut p = extra;
        p["module_bytes_b64"] = json!(bytes());
        let r = request(json!({"method":"module.render_wav","params":p}));
        assert_eq!(r["error"]["code"], "invalid_request");
    }
    assert_eq!(
        request(json!({"method":"ping","unexpected":1}))["ok"],
        false
    );
}
#[test]
fn overflow_and_inline_limits_return_errors_without_rendering() {
    for p in [
        json!({"sample_rate":2_000_000_000_u32,"max_frames":1}),
        json!({"sample_rate":192001,"max_frames":1}),
        json!({"sample_rate":44100,"max_frames":3_000_000}),
        json!({"duration_ms":u64::MAX}),
    ] {
        let mut p = p;
        p["module_bytes_b64"] = json!(bytes());
        let r = request(json!({"method":"module.render_wav","params":p}));
        assert_eq!(r["error"]["code"], "invalid_request");
    }
}
#[test]
fn defaults_bound_looping_song_and_loop_spelling_roundtrips() {
    let r = request(
        json!({"method":"module.render_wav","params":{"module_bytes_b64":bytes(),"sample_rate":1000}}),
    );
    assert_eq!(r["ok"], true);
    assert_eq!(r["result"]["frame_limit"], 5000);
    let wav = STANDARD
        .decode(r["result"]["wav_bytes_b64"].as_str().unwrap())
        .unwrap();
    assert_eq!(wav.len(), 20044);
    for spelling in ["ping_pong", "ping-pong", "pingpong"] {
        let r = request(json!({"method":"module.new","params":{"patch":[
            {"op":"create_sample","sample":{"name":"Loop","loop_kind":spelling}},
            {"op":"attach_sample","instrument":0,"slot":0,"sample":2048}
        ]}}));
        assert_eq!(r["ok"], true);
    }
}

#[test]
fn streaming_destination_matches_inline_and_validates_extension() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("audio.wav");
    let r = request(
        json!({"method":"module.render_wav","params":{"module_bytes_b64":bytes(),"max_frames":100,"output_path":path,"include_wav":false}}),
    );
    assert_eq!(r["ok"], true);
    assert!(r["result"]["wav_bytes_b64"].is_null());
    let inline = request(
        json!({"method":"module.render_wav","params":{"module_bytes_b64":bytes(),"max_frames":100}}),
    );
    assert_eq!(
        std::fs::read(path).unwrap(),
        STANDARD
            .decode(inline["result"]["wav_bytes_b64"].as_str().unwrap())
            .unwrap()
    );
    let r = request(
        json!({"method":"module.render_wav","params":{"module_bytes_b64":bytes(),"max_frames":1,"output_path":directory.path().join("wrong.xm")}}),
    );
    assert_eq!(r["error"]["code"], "invalid_request");
}
