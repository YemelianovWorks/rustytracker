//! M3 test adapter: production editor APIs and complete storage observations.
use rustytracker_core::{
    CoreError, EffectCommand, FixedText, FrequencyTable, Instrument, Module, Note, Pattern,
    PatternCell, Sample, SampleData, SampleLoopKind,
};
use rustytracker_edit::{ModuleEditor, Selection};
use serde_json::{json, Value};
use std::{error::Error, fs};
fn num(j: &Value, k: &str) -> usize {
    j[k].as_u64().expect("validated case") as usize
}

fn fixture(j: &Value) -> Module {
    let mut m = Module::empty_with_channels(num(j, "active") as u16).unwrap();
    m.header.title = FixedText::new("Edit-fixture");
    m.samples = (0..num(j, "samples"))
        .map(|i| {
            if i == 0 {
                Sample {
                    name: FixedText::new("Named-empty"),
                    ..Default::default()
                }
            } else {
                Sample {
                    name: FixedText::new("PCM16"),
                    data: SampleData::pcm16(vec![-32768, 7, 32767]),
                    length: 3,
                    loop_kind: SampleLoopKind::Forward,
                    loop_start: 1,
                    loop_length: 2,
                    ..Default::default()
                }
            }
        })
        .collect();
    m.instruments = (0..num(j, "instruments"))
        .map(|i| {
            let mut inst = Instrument::empty_without_instrument_samples();
            inst.name = FixedText::new(&format!("Voice-{i}"));
            if !m.samples.is_empty() {
                inst.sample_slots[0] = Some(i % m.samples.len());
                inst.note_sample_map.fill(inst.sample_slots[0]);
                inst.note_sample_map[0] = None;
            }
            if let Some(entries) = j["asset_refs"].as_array() {
                for (position, slot) in inst.sample_slots.iter_mut().enumerate() {
                    *slot = entries[position % entries.len()]
                        .as_u64()
                        .map(|n| n as usize);
                }
                for (position, note) in inst.note_sample_map.iter_mut().enumerate() {
                    *note = entries[position % entries.len()]
                        .as_u64()
                        .map(|n| n as usize);
                }
            }
            inst
        })
        .collect();
    let rows = j["initial_rows"].as_u64().unwrap_or(2) as u16;
    let effect_slots = j["effect_slots"].as_u64().unwrap_or(2) as u8;
    let refs = j["refs"].as_array().unwrap();
    m.patterns = j["allocated"]
        .as_array()
        .unwrap()
        .iter()
        .map(|v| {
            let allocated = v.as_u64().unwrap() as u16;
            let mut p = Pattern::new(rows, allocated, effect_slots);
            for position in 0..usize::from(rows) * usize::from(allocated) {
                let mut c = PatternCell {
                    note: if position % 2 == 0 {
                        Note::Key(49)
                    } else {
                        Note::Off
                    },
                    instrument: refs[position % refs.len()].as_u64().unwrap() as u8,
                    effects: (0..usize::from(effect_slots))
                        .map(|slot| match slot {
                            0 => EffectCommand {
                                effect: (position % 256) as u8,
                                operand: 7,
                            },
                            1 => EffectCommand {
                                effect: 8,
                                operand: 9,
                            },
                            _ => EffectCommand {
                                effect: ((position + slot) % 256) as u8,
                                operand: (slot + 10) as u8,
                            },
                        })
                        .collect(),
                };
                let channel = position as u16 % allocated;
                if j["blank_spare"].as_bool().unwrap_or(false)
                    && usize::from(channel) == num(j, "active")
                    && j["occupied_row"].as_u64() != Some((position as u16 / allocated).into())
                {
                    c = PatternCell::default();
                }
                p.set_cell(position as u16 % allocated, position as u16 / allocated, c)
                    .unwrap();
            }
            p
        })
        .collect();
    if let Some(orders) = j["orders"].as_array() {
        m.orders = orders.iter().map(|n| n.as_u64().unwrap() as u8).collect();
    }
    m
}

