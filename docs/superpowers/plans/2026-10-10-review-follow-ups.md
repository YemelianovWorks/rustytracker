# Review Follow-Up Implementation Plan

Date: 2026-10-10

Status: Planned; the checkboxes below have not been executed.

Baseline: `b220eb0`, after completion of F01–F14.

Specification: [review remediation contracts](../../specs/014-review-remediation.md).
Evidence: [completed six-phase plan](2026-10-10-review-remediation.md).
Findings: [combined AGY/CDX/CLD review](../../../combined-review.md).

## Scope and order

The original correctness fixes are complete. Execute these remaining follow-ups
in order, recording measurements before choosing performance changes. Each
phase ends with a reviewable result and its acceptance evidence.

| Order | Work | Dependency | Deliverable |
| --- | --- | --- | --- |
| 1 | H01: callback allocation/lifetime audit | Completed F12–F13 | Attributed measurements, fixes for measured hot paths, regression coverage |
| 2 | H02: structural undo profiling | H01 report | Reproducible memory/latency report; optimization only when justified |
| 3 | H03: broader desktop/device validation | Any H01/H02 code changes | Interactive and device coverage matrix with explicit limitations |
| 4 | H04: browser audio transport maintenance | H03 baseline browser smoke | Transport design, implementation, browser behavior and PCM checks |

For reference, the completed fix order was F01 → F02–F05 → F06–F08 →
F09–F11/F14 → F12–F13 → required fixtures/tooling/documentation. Do not repeat
those changes or mark this follow-up work complete using their earlier results.

## Phase 1 — Audit all callback-owned allocations (H01)

**Files:** `crates/rustytracker-ui/src/playback.rs`,
`crates/rustytracker-ui/src/reclaimer.rs`, and callback-reachable code in
`crates/rustytracker-play/src/`. Discover those paths with the knowledge graph
before changing them.

**Current evidence:** F13 protects module/PCM reclamation. The callback still
replaces `PlaybackState` and control vectors, and initializes preview state.
The previous timing sample covered module replacements only; it did not count
allocations or exercise every command/effect path.

- [x] Add an opt-in release measurement harness that counts allocations and
  deallocations on the callback thread, excluding setup, registration, and
  instrumentation storage. Record sample rate, device stride, buffer size,
  workload, build, and measurement method.
- [x] Measure steady playback, tick/row transitions, note/effect-heavy patterns,
  preview on/off, play/pause/stop, playback replacement, control replacement,
  module replacement, queue pressure, and shutdown. Include small and large
  modules and report p50/p99/max durations and allocation counts per operation.
- [x] Trace measured callback allocations/final drops to their owners. Prioritize
  repeated rendering/tick costs, then command setup and large final drops.
  Extend reusable scratch storage or worker retirement only where the evidence
  identifies a cost; document lifetime and full-queue behavior first.
- [x] Check command-submission saturation as well as retirement saturation.
  Reproduce any discarded important command before defining a retry/coalescing
  policy; preserve command order and bound callback work.
- [x] For each production change, add a failing regression before the fix.
  Verify state/PCM equality, retirement on the intended thread, queue pressure,
  and stream-before-worker shutdown. Keep the existing F13 ownership tests.
- [x] Re-run the harness and save before/after results beside the completion
  evidence in this plan. Record any remaining callback allocations by operation
  and explain their disposition; do not claim allocation-free playback or a
  deadline guarantee without evidence.

**Acceptance:** Allocation/drop sites are attributed rather than inferred from
timing. Measured hot paths selected for remediation have regression coverage
and verified improvement. Tempo, transport, preview, panning, and all existing
PCM goldens are preserved. Record the callback deadline as
`physical_frames / sample_rate`, and distinguish local duration samples from
device/scheduler behavior.

**Focused checks:** `cargo test -p rustytracker-ui -p rustytracker-play` and
`cargo test -p rustytracker-cli --test regression`. Run the release measurement
explicitly; it remains opt-in rather than a flaky timing gate.

### H01 results — 2026-12-25

Run the report with:

```sh
CARGO_PROFILE_RELEASE_DEBUG=1 cargo test --release -p rustytracker-ui \
  callback_allocation_report -- --ignored --nocapture --test-threads=1
```

