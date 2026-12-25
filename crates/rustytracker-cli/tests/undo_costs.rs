//! Opt-in measurement of what structural undo costs in time and memory (H02).
use std::alloc::{GlobalAlloc, Layout, System};
use std::sync::atomic::{AtomicUsize, Ordering::Relaxed};
use std::sync::Arc;
use std::time::Instant;

use base64::{engine::general_purpose::STANDARD, Engine as _};
use rustytracker_cli::run_cli;
use rustytracker_core::{EffectCommand, Instrument, Module, Note, Pattern, Sample, SampleData};
use rustytracker_edit::{ModuleEditor, DEFAULT_UNDO_LIMIT};
use rustytracker_xm::write_xm_module;
use serde_json::{json, Value};

/// Counts requested bytes, so allocator rounding and fragmentation are left out.
struct Counting;
static LIVE: AtomicUsize = AtomicUsize::new(0);
static PEAK: AtomicUsize = AtomicUsize::new(0);
static CALLS: AtomicUsize = AtomicUsize::new(0);

unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let live = LIVE.fetch_add(layout.size(), Relaxed) + layout.size();
        PEAK.fetch_max(live, Relaxed);
        CALLS.fetch_add(1, Relaxed);
        System.alloc(layout)
    }
    unsafe fn dealloc(&self, pointer: *mut u8, layout: Layout) {
        LIVE.fetch_sub(layout.size(), Relaxed);
        System.dealloc(pointer, layout);
    }
}
#[global_allocator]
static ALLOCATOR: Counting = Counting;

fn mb(bytes: usize) -> f64 {
    bytes as f64 / 1e6
}

fn module(channels: u16, patterns: usize, instruments: usize, pcm_frames: usize) -> Module {
    let mut module = Module::empty_with_channels(channels).unwrap();
    module.patterns = vec![Pattern::new(64, channels, 2); patterns];
    for (index, pattern) in module.patterns.iter_mut().enumerate() {
        for row in (0..64).step_by(2) {
            for channel in 0..channels {
                let mut cell = pattern.cell(channel, row).unwrap().clone();
                cell.note = Note::Key(49);
                cell.instrument = ((index + usize::from(channel)) % instruments + 1) as u8;
                cell.effects[1] = EffectCommand {
                    effect: 10,
                    operand: 1,
                };
                pattern.set_cell(channel, row, cell).unwrap();
            }
        }
    }
    module.orders = (0..patterns).map(|index| index as u8).collect();
    module.samples = (0..instruments)
        .map(|index| Sample {
            length: pcm_frames as u32,
            volume: 255,
            data: SampleData::pcm16(vec![index as i16; pcm_frames]),
            ..Sample::default()
        })
        .collect();
    module.instruments = (0..instruments)
        .map(|index| {
            let mut instrument = Instrument::empty_without_instrument_samples();
            instrument.sample_slots[0] = Some(index);
            instrument.note_sample_map.fill(Some(index));
            instrument
        })
        .collect();
    module
}

/// One structural edit. Edits come in pairs, so the module keeps its size.
type Edit = fn(&mut ModuleEditor, usize);

const EDITS: [(&str, Edit); 4] = [
    ("instrument insert/delete", |editor, step| {
        if step % 2 == 0 {
            editor.create_instrument(Some(1), None, None).unwrap();
        } else {
            editor.delete_instrument(1).unwrap();
        }
    }),
    ("track insert/delete", |editor, step| {
        if step % 2 == 0 {
            editor.insert_track(1).unwrap();
        } else {
            editor.delete_track(1).unwrap();
        }
    }),
    ("sample attach", |editor, step| {
        editor.attach_sample(0, 0, step % 2).unwrap();
    }),
    ("instrument rename", |editor, step| {
        editor.rename_instrument(0, step.to_string()).unwrap();
    }),
];

