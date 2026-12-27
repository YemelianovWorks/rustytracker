use base64::{engine::general_purpose::STANDARD, Engine as _};
use rustytracker_cli::run_cli;
use rustytracker_xm::parse_xm_module;
use serde_json::{json, Value};
fn request(value: Value) -> Value {
    serde_json::from_str(
        &run_cli(vec![
            "api".into(),
            "--request-json".into(),
            value.to_string(),
        ])
        .unwrap(),
    )
    .unwrap()
}
#[test]
fn unattached_creation_is_an_actionable_error() {
    let result = request(
        json!({"method":"module.new","params":{"patch":[{"op":"create_sample","sample":{"name":"Sine"}}]}}),
    );
    assert_eq!(result["ok"], false);
    assert_eq!(result["error"]["code"], "sample_not_persisted");
    assert!(result["error"]["message"]
        .as_str()
        .unwrap()
        .contains("attach_sample"));
}
#[test]
fn attached_assets_and_references_survive_two_requests() {
    let result = request(json!({"method":"module.new","params":{"patch":[
        {"op":"create_sample","sample":{"name":"Sine","data":{"kind":"pcm8","data_b64":"AH8AgA=="}}},
        {"op":"attach_sample","instrument":0,"slot":0,"sample":2048},
        {"op":"rename_instrument","index":0,"name":"Original"},
        {"op":"set_note","pattern":0,"channel":0,"row":0,"note":49},
        {"op":"set_instrument","pattern":0,"channel":0,"row":0,"instrument":1},
        {"op":"create_instrument","index":0,"name":"Inserted","default_sample_index":2048}
    ]}}));
    assert_eq!(result["ok"], true, "{result}");
    let bytes = result["result"]["module_bytes_b64"].as_str().unwrap();
    let module = parse_xm_module(&STANDARD.decode(bytes).unwrap()).unwrap();
    assert_eq!(module.patterns[0].cell(0, 0).unwrap().instrument, 2);
    assert_eq!(module.instruments[1].name.as_str(), "Original");
    for instrument in &module.instruments[..2] {
        let slot = instrument.sample_slots[0].unwrap();
        assert_eq!(module.samples[slot].name.as_str(), "Sine");
        assert_eq!(module.samples[slot].data.frame_count(), 4);
        assert!(instrument.sample_slots[1..].iter().all(|s| s
            .map(|i| module.samples[i] == Default::default())
            .unwrap_or(true)));
    }
    let reload = request(json!({"method":"module.dump","params":{"module_bytes_b64":bytes}}));
    assert!(
        result["result"]["module"] == reload["result"]["module"],
        "persisted dump differs"
    );
    let edited = request(
        json!({"method":"module.apply_patch","params":{"module_bytes_b64":bytes,"patch":[{"op":"delete_instrument","index":0}]}}),
    );
    assert_eq!(edited["ok"], true, "{edited}");
    let module = parse_xm_module(
        &STANDARD
            .decode(edited["result"]["module_bytes_b64"].as_str().unwrap())
            .unwrap(),
    )
    .unwrap();
    assert_eq!(module.patterns[0].cell(0, 0).unwrap().instrument, 1);
    assert_eq!(module.instruments[0].name.as_str(), "Original");
}
#[test]
fn named_empty_sample_is_persisted_once() {
    let result = request(json!({"method":"module.new","params":{"patch":[
        {"op":"create_sample","sample":{"name":"Empty"}},
        {"op":"create_instrument","name":"Owner","default_sample_index":2048}
    ]}}));
    assert_eq!(result["ok"], true, "{result}");
    let module = parse_xm_module(
        &STANDARD
            .decode(result["result"]["module_bytes_b64"].as_str().unwrap())
            .unwrap(),
    )
    .unwrap();
    assert_eq!(
        module
            .samples
            .iter()
            .filter(|s| s.name.as_str() == "Empty")
            .count(),
        1
    );
}
#[test]
fn mod_response_describes_persisted_frequency_table() {
    let result = request(json!({"method":"module.new","params":{"output_format":"mod"}}));
    assert_eq!(result["ok"], true, "{result}");
    let reload = request(
        json!({"method":"module.dump","params":{"module_bytes_b64":result["result"]["module_bytes_b64"],"module_format_hint":"mod"}}),
    );
    assert!(
        result["result"]["module"] == reload["result"]["module"],
        "persisted dump differs"
    );
    assert!(result["result"]["conversion"]
        .as_array()
        .unwrap()
        .iter()
        .any(|c| c["field"] == "header.frequency_table"));
}

