# Lean 4 Whole-System Verification Roadmap

Date: 2026-10-10

Status: M0–M2 implemented and locally validated. M2 covers the production
`wav_byte_len` leaf on its recorded native extraction profile. M3 instrument, sample-pool,
track, cell/range, order/pattern, row-shift and observable history leaves are implemented; the remainder of M3 and M4–M8
remain pending.

Rust baseline: `b220eb0c880cc2422963c35c23e4585ae113480e`.

MilkyTracker reference: `e3ceb05105e8c5bdc907d6451245bf5a1926b1f9`.

Specification: [Lean 4 verification design](../../specs/015-lean4-verification.md).
Obligations: [theorem catalog](../../formal/theorem-catalog.md).

## Delivery order

| Milestone | Result | Main obligations | Depends on |
| --- | --- | --- | --- |
| M0 ✓ | Reproducible proof build and fail-closed audit | Toolchain, manifest, CI trust policy | — |
| M1 ✓ | Executable tracker model and reference observations | CORE-01–06, MILKY-01 definitions | M0 |
| M2 | One demonstrated production Rust binding; C++ binding feasibility recorded | Selected CORE/CODEC refinements | M1 |
| M3 | Editor identity, atomicity, undo, and transforms | EDIT-01–10 | M1–M2 |
| M4 | XM/MOD/WAV codec and persistence proofs | CODEC-01–11, API-01 | M3 |
| M5 | Sequencer/effect/loop proofs and matched reference traces | PLAY-01–09 | M4 |
| M6 | DSP mathematics and staged numeric refinement | DSP-01–07 | M5 |
| M7 | API, runtime ownership, and frontend controller proofs | API-02–04, RT-01–05, UI-01–03 | M6 |
| M8 | Composed compatibility claims and selected C++ semantics binding | MILKY-01–04, evidence report | M7 |

This is an execution order, not a schedule estimate. A milestone publishes
proof status and binding status separately. Unsupported extraction or numeric
work remains explicitly pending; it cannot inherit a completed model proof's
status. Keep the separate [performance/validation follow-ups](2026-10-10-review-follow-ups.md)
for empirical concerns such as callback allocation and physical devices.

## M0 — Build, trust policy, and coverage accounting

**Implemented files:** `formal/lean-toolchain`, `formal/lakefile.toml`,
`formal/lake-manifest.json`, `formal/Tracker.lean`, `formal/Tracker/Audit.lean`,
`formal/coverage.toml`, `scripts/check_formal.sh`,
`scripts/check_formal_bindings.py`, `scripts/tests/test_formal_gate.py`,
`.github/actions/setup-formal/action.yml`, and `.github/workflows/ci.yml`.

- [x] Bootstrap a project-local Lean 4.34.1/Std package, rechecking for a patched
  stable release before selecting the exact pin. Keep the global toolchain
  untouched. Lock every added dependency and build tool revision.
- [x] Implement the coverage manifest schema: stable catalog ID, declaration,
  profile/preconditions, proof and binding statuses, assumptions, source
  dependency hashes, extraction/build settings, and evidence references.
- [x] Build an explicit root importing every published proof. Add a compiled
  declaration/axiom audit that enumerates manifest entries and examines
  transitive dependencies, not just text searches for `sorry`.
- [x] Fail closed on missing declarations, `sorryAx`, custom/native-evaluation
  axioms, stale bindings, build/audit errors, and mismatched required reference
  revisions. Permit only the design's enumerated foundational axioms.
- [x] Add isolated negative gate cases: hidden/transitive `sorry`, a custom
  axiom, a native-evaluation proof, missing root import, deleted declaration,
  changed source dependency, absent required reference, and an auditor crash.
  Each must return a failing exit status and diagnostic.
- [x] Add a proof-only CI job and a separate conformance job. Record toolchain,
  profiles, theorem counts by binding level, and skipped/pending work. Require
  a real audited bootstrap theorem so an empty build cannot masquerade as proof
  coverage. Do not label all planned catalog entries proved.

**Exit:** A clean checkout builds the package and passes its audit; every
negative case fails deliberately. Publish the exact trusted-component and
axiom inventory. A text scan is only an additional hygiene check.

