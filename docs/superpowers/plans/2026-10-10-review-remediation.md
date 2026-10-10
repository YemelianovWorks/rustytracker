# Review remediation implementation plan

**Date:** 2026-10-10  
**Baseline:** `c33a0dcdeceb5b87e47839fc2a99de1a246ab1db`  
**Findings:** [Consolidated review](../../../combined-review.md)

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

- [ ] Specify deletion behavior in tests: references to surviving instruments
  retain their identity; references to the removed entry are cleared to the
  instrument-zero sentinel. Preserve notes and document the existing
  instrument-memory semantics of that sentinel.
- [ ] Remap one-based instrument numbers on insertion/removal, including hidden
  allocated channels. Preserve zero and reject unrepresentable references
  before mutation.
- [ ] Include the vector edit and all reference edits in one undo operation.
  Verify undo/redo and CLI byte roundtrips.

### 2.2 Sample attachment and default slots (F03–F04)

- [ ] Add a supported explicit attachment operation for an instrument slot,
  usable in the same patch as sample creation. Validate instrument, slot, and
  sample indexes; include it in API discovery and undo handling.
- [ ] Allow a sample to be temporarily unattached within a patch. At the end
  of the patch, reject newly created meaningful samples that the selected
  output format cannot persist, with an actionable structured error.
- [ ] Populate only the intended default sample slot in a newly created
  instrument and map its notes to that slot. Verify that one source sample
  becomes one XM payload, including named samples with empty PCM data.
- [ ] Cover creation in a single patch followed by a second API request using
  the returned bytes. Verify edits to existing instrument slots as well as new
  instruments, and catch the current unreferenced `Sine` test case.

**Recommended contract:** Sample ownership is explicit; the API does not guess
an instrument from a global pool index. Keep the protocol-v1 behavior of omitted
`default_sample_index` documented and tested while fixing the duplicate-slot
bug. A change to that default should be an explicit, separately documented
contract change.

### 2.3 Persisted-state responses (F05)

- [ ] Share a serialization-and-reload helper between `module.new` and
  `module.apply_patch`; build `result.module` from the persisted representation.
- [ ] Return explicit conversion/omission details where the target format
  changes meaningful state. Treat intentional placeholder-pool normalization
  as normalization, not loss.
- [ ] Test XM and MOD responses, including MOD frequency-table normalization,
  sample names/data, instrument identity, and effect representability.

**Acceptance:** Focused editor, XM/MOD writer, and CLI API tests pass. Every
successful asset-creation request preserves its declared assets in returned
bytes, and the response dump matches a fresh load of those bytes.

## Phase 3 — Correct mute/solo and track edits (F06–F08)

**Files:** `rustytracker-play/src/mixer.rs`, `rustytracker-edit/src/lib.rs`,
`rustytracker-core/src/lib.rs` only where a reusable pattern operation is needed,
playback/editor tests.

- [ ] Keep processing voice triggers and updates while mute/solo suppresses
  output. Preserve distinct stopped/disarmed behavior. Test restoration across
  note, instrument, sample, volume, pitch, and envelope changes.
- [ ] Make track insertion/deletion handle both editor-sized and parsed
  patterns. Shift active cells within spare allocation; grow/shrink allocation
  only when appropriate. Preserve the core empty-pattern allocation contract.
- [ ] Stage structural changes or preflight every affected pattern before
  committing. A failure must leave the entire module and undo history unchanged.
- [ ] Return the actual inserted index. Test beginning/middle/end insertion,
  mixed pattern capacities, the maximum active count, deletion, and undo/redo.

**Acceptance:** The CDX mute/sample-switch reproduction follows sample 16 after
unmuting. Inserting into `Module::empty()` succeeds below the active-channel
limit. The `[1, 32]` pattern case either succeeds consistently or fails with
both patterns unchanged. Existing core allocation tests still pass.

## Phase 4 — Make the API bounded and composable (F09–F11, F14)

