# Consolidated RustyTracker review

**Date:** 2026-10-10

**Commit:** `c33a0dcdeceb5b87e47839fc2a99de1a246ab1db`

**Sources:** [AGY review](agy-review.md), [CDX review](cdx-review.md),
[CLD review](cld-review.md)

This report combines the three reviews, removes duplicate findings, and checks
disputed claims against the current code. Additional CLI and temporary Rust
probes confirmed sample persistence/duplication, child-process stdio, WAV
overflow, track-edit atomicity and return values, and callback channel handling.
The original reports are retained. No production code was changed.

The first fixes should restore song panning and preserve instrument/sample
references through editing and serialization. The workspace currently has a
failing PCM regression. Other passing test results include fixture-dependent
tests whose bodies did not run.

## Prioritized findings

P1 denotes defects to fix promptly; P2 denotes other correctness or performance
issues. The original P0 labels have been recalibrated: these reviews establish
functional bugs and a conditional API trust concern, but no demonstrated P0
security boundary violation.

| ID | Priority | Finding | Source reviews |
| --- | --- | --- | --- |
| F01 | P1 | Song panning is discarded by the stereo mixer | AGY, CDX 1, CLD 4 |
| F02 | P1 | Instrument insertion/deletion retargets existing notes | AGY, CDX 2, CLD 5 |
| F03 | P1 | Unattached samples disappear from successful API results' serialized bytes | CLD 3 |
| F04 | P2 | Creating an instrument duplicates its default sample into 16 XM slots | CLD 2 |
| F05 | P2 | Returned metadata can disagree with the serialized module | CLD 8 |
| F06 | P2 | Muted/solo-excluded voices miss song updates | CDX 3 |
| F07 | P2 | Track insertion rejects editor-sized patterns and can partially mutate on failure | CDX 4, CLD 9 |
| F08 | P2 | Track insertion returns the wrong index | AGY, CLD 12 |
| F09 | P2 | A launched UI inherits the API's stdio pipes | CLD 6 |
| F10 | P2 | Accepted sample rates can overflow WAV arithmetic | CLD 7 |
| F11 | P2 | Sample loop spelling does not roundtrip through the API | CLD 11 |
| F12 | P2 | Audio callback stride ignores the device channel count | AGY, CLD 17 |
| F13 | P2 | Module destruction happens in the real-time callback | AGY, CLD 16 |
| F14 | P2 | Render defaults permit large responses and output with no destination | CLD 13 |

### F01 — Preserve song panning

**Location:** `crates/rustytracker-play/src/mixer.rs:467–475`.

`render_sample` calculates voice panning, including its envelope, but
`render_stereo_frame` discards it as `_pan` and uses only the track control pan.
Default controls therefore center voices regardless of the song's panning.
This affects CLI rendering, desktop playback, previews, and the browser engine.

CDX reproduced a fully left MOD channel rendering its first nonzero frame as
`(241, 243)`. All three reports identify the failing synthetic MOD HiFi hash:
actual `88e5efec581056c2`, expected `747d6598ae73e1b4`. CLD reports temporarily
restoring voice panning made the regression pass, then reverting that change.

**Fix:** Combine voice pan with a neutral-by-default track adjustment. Add
stereo tests for hard panning, sample pan, effects, and envelopes; resolve the
regression before updating goldens.

### F02 — Remap instrument references during structural edits

**Locations:** `crates/rustytracker-edit/src/lib.rs:937` and `:956`.

Insertion/removal shifts the instrument vector without updating one-based
`PatternCell::instrument` values. CDX's API roundtrip kept a cell's instrument
number at 1 while its selected instrument changed from `Original` to
`Inserted` after insertion, or to `Remaining` after deletion.

**Fix:** Preserve references to surviving instruments, define the treatment of
deleted references, preserve the zero sentinel, and include all changes in the
same undo operation. Test both edit directions and serialization.

### F03 — Make sample persistence explicit