The harness is `crates/rustytracker-ui/src/playback/allocations.rs`. A counting
global allocator in the test binary counts heap calls made inside `write_audio`
only. Setup: release build, Apple silicon macOS, 48 kHz, stereo `f32`, 128
frames per callback (deadline 128 / 48000 = 2667 us), 20,000 callbacks per
rendering workload. No audio device is involved.

Heap calls per callback, worst case (allocations / releases):

| Operation | Before | After |
| --- | --- | --- |
| Playing, 4 channels | 10 / 10 | 0 / 0 |
| Playing, 32 channels with effects | 69 / 69 | 0 / 0 |
| Preview on | 2 / 2 | 0 / 0 |
| Play, pause, module replacement | 0 / 0 besides rendering | 0 / 0 |
| Track controls | 1 / 2 besides rendering | 0 / 1 |
| Replace playback, 4 / 32 channels | 1 / 40, 1 / 292 | 0 / 39, 0 / 291 |
| Stop, 4 / 32 channels | 0 / 39, 0 / 291 | 0 / 39, 0 / 291 |

Before the change 13% of playing callbacks, those that crossed a tick, used the
heap. The sources were the per-tick mixer command list, a copy of every row's
cells, `active_effects` replacement, the preview cell and the control list.

Durations did not change measurably: p50 is about 6 us for 4 channels and 35 to
55 us for 32 channels, before and after. The quiet baseline run had a maximum of
108 us. Later runs shared the machine with heavy unrelated work and both
versions then showed outliers up to 140 ms, so these samples say nothing about
scheduling on a real device. The benefit is that rendering no longer depends on
the allocator, not that it is faster.

PCM is byte-identical before and after for four bundled songs rendered in full
and the first minute of the looping `slumberjack.xm`, in all four mixer modes.

Remaining releases in the callback, kept deliberately:

- Stop, playback replacement and the end of a song release the old
  `PlaybackState`. They follow a user action or happen once per song and took
  about 2 us at 32 channels. Moving them to the reclaimer needs a policy for a
  full retirement queue first.
- Replacing track controls releases the previous list.
- A song with more than two effect slots per cell allocates once per channel
  when the first such row plays.

Shutdown is not part of the callback: the engine drops the stream, and with it
the callback state, before it stops the reclaimer.

**Command queue saturation, fixed 2026-12-25.** With 256 commands waiting, the
next one, including `stop`, was dropped without notice. This needs the callback
to stall while the user keeps editing. Commands that do not fit now stay on the
UI side, in `crates/rustytracker-ui/src/playback/queue.rs`:

- Only the latest transport, playback, module, controls and preview are kept, so
  the backlog cannot grow. It turns into at most seven commands.
- They are sent together once there is room for all seven, in an order that ends
  old playback and preview before the module changes. This order can differ from
  the order of the calls; a randomized test checks that a stalled callback still
  reaches the same state and sound as one that read every command.
- Every later command and every UI frame retries. While something waits, the UI
  asks for another frame within 50 ms.
- A dead stream has no reader, so its commands are discarded as before.

## Phase 2 — Measure structural undo costs (H02)

**Files:** `crates/rustytracker-edit/src/lib.rs`, editor asset/track tests,
`crates/rustytracker-cli/src/api.rs`, API persistence tests.

- [x] Profile instrument insertion/deletion, sample attachment, and track
  insertion/deletion on small and large synthetic modules. Cover 1, 16, and
  64 retained structural commands plus eviction at command 65. Measure edit
  latency, peak/retained allocations, pattern metadata, and shared PCM owners.
- [x] Measure the same workload through one API patch batch, including the
  serialization/reload stage separately, so file conversion costs are not
  attributed to undo. Record module dimensions and actual command counts.
- [x] Write a decision from those measurements: retain the current approach,
  reduce redundant structural copies, or provide an internal undo-free API
  batch path. Do not add a protocol option merely because the API does not
  expose undo.
- [x] If optimizing, preserve one-command structural undo/redo for desktop
  callers, the 64-command limit, shared PCM, edit atomicity, instrument/sample
  identity, and byte-based API response contracts. Ensure failed batches return
  no successful module result. Add meaningful regressions for any changed path.
