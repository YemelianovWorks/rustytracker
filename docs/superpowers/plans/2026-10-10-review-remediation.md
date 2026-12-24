# Review remediation implementation plan

**Date:** 2026-10-10

**Status:** Complete through `b220eb0`; all F01–F14 acceptance checks are
recorded below. Remaining work is in the
[follow-up plan](2026-10-10-review-follow-ups.md).

**Baseline:** `c33a0dcdeceb5b87e47839fc2a99de1a246ab1db`

**Findings:** [Consolidated review](../../../combined-review.md)

**Specification:** [Review remediation contracts](../../specs/014-review-remediation.md)

**Goal:** Resolve the fourteen prioritized findings in the agreed order, with
behavioral evidence for each fix and a complete compatibility run at the end.

This document tracks implementation progress and validation evidence. Each phase should produce a small set of reviewable commits.
Tests for compatibility-sensitive behavior come before implementation, following
[the TDD policy](../../specs/002-tdd-plan.md).

## Order and dependencies

| Phase | Findings | Result required before proceeding |
| --- | --- | --- |
| 1 | F01 | Existing synthetic PCM regression passes without a baseline update |
| 2 | F02–F05 | Instrument references and created assets survive serialized-byte roundtrips |
| 3 | F06–F08 | Mute/solo restores current audio; structural track edits are atomic and return the correct index |
| 4 | F09–F11, F14 | API calls return clean JSON, validate arithmetic, and bound rendering |
| 5 | F12–F13 | Device channel mapping preserves time; module reclamation happens outside the callback |
| 6 | Test/tooling/docs observations | Fixture coverage is explicit and required checks pass |

## Working rules

- Add focused failing behavioral tests before changing playback, editor, or
  serialization contracts. Use synthetic fixtures so these tests always run.
- Preserve the MilkyTracker-compatible empty core pool: 128 instruments,
  16 slots per instrument, and editor patterns allocated for 32 channels.
- Check written bytes by parsing them again. In-memory metadata alone cannot
  establish persistence or format compatibility.
- Keep new format values, limits, and masks in named constants. Preserve public
  crate facades where possible and document intentional API behavior changes.
- Run focused tests after each commit-sized change. Run formatting and touched
  crate checks per phase; finish with the full workspace and fixture suite.
- Update this plan's checkboxes with implementation evidence. Review reports are
  hypotheses to verify, not a reason to refresh golden files automatically.

## Phase 1 — Restore stereo output (F01)

**Files:** `rustytracker-play/src/mixer.rs`, relevant mixer/preview tests,
`rustytracker-cli/tests/regression.rs`.

- [x] Add stereo tests for fully left/right samples, a panning effect, and a
  panning envelope. Include neutral and explicitly adjusted track controls.
- [x] Use the effective voice pan and apply the track adjustment relative to
  center. Neutral controls must reproduce the pre-regression result.
- [x] Verify all mixer modes and preview playback, then run the existing PCM
  regression. Investigate any remaining mismatch against reference behavior.

**Acceptance:** `cargo test -p rustytracker-play` and
`cargo test -p rustytracker-cli --test regression` pass; the synthetic HiFi hash
is `747d6598ae73e1b4`, with no golden update required for this restoration.

**Evidence:** Five new synthetic panning tests failed on the baseline and pass
after restoration. The full playback suite and CLI PCM regression pass; the
existing `747d6598ae73e1b4` golden remains unchanged.

## Phase 2 — Preserve references and persisted assets (F02–F05)

**Files:** `rustytracker-edit/src/lib.rs`, `rustytracker-cli/src/api.rs`,
`rustytracker-xm/src/writer.rs`, editor/API/writer tests, API documentation.

### 2.1 Instrument references (F02)

- [x] Specify deletion behavior in tests: references to surviving instruments
  retain their identity; references to the removed entry are cleared to the
  instrument-zero sentinel. Preserve notes and document the existing
  instrument-memory semantics of that sentinel.
- [x] Remap one-based instrument numbers on insertion/removal, including hidden
  allocated channels. Preserve zero and reject unrepresentable references
  before mutation.
- [x] Include the vector edit and all reference edits in one undo operation.
  Verify undo/redo and CLI byte roundtrips.

### 2.2 Sample attachment and default slots (F03–F04)

- [x] Add a supported explicit attachment operation for an instrument slot,
  usable in the same patch as sample creation. Validate instrument, slot, and
  sample indexes; include it in API discovery and undo handling.