**Locations:** `crates/rustytracker-edit/src/lib.rs:986`;
`crates/rustytracker-xm/src/writer.rs:184–206`.

`create_sample` without an index appends to the global pool. XM serialization
writes samples through instrument slots, so an unreferenced new sample is
omitted. A fresh `module.new` with a named PCM sample returns `ok:true` and
lists that sample in `result.module`, but loading `module_bytes_b64` finds no
sample with that name. This was independently reproduced during consolidation.

XM's instrument-based storage explains the writer behavior; the defect is
acknowledging a creation that cannot survive the API's byte-based handoff.

**Fix:** Require or provide an explicit instrument attachment, or reject/report
unpersisted sample creation. Test creating a sample in one request and using
the returned bytes in the next request.

### F04 — Populate one default sample slot

**Location:** `crates/rustytracker-edit/src/lib.rs:927–929`.

`create_instrument` fills every sample slot with the same default sample.
The writer consequently emits 16 sample headers and payloads. A four-byte
named sample linked to a new instrument reloaded as 16 named copies in the
consolidation probe. This is file bloat and unintended duplication, rather than
the P0 corruption classification in CLD.

**Fix:** Set the intended default slot and map notes to it. Verify one sample
payload per default instrument after an XM roundtrip.

### F05 — Return metadata for the bytes actually produced

**Locations:** `crates/rustytracker-cli/src/api.rs:488` and `:705`.

`module.new` and `module.apply_patch` dump the in-memory module after writing
bytes. The response can therefore advertise state that serialization omitted
or normalized. Besides F03, consolidation reproduced `module.new` with MOD
output reporting frequency table `linear`, while loading its returned bytes
reports `amiga`.

**Fix:** Generate persisted-state metadata from the serialized bytes, and
report meaningful omissions/conversions explicitly. Counting all normalized
placeholder instruments is not itself evidence of loss: the MOD parser pads
the core instrument pool after loading.

### F06 — Keep muted voices synchronized

**Locations:** `crates/rustytracker-play/src/mixer.rs:378–383` and `:416–421`.

Muted and solo-excluded tracks skip `Trigger` and `Update` commands. They miss
notes and sample/pitch/gain/envelope changes; synchronization then writes stale
mixer state back to the sequencer. CDX reproduced an unmuted track retaining
sample 0 when uninterrupted playback had advanced to sample 16.

**Fix:** Process voice state continuously while mute/solo gates its output.
Keep stopped/disarmed semantics separate. Test restoring audibility after
note and instrument changes.

### F07 — Make track edits respect capacity and fail atomically

**Location:** `crates/rustytracker-edit/src/lib.rs:782–830`.

A standard empty module has 8 active channels and 32 allocated pattern
channels. Insertion tries to allocate channel 33 and fails. CLI new-module
normalization works around this; public editor callers still encounter it.

A separate consolidation probe with pattern capacities `[1, 32]` reproduced
partial mutation: insertion returned `InvalidChannelCount(33)`, capacities
became `[2, 32]`, the module header stayed at 1, and no undo entry existed.

**Fix:** Distinguish active channels from allocated capacity and validate all
patterns before committing changes. Audit deletion for the same partial-failure
pattern. Test heterogeneous capacities and failed edits leaving state unchanged.

### F08 — Return the inserted track's index

**Location:** `crates/rustytracker-edit/src/lib.rs:808`.

The method inserts at `index` but returns `channel_count - 1`. A normalized
one-channel probe inserting at 0 returned `Ok(1)`.

**Fix:** Return the actual insertion index and test insertion at the beginning,
middle, and end. The CLI currently discards this value; the public library
contract is affected.

### F09 — Separate child stdio from the JSON response

**Location:** `crates/rustytracker-cli/src/api.rs:652–654`.

The spawned UI inherits the API process's stdin/stdout/stderr. A process caller
reading until EOF can wait for the UI to exit, and child output can corrupt the
JSON stream. A temporary fake UI that slept and printed a line reproduced both
the delayed pipe closure and a child log in captured stdout.