## M1 — Domain model, oracle adapters, and compatibility profiles

**Implemented files:** `formal/Tracker/Model/Core.lean`,
`formal/Tracker/Compat/Observation.lean`, `formal/Tracker/Proofs/Core.lean`,
`formal/Tracker/Proofs/Profiles.lean`, `formal/tools/LeanObserver.lean`,
`formal/tools/milky/`, `formal/auxiliary-theorems.json`,
`crates/rustytracker-cli/examples/formal_observer.rs`,
`scripts/check_formal_conformance.py`, and [M1 evidence](../../formal/m1-evidence.md).

- [x] Model pattern dimensions, active/allocated channels, notes, instruments,
  global pools/local slots, stable ghost asset identities, PCM values, and
  fixed-width names. Define `StorageValid`, `Playable`, and `Exportable`
  separately and provide meaningful valid/invalid witnesses.
- [x] Prove CORE-01–06, including checked arithmetic for relevant word widths,
  UTF-8 byte capacity, and the actual empty-core defaults. Explicitly distinguish
  newly created instruments from preallocated empty-pool instruments.
- [x] Define canonical observations independently of implementation dumps:
  complete sample payloads, cells, note maps, effects, metadata, and discrete
  playback state. State which placeholder/index differences normalize away.
- [x] Define XM/FT2, MOD/ProTracker, malformed-input, and RustySynth-extension
  profiles. State the initial shared text-encoding domain and platform-width
  assumptions. Verify supported profiles are nonempty.
- [x] Build the pinned C++ reference headlessly, recording clean source/submodule
  hashes, compiler, platform, and settings. Reuse `milkycli`/`milkyplay` where
  useful; add small explicit adapters for observations or edits they do not
  expose. Do not use the different local GUI build as the oracle.
- [x] Implement the Lean executable model and Rust/C++ conformance adapters.
  Give cases deterministic seeds, size/frame/time budgets, complete input and
  output records, and failure-safe temporary storage. Begin with empty modules,
  populated instrument/sample cases, and simple XM/MOD cells.
- [x] Classify and reduce each mismatch class. Record any missing backend/effect
  support as a coverage gap rather than normalizing it out or skipping silently.

**Exit:** CORE proofs are audited, all three runners can express the same small
cases, and the observation/profile definitions explain legitimate differences.
Runtime comparisons are reported as tests, not universal implementation proofs.

**Result:** 54 published model declarations (53 CORE and one bootstrap), 176
generated support theorems audited separately, 28 trust-gate tests, 305 Lean/Rust
cases, 17 three-runner file cases and three C++ empty-constructor shape cases.
Nine file cases fully agree; seven MOD fadeout cases and one two-frame MOD sample
remain classified counterexamples. Eleven comparison mutations are detected.
M1 is complete with those recorded gaps; MOD metadata/short-sample policy and
playback equivalence are not claimed.

## M2 — Establish a production-code connection before broad proofs

**Candidate targets:** `wav_byte_len` in
`crates/rustytracker-play/src/wav.rs`, wrapping delta decoding in
`crates/rustytracker-xm/src/parser.rs`, and the scalar instrument-reference
remapping used by `crates/rustytracker-edit/src/lib.rs`.

- [x] Run a pinned Aeneas/Charon feasibility trial on small actual production
  functions. Inspect the reachable dependency/external-model requirements,
  machine arithmetic, errors, and termination behavior. Record unsupported
  constructs and the exact Lean/Rust/extractor revision combination.
- [x] If isolation is needed, move a small pure helper into a production-used
  module with existing behavior tests. Do not verify a duplicate helper that
  the application never calls. Keep public crate facades stable where possible.
- [x] Generate Lean artifacts and prove at least one extracted target refines
  the independent model under meaningful input preconditions. Audit all
  external models and transitive axioms; record extraction/compiler assumptions.
- [x] Automate regeneration and source-dependency fingerprints. An altered
  function, constant, type, feature, dependency, or target must invalidate the
  old binding. Add a deliberate source mutation that fails the gate.
- [x] Assess a narrow defined-behavior C++ function's possible semantics-binding
  route. Record the needed language semantics and translation trust; leave
  `MILKY-04` pending until the M8 gate succeeds. Aeneas is not the C++ route.