- [x] Allow a sample to be temporarily unattached within a patch. At the end
  of the patch, reject newly created meaningful samples that the selected
  output format cannot persist, with an actionable structured error.
- [x] Populate only the intended default sample slot in a newly created
  instrument and map its notes to that slot. Verify that one source sample
  becomes one XM payload, including named samples with empty PCM data.
- [x] Cover creation in a single patch followed by a second API request using
  the returned bytes. Verify edits to existing instrument slots as well as new
  instruments, and catch the current unreferenced `Sine` test case.

**Implemented contract:** Sample ownership is explicit; the API does not guess
an instrument from a global pool index. Keep the protocol-v1 behavior of omitted
`default_sample_index` documented and tested while fixing the duplicate-slot
bug. A change to that default should be an explicit, separately documented
contract change.

### 2.3 Persisted-state responses (F05)

- [x] Share a serialization-and-reload helper between `module.new` and
  `module.apply_patch`; build `result.module` from the persisted representation.
- [x] Return explicit conversion/omission details where the target format
  changes meaningful state. Treat intentional placeholder-pool normalization
  as normalization, not loss.
- [x] Test XM and MOD responses, including MOD frequency-table normalization,
  sample names/data, instrument identity, and effect representability.

**Acceptance:** Focused editor, XM/MOD writer, and CLI API tests pass. Every
successful asset-creation request preserves its declared assets in returned
bytes, and the response dump matches a fresh load of those bytes.

## Phase 3 — Correct mute/solo and track edits (F06–F08)

**Files:** `rustytracker-play/src/mixer.rs`, `rustytracker-edit/src/lib.rs`,
`rustytracker-core/src/lib.rs` only where a reusable pattern operation is needed,
playback/editor tests.

- [x] Keep processing voice triggers and updates while mute/solo suppresses
  output. Preserve distinct stopped/disarmed behavior. Test restoration across
  note, instrument, sample, volume, pitch, and envelope changes.
- [x] Make track insertion/deletion handle both editor-sized and parsed
  patterns. Shift active cells within spare allocation; grow/shrink allocation
  only when appropriate. Preserve the core empty-pattern allocation contract.
- [x] Stage structural changes or preflight every affected pattern before
  committing. A failure must leave the entire module and undo history unchanged.
- [x] Return the actual inserted index. Test beginning/middle/end insertion,
  mixed pattern capacities, the maximum active count, deletion, and undo/redo.

**Acceptance:** The CDX mute/sample-switch reproduction follows sample 16 after
unmuting. Inserting into `Module::empty()` succeeds below the active-channel
limit. The `[1, 32]` pattern case either succeeds consistently or fails with
both patterns unchanged. Existing core allocation tests still pass.

## Phase 4 — Make the API bounded and composable (F09–F11, F14)

**Files:** `rustytracker-cli/src/api.rs`, `rustytracker-play/src/state.rs`, API and
WAV-render tests, API documentation/discovery.

### 4.1 Child process protocol (F09)

- [x] Detach child stdin/stdout and send stderr to an independent logging
  destination. Test using a persistent fake UI with guaranteed cleanup.
- [x] Verify callers receive exactly one JSON response and EOF without waiting
  for the child to exit. Preserve configured `ui_binary` support.

### 4.2 Shared WAV limits and arithmetic (F10)

- [x] Use checked arithmetic for byte rate, frame counts, duration conversions,
  RIFF sizes, and allocation limits. Reject invalid requests before rendering.
- [x] Add a documented maximum WAV sample rate while retaining the existing
  supported minimum of 1. Implemented upper bound: 192,000 Hz.
- [x] Share WAV-writing logic between bounded API rendering and library
  rendering. Support streaming file output to avoid holding long renders and
  base64 copies in memory; retain compatible wrappers for existing callers.
- [x] Test the reproduced two-billion-Hz request, exact representable-size
  boundaries, zero values, and debug/release behavior using synthetic modules.

### 4.3 Loop spelling and render defaults (F11, F14)

- [x] Accept canonical `ping_pong` and retain existing aliases. Test the
  dump-to-patch contract.
- [x] Reject unknown request/parameter fields with structured errors so a
  misspelled bound cannot silently select an unbounded render.
- [x] Introduce named limits for default duration and inline payload size.
  Implemented defaults: 5 seconds and at most 8 MiB of inline WAV bytes.
  Renders exceeding that inline limit require explicit bounds and a file
  destination.
- [x] Reject `include_wav:false` without an output path before starting work.
  Test destination selection, looping songs, and limits without allocating
  hour-long buffers.