**Fix:** Detach child stdin/stdout and route stderr to an independent logging
destination. Test the protocol with a persistent child process.

### F10 — Bound and check WAV arithmetic

**Locations:** `crates/rustytracker-cli/src/api.rs:929–931`;
`crates/rustytracker-play/src/state.rs:176–220`.

The accepted `u32` sample rate has no upper bound, while byte rates, duration
limits, and WAV sizes use unchecked multiplication. A request with
`sample_rate:2000000000` and `max_frames:1` exited with code 101 at `api.rs:931`,
returning no JSON. Release arithmetic can wrap instead.

**Fix:** Validate representable rates and frame counts, use checked arithmetic
for RIFF fields, and return a structured error. Avoid imposing an arbitrary
minimum that breaks intentionally supported low-rate rendering.

### F11 — Accept the dump's loop-kind spelling

**Location:** `crates/rustytracker-cli/src/api.rs:1225–1233`.

The dump uses `ping_pong`; the patch parser accepts only `ping-pong` and
`pingpong`. Consolidation reproduced rejection of `loop_kind:"ping_pong"`.

**Fix:** Use a common enum/serialization contract or accept the canonical dump
spelling alongside existing aliases. Add a dump-to-patch roundtrip test.

### F12 — Use the actual device frame stride

**Locations:** `crates/rustytracker-ui/src/playback.rs:192–230` and `:450`.

The stream uses the device's default configuration, but the callback always
groups samples in pairs. For N device channels it advances the engine roughly
N/2 times per physical frame: mono runs at half speed; six-channel output runs
at triple speed. CLD's examples state the inverse. The existing length guard
prevents the buffer-indexing panic suggested by AGY.

An isolated callback probe processed 10,000 physical frames. Sample cursors
were 948 for mono, 1,896 for stereo, and 5,689 for six channels, confirming the
direction of the timing error without opening an audio device.

**Fix:** Carry the configured channel count into callback state, downmix mono,
and define mapping/zero filling for additional channels. Test 1/2/6-channel
buffers advancing the same playback duration.

### F13 — Move reclamation off the audio callback

**Location:** `crates/rustytracker-ui/src/playback.rs:394–395`.

Replacing the owned module in `write_audio` destroys its old pattern/instrument
allocations on the audio thread. Final sample-buffer destruction can also occur
there. The ownership path is verified; actual dropouts were not benchmarked.

**Fix:** Retire old modules through a non-real-time reclamation queue. Using
`Arc<Module>` alone does not solve this if its final reference is dropped in the
callback. Profile callback latency during edits to large modules.

### F14 — Choose bounded render and output defaults

**Locations:** `crates/rustytracker-cli/src/api.rs:580–616` and
`crates/rustytracker-play/src/state.rs:176–206`.

Omitting frame/duration bounds renders until song end or the one-hour cap,
then defaults to inline base64. A looping 44.1 kHz song can produce about
635 MB of PCM and 847 MB of base64. Unknown parameter names are ignored, so
misspelling a bound can select this behavior. Setting `include_wav:false`
without an output path performs the render without returning an audio artifact.
The large-output case was checked in source, not stress-tested.

**Fix:** Supply a bounded default, validate parameters and an output destination,
and use file output for large renders. Share WAV-writing logic so both render
paths enforce the same bounds.

## Design concerns and corrected claims

- **Executable/path permissions (CLD 1):** The local CLI intentionally accepts
  `ui_binary` and output paths. These allow program launch and file replacement,
  but the reviews do not demonstrate an unauthorized caller crossing a security
  boundary. Treat this as a capability-policy concern if an untrusted agent or
  remote service will drive the API. Executable/output allowlists or host-side
  permissions address that boundary; extension validation alone does not.
  `std::fs::write` does not expand `~`, so the `~/.bashrc` example is not a literal
  reproduction of a home-directory overwrite.