fn step(editor: &mut ModuleEditor, j: &Value) -> Value {
    let selection = Selection {
        start_channel: j["start_channel"].as_u64().unwrap_or(0) as u16,
        end_channel: j["end_channel"].as_u64().unwrap_or(0) as u16,
        start_row: j["start_row"].as_u64().unwrap_or(0) as u16,
        end_row: j["end_row"].as_u64().unwrap_or(0) as u16,
    };
    let result = match j["op"].as_str().unwrap() {
        "create" => editor.create_instrument(
            j["index"].as_u64().map(|n| n as usize),
            Some("Inserted-я".into()),
            j["sample"].as_u64().map(|n| n as usize),
        ),
        "delete" => editor
            .delete_instrument(num(j, "index"))
            .map(|_| num(j, "index")),
        "attach" => editor
            .attach_sample(num(j, "owner"), num(j, "slot"), num(j, "sample"))
            .map(|_| num(j, "slot")),
        "sample_create" => {
            let empty = j["empty"].as_bool().unwrap();
            let sample = Sample {
                name: FixedText::new(if empty { "Named-new-empty" } else { "New-я" }),
                data: if empty {
                    SampleData::Empty
                } else {
                    SampleData::pcm16(vec![-7, 0, 7, 99])
                },
                length: num(j, "length") as u32,
                ..Default::default()
            };
            editor.create_sample(j["index"].as_u64().map(|n| n as usize), sample)
        }
        "sample_delete" => editor
            .delete_sample(num(j, "index"))
            .map(|_| num(j, "index")),
        "set_note" => editor
            .set_note(
                num(j, "pattern"),
                num(j, "channel") as u16,
                num(j, "row") as u16,
                match num(j, "note") {
                    0 => Note::Empty,
                    121 => Note::Off,
                    n => Note::Key(n as u8),
                },
            )
            .map(|_| 0),
        "set_instrument" => editor
            .set_instrument(
                num(j, "pattern"),
                num(j, "channel") as u16,
                num(j, "row") as u16,
                num(j, "instrument") as u8,
            )
            .map(|_| 0),
        "set_effect" => editor
            .set_effect(
                num(j, "pattern"),
                num(j, "channel") as u16,
                num(j, "row") as u16,
                num(j, "slot") as u8,
                EffectCommand {
                    effect: num(j, "effect") as u8,
                    operand: num(j, "operand") as u8,
                },
            )
            .map(|_| 0),
        "clear_cell" => editor
            .clear_cell(
                num(j, "pattern"),
                num(j, "channel") as u16,
                num(j, "row") as u16,
            )
            .map(|_| 0),
        "transpose" => editor
            .transpose_selection(
                num(j, "pattern"),
                selection,
                j["semitones"].as_i64().unwrap() as i8,
            )
            .map(|_| 0),
        "remap" => editor
            .remap_instrument_selection(
                num(j, "pattern"),
                selection,
                num(j, "from") as u8,
                num(j, "to") as u8,
            )
            .map(|_| 0),
        "clear_selection" => editor
            .clear_selection(
                num(j, "pattern"),
                selection,
                j["notes"].as_bool().unwrap(),
                j["instruments"].as_bool().unwrap(),
                j["effects"].as_bool().unwrap(),
            )
            .map(|_| 0),
        "order_duplicate" => editor.insert_duplicate_order(num(j, "index")).map(|_| 0),
        "order_delete" => editor.delete_order(num(j, "index")).map(|_| 0),
        "order_set" => editor
            .set_order_pattern(num(j, "index"), num(j, "target") as u8)
            .map(|_| 0),
        "order_move" => editor
            .move_order(num(j, "index"), num(j, "target"))
            .map(|_| 0),
        "pattern_create" => editor.create_pattern(j["rows"].as_u64().map(|n| n as u16)),
        "pattern_delete" => editor.delete_pattern(num(j, "index")).map(|_| 0),
        "row_insert" => editor
            .insert_row(num(j, "pattern"), num(j, "row") as u16)
            .map(|_| 0),
        "row_delete" => editor
            .delete_row(num(j, "pattern"), num(j, "row") as u16)
            .map(|_| 0),
        "track_insert" => editor.insert_track(num(j, "index") as u16),
        "track_delete" => editor
            .delete_track(num(j, "index") as u16)
            .map(|_| num(j, "index")),
        "sample_loop" => {
            let loop_kind = match num(j, "kind") {
                1 => SampleLoopKind::Forward,
                2 => SampleLoopKind::PingPong,
                _ => SampleLoopKind::None,
            };
            editor
                .set_sample_loop(
                    num(j, "index"),
                    loop_kind,
                    num(j, "loop_start") as u32,
                    num(j, "loop_length") as u32,
                )
                .map(|_| num(j, "index"))
        }
        "sample_crop" => editor
            .crop_sample(num(j, "index"), num(j, "start"), num(j, "finish"))
            .map(|_| num(j, "index")),
        "sample_reverse" => editor
            .reverse_sample(num(j, "index"))
            .map(|_| num(j, "index")),
        "undo" => return json!({"ok":editor.undo()}),
        "redo" => return json!({"ok":editor.redo()}),
        _ => unreachable!("validated operation"),
    };
    match result {
        Ok(index) => json!({"ok":index}),
        Err(CoreError::InvalidOrderIndex { .. }) => json!({"error":"order"}),
        Err(CoreError::TooManyOrders { .. }) => json!({"error":"order_count"}),
        Err(CoreError::PatternNumberOverflow) => json!({"error":"pattern"}),
        Err(CoreError::InvalidRow { .. }) => json!({"error":"row"}),
        Err(CoreError::InvalidEffectSlot { .. }) => json!({"error":"effect_slot"}),
        Err(CoreError::InvalidInstrumentIndex { .. }) => json!({"error":"instrument"}),
        Err(CoreError::InvalidSampleIndex { .. }) => json!({"error":"sample"}),
        Err(CoreError::InvalidSampleSlot { .. }) => json!({"error":"slot"}),
        Err(CoreError::InstrumentReferenceOverflow) => json!({"error":"overflow"}),
        Err(CoreError::InvalidChannelCount(_)) => json!({"error":"channel_count"}),
        Err(CoreError::InvalidChannel { .. }) => json!({"error":"channel"}),
        Err(CoreError::ChannelAllocationOccupied { .. }) => json!({"error":"occupied"}),
        Err(CoreError::InvalidSampleLoop) => json!({"error":"loop"}),
        Err(CoreError::InvalidSampleRange) => json!({"error":"range"}),
        Err(e) => panic!("unexpected production failure: {e:?}"),
    }
}