**Capability policy:** Keep the trusted local CLI contract. Document executable
launch and file replacement explicitly, and validate output format/path
consistency. A restricted embedding can add executable/output allowlists; file
extensions alone are not a security boundary. Keep string request IDs and
document them rather than changing them under a correctness fix.

**Acceptance:** The API never emits child logs into JSON, reproduced overflow
returns a structured error, both WAV paths enforce the same representability
limits, and ordinary requests finish with a bounded useful output.

## Phase 5 — Correct device mapping and callback ownership (F12–F13)

**Files:** `rustytracker-ui/src/playback.rs`, callback tests; shared playback code
only if required for the ownership boundary.

- [x] Carry `config.channels()` into callback state and use it as the physical
  frame stride. Downmix mono; map stereo to the first two channels and zero any
  additional channels under the documented mapping policy.
- [x] Verify equal-duration 1/2/6-channel buffers advance playback equally,
  route samples correctly, and handle buffer boundaries without panics.
- [x] Move replaced module owners through a bounded retirement queue to a
  non-real-time reclaimer. An `Arc` must not lose its final reference in the
  callback. Define queue-full behavior that defers updates or retains ownership.
- [x] Test ownership retirement, backpressure, worker shutdown, and repeated
  edits. Measure callback latency with large modules; report measurements
  separately from deterministic correctness checks.
- [x] Perform desktop playback smoke checks with available device layouts and
  a browser/WASM smoke check after the shared engine changes.

**Acceptance:** Device layouts preserve tempo and sample progression. Module
reclamation occurs off the callback even under queue pressure. Physical device
coverage and timing measurements are recorded with their limitations.

## Phase 6 — Make validation and documentation dependable

**Files:** `rustytracker-test-support`, fixture-dependent tests,
`rustytracker-cli/tests/regression.rs`, repository CI configuration, README and
affected specs; warning-producing code after functional fixes are stable.

- [x] Make fixture skips visible. Add a compatibility-required mode that fails
  when the reference root is absent, and run it in CI with a pinned MilkyTracker
  reference revision supplied through `MILKYTRACKER_ROOT`.
- [x] Keep critical API/playback tests independent of external fixtures. Ensure
  tests inspect created assets and re-parse returned bytes rather than merely
  asserting against placeholders or response metadata.
- [x] Move synthetic regression files into temporary directories with cleanup
  on failure; verify the suite leaves no generated source-tree artifacts.
- [x] Resolve clippy and dead-code warnings deliberately. Profile structural
  undo snapshots if needed; retain shared PCM buffers and the documented
  64-command limit. Consider an undo-free API batch mode only if measurements
  justify it.

  Lint cleanup and preservation of shared PCM/history limits are complete.
  Structural undo profiling was not required for F01–F14 correctness; the
  remaining measurement work is explicitly unchecked as H02 in the
  [follow-up plan](2026-10-10-review-follow-ups.md).
- [x] Update implemented-crate lists, XM writer descriptions, sample ownership,
  request-ID types, render bounds, and capability semantics in documentation.
- [x] Run final acceptance checks:

```sh
cargo fmt --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace --no-fail-fast
git diff --check
```

Run the required fixture mode with the pinned reference root as an additional
gate. Record the number of tests whose bodies ran, fixture coverage, PCM/hash
results, and manual smoke-test outcomes. Do not claim compatibility from early
returning test entries.

**Acceptance:** All fourteen findings have passing regression coverage or
measured evidence appropriate to their type, the required compatibility run
passes, strict tooling is clean, and documented behavior matches the API.

For eventual behavior-changing PRs, follow the repository's
[AI review and merge policy](../../specs/013-ai-review-policy.md): finish local
validation, obtain the configured PR review, and resolve valid findings before
merging.

## Completion evidence — 2026-10-10

All phases are implemented. Historical review reports describe the baseline;
this section records the completed remediation and its practical limits.