**Exit:** At least one real Rust function has an audited extracted refinement,
or the feasibility result explicitly records why that exit is not yet met.
Model/conformance work can continue with honest binding levels while extraction
remains pending; it cannot claim an M2 production proof from test agreement.

**Completed result:** The unchanged production `wav_byte_len` generates two
unedited Lean files through Aeneas `d119a474` / Charon `79801650` with nightly
2026-09-17 on arm64 macOS. The reviewed Lean/Mathlib 4.34.1 backend port now builds
including upstream tests. Two extracted theorems and 23 support declarations
are audited with only the three allowed standard Lean axioms.

The full refinement covers every U64, exact Rust overflow errors and termination;
its successful result is `4 * frames + 44`, permitted iff the RIFF chunk length
`4 * frames + 36` fits U32. The production binding gate regenerates the actual
Rust closure, checks 38 source inputs and binary/dependency pins, rebuilds the
backend/proofs, compiles an independent fixed contract and rechecks inputs.
A kernel-only mode checks the artifact without promoting a native binding.

Nineteen binding/audit tests and two real Rust re-extraction mutations complement
the earlier 15 inventory tests. A Rust header change `44 → 45` breaks the full
proof even when its constant lemma is updated. A rebased spec can build its own
proofs but fails the independent contract anchor. The previously proposed
`>` to `>=` mutation is semantically inert here: every reachable RIFF length is
0 modulo 4, while U32.max is 3 modulo 4. It remains a freshness test only.

The [M2 evidence](../../formal/m2-evidence.md) retains initial failed attempts,
the final port/lock, kernel audit, native report, mutation diagnostics and C++
`LittleEndian::GET_WORD` assessment. The delta decoder still lacks an iterator
`map` model. Translator/native binary fidelity, Rust standard-library models and
the pinned upstream dependency cache remain explicit trust inputs. The MSRV
compiler, other targets, WAV I/O and C++ semantics are outside this binding.
CODEC-11's full stream/memory-equivalence family remains planned; M2's production
exit is met by this helper. Next: M3's edit identity, atomicity and undo proofs.

## M3 — Identity-preserving edits and undo

**Targets:** `crates/rustytracker-edit/src/lib.rs`, asset/track/edit tests, and
`formal/Tracker/Edit/` with editor proofs.

**Current leaves:** 166 audited `model_only` editor declarations: 35 initial
instrument/attachment/history, 48 sample-pool/track, 59 cell/range/order/pattern
and 24 row-shift/loss/undo proofs. The gate compares 357 finite Rust scenarios /
2279 complete observations. See [current M3 evidence](../../formal/m3-rows-evidence.md).
Whole-pattern row undo uses only the captured lost row; variable-slot row fixtures
cover 1/2/4 slots, with independently checked shape evolution. Wider storage
invariants, waveform/loop transforms and actual production command
representation/inverse proofs keep the task boxes and full M3 exit open.
Next: sample waveform transforms and loop relocation.

- [ ] Formalize insert/delete/attach operations, reference remapping, and a
  before/after history transition. Prove EDIT-01–08 first, including hidden
  channels, overflow, mixed capacities, occupied spare data, named empty
  samples, and omitted-default-sample behavior.
- [ ] Expand EDIT-09–10 into local cell edits, range transforms, order/pattern
  operations, sample transforms/loop relocation, history eviction, and redo
  branch truncation. State exactly which operations are reversible or lossy.
- [ ] Connect the model to production through supported extraction or generated
  conformance cases for every operation. Exercise successful operations and
  all declared failure classes, comparing module and history observations.
- [ ] Mutate the model/adapter to retain stale instrument numbers, populate all
  default slots, partially commit a track edit, or return the last track index.
  Check that the corresponding proof/conformance obligation detects each case.

**Exit:** The relevant editor families are proved with actual accepted/rejected
witnesses; all targeted production operations have recorded bindings. Original
Rust editor tests continue to pass. Unresolved counterexamples become explicit
contract decisions or separate correctness fixes, not extra theorem premises.

## M4 — Codecs, normalization, WAV, and persisted API results