- **Default sample selection (CLD 10):** Omitting `default_sample_index` selects
  global sample 0. That can be surprising, but the intended creation contract
  needs clarification before classifying it independently as a bug. Document
  the default or make creation empty/explicit. F04 remains a confirmed defect.
- **Numeric request IDs (CLD 14):** IDs are explicitly typed as strings. Numeric
  rejection is an API design limitation, not a demonstrated contract violation.
  The README describes a request/response protocol, not JSON-RPC compliance.
- **Undo memory (CLD 15):** Structural commands clone before/after module
  metadata and patterns, even for API callers that do not use undo. This merits
  profiling or an undo-free batch mode. The history limit is **64**, not 128,
  and `SampleData` already uses `Arc<Vec<_>>`; PCM buffers are shared across
  snapshots. Repeated code in parsing/WAV writing is a maintenance concern.

## Tests, tooling, and documentation

| Check | Reconciled result |
| --- | --- |
| Workspace tests | Existing reviews agree on the synthetic MOD HiFi failure. CLD records 269 passing entries and 1 failure. |
| Remaining tests | CDX ran the workspace with the regression skipped; remaining executed tests passed. |
| Fixture coverage | The MilkyTracker reference root is unavailable. **Six of thirteen** API tests return early, rather than CLD's nine. Other fixture suites also skip bodies. |
| Formatting | All reviews report `cargo fmt --check` passing. |
| Clippy | Non-strict CLD run reports about 50 warnings. CDX's `-D warnings` run stops on eight core validation lints. Different flags explain warnings versus errors; AGY's 11 is incomplete. |
| Physical/browser playback | No consolidated verification on real devices or in a browser; F12 used a synthetic callback probe. |

These health checks are drawn from the original review runs; the full workspace
suite was not repeated during consolidation because production code is unchanged.

Prioritize synthetic API roundtrips that examine the exact sample created and
reload returned bytes. The current structure test creates an appended `Sine`
sample but asserts against renamed placeholder sample 0 (`Kick`); the empty
sample test examines only the in-memory dump. Make fixture skips visible and
provide a required compatibility run with the reference corpus installed.

The regression fixture is written into the source tree at
`crates/rustytracker-cli/tests/regression.rs:155–159`; cleanup runs only after
assertions at line 222. Use a temporary directory with cleanup on failure.

Resolve clippy/dead-code warnings as P3 maintenance work. Update the README's
`Planned crates` list and its read-only XM description to reflect current
implementation. Unsupported claims of complete compatibility or clean
compilation should not replace the validation limitations above.

## Suggested implementation sequence

1. Fix F01 and restore the PCM regression without refreshing the baseline.
2. Fix F02–F05 with persisted-byte roundtrip tests and an explicit sample
   attachment contract.
3. Fix F06–F08 together as playback-control and structural-editor correctness.
4. Fix F09–F11 and F14 at the API boundary; decide executable/path policy for
   the intended caller model.
5. Fix F12–F13 and verify device mapping and callback latency.
6. Strengthen fixture/test reporting, then address lints and documentation.


## Remediation status — 2026-10-10

F01–F14 are resolved in local commits following the ordered
[implementation plan](docs/superpowers/plans/2026-10-10-review-remediation.md).
The historical diagnoses above refer to the baseline. The completed plan maps
each finding to tests or measurements and records all acceptance evidence:
301 required-fixture test bodies passed, strict clippy/format/diff checks passed,
PCM goldens unchanged, physical stereo and browser playback smoke passed.
Mono/surround hardware and exhaustive C++ runtime comparisons were not available;
those coverage limits are explicit in the evidence.

The [remediation specification](docs/specs/014-review-remediation.md) records
the implemented contracts and maps every finding to its acceptance coverage.
The remaining [ordered follow-ups](docs/superpowers/plans/2026-10-10-review-follow-ups.md)
cover broader callback allocation measurements, undo profiling, interactive and
device validation, and browser audio transport maintenance. These pending tasks
extend the completed remediation's measurement and coverage.
