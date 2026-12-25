//! Counts heap use by the audio callback (follow-up H01).
//!
//! The report is opt-in:
//! `CARGO_PROFILE_RELEASE_DEBUG=1 cargo test --release -p rustytracker-ui \
//!  callback_allocation_report -- --ignored --nocapture --test-threads=1`
use super::*;
use rustytracker_core::{
    EffectCommand, Module, Note, Pattern, PatternCell, SampleData, SampleLoopKind,
};
use std::alloc::{GlobalAlloc, Layout, System};
use std::cell::{Cell, RefCell};
use std::collections::BTreeMap;
use std::time::Instant;

const RATE: u32 = 48_000;
const FRAMES: usize = 128;
const DEVICE_CHANNELS: usize = 2;

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
struct HeapUse {
    allocations: usize,
    releases: usize,
}

thread_local! {
    static COUNTING: Cell<bool> = const { Cell::new(false) };
    static HEAP: Cell<HeapUse> = const { Cell::new(HeapUse { allocations: 0, releases: 0 }) };
    static TRACING: Cell<bool> = const { Cell::new(false) };
    static SITES: RefCell<BTreeMap<String, usize>> = const { RefCell::new(BTreeMap::new()) };
}

struct CountingAllocator;

#[global_allocator]
static ALLOCATOR: CountingAllocator = CountingAllocator;

// SAFETY: every request is forwarded unchanged to the system allocator.
unsafe impl GlobalAlloc for CountingAllocator {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        record("alloc", 1, 0);
        System.alloc(layout)
    }
    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        record("free", 0, 1);
        System.dealloc(ptr, layout)
    }
    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, size: usize) -> *mut u8 {
        record("realloc", 1, 1);
        System.realloc(ptr, layout, size)
    }
}

fn record(kind: &str, allocations: usize, releases: usize) {
    if !COUNTING.try_with(Cell::get).unwrap_or(false) {
        return;
    }
    HEAP.with(|heap| {
        let mut used = heap.get();
        used.allocations += allocations;
        used.releases += releases;
        heap.set(used);
    });
    if TRACING.with(Cell::get) {
        // The trace allocates too, so it must not count itself.
        COUNTING.with(|counting| counting.set(false));
        let site = format!("{kind} {}", project_frame());
        SITES.with(|sites| *sites.borrow_mut().entry(site).or_default() += 1);
        COUNTING.with(|counting| counting.set(true));
    }
}

/// Innermost frame of the backtrace that belongs to this project.
fn project_frame() -> String {
    let trace = std::backtrace::Backtrace::force_capture().to_string();
    // Paths of this crate are printed relative to its directory.
    trace
        .lines()
        .filter_map(|line| line.trim().strip_prefix("at "))
        .find(|at| {
            (at.contains("crates/rustytracker-") || at.starts_with("./src/"))
                && !at.contains("playback/allocations.rs")
        })
        .map(|at| at[at.find("crates/").unwrap_or(0)..].to_string())
        .unwrap_or_else(|| "outside the project".into())
}

struct Callback {
    state: AudioThreadState,
    producer: rtrb::Producer<AudioCommand>,
    consumer: rtrb::Consumer<AudioCommand>,
    retired: rtrb::Consumer<Arc<Module>>,
    status: Arc<AudioStatus>,
    output: Vec<f32>,
}

impl Callback {
    fn playing(module: &Module, mode: PlaybackMixerMode) -> Self {
        let (retired, retired_consumer) = rtrb::RingBuffer::new(256);
        let (producer, consumer) = rtrb::RingBuffer::new(256);
        Self {
            state: AudioThreadState {
                playback: Some(start(module, mode)),
                module: Some(Arc::new(module.clone())),
                transport: PlaybackTransportState::Playing,
                track_controls: Vec::new(),
                sample_rate: RATE,
                device_channels: DEVICE_CHANNELS,
                preview: PreviewVoice::new(),
                retired,
                pending: None,
            },
            producer,
            consumer,
            retired: retired_consumer,
            status: Arc::new(AudioStatus::new()),
            output: vec![0.0; FRAMES * DEVICE_CHANNELS],
        }
    }

    fn send(&mut self, command: AudioCommand) {
        assert!(self.producer.push(command).is_ok(), "command queue is full");
    }

    /// Runs one callback; only `write_audio` is counted and timed.
    fn run(&mut self) -> (HeapUse, u128) {
        HEAP.with(|heap| heap.set(HeapUse::default()));
        let start = Instant::now();
        COUNTING.with(|counting| counting.set(true));
        write_audio(
            &mut self.output,
            &mut self.consumer,
            &self.status,
            &mut self.state,
        );
        COUNTING.with(|counting| counting.set(false));
        let elapsed = start.elapsed().as_nanos();
        while self.retired.pop().is_ok() {}
        (HEAP.with(Cell::get), elapsed)
    }
}