**Targets:** XM/MOD parser/writer crates, shared WAV writer, API
serialization/reload, `formal/Tracker/Codec/`, and persistence proofs.

- [ ] Prove bounded byte reads, packed fields, endian conversions, 8/16-bit
  wrapping delta inverses, and supported effect mappings. Handle incomplete
  words, truncated headers, odd lengths, unknown flags, and format quirks under
  explicit input profiles.
- [ ] Define independent XM/MOD normalizers and meaningful-field inventories.
  Prove CODEC-06–09, including length accounting, accepted result shape,
  termination, semantic roundtrip, representability, and conversion reporting.
  Keep resource admission separate from mathematical termination.
- [ ] Prove CODEC-10–11 for rate/frame/RIFF limits, actual-written header sizes,
  and memory/stream equality. Exercise exact boundaries without allocating
  huge buffers, and preserve rates as low as 1 Hz.
- [ ] Prove API-01 from the model's serialization/reload and ownership policy.
  Represent interim orphans, deletion within a patch, XM slots, and MOD's first
  31 slot-zero owners explicitly. Do not assert temporary-editor rollback.
- [ ] Compare generated and pinned-corpus Rust/C++ results through the declared
  projections. Preserve complete PCM/sample identities and retain counterexample
  bytes. Run native failure/resource tests alongside the model checks.

**Exit / first useful verification release:** Core, structural editor, and
codec/WAV contracts have audited proofs and traceable bindings. Publish a
matrix of proof versus conformance status, including at least the successful
M2 production binding. The original F02–F05/F07–F11/F14 witnesses are covered.

## M5 — Playback state, timing, and effects

**Targets:** `rustytracker-play` cursor/timing/channel/sequencer/effects/envelope
code, sample-loop state, and `formal/Tracker/Playback/`.

- [ ] Prove cursor/tick bounds and timing arithmetic first, including validated
  jumps, pending-target consumption, positive-rate progress, rounding, and
  song-end conventions. Prove PLAY-01–03 and PLAY-08.
- [ ] Expand PLAY-04–07 by effect family: speed/BPM; instrument/operand memory;
  volume/pan; arpeggio/portamento; vibrato/tremolo/tremor; offset/delay/cut;
  jump/break/pattern loop; envelopes/fadeout; sample forward/ping-pong loops.
  Include family interactions and degenerate boundaries.
- [ ] Prove PLAY-09's mute/solo projection and stopped/disarmed distinction,
  with command, sample-position, and sequencer synchronization observations.
- [ ] Add bounded tick/row/channel traces to the pinned C++ adapter and specify
  matched timing/compatibility settings. Compare discrete state before PCM.
  Do not infer native resampler settings from Rust mode names.
- [ ] Add regression mutations for stale muted state, wrong effect memory,
  zero-progress clocks, and loop/offset boundary errors. Retain minimized cases
  for every missing effect or compatibility discrepancy.

**Exit:** Each supported effect profile has a proved finite-prefix invariant
and separate Rust/C++ conformance evidence. Looping songs are covered without
claiming unconditional song termination.

## M6 — DSP and arithmetic correspondence

**Targets:** Mixer/sample/mode/warmth/preview modules,
`formal/Tracker/DSP/`, and compatible pinned Mathlib only where needed.

- [ ] Prove ideal pan, clipping, interpolation endpoints/neighbors, preview
  composition, and mode isolation. Restore the F01 witness as a negative
  mutation; do not change PCM goldens to make the mutation pass.
- [ ] Formalize RustySynth's ideal soft-clip/filter stage and prove its bounds
  and stated stability properties. Keep it outside MilkyTracker PCM equality.
- [ ] Define the machine-arithmetic refinement scope: fixed point, conversion,
  IEEE rounding, finite-state propagation, FMA/build behavior, and `exp`/`tanh`
  library assumptions. Start DSP-05 with small exact calculations such as
  integer clipping and power-of-two PCM normalization.
- [ ] Extend numeric refinement only with justified library/error contracts.
  Mark ideal-only or libm-conditional results explicitly; select exact-bit or
  bounded-error output relations before comparing data.