fn measure_editor(label: &str, source: &Module) {
    let live = LIVE.load(Relaxed);
    let mut clones: Vec<_> = (0..5)
        .map(|_| {
            let start = Instant::now();
            let copy = source.clone();
            let spent = start.elapsed();
            drop(copy);
            spent
        })
        .collect();
    clones.sort();
    let copy = source.clone();
    let copy_bytes = LIVE.load(Relaxed) - live;
    drop(copy);
    println!(
        "\n{label}: {} ch, {} patterns, {} instruments; one copy without PCM {:.2} MB in {:.2} ms",
        source.header.channel_count,
        source.patterns.len(),
        source.instruments.len(),
        mb(copy_bytes),
        clones[2].as_secs_f64() * 1e3
    );
    println!(
        "{:<26} {:>7} {:>7} {:>10} {:>10} {:>9} {:>9} {:>9} {:>6}",
        "edit", "p50 ms", "max ms", "heap/edit", "peak1 MB", "keep1", "keep16", "keep64", "PCM"
    );
    for (name, edit) in EDITS {
        let SampleData::Pcm16(pcm) = &source.samples[0].data else {
            unreachable!()
        };
        let pcm = Arc::clone(pcm);
        let mut editor = ModuleEditor::new(source.clone());
        let base = LIVE.load(Relaxed);
        let (mut times, mut kept) = (Vec::new(), Vec::new());
        let (mut calls, mut peak) = (0, 0);
        // The last edit evicts the oldest command.
        for step in 0..=DEFAULT_UNDO_LIMIT {
            CALLS.store(0, Relaxed);
            PEAK.store(LIVE.load(Relaxed), Relaxed);
            let start = Instant::now();
            edit(&mut editor, step);
            times.push(start.elapsed().as_secs_f64() * 1e3);
            if step == 0 {
                calls = CALLS.load(Relaxed);
                peak = PEAK.load(Relaxed) - base;
            }
            kept.push(LIVE.load(Relaxed).saturating_sub(base));
        }
        assert!(
            kept[64].abs_diff(kept[63]) <= 4 * copy_bytes,
            "command 65 must evict the oldest one"
        );
        let owners = Arc::strong_count(&pcm);
        times.sort_by(f64::total_cmp);
        println!(
            "{name:<26} {:>7.2} {:>7.2} {calls:>10} {:>10.1} {:>9.1} {:>9.1} {:>9.1} {owners:>6}",
            times[times.len() / 2],
            times[times.len() - 1],
            mb(peak),
            mb(kept[0]),
            mb(kept[15]),
            mb(kept[63]),
        );
        let start = Instant::now();
        assert!(editor.undo());
        let undo = start.elapsed();
        let start = Instant::now();
        assert!(editor.redo());
        println!(
            "{:<26} undo {:.2} ms, redo {:.2} ms",
            "",
            undo.as_secs_f64() * 1e3,
            start.elapsed().as_secs_f64() * 1e3
        );
    }
}

/// Runs a batch of instrument insertions and deletions and returns its peak heap use.
fn batch_peak(module_b64: &str, count: usize) -> usize {
    let patch: Vec<Value> = (0..count)
        .map(|step| match step % 2 {
            0 => json!({"op": "create_instrument", "index": 1}),
            _ => json!({"op": "delete_instrument", "index": 1}),
        })
        .collect();
    let request = json!({
        "method": "module.apply_patch",
        "params": {"module_bytes_b64": module_b64, "patch": patch}
    })
    .to_string();
    let base = LIVE.load(Relaxed);
    PEAK.store(base, Relaxed);
    let response = run_cli(vec!["api".into(), "--request-json".into(), request]).unwrap();
    let peak = PEAK.load(Relaxed) - base;
    assert!(response.contains("\"ok\": true"), "{}", &response[..300]);
    peak
}

#[test]
fn api_batches_do_not_keep_a_module_copy_per_command() {
    let source = module(8, 32, 4, 100);
    let live = LIVE.load(Relaxed);
    let copy = source.clone();
    let copy_bytes = LIVE.load(Relaxed) - live;
    drop(copy);
    let bytes = STANDARD.encode(write_xm_module(&source).unwrap());
    let (short, long) = (batch_peak(&bytes, 2), batch_peak(&bytes, 64));
    assert!(
        long < short + copy_bytes,
        "2 commands peak at {short} bytes, 64 at {long}, one module copy is {copy_bytes}"
    );
}

/// An empty batch still loads, writes and reloads the module, so the difference
/// to it is what the edits themselves cost.
fn measure_api(label: &str, source: &Module) {
    let bytes = STANDARD.encode(write_xm_module(source).unwrap());
    println!("\n{label}: API batch, {:.2} MB of base64", mb(bytes.len()));
    for count in [0, 1, 16, 64] {
        let mut times = Vec::new();
        let mut peak = 0;
        for _ in 0..3 {
            let start = Instant::now();
            peak = batch_peak(&bytes, count);
            times.push(start.elapsed().as_secs_f64() * 1e3);
        }
        times.sort_by(f64::total_cmp);
        println!(
            "{count:>3} commands: {:>8.1} ms, peak {:>7.1} MB",
            times[1],
            mb(peak)
        );
    }
}

#[test]
#[ignore = "undo cost report, run explicitly in release with --nocapture"]
fn structural_undo_cost_report() {
    let small = module(4, 8, 8, 8_000);
    let typical = module(16, 48, 32, 16_000);
    let large = module(30, 128, 64, 16_000);
    for (label, source) in [("small", &small), ("typical", &typical), ("large", &large)] {
        measure_editor(label, source);
        measure_api(label, source);
    }
    let music = std::env::var("MILKYTRACKER_ROOT").map(|root| root + "/resources/music");
    for entry in music.iter().flat_map(std::fs::read_dir).flatten().flatten() {
        let path = entry.path();
        if path.extension().is_some_and(|extension| extension == "xm") {
            let (song, _) = rustytracker_cli::load_module_from_file(&path).unwrap();
            let live = LIVE.load(Relaxed);
            let copy = song.clone();
            println!(
                "{}: {} ch, {} patterns, one copy without PCM {:.2} MB",
                path.file_name().unwrap().to_string_lossy(),
                song.header.channel_count,
                song.patterns.len(),
                mb(LIVE.load(Relaxed) - live)
            );
            drop(copy);
        }
    }
}