- [x] Re-run the profile and record the measured improvement or the evidence
  supporting retention of the existing implementation.

**Acceptance:** The decision is reproducible and backed by workload dimensions,
latency, and allocation data. Any implemented optimization preserves focused
editor and API roundtrip results and does not deep-copy PCM snapshots.

**Focused checks:** `cargo test -p rustytracker-edit` and
`cargo test -p rustytracker-cli --test persistence --test api_limits`.

### H02 results — 2026-12-25

Run the report with:

```sh
MILKYTRACKER_ROOT=/path/to/MilkyTracker cargo test --release -p rustytracker-cli \
  --test undo_costs -- --ignored --nocapture --test-threads=1
```

`crates/rustytracker-cli/tests/undo_costs.rs` counts requested heap bytes. The
modules are synthetic, with 64-row patterns and every other row filled. Setup:
release build, Apple silicon macOS, on a machine that was also doing other work,
so treat times as approximate. Byte counts do not depend on load.

| Module | Copy without PCM | Kept after 1 / 16 / 64 commands |
| --- | --- | --- |
| Small: 4 channels, 8 patterns, 8 instruments | 0.09 MB | 0.2 / 2.9 / 11.7 MB |
| Typical: 16 channels, 48 patterns, 32 instruments | 1.84 MB | 3.7 / 58.8 / 235 MB |
| Large: 30 channels, 128 patterns, 64 instruments | 8.98 MB | 18 / 287 / 1,150 MB |

The memory is for instrument insertion/deletion. Track edits, sample attachment
and instrument renaming keep within 9% of it: every command stores two whole
modules, whatever it changed. Command 65 evicts the oldest one, so use stops
growing there. PCM stays shared; 64 commands add owners, not copies. Cropping and
reversing a sample create new PCM and were not measured.

| Median time per edit | Small | Typical | Large |
| --- | --- | --- | --- |
| Instrument insert/delete | 0.09 ms | 2.1 ms | 10.4 ms |
| Track insert/delete | 0.10 ms | 2.2 ms | 10.8 ms |
| Sample attach | 0.03 ms | 0.7 ms | 4.5 ms |
| Instrument rename | 0.03 ms | 0.9 ms | 4.6 ms |

One undo or redo took 0.03, 0.6 to 0.8 and 3 to 6 ms.

Before the change below, one `module.apply_patch` batch of instrument insertions and deletions. The empty
batch is the cost of loading, writing and reloading alone:

| Commands | Small | Typical | Large |
| --- | --- | --- | --- |
| 0 | 2.0 ms, 2.7 MB peak | 14.7 ms, 17 MB | 102 ms, 48 MB |
| 16 | 3.5 ms, 3.8 MB | 48 ms, 66 MB | 421 ms, 309 MB |
| 64 | 8.0 ms, 13 MB | 160 ms, 246 MB | 1,335 ms, 1,178 MB |

The five bundled MilkyTracker songs take 0.26 to 0.80 MB per copy, so 64
commands on them would keep roughly 33 to 100 MB (computed, not run).

**Decision: give the API an internal batch path without undo history; no new
protocol option.** The desktop app has no controls for these structural commands
yet, so the API is their only caller outside tests, and it discards the history
when a batch ends. Skipping the history there removes the retained memory, which
is the part that grows with the number of commands, and the copies made for it.

Keep the desktop history as it is for now. If structural editing reaches the
desktop app, first drop the redundant half: the new module of one command is the
old module of the next, so a command can keep one snapshot and swap it on undo
and redo. That part is not implemented.

**Implemented 2026-12-25.** `module.new` and `module.apply_patch` use
`ModuleEditor::without_history`. The same batches afterwards:

| Commands | Small | Typical | Large |
| --- | --- | --- | --- |
| 0 | 2.2 ms, 2.5 MB peak | 14.5 ms, 16 MB | 42 ms, 44 MB |
| 16 | 2.7 ms, 2.5 MB | 28 ms, 16 MB | 111 ms, 44 MB |
| 64 | 4.4 ms, 2.5 MB | 71 ms, 16 MB | 319 ms, 44 MB |

