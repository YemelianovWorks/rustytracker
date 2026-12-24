//! Test-only M1 adapter. Calls production core/codec APIs; never used by the app.
use rustytracker_core::{
    CoreError, FixedText, FrequencyTable, Instrument, Module, Note, NoteName, Pattern, Sample,
    SampleData, SampleLoopKind,
};
use serde_json::{json, Value};
use std::{error::Error, fs, path::Path};

fn number(value: &Value, key: &str) -> u64 {
    value[key].as_u64().expect("validated numeric case field")
}

fn validate(case: &Value) -> Result<(), Box<dyn Error>> {
    let bounded = |key: &str, max: u64| -> Result<(), Box<dyn Error>> {
        match case[key].as_u64() {
            Some(n) if n <= max => Ok(()),
            _ => Err(format!("invalid/budgeted numeric field {key}").into()),
        }
    };
    match case["op"].as_str() {
        Some("empty") => bounded("channels", 65535)?,
        Some("index") => {
            bounded("rows", 128)?;
            bounded("channels", 32)?;
            bounded("row", 65535)?;
            bounded("column", 65535)?;
        }
        Some("note") => {
            bounded("octave", 255)?;
            bounded("semitone", 11)?;
        }
        Some("text") => {
            bounded("capacity", 22)?;
            if case["text"].as_str().is_none_or(|s| s.len() > 4096) {
                return Err("text budget".into());
            }
        }
        Some("word") => {
            bounded("bits", 64)?;
            let bits = number(case, "bits");
            if ![8, 16, 32, 64].contains(&bits)
                || !["add", "mul"].contains(&case["kind"].as_str().unwrap_or(""))
            {
                return Err("word profile".into());
            }
            let max = if bits == 64 {
                u64::MAX
            } else {
                (1_u64 << bits) - 1
            };
            bounded("a", max)?;
            bounded("b", max)?;
        }
        Some("module") => {
            bounded("channels", 32)?;
            bounded("rows", 64)?;
            let channels = number(case, "channels");
            let rows = number(case, "rows");
            if channels == 0
                || rows == 0
                || !["xm", "mod"].contains(&case["format"].as_str().unwrap_or(""))
            {
                return Err("module profile".into());
            }
            for key in ["id", "title"] {
                if case[key].as_str().is_none_or(|s| s.len() > 128) {
                    return Err("text field".into());
                }
            }
            let cells = case["cells"].as_array().ok_or("cells array")?;
            if cells.len() > (rows * channels) as usize
                || cells.iter().any(|c| {
                    c.as_array().is_none_or(|a| a.len() != 2)
                        || c[0].as_u64().is_none_or(|n| n > 255)
                        || c[1].as_u64().is_none_or(|n| n > 255)
                })
            {
                return Err("cell budget/domain".into());
            }
            let instruments = case["instruments"].as_array().ok_or("instrument array")?;
            if instruments.len() > 2 {
                return Err("instrument budget".into());
            }
            for instrument in instruments {
                for value in [&instrument["name"], &instrument["sample"]["name"]] {
                    if value.as_str().is_none_or(|s| s.len() > 128) {
                        return Err("asset name".into());
                    }
                }
                let sample = &instrument["sample"];
                let bits = sample["bits"].as_u64().ok_or("sample bits")?;
                if bits != 8 && bits != 16 {
                    return Err("sample width".into());
                }
                let pcm = sample["pcm"].as_array().ok_or("PCM array")?;
                let limit = 1_i64 << (bits - 1);
                if pcm.len() > 4096
                    || pcm
                        .iter()
                        .any(|v| v.as_i64().is_none_or(|n| n < -limit || n >= limit))
                {
                    return Err("PCM budget/range".into());
                }
            }
        }
        _ => return Err("unsupported case".into()),
    }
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
            json!({"name":s.name.as_str(),"bits":bits,"length":s.length,"loop_start":s.loop_start,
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

fn module_case(case: &Value) -> Module {
    let channels = number(case, "channels") as u16;
    let mut module = Module::empty_with_channels(channels).expect("valid channel count");
    module.header.title = FixedText::new(case["title"].as_str().unwrap());
    module.header.is_mod = case["format"] == "mod";
    module.header.frequency_table = if module.header.is_mod {
        FrequencyTable::Amiga
    } else {
        FrequencyTable::Linear
    };
    let mut pattern = Pattern::new(number(case, "rows") as u16, channels, 2);
    for (index, item) in case["cells"].as_array().unwrap().iter().enumerate() {
        let row = index as u16 / channels;
        let column = index as u16 % channels;
        let mut cell = pattern.cell(column, row).unwrap().clone();
        let note = item[0].as_u64().unwrap() as u8;
        cell.note = match note {
            0 => Note::Empty,
            121 => Note::Off,
            _ => Note::Key(note),
        };
        cell.instrument = item[1].as_u64().unwrap() as u8;
        pattern.set_cell(column, row, cell).unwrap();
    }
    module.patterns = vec![pattern];
    module.samples.clear();
    module.instruments.clear();
    for (index, input) in case["instruments"].as_array().unwrap().iter().enumerate() {
        let sample = &input["sample"];
        let pcm: Vec<i64> = sample["pcm"]
            .as_array()
            .unwrap()
            .iter()
            .map(|v| v.as_i64().unwrap())
            .collect();
        let data = if number(sample, "bits") == 16 {
            SampleData::pcm16(pcm.iter().map(|v| *v as i16).collect())
        } else {
            SampleData::pcm8(pcm.iter().map(|v| *v as i8).collect())
        };
        let mut instrument = Instrument::empty_without_instrument_samples();
        instrument.name = FixedText::new(input["name"].as_str().unwrap());
        instrument.sample_slots[0] = Some(index);
        instrument.note_sample_map.fill(Some(index));
        module.instruments.push(instrument);
        module.samples.push(Sample {
            name: FixedText::new(sample["name"].as_str().unwrap()),
            length: pcm.len() as u32,
            data,
            ..Sample::default()
        });
    }
    module
}

fn run(case: &Value, directory: &Path) -> Result<Value, Box<dyn Error>> {
    validate(case)?;
    Ok(match case["op"].as_str().unwrap() {
        "empty" => match Module::empty_with_channels(number(case, "channels") as u16) {
            Ok(m) => json!({"ok":observe(&m)}),
            Err(_) => json!({"error":"channels"}),
        },
        "index" => {
            let p = Pattern::new(
                number(case, "rows") as u16,
                number(case, "channels") as u16,
                2,
            );
            let column = number(case, "column") as u16;
            let row = number(case, "row") as u16;
            match p.cell(column, row) {
                Ok(cell) => {
                    // Observe the production lookup's actual position in its
                    // contiguous storage, relative to the origin lookup.
                    // No copied row/column indexing formula or unsafe access.
                    let origin = p.cell(0, 0).map_err(|e| format!("{e:?}"))? as *const _ as usize;
                    let address = cell as *const _ as usize;
                    let position = address.checked_sub(origin).ok_or("cell before origin")?
                        / std::mem::size_of::<rustytracker_core::PatternCell>();
                    json!({"ok":position})
                }
                Err(CoreError::InvalidChannel { .. }) => json!({"error":"channel"}),
                Err(CoreError::InvalidRow { .. }) => json!({"error":"row"}),
                Err(error) => return Err(format!("{error:?}").into()),
            }
        }
        "note" => {
            let names = [
                NoteName::C,
                NoteName::CSharp,
                NoteName::D,
                NoteName::DSharp,
                NoteName::E,
                NoteName::F,
                NoteName::FSharp,
                NoteName::G,
                NoteName::GSharp,
                NoteName::A,
                NoteName::ASharp,
                NoteName::B,
            ];
            match Note::key(
                number(case, "octave") as u8,
                names[number(case, "semitone") as usize],
            ) {
                Ok(n) => json!({"ok":n.raw()}),
                Err(_) => json!({"error":"note"}),
            }
        }
        "text" => {
            let input = case["text"].as_str().unwrap();
            let result = match number(case, "capacity") {
                0 => FixedText::<0>::new(input).as_str().to_owned(),
                1 => FixedText::<1>::new(input).as_str().to_owned(),
                4 => FixedText::<4>::new(input).as_str().to_owned(),
                20 => FixedText::<20>::new(input).as_str().to_owned(),
                22 => FixedText::<22>::new(input).as_str().to_owned(),
                _ => return Err("unsupported capacity".into()),
            };
            json!({"text":result,"bytes":result.len()})
        }
        "word" => {
            let a = number(case, "a");
            let b = number(case, "b");
            let multiply = case["kind"] == "mul";
            let result = match number(case, "bits") {
                8 => if multiply {
                    (a as u8).checked_mul(b as u8)
                } else {
                    (a as u8).checked_add(b as u8)
                }
                .map(u64::from),
                16 => if multiply {
                    (a as u16).checked_mul(b as u16)
                } else {
                    (a as u16).checked_add(b as u16)
                }
                .map(u64::from),
                32 => if multiply {
                    (a as u32).checked_mul(b as u32)
                } else {
                    (a as u32).checked_add(b as u32)
                }
                .map(u64::from),
                64 => {
                    if multiply {
                        a.checked_mul(b)
                    } else {
                        a.checked_add(b)
                    }
                }
                _ => return Err("unsupported width".into()),
            };
            json!({"value":result})
        }
        "module" => {
            let module = module_case(case);
            let id = case["id"].as_str().unwrap();
            if !id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-') {
                return Err("invalid case id".into());
            }
            let format = case["format"].as_str().unwrap();
            let (bytes, loaded) = if format == "xm" {
                let bytes =
                    rustytracker_xm::write_xm_module(&module).map_err(|e| format!("{e:?}"))?;
                let loaded =
                    rustytracker_xm::parse_xm_module(&bytes).map_err(|e| format!("{e:?}"))?;
                (bytes, loaded)
            } else {
                let bytes = rustytracker_mod::write_mod_module(&module)?;
                let loaded = rustytracker_mod::parse_mod_module(&bytes)?;
                (bytes, loaded)
            };
            fs::write(directory.join(format!("{id}.{format}")), bytes)?;
            json!({"before":observe(&module),"persisted":observe(&loaded)})
        }
        _ => return Err("unsupported case".into()),
    })
}

fn main() -> Result<(), Box<dyn Error>> {
    let args: Vec<_> = std::env::args_os().collect();
    if args.len() != 3 {
        return Err("usage: formal_observer cases.json output-directory".into());
    }
    let data = fs::read(&args[1])?;
    if data.len() > 1_048_576 {
        return Err("case input budget".into());
    }
    let cases: Vec<Value> = serde_json::from_slice(&data)?;
    if cases.len() > 512 {
        return Err("case count budget".into());
    }
    fs::create_dir_all(&args[2])?;
    let results: Result<Vec<_>, _> = cases.iter().map(|c| run(c, Path::new(&args[2]))).collect();
    println!("{}", serde_json::to_string(&results?)?);
    Ok(())
}