#[test]
fn target_format_attachment_and_effect_representability_are_checked() {
    let result = request(
        json!({"method":"module.new","params":{"output_format":"mod","patch":[
            {"op":"create_sample","sample":{"name":"Orphan"}},
            {"op":"attach_sample","instrument":0,"slot":1,"sample":2048}
        ]}}),
    );
    assert_eq!(result["error"]["code"], "sample_not_persisted");
    let result = request(json!({"method":"module.new","params":{"patch":[
        {"op":"set_effect","pattern":0,"channel":0,"row":0,"slot":0,"effect":12,"operand":64}
    ]}}));
    assert_eq!(result["ok"], true);
    let bytes = result["result"]["module_bytes_b64"].as_str().unwrap();
    let module = parse_xm_module(&STANDARD.decode(bytes).unwrap()).unwrap();
    assert_eq!(
        module.patterns[0].cell(0, 0).unwrap().effects[0].operand,
        64
    );
    let lossy = request(
        json!({"method":"module.apply_patch","params":{"module_bytes_b64":bytes,"output_format":"mod","patch":[
            {"op":"set_effect","pattern":0,"channel":0,"row":0,"slot":1,"effect":255,"operand":255}
        ]}}),
    );
    assert_eq!(lossy["ok"], true, "{lossy}");
    assert!(lossy["result"]["conversion"]
        .as_array()
        .unwrap()
        .iter()
        .any(|c| c["kind"] == "omission"
            && c["before"] == json!({"slot":1,"effect":255,"operand":255})));
}

#[test]
fn mod_assets_and_omitted_orphans_have_persisted_evidence() {
    let result = request(
        json!({"method":"module.new","params":{"output_format":"mod","module_channel_count":4,"patch":[
            {"op":"create_sample","sample":{"name":"Pulse","data":{"kind":"pcm8","data_b64":"AH8AgA=="}}},
            {"op":"rename_instrument","index":0,"name":"Pulse"},
            {"op":"attach_sample","instrument":0,"slot":0,"sample":2048}
        ]}}),
    );
    assert_eq!(result["ok"], true);
    let bytes = result["result"]["module_bytes_b64"].as_str().unwrap();
    let module = rustytracker_mod::parse_mod_module(&STANDARD.decode(bytes).unwrap()).unwrap();
    assert_eq!(module.instruments[0].name.as_str(), "Pulse");
    let sample = &module.samples[module.instruments[0].sample_slots[0].unwrap()];
    assert_eq!(sample.name.as_str(), "Pulse");
    assert_eq!(
        sample.data,
        rustytracker_core::SampleData::pcm8(vec![0, 127, 0, -128])
    );
    let reload = request(
        json!({"method":"module.dump","params":{"module_bytes_b64":bytes,"module_format_hint":"mod"}}),
    );
    assert!(result["result"]["module"] == reload["result"]["module"]);
    let deleted = request(
        json!({"method":"module.apply_patch","params":{"module_bytes_b64":bytes,"module_format_hint":"mod","patch":[{"op":"delete_instrument","index":0}]}}),
    );
    assert_eq!(deleted["ok"], true);
    assert!(deleted["result"]["conversion"]
        .as_array()
        .unwrap()
        .iter()
        .any(|c| c["kind"] == "omission"
            && c["field"]
                .as_str()
                .unwrap()
                .starts_with("unattached_samples")));
}