- [ ] Run identical finite workloads on native/WASM and the appropriately
  configured C++ mixer. Record clocks, rates, modes, compiler flags, and derived
  metrics. Investigate mismatches rather than inventing a tolerance afterward.

**Exit:** Every published DSP claim states whether it concerns ideal arithmetic,
machine arithmetic, or tested executable output. No ideal-real theorem is
reported as a native/WASM floating-point correctness proof.

## M7 — API, owner protocol, and frontend adapters

**Targets:** CLI API, desktop playback/reclaimer/controller, WASM bindings,
browser controller, and `formal/Tracker/{API,Runtime,Frontend}/`.

- [ ] Prove API schema/alias, render admission/destination, and child-descriptor
  policy models. Represent OS/file/process operations through explicit effect
  results and assumptions. Retain the persistent-child and writer-error tests.
- [ ] Prove RT-01 frame counts/routing for positive strides, arbitrary complete
  frames and tails, and WASM's unequal-length output rule under matched command
  schedules/settings. Compare shared discrete progression and output profiles.
- [ ] Prove owner conservation, no final module drop on callback transitions,
  FIFO retirement deferral, conditional eventual release, and shutdown ordering.
  Audit queue-admission failures as well as retirement pressure. Document the
  atomic/Arc/rtrb/CPAL assumptions and any missing weak-memory bridge.
- [ ] Model pure selection/navigation and transport/load/reload transitions.
  Define completion/generation/acknowledgment semantics before asserting that
  old audio cannot survive a reload. Prove UI-01–03 within that contract.
- [ ] Link these proofs to runtime conformance, lifetime/thread observers,
  native/WASM behavior checks, and the existing allocation/hardware validation
  plan. Record environmental limitations rather than claiming deadline proofs.

**Exit:** Protocol and controller proof domains/assumptions are explicit, the
F06/F09/F12/F13 cases remain detectable, and available integration checks pass.
The external audio/browser/allocator implementations remain named trust gaps.

## M8 — MilkyTracker equivalence and C++ semantics-binding gate

**Targets:** `formal/Tracker/Compat/`, composed theorem declarations,
reference adapters, and the evidence/coverage report.

- [ ] Complete MILKY-01–03 by composing established relations over finite edit,
  codec, and playback prefixes. Partition exact agreement, conversion profiles,
  supported malformed-input differences, intentional RustySynth behavior, and
  unsupported features.
- [ ] Select one small pure C++ function for MILKY-04. Establish a reproducible
  semantics/translation route and prove its relation to the independent Lean
  model, with integer-width, signed-overflow, shifts, pointers, and external
  requirements explicitly justified. Sanitizers are complementary evidence.
- [ ] Require actual mechanically checked semantics connection before assigning
  `cpp_semantics_bound`. If the trial cannot establish one, retain the source-
  reviewed model plus conformance evidence and leave that obligation pending.
  Record the research result without labeling the original application proved.
- [ ] Regenerate all bindings and audit every published theorem on a clean
  checkout. Publish profile-by-profile proof/binding coverage, assumptions,
  source/tool revisions, required-corpus results, and unresolved cases.
- [ ] Review theorem statements for vacuous input profiles, assumed conclusions,
  normalizers that hide losses, unrealistic scheduling premises, and adapters
  that erase the differences they are meant to observe.

**Exit:** Claims about Rust and MilkyTracker can be read directly from the
coverage matrix. Each composition theorem depends on established component
relations, not on an opaque correctness axiom. Any unachieved C++ binding or
numeric refinement stays pending even when model equivalence is proved.

## Validation and completion reporting

The implemented M0–M1 entry points are:

```sh
./scripts/check_formal.sh
python3 scripts/check_formal_bindings.py
MILKYTRACKER_ROOT=/path/to/pinned/reference \
  python3 scripts/check_formal_conformance.py --require-reference
```

These scripts build/audit the locked package, validate manifests and recorded
source hashes, check reference identity when requested/required, and exercise
the failure gates. The separate bounded conformance runner records agreement,
known counterexamples and coverage gaps. Published declarations remain model-only;
mechanical extraction/semantics checks must precede production proof claims.

For any production Rust change, retain the existing acceptance gates:

```sh
cargo fmt --check
cargo clippy --locked --workspace --all-targets -- -D warnings
MILKYTRACKER_ROOT=/path/to/pinned/MilkyTracker MILKYTRACKER_REQUIRE_FIXTURES=1 \
  cargo test --locked --workspace --no-fail-fast
git diff --check
```

Append evidence as each milestone is executed: named proved declarations,
axiom audits, nonempty-domain witnesses, source/extraction fingerprints,
conformance seeds/counts, full payload comparisons, minimized failures,
reference builds, and fresh Rust/native/WASM checks. Historical 301-test results
are a baseline, not evidence that new proof bindings work.

Keep all unexecuted tasks unchecked. Follow the repository's
[AI review policy](../../specs/013-ai-review-policy.md) for eventual production
PRs. Preparing this roadmap does not push, merge, modify the external original
source, or change global Lean/Xcode settings.

## Completion evidence

M0, 2026-10-10:

- Project-local Lean 4.34.1, compiler commit
  `5045d0056413266e57c625dcd7c365b10e377c52`; no external Lean packages.
- `Tracker.Bootstrap.linear_index_lt` proves the quantified natural-number
  row-major bound. The fresh compiled audit reports only `propext`. Binding:
  `model_only`; no claim about Rust/C++ machine arithmetic.
- Coverage records one bootstrap proof and all 59 tracker families as planned.
  The gate rejects unsupported production bindings rather than accepting a
  status change without an actual extraction/conformance check.
- `./scripts/check_formal.sh` passes the positive build/audit and 27 isolated
  tests, including transitive `sorry`, custom/native axioms, root/module/coverage
  omissions, stale source/lock hashes, missing/wrong/dirty references, and
  build/auditor/report failures. Production-binding rejection covers all three
  higher binding levels.
- The required-reference gate passes with the clean fixture checkout at
  `e3ceb05105e8c5bdc907d6451245bf5a1926b1f9`. Its uninitialized submodules are
  explicitly reported; the C++ oracle build remains M1 work.
- `actionlint`, shell checks for the driver and CI installer, Python compilation,
  and `git diff --check` pass. The downloaded Elan 4.2.4 Linux archive matches
  the checksum pinned in CI. The added GitHub jobs are defined and linted;
  they have not been executed remotely in this session.
- Successful evidence is generated at `formal/.lake/formal-report.json`.
  Failed checks remove old success evidence. Tool assumptions and commands
  are documented in [formal/README.md](../../../formal/README.md).

Next after M0 was M1's tracker model/core proofs and reference adapters; it is
now completed as recorded below.
No Rust production behavior changed for M0; Rust tests were not rerun for this
proof/tooling-only change. No extraction or cross-implementation correctness
claim is implemented yet.

M1, 2026-10-10:

- CORE-01–06: 53 declarations plus one bootstrap, all `model_only`; 176 exact
  generated support declarations are audited without inflating milestone counts.
  Only `propext`, `Quot.sound`, and `Classical.choice` appear in the full audit.
- 28 isolated trust-gate tests pass, including the added stale-support-inventory
  case. The actual full package is separately rebuilt and audited.
- Seed `1381256497`: 305 Lean/Rust comparisons and 17 shared XM/MOD files.
  All eight XM cases and the empty MOD case fully agree. Eight MOD cases retain
  the two classified differences; reduced witnesses and full records are saved.
- Three C++ empty constructors match shared header/pool shape; the missing
  ModuleEditor construction remains a named coverage gap. No playback runs.
- Clean fully initialized pinned C++ checkout built headlessly with Apple clang
  21.0.0 and CMake 4.3.3 on macOS arm64. Actual source/build/toolchain hashes are
  recorded by the runner. The original checkout and global Lean setting remain
  untouched. Local Rust adapter builds use the repository's Rust 1.88.0 pin.
- CI now executes required-reference conformance; workflow validation passed
  locally. Remote CI execution is not claimed.

M2 subsequently completed the extracted WAV refinement and audited binding
gate as recorded above. Next: M3 edit identity, atomicity and undo.
The two MOD gaps must be reconciled explicitly in M4's format policy and M5's
playback checks; test agreement cannot decide the policy or establish refinement.