fn main() -> Result<(), Box<dyn Error>> {
    let input: Value = serde_json::from_slice(&fs::read(std::env::args().nth(1).ok_or("input")?)?)?;
    let mut outputs = Vec::new();
    for j in input.as_array().ok_or("case array")? {
        let mut editor = ModuleEditor::new(fixture(j));
        let mut trace = vec![json!({"module":observe(editor.module()),"undo":false,"redo":false})];
        for op in j["operations"].as_array().unwrap() {
            let result = step(&mut editor, op);
            trace.push(json!({"result":result,"module":observe(editor.module()),
                "undo":editor.can_undo(),"redo":editor.can_redo()}));
        }
        outputs.push(json!({"id":j["id"],"trace":trace}));
    }
    println!("{}", serde_json::to_string(&outputs)?);
    Ok(())
}
fn observe(module: &Module) -> Value {
    let envelope = |e: &rustytracker_core::Envelope| {
        json!({
            "points":e.points.iter().map(|p| [p.frame,p.value]).collect::<Vec<_>>(),
            "point_count":e.point_count,"sustain":e.sustain_point,"loop_start":e.loop_start_point,
            "loop_end":e.loop_end_point,"flags":e.flags
        })
    };
    let patterns: Vec<_> = module.patterns.iter().map(|p| {
        let mut cells = Vec::new();
        for row in 0..p.rows() { for column in 0..p.channels() {
            let c = p.cell(column, row).expect("constructed bounds");
            let mut fields = vec![c.note.raw(), c.instrument];
            for e in &c.effects { fields.extend([e.effect, e.operand]); }
            cells.push(fields);
        }}
        json!({"rows":p.rows(),"allocated":p.channels(),"effect_slots":p.effect_slots(),"cells":cells})
    }).collect();
    let instruments: Vec<_> = module
        .instruments
        .iter()
        .map(
            |i| json!({"name":i.name.as_str(),"slots":i.sample_slots,"note_map":i.note_sample_map,
                "volume_envelope":envelope(&i.volume_envelope),"pan_envelope":envelope(&i.panning_envelope),
                "vibrato":[i.vibrato.waveform,i.vibrato.sweep,i.vibrato.depth,i.vibrato.rate],"fadeout":i.volume_fadeout}),
        )
        .collect();
    let samples: Vec<_> = module
        .samples
        .iter()
        .map(|s| {
            let (bits, pcm): (u8, Vec<i32>) = match &s.data {
                SampleData::Empty => (8, vec![]),
                SampleData::Pcm8(v) => (8, v.iter().map(|x| i32::from(*x)).collect()),
                SampleData::Pcm16(v) => (16, v.iter().map(|x| i32::from(*x)).collect()),
            };
            let loop_kind = match s.loop_kind {
                SampleLoopKind::None => 0,
                SampleLoopKind::Forward => 1,
                SampleLoopKind::PingPong => 2,
            };
            json!({"name":s.name.as_str(),"bits":bits,"length":s.length,"frame_count":s.data.frame_count(),"loop_start":s.loop_start,
            "loop_length":s.loop_length,"loop_kind":loop_kind,"volume":s.volume,"pan":s.panning,
            "finetune":s.finetune,"relative_note":s.relative_note,"flags":s.flags,
            "fadeout":s.volume_fadeout,"sample_type":s.sample_type,"pcm":pcm})
        })
        .collect();
    json!({"header":{"title":module.header.title.as_str(),"active":module.header.channel_count,
        "linear":module.header.frequency_table==FrequencyTable::Linear,"is_mod":module.header.is_mod,"bpm":module.header.bpm,
        "speed":module.header.tick_speed,"main_volume":module.header.main_volume,"restart":module.header.restart_position},
        "orders":module.orders,"patterns":patterns,"instruments":instruments,"samples":samples})
}