#[test]
fn write_methods_report_what_the_target_format_loses() {
    // XM keeps this panning slide (0x19) in its volume column, core slot zero.
    let source = request(json!({"method":"module.new","params":{"patch":[
        {"op":"set_note","pattern":0,"channel":0,"row":0,"note":1},
        {"op":"set_note","pattern":0,"channel":1,"row":2,"note":1},
        {"op":"set_effect","pattern":0,"channel":0,"row":1,"slot":0,"effect":25,"operand":4}
    ]}}));
    assert_eq!(source["ok"], true, "{source}");
    let bytes = &source["result"]["module_bytes_b64"];
    let decoded = STANDARD.decode(bytes.as_str().unwrap()).unwrap();
    let stored = parse_xm_module(&decoded).unwrap().patterns[0]
        .cell(0, 1)
        .unwrap()
        .effects[0];
    assert_eq!(stored.effect, 25);
    for (method, params) in [
        (
            "module.write",
            json!({"module_bytes_b64":bytes,"output_format":"mod"}),
        ),
        ("module.write_mod", json!({"module_bytes_b64":bytes})),
    ] {
        let result = request(json!({"method":method,"params":params}));
        assert_eq!(result["ok"], true, "{result}");
        let changes = result["result"]["conversion"].as_array().unwrap();
        for expected in [
            json!({"kind":"omission","field":"cells.note","before":1,"after":null,"count":2,
                "first":{"pattern":0,"row":0,"channel":0}}),
            json!({"kind":"omission","field":"cells.effect",
                "before":{"slot":0,"effect":25,"operand":stored.operand},
                "after":null,"count":1,
                "first":{"pattern":0,"row":1,"channel":0}}),
        ] {
            assert!(changes.contains(&expected), "{method}: {changes:?}");
        }
        assert_eq!(
            result["result"]["losses"],
            json!(["Notes or effects in 3 cells that MOD does not have"])
        );
    }
    let same = request(json!({"method":"module.write_xm","params":{"module_bytes_b64":bytes}}));
    assert_eq!(same["result"]["conversion"], json!([]));
    assert_eq!(same["result"]["losses"], json!([]));

    // The filter effect of Impulse Tracker.
    let filter = request(json!({"method":"module.new","params":{"patch":[
        {"op":"set_effect","pattern":0,"channel":0,"row":0,"slot":1,"effect":35,"operand":64}
    ]}}));
    assert_eq!(
        filter["result"]["losses"],
        json!(["Notes or effects in 1 cells that XM does not have"])
    );
}

#[test]
fn mod_export_moves_effects_without_reporting_a_loss() {
    let result = request(
        json!({"method":"module.new","params":{"output_format":"mod","patch":[
            {"op":"set_effect","pattern":0,"channel":0,"row":0,"slot":1,"effect":15,"operand":6},
            {"op":"set_effect","pattern":0,"channel":0,"row":1,"slot":0,"effect":10,"operand":4},
            {"op":"set_effect","pattern":0,"channel":0,"row":1,"slot":1,"effect":15,"operand":125}
        ]}}),
    );
    assert_eq!(result["ok"], true, "{result}");
    let cells: Vec<_> = result["result"]["conversion"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|c| c["field"] == "cells.effect")
        .collect();
    assert_eq!(
        cells,
        [&json!({"kind":"omission","field":"cells.effect",
            "before":{"slot":0,"effect":10,"operand":4},"after":null,"count":1,
            "first":{"pattern":0,"row":1,"channel":0}})]
    );
}

#[test]
fn short_patterns_play_without_a_gap_after_mod_export() {
    use rustytracker_core::{EffectCommand, Module, Pattern};
    use rustytracker_play::{PlaybackState, TickAdvance};

    // Two 32-row patterns; the second marks its first row with a speed change.
    let mut module = Module::empty_with_channels(4).unwrap();
    module.orders = vec![0, 1];
    module.patterns = vec![Pattern::new(32, 4, 2); 2];
    let mut cell = module.patterns[1].cell(0, 0).unwrap().clone();
    cell.effects[0] = EffectCommand {
        effect: 0x0f,
        operand: 3,
    };
    module.patterns[1].set_cell(0, 0, cell).unwrap();
    let source = STANDARD.encode(rustytracker_xm::write_xm_module(&module).unwrap());

    let result = request(json!({"method":"module.write_mod","params":{"module_bytes_b64":source}}));
    assert_eq!(result["ok"], true, "{result}");
    let changes = result["result"]["conversion"].as_array().unwrap();
    assert!(
        changes.contains(&json!({"kind":"conversion","field":"cells.effect",
        "before":null,"after":{"slot":0,"effect":13,"operand":0},"count":2,
        "first":{"pattern":0,"row":31,"channel":0}}))
    );
    let bytes = result["result"]["module_bytes_b64"].as_str().unwrap();
    let exported = rustytracker_mod::parse_mod_module(&STANDARD.decode(bytes).unwrap()).unwrap();

    let ticks_to_next_order = |module: &Module| {
        let mut playback = PlaybackState::start(module).unwrap();
        (1..10_000)
            .find(|_| playback.advance_tick(module).unwrap() == TickAdvance::NextOrder)
            .unwrap()
    };
    assert_eq!(ticks_to_next_order(&exported), ticks_to_next_order(&module));
}