Peak memory no longer depends on the number of commands. The large empty batch
also ran faster although its code did not change, so part of the difference in
time is machine load. Regressions compare 20 edits, including rejected ones,
with and without history, and bound the peak of a 64-command batch.

## Phase 3 — Expand interactive and physical validation (H03)

**Files/artifacts:** Existing opt-in tests in
`crates/rustytracker-ui/src/playback.rs`, desktop application, browser harness,
and this plan's completion evidence. Add synthetic regressions only when a new
behavior defect is found.

- [x] Run an interactive desktop flow: load XM, edit a note and sample/instrument
  assignment, insert/delete a track, undo/redo, save, reload, and play. Check
  that saved bytes retain the intended cells and asset identity. Include a MOD
  save/reload with expected conversion details checked through the CLI.
- [x] Exercise mute/solo across a note/instrument change while playing; restore
  audibility and check current voices. Exercise preview while the song plays,
  transport stop/restart, module replacement, and clean application shutdown.
- [x] Run `physical_output_device_smoke` on available configurations and record
  device/backend, channel count, sample rate, sample format, observed progress,
  sounding meters, and errors. Cover mono/surround only when real hardware is
  available; label synthetic layout coverage explicitly.
- [x] Rebuild the browser package with the dependency-matching `wasm-bindgen`
  CLI, then load/play/stop/reload both XM and MOD. Record browser version, sample
  rate, cursor progression, console errors/warnings, and generated-artifact
  cleanup. Keep this baseline for Phase 4.
- [x] Record every result as passed, failed, or unavailable, with a reason.
  Fix any reproducible correctness defect with a focused test before continuing.

**Commands for existing opt-in checks:**

```sh
cargo test -p rustytracker-ui physical_output_device_smoke -- --ignored --nocapture
cargo test --release -p rustytracker-ui callback_latency_with_large_module_updates -- --ignored --nocapture
./scripts/build_wasm_web.sh
```

**Acceptance:** Interactive save/reload and playback results are documented.
All available hardware/browser checks pass; unavailable physical configurations
remain explicit coverage gaps with the existing deterministic 1/2/6-channel
tests retained. Hardware absence must not be recorded as a successful test.

### Results (2026-12-25)

macOS on Apple silicon; `milky.xm` and `theday.xm` from MilkyTracker.

| Check | Result |
| --- | --- |
| Desktop: load XM, enter a note, change its instrument, undo/redo, save, reload, play | Passed after the fixes below. The saved XM differs from the original in the edited pattern only (one more non-empty cell). |
| Desktop: MOD save and reload | Passed. The app and the CLI both report the losses (804 note-offs, 417 effects, envelopes, tempo). |
| Desktop: insert/delete track | Unavailable: the app has no such controls. |
| Mute/solo while playing, preview, pause, stop, restart, opening another song while playing, exit while playing | Passed. Solo on a silent channel gives a 0 % master level and the sound returns afterwards. Exit code 0. |
| `physical_output_device_smoke` | Passed: Core Audio, MacBook Pro Speakers, 2 channels, 48000 Hz, F32. |
| Physical mono and surround devices | Unavailable. Only the synthetic 1/2/6-channel tests cover them. |
| `callback_latency_with_large_module_updates` | Passed: p50 3.2 us, p99 15.0 us, max 23.5 us, on a loaded machine. |
| Browser: load, play, stop, resume, reload XM and MOD | Passed in Chrome 159 at 48000 Hz (`wasm-bindgen` 0.2.123). The cursor advances while playing and holds after stop; the output is silent after stop. |
| Browser console | One missing `favicon.ico` and the `ScriptProcessorNode` deprecation warning, which is the Phase 4 baseline. |

`web/pkg` was removed afterwards. Sound was judged from levels and positions, not by ear.

Defects found and fixed, each with a test:

- `Ctrl+Z`, which the Edit menu advertises, and `Cmd+Z` entered a note instead of undoing.
  Undo and redo now work, and other `Ctrl`/`Cmd` combinations no longer edit the pattern.
- Typing in a text field, such as an instrument name, also edited the pattern.
- After play or stop the window could show the old state until the next input.
- After opening a song during playback the cursor could return to the old position.
- The file status and save warnings were outside a window of default width. They have
  their own row now, and hovering shows the full text.