fn start(module: &Module, mode: PlaybackMixerMode) -> PlaybackState {
    PlaybackState::start_with_settings(module, PlaybackSettings::with_mixer_mode(mode)).unwrap()
}

/// Every channel plays a looped sample; each row retriggers it with two effects.
fn busy_song(channels: u16, effects: &[u8]) -> Module {
    let mut module = Module::empty_with_channels(channels).unwrap();
    module.instruments[0].note_sample_map.fill(Some(0));
    let sample = &mut module.samples[0];
    sample.volume = 255;
    sample.length = 4096;
    sample.loop_length = 4096;
    sample.loop_kind = SampleLoopKind::Forward;
    sample.data = SampleData::pcm16(vec![9_000; 4096]);
    module.patterns = vec![Pattern::new(64, channels, 2)];
    // Long enough that no workload reaches the end of the song.
    module.orders = vec![0; 256];
    for row in 0..64 {
        for channel in 0..channels {
            let effect = |slot: usize| EffectCommand {
                effect: effects
                    .get((usize::from(row + channel) + slot) % effects.len().max(1))
                    .copied()
                    .unwrap_or(0),
                operand: 0x12,
            };
            let cell = PatternCell {
                note: Note::Key(49),
                instrument: 1,
                effects: vec![effect(0), effect(1)],
            };
            module.patterns[0].set_cell(channel, row, cell).unwrap();
        }
    }
    module
}

/// Per-channel effects that keep the song looping over its pattern.
const EFFECTS: [u8; 9] = [0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x0A];

fn report(name: &str, callbacks: usize, mut step: impl FnMut(usize) -> (HeapUse, u128)) {
    let mut times = Vec::with_capacity(callbacks);
    let (mut total, mut worst, mut touched) = (HeapUse::default(), HeapUse::default(), 0);
    for index in 0..callbacks {
        let (heap, elapsed) = step(index);
        times.push(elapsed);
        total.allocations += heap.allocations;
        total.releases += heap.releases;
        worst.allocations = worst.allocations.max(heap.allocations);
        worst.releases = worst.releases.max(heap.releases);
        touched += usize::from(heap != HeapUse::default());
    }
    times.sort_unstable();
    let at = |percent: usize| times[(times.len() - 1) * percent / 100] as f64 / 1000.0;
    eprintln!(
        "{name:<34} {callbacks:>6} {:>6.1}% {:>9.2} {:>6} {:>9.2} {:>6} {:>8.1} {:>8.1} {:>8.1}",
        touched as f64 * 100.0 / callbacks as f64,
        total.allocations as f64 / callbacks as f64,
        worst.allocations,
        total.releases as f64 / callbacks as f64,
        worst.releases,
        at(50),
        at(99),
        at(100),
    );
}

fn workloads(count: usize) {
    use PlaybackMixerMode::{Amiga, HiFi, RustySynth};
    let small = busy_song(4, &[]);
    let large = {
        let mut module = busy_song(32, &EFFECTS);
        module.patterns.resize(256, module.patterns[0].clone());
        module.samples[0].data = SampleData::pcm16(vec![9_000; 1_000_000]);
        module
    };
    for (name, module, mode) in [
        ("steady 4ch HiFi", &small, HiFi),
        ("effects 32ch HiFi", &large, HiFi),
        ("effects 32ch Amiga", &large, Amiga),
        ("effects 32ch RustySynth", &large, RustySynth),
    ] {
        let mut callback = Callback::playing(module, mode);
        report(name, count, |_| callback.run());
        assert!(
            callback.state.transport.is_playing(),
            "{name} stopped early"
        );
    }

    let mut callback = Callback::playing(&small, HiFi);
    callback.send(AudioCommand::Pause);
    callback.run();
    report("paused", count, |_| callback.run());
    report("preview on/off (paused)", count, |index| {
        callback.send(if index % 2 == 0 {
            AudioCommand::PreviewNoteOn {
                instrument: 1,
                note: 49,
                mixer_mode: HiFi,
            }
        } else {
            AudioCommand::PreviewNoteOff
        });
        callback.run()
    });
    report("play/pause", count, |index| {
        callback.send(if index % 2 == 0 {
            AudioCommand::Play
        } else {
            AudioCommand::Pause
        });
        callback.run()
    });

    for (name, module) in [("4ch", &small), ("32ch", &large)] {
        let commands = count.min(500);
        let mut callback = Callback::playing(module, HiFi);
        report(&format!("replace playback {name}"), commands, |_| {
            let playback = start(module, HiFi);
            callback.send(AudioCommand::SetPlayback(Some(playback)));
            callback.run()
        });
        report(&format!("replace controls {name}"), commands, |_| {
            let controls = vec![MixerTrackControl::default(); 32];
            callback.send(AudioCommand::SetTrackControls(controls));
            callback.run()
        });
        report(&format!("replace module {name}"), commands.min(100), |_| {
            callback.send(AudioCommand::UpdateModule(Arc::new(module.clone())));
            callback.run()
        });
        report(&format!("stop {name}"), commands, |_| {
            callback.state.playback = Some(start(module, HiFi));
            callback.send(AudioCommand::Stop);
            callback.run()
        });
        report(&format!("256 queued controls {name}"), 20, |_| {
            callback.state.playback = Some(start(module, HiFi));
            for _ in 0..256 {
                let controls = vec![MixerTrackControl::default(); 32];
                callback.send(AudioCommand::SetTrackControls(controls));
            }
            callback.run()
        });
    }
}