| Finding | Regression/acceptance evidence |
| --- | --- |
| F01 | Five stereo/sample/effect/envelope/preview tests; all mixer modes; original synthetic HiFi hash `747d6598ae73e1b4` restored |
| F02 | Hidden-channel instrument remapping, zero sentinel, overflow atomicity, single undo/redo, two-request XM identity roundtrip |
| F03 | Explicit attachment, invalid indexes, rejection of unattached/unsupported MOD-slot creations, created PCM and named-empty samples reloaded from bytes |
| F04 | New instrument owns one default slot; exactly one named-empty XM payload; protocol-v1 sample-zero default retained |
| F05 | Shared serialization/reload response; XM/MOD dump equality; MOD name/PCM identity and frequency conversion; orphan omissions reported |
| F06 | Mute and solo restore sample 16 and identical PCM after note/pitch/volume/envelope changes; stopped/disarmed behavior tested separately |
| F07 | Core editor capacity retained, parsed/editor mixed `[1,32]` patterns succeed, invalid/occupied capacity failures leave module/history unchanged |
| F08 | Beginning/middle/end insertion returns requested index; deletion and undo/redo preserve cells |
| F09 | Persistent fake UI cannot hold response EOF or contaminate JSON; null input/output, independent stderr log, guaranteed process cleanup |
| F10 | Shared checked RIFF/rate/frame/duration arithmetic; exact RIFF boundary, zero and two-billion-Hz errors; memory/stream byte equality; writer failure; debug/release tests |
| F11 | `ping_pong`, `ping-pong`, and `pingpong` accepted and saved |
| F12 | Actual song clock/channel state and preview progression equal for 1/2/6 physical channels; mono average, stereo routing, extra/trailing silence |
| F13 | Worker retains final registered module/PCM owner; reclamation thread recorded; bounded queue deferral/order, shutdown and 200 repeated updates tested |
| F14 | Five-second looping default, strict unknown-field rejection, 8 MiB inline bound, destination/extension validation and streaming-file equality |

### Final gates

- `cargo fmt --check`: passed.
- `cargo clippy --workspace --all-targets -- -D warnings`: passed.
- `MILKYTRACKER_ROOT=/tmp/rustytracker-milkytracker-reference MILKYTRACKER_REQUIRE_FIXTURES=1 cargo test --workspace --no-fail-fast`: passed,
  **301 test bodies**, zero failures and zero fixture skips. Two opt-in
  hardware/timing entries are ignored by this gate and were executed separately.
- Required mode with an intentionally missing root failed with the expected
  fixture error; optional mode prints caller-specific skip notices.
- Reference revision: `e3ceb05105e8c5bdc907d6451245bf5a1926b1f9`, pinned in
  `.github/workflows/ci.yml`. All five bundled fixture JSON/play-state goldens
  and twenty fixture PCM hashes passed; all four synthetic MOD hashes passed.
  No golden files were changed. These are the existing Rust regression baselines,
  not a new exhaustive comparison against a running C++ mixer.
- Release API/WAV bounds suite: seven tests passed, including reproduced
  arithmetic overflow and exact representable-size boundaries.
- `git diff --check`: passed. Synthetic regression uses an RAII temporary
  directory; generated browser fixtures were removed. Shared PCM buffers and
  the 64-command undo limit remain; an undo-free API mode was not required by
  correctness results.

### Playback smoke and timing

The physical desktop audio engine passed on **MacBook Pro Speakers, stereo,
48,000 Hz, F32**: its live callback published sounding preview meters and shut
down without a device error. Mono and six-channel hardware were unavailable;
those layouts have deterministic callback coverage. Full interactive desktop
editing was not part of this playback smoke.

The rebuilt browser/WASM player loaded `milky.xm`, enabled playback, advanced
from row/tick `00/00` to `18/03` at 48,000 Hz, stopped, and reloaded to `00/00`.
There were no console errors; the existing ScriptProcessorNode deprecation
warning remains. Browser loading required the matching `wasm-bindgen` CLI
0.2.123, installed under `/tmp` to preserve the user's global version. The build
script now checks the version before generating the package.

A release callback experiment used 256 patterns, a shared one-million-frame
PCM buffer, a sounding voice, 128 output frames, and 200 module replacements.
Measured callback durations: **p50 2.708 µs, p99 6.958 µs, maximum 7.750 µs**.
Cloning/registration occurred before the timed callback. This is a local timing
sample, not a scheduler/device deadline guarantee or a benchmark of every effect.

### Reviewable commits

- `34ac0d4`: stereo panning restoration and initial plan.
- `6c0976b`: instrument/sample ownership and atomic structural editing.
- `f4cb5d3`: current gated voices and shared checked WAV rendering.
- `2125652`: persisted API assets, bounded rendering, and child protocol.
- `38607c8`: device mapping and module retirement.
- Final maintenance commit: required pinned CI, visible fixture skips,
  cleanup, strict lint fixes, README contracts, and these review results.

The eventual PR review/merge policy still applies when a PR is opened. This
work ends with local reviewable commits; CI configuration was validated locally,
and no remote CI result or merge is claimed.