Known and left alone: entering one note takes two undo steps (note, then instrument); in edit
mode the note keys also write to the pattern while the instrument view is open; a broken `.xm`
file is reported as a MOD parse error.

## Phase 4 — Replace the browser's legacy audio transport (H04)

**Files:** `web/app.js`, browser harness assets, build script, and
`crates/rustytracker-wasm/src/` only if the chosen transport needs a binding
change.

**Current evidence:** Browser playback passed its smoke check, but
`ensureAudioContext` uses `createScriptProcessor` and the browser emitted the
existing deprecation warning. This is a maintenance follow-up, not a failed
F01–F14 acceptance check.

- [x] Write a separate transport design against current official browser
  documentation. Choose the processing context and WASM ownership, message
  protocol, readiness/error states, sample-rate handling, buffering, and
  load/stop/reload/shutdown behavior before implementation. Reuse the shared
  Rust mixer; define the supported browser matrix and deployment requirements.
- [x] Implement that design in a separate change. Bound queues and buffers;
  prevent an old engine from continuing to render after stop/reload. Keep
  actionable loading/playback failures visible in the existing UI.
- [x] Verify transport output against shared-engine stereo frames for a
  synthetic panned module, and compare load/play/stop/reload, song end, and
  repeated module changes with the Phase 3 baseline.
- [x] Run the supported-browser smoke matrix and record console output.
  Confirm the legacy transport warning is removed and avoid introducing
  unrelated API or desktop changes.

**Acceptance:** The new transport preserves sample rate, stereo placement,
cursor progression, and stop/reload semantics. Supported browsers pass the
documented smoke checks without the legacy warning or console errors.

### Results (2026-12-25)

Design: [016-browser-audio-transport.md](../../specs/016-browser-audio-transport.md).

| Check | Chromium 161 | Firefox 162 | WebKit 27.2 |
| --- | --- | --- | --- |
| XM: load, play, stop, resume, reload, play | Passed | Passed | Passed |
| MOD opened while the XM plays, then played | Passed | Passed | Passed |
| 15 song changes in a row, some while playing | Passed, silent afterwards, one audio graph | same | same |
| Broken file, song end | Shown on the page | same | same |
| 3 s of a panned module rendered offline against the shared engine | 132300 of 132300 stereo frames identical | same | same |
| Console | Empty | Empty | Empty |

These are Playwright builds on macOS. Safari itself was not tested, and sound was judged from
levels, not by ear. On a page without a secure context Chromium shows what to do.

Rendering one 128-frame block in Node.js took 18-34 us at p50 and 76-161 us at p99 for three
MilkyTracker songs, against 2667 us available. Longer pauses occurred too, but an empty loop
had the same ones on this overloaded machine, so the worst case is not known.

Eleven tests in `web/tests` cover the same rules, a busy page, an interrupted start and
recovery from a failure. The Rust engine was not changed.

## Final gates and evidence

After behavior changes, run focused checks followed by:

```sh
cargo fmt --check
cargo clippy --locked --workspace --all-targets -- -D warnings
MILKYTRACKER_ROOT=/path/to/pinned/MilkyTracker MILKYTRACKER_REQUIRE_FIXTURES=1 \
  cargo test --locked --workspace --no-fail-fast
git diff --check
```

Use reference revision `e3ceb05105e8c5bdc907d6451245bf5a1926b1f9`. Record
executed test bodies, fixture skips, unchanged PCM results, release measurements,
interactive/device/browser coverage, and commit IDs. Each checked task must
point to evidence. The old 301-test result is a baseline, not a fresh result for
follow-up changes.

For an eventual behavior-changing PR, apply the repository's
[AI review policy](../../specs/013-ai-review-policy.md). Remote CI, PR review,
push, and merge are not completed by preparing these local specifications.

## Deferred scope

A restricted remote embedding needs a defined caller and filesystem/executable
policy before implementation. Exhaustive comparison to a running C++ mixer
needs a separate reference-render methodology. Neither is a confirmed unresolved
P0 issue in these reviews or a prerequisite for the trusted local API.

## Completion evidence

Pending. Append measurements and outcomes as the phases are executed; retain
unchecked tasks until their acceptance conditions are met.