/// Commands are dropped without notice once 256 of them wait for the callback.
fn command_saturation() {
    let (reclaimer, _retired) = crate::reclaimer::ModuleReclaimer::new();
    let (producer, mut consumer) = rtrb::RingBuffer::new(256);
    let engine = AudioPlaybackEngine {
        producer: Mutex::new(producer),
        status: Arc::new(AudioStatus::new()),
        _stream: None,
        reclaimer: Some(reclaimer),
    };
    for _ in 0..256 {
        engine.set_track_controls(Vec::new());
    }
    engine.stop();
    let mut stopped = false;
    while let Ok(command) = consumer.pop() {
        stopped |= matches!(command, AudioCommand::Stop);
    }
    eprintln!("stop after 256 unread commands was delivered: {stopped}");
}

#[test]
#[ignore = "callback allocation report, run explicitly in release with --nocapture"]
fn callback_allocation_report() {
    eprintln!(
        "{RATE} Hz, {DEVICE_CHANNELS} channels, {FRAMES} frames, deadline {:.0} us, {} build",
        FRAMES as f64 * 1e6 / f64::from(RATE),
        if cfg!(debug_assertions) {
            "debug"
        } else {
            "release"
        },
    );
    eprintln!(
        "{:<34} {:>6} {:>7} {:>9} {:>6} {:>9} {:>6} {:>8} {:>8} {:>8}",
        "workload",
        "calls",
        "heap",
        "alloc/cb",
        "max",
        "free/cb",
        "max",
        "p50 us",
        "p99 us",
        "max us"
    );
    workloads(20_000);
    command_saturation();

    // A second, shorter pass attributes heap use; tracing distorts its timings.
    TRACING.with(|tracing| tracing.set(true));
    eprintln!("\nattribution pass (timings are not meaningful)");
    workloads(400);
    TRACING.with(|tracing| tracing.set(false));
    SITES.with(|sites| {
        for (site, count) in sites.borrow().iter() {
            eprintln!("{count:>8} {site}");
        }
    });
}

fn assert_heap(callback: &mut Callback, expected: HeapUse, what: &str) {
    assert_eq!(callback.run().0, expected, "{what}");
}

#[test]
fn rendering_does_not_use_the_heap() {
    let module = busy_song(32, &EFFECTS);
    for mode in [
        PlaybackMixerMode::HiFi,
        PlaybackMixerMode::Amiga,
        PlaybackMixerMode::ProTracker,
        PlaybackMixerMode::RustySynth,
    ] {
        let mut callback = Callback::playing(&module, mode);
        let position = callback.state.playback.as_ref().unwrap().clock();
        // Two seconds cover many ticks and rows.
        for index in 0..750 {
            let what = format!("{mode:?} callback {index}");
            assert_heap(&mut callback, HeapUse::default(), &what);
        }
        assert!(callback.state.transport.is_playing());
        assert_ne!(callback.state.playback.as_ref().unwrap().clock(), position);
    }
}

#[test]
fn transport_preview_and_control_commands_do_not_allocate() {
    let module = busy_song(4, &[]);
    let mut callback = Callback::playing(&module, PlaybackMixerMode::HiFi);
    callback.state.track_controls = vec![MixerTrackControl::default(); 4];
    for _ in 0..3 {
        for command in [
            AudioCommand::Pause,
            AudioCommand::PreviewNoteOn {
                instrument: 1,
                note: 49,
                mixer_mode: PlaybackMixerMode::HiFi,
            },
            AudioCommand::PreviewNoteOff,
            AudioCommand::Play,
        ] {
            callback.send(command);
            assert_heap(&mut callback, HeapUse::default(), "transport or preview");
        }
        // The previous list is still released by the callback.
        let released = HeapUse {
            allocations: 0,
            releases: 1,
        };
        for count in [2, 4, 32] {
            let controls = vec![MixerTrackControl::default(); count];
            callback.send(AudioCommand::SetTrackControls(controls));
            assert_heap(&mut callback, released, "track controls");
        }
    }
}