**Files:** `rustytracker-cli/src/api.rs`, `rustytracker-play/src/state.rs`, API and
WAV-render tests, API documentation/discovery.

### 4.1 Child process protocol (F09)

- [ ] Detach child stdin/stdout and send stderr to an independent logging
  destination. Test using a persistent fake UI with guaranteed cleanup.
- [ ] Verify callers receive exactly one JSON response and EOF without waiting
  for the child to exit. Preserve configured `ui_binary` support.

### 4.2 Shared WAV limits and arithmetic (F10)

- [ ] Use checked arithmetic for byte rate, frame counts, duration conversions,
  RIFF sizes, and allocation limits. Reject invalid requests before rendering.
- [ ] Add a documented maximum WAV sample rate while retaining the existing
  supported minimum of 1. Proposed upper bound: 192,000 Hz.
- [ ] Share WAV-writing logic between bounded API rendering and library
  rendering. Support streaming file output to avoid holding long renders and
  base64 copies in memory; retain compatible wrappers for existing callers.
- [ ] Test the reproduced two-billion-Hz request, exact representable-size
  boundaries, zero values, and debug/release behavior using synthetic modules.

### 4.3 Loop spelling and render defaults (F11, F14)

- [ ] Accept canonical `ping_pong` and retain existing aliases. Test the
  dump-to-patch contract.
- [ ] Reject unknown request/parameter fields with structured errors so a
  misspelled bound cannot silently select an unbounded render.
- [ ] Introduce named limits for default duration and inline payload size.
  Recommended defaults: 5 seconds and at most 8 MiB of raw inline WAV data.
  Longer renders require explicit bounds and a file destination.
- [ ] Reject `include_wav:false` without an output path before starting work.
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

- [ ] Carry `config.channels()` into callback state and use it as the physical
  frame stride. Downmix mono; map stereo to the first two channels and zero any
  additional channels under the documented mapping policy.
- [ ] Verify equal-duration 1/2/6-channel buffers advance playback equally,
  route samples correctly, and handle buffer boundaries without panics.
- [ ] Move replaced module owners through a bounded retirement queue to a
  non-real-time reclaimer. An `Arc` must not lose its final reference in the
  callback. Define queue-full behavior that defers updates or retains ownership.
- [ ] Test ownership retirement, backpressure, worker shutdown, and repeated
  edits. Measure callback latency with large modules; report measurements
  separately from deterministic correctness checks.
- [ ] Perform desktop playback smoke checks with available device layouts and
  a browser/WASM smoke check after the shared engine changes.

**Acceptance:** Device layouts preserve tempo and sample progression. Module
reclamation occurs off the callback even under queue pressure. Physical device
coverage and timing measurements are recorded with their limitations.

## Phase 6 — Make validation and documentation dependable

**Files:** `rustytracker-test-support`, fixture-dependent tests,
`rustytracker-cli/tests/regression.rs`, repository CI configuration, README and
affected specs; warning-producing code after functional fixes are stable.

- [ ] Make fixture skips visible. Add a compatibility-required mode that fails
  when the reference root is absent, and run it in CI with a pinned MilkyTracker
  reference revision supplied through `MILKYTRACKER_ROOT`.
- [ ] Keep critical API/playback tests independent of external fixtures. Ensure
  tests inspect created assets and re-parse returned bytes rather than merely
  asserting against placeholders or response metadata.
- [ ] Move synthetic regression files into temporary directories with cleanup
  on failure; verify the suite leaves no generated source-tree artifacts.
- [ ] Resolve clippy and dead-code warnings deliberately. Profile structural
  undo snapshots if needed; retain shared PCM buffers and the documented
  64-command limit. Consider an undo-free API batch mode only if measurements
  justify it.
- [ ] Update implemented-crate lists, XM writer descriptions, sample ownership,
  request-ID types, render bounds, and capability semantics in documentation.
- [ ] Run final acceptance checks:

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
