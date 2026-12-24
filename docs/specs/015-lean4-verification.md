# Lean 4 Verification Design

Date: 2026-10-10

Status: Whole-system design; M0 infrastructure and M1 core model/adapters are
implemented. CORE-01–06 have audited model proofs. M3 restricted editor leaves add
166 model declarations across instrument, sample-pool, track, cell/range, order/pattern and row operations; the
remainder of M3 and M4–M8 remain pending.
[M3 evidence](../formal/m3-rows-evidence.md) states its finite Rust comparison scope. [M1 evidence](../formal/m1-evidence.md) records finite comparisons and
known MOD counterexamples. [M2 evidence](../formal/m2-evidence.md) records two
audited extracted WAV theorems, a Lean 4.34.1 Aeneas port and real Rust mutation
checks. That native-profile binding covers `wav_byte_len`; WAV I/O, the broader
CODEC-11 family, and C++ semantics bindings remain pending.

Scope: RustyTracker and a pinned MilkyTracker compatibility reference.

Companion documents:
[theorem catalog](../formal/theorem-catalog.md),
[implementation roadmap](../superpowers/plans/2026-10-10-lean4-verification.md),
[review remediation contracts](014-review-remediation.md).

## Objective

Prove the structural, arithmetic, and state-machine properties that keep a
tracker composition intact from edits through file conversion and playback.
Give RustyTracker and MilkyTracker a shared language for stating exactly where
their behaviors agree, intentionally differ, or remain unverified.

The roadmap covers all nine Rust workspace crates and their frontend adapters.
It starts with discrete operations where a useful proof and a production-code
connection are achievable, then grows into playback, DSP, and concurrency.
No part of the current Rust or C++ application is formally verified by this
design document alone.

## Proof architecture

```mermaid
flowchart TD
    CONTRACT[Tracker contracts and compatibility profiles] --> MODEL[Executable Lean tracker model]
    MODEL --> PROOF[Kernel-checked invariant and equivalence proofs]
    MODEL --> CASES[Generated cases and normalized observations]
    RUST[Rust production code] --> ROBS[Rust conformance adapter]
    CPP[Pinned MilkyTracker C++ source] --> COBS[C++ reference adapter]
    CASES --> ROBS
    CASES --> COBS
    ROBS --> DIFF[Conformance comparison and minimized counterexamples]
    COBS --> DIFF
    RUST --> EXTRACT[Selected Rust extraction trial]
    EXTRACT --> REFINE[Lean refinement proofs for extracted functions]
    REFINE --> PROOF
```

Two implementations passing the same cases is conformance evidence. A theorem
about the Lean model establishes a model property. A production-function claim
additionally needs a binding to that function's semantics. Track those facts
separately instead of deriving implementation correctness from matching names
or source comments.

| Binding | What can be claimed | What remains trusted or unproved |
| --- | --- | --- |
| `model_only` | The Lean definition satisfies its theorem for the quantified domain | Correspondence with Rust/C++ |
| `conformance_tested` | Recorded production executions agree with the model | Behavior outside tested executions; adapters and executable builds |
| `rust_extracted` | A proved extracted function refines the model under recorded preconditions | Extraction, external-function models, compiler and platform assumptions |
| `cpp_semantics_bound` | A proved C++ function relation using an explicitly selected semantics/translation route | That route's trusted components and defined-behavior assumptions |

`cpp_semantics_bound` is a later research gate, not a capability assumed to
exist. Hand-transcribing C++ into Lean remains `model_only` plus any conformance
evidence until a source-semantics connection has been established.

## Repository structure and tooling

The following is the target layout. M0 implements the package/audit/manifest;
M1 implements Model/Compat, core/profile proofs and executable Lean/Rust/C++
adapters. Other subsystem directories remain planned. See the
[package instructions](../../formal/README.md).

```text
formal/
  lean-toolchain
  lakefile.toml
  lake-manifest.json
  Tracker.lean
  Tracker/
    Model/          bounds, module, patterns, references, PCM identity
    Edit/           transitions, remapping, history
    Codec/          byte readers, XM/MOD codecs, projections, WAV
    Playback/       cursor, timing, effects, envelopes, sample loops
    DSP/            pan, clipping, interpolation, warmth models
    API/            request/response and persistence semantics
    Runtime/        device adapters, ownership, retirement, shutdown
    Frontend/       desktop and browser controller transitions
    Compat/        MilkyTracker profiles and observation relations
    Proofs/        theorem declarations by catalog ID
    Audit.lean     declaration and transitive-axiom checks
  Generated/Rust/  separately generated extraction artifacts
  coverage.toml
  tools/           executable model and conformance case tools
scripts/
  check_formal.sh
  check_formal_bindings.py
  check_formal_conformance.py
```

Start the model package with Lean/Std and pin `leanprover/lean4:v4.34.1`, the
stable release inspected for this design. Revisit the pin before implementation
if a newer patched stable release is available. The v4.34 release includes
kernel soundness fixes; an older locally installed version is not the default
for this new proof project. [Release](https://github.com/leanprover/lean4/releases/tag/v4.34.1),
[kernel changes](https://lean-lang.org/doc/reference/latest/releases/v4.34.0/).

Use a commit-pinned Mathlib dependency only when the real-number DSP proofs
need it. Commit the Lake dependency manifest. Do not change the user's global
Lean default; the project selects its own toolchain.

Evaluate Aeneas/Charon on a few production Rust functions before adopting it
more broadly. Aeneas offers a Lean backend for a subset of safe Rust, with
documented unsupported constructs and concurrency/unsafe limitations. Its Lean
backend has its own toolchain requirement. Pin the compatible tool revisions
and external models; do not assume it can translate the entire workspace or
MilkyTracker C++. [Aeneas documentation](https://github.com/AeneasVerif/aeneas#usage).

If no compatible patched Lean/toolchain combination is practical, retain the
model and conformance work, and mark extraction pending. Do not downgrade the
proof trust policy merely to make extraction run.

## Model and invariant boundaries

Separate three predicates instead of treating every allocated module as
immediately playable or exportable:

- `StorageValid`: array dimensions, bounded scalars, and represented references
  satisfy the declared storage policy.
- `Playable(profile)`: every reference the selected playback semantics will
  dereference is valid, timing is positive, and effect/loop policy is defined.
- `Exportable(format, profile)`: the format can represent the selected semantic
  projection, or conversions are explicitly described.

Keep malformed input as a separate input domain with explicit errors and
normalization. Parser acceptance does not automatically imply playability.
Policy predicates must be derived from actual parser/editor contracts, with
witnesses showing their accepted domain is nonempty.

Use `Nat`/`Int` for specifications, `Fin` for proven bounds, and explicit
fixed-width words for wrapping, saturation, masks, and serialization. Prove the
bridge between mathematical arithmetic and `u8/u16/u32/u64/usize` operations;
do not erase overflows by replacing every machine integer with an unbounded
natural. Model 32-bit WASM and supported native pointer widths explicitly.

The model retains active width separately from allocated channels. It retains
instrument-zero memory separately from an instrument index, and stable logical
sample identity separately from global pool position and file-local slots.
PCM contents are values; `Arc` ownership belongs to the runtime model.

Fixed text needs an explicit UTF-8/byte observation policy. Rust's fixed-text
constructor truncates at valid character boundaries; C++ file fields are byte
arrays. Initial cross-implementation text equivalence is scoped to agreed
encodable bytes, with broader encoding differences recorded as profile work.

## Theorem statement discipline

Every theorem has an input domain, preconditions, observations, and a named
production target in the [catalog](../formal/theorem-catalog.md). The following
are mathematical statement shapes, not compiled Lean declarations:

```text
EDIT-01:
  valid references m and insertion representable
  -> resolve(insertInstrument(m, i), remapInsert(i, ref))
     = resolve(m, ref) for every nonzero surviving reference

EDIT-04:
  runEditorCommand(s, cmd) = (error e, s') -> s' = s
  [only for the cataloged commands with this atomicity contract]

CODEC-06:
  supportedXM(m)
  -> parseXM(writeXM(m)) = success(normalizeXM(m))

API-01:
  successful persisted response r
  -> dump(parse(r.module_bytes)) = r.module_dump

MILKY-02:
  related initial states and compatible inputs
  -> related observations after every finite matched transition prefix
```

For deleted instruments, prove preservation of surviving identity and the
documented clearing of deleted references. Do not claim the deleted instrument
continues sounding: zero retains previous-instrument memory.

Editor error atomicity and API batch failure are different claims. The API
mutates a request-local editor before rejecting an invalid batch; its guarantee
is no successful persisted result, not rollback of that temporary editor.
Filesystem write failures may leave partial artifacts under current behavior;
no filesystem transaction theorem is assumed.

Likewise, a failed cursor jump currently consumes its pending target before
returning an error. Prove the defined visible-position/error behavior; a
full-state rollback theorem needs a deliberate contract change first.

## File formats and normalization

Prove field-level byte bounds, endian conversion, packed-cell encoding,
8/16-bit wrapping delta inverses, header/payload accounting, and parser
termination before composing whole-module roundtrip theorems.

Define `normalizeXM` and `normalizeMOD` independently of the theorem being
proved. They may account for pool padding/reindexing, local sample slots,
fixed-width fields, frequency-table conversion, and supported effect mappings.
They must preserve meaningful notes and asset identity in the supported domain.
The roundtrip claim is semantic normalization, not equality of every original
byte or editor placeholder.

For lossy inputs, relate the persisted projection and a structured loss report.
Maintain a declared observable-field inventory and prove each meaningful
changed field in that inventory is explained. Placeholder-layout differences
have their separate normalization category. Do not silently enlarge the
normalizer to hide a failing identity theorem.

Model truncated/invalid inputs and memory/resource bounds separately from valid
codecs. Mathematical termination of a decoder does not establish that arbitrary
input fits available process memory. Admission limits and allocation failures
need their own executable policy and bridge evidence.

## Playback and DSP

Prove cursor bounds, timing arithmetic, reference resolution, effect memory,
envelopes, sample offsets, loop transitions, and command-to-voice state
relations in small effect families. Compose those into finite playback-prefix
invariants. Tracker loops may run forever; require bounded render progress,
not unconditional song termination.

Make timing profiles explicit: integer tick duration and rational accumulators
must retain the production rounding and mode-specific clock behavior. Expose
tick/row state in the compatibility adapter; PCM alone cannot diagnose a timing
or instrument-memory mismatch.

DSP has two distinct obligations:

1. Ideal arithmetic: pan gains, clipping, interpolation endpoints, and filter
   properties over rationals/reals with stated domains.
2. Implementation arithmetic: correspondence to fixed-point/IEEE operations,
   conversion and rounding, finite-state preservation, and numeric error bounds
   for selected rates and modes.

The first does not imply the second. Do not replace Rust `f64`, `exp`, or `tanh`
with exact reals and then claim native/WASM bit equality. Library-function
bounds must be justified or recorded as assumptions. Catmull-Rom can overshoot
its samples; its target is endpoint and loop-neighbor correctness, not an
incorrect convex-hull theorem.

RustySynth cubic interpolation and warmth are intentional RustyTracker features.
Prove their internal contracts separately; do not require RustySynth PCM to
equal MilkyTracker's output. Compatibility modes need precisely matched
resamplers, clocks, gain, clipping, and build settings before equality is a goal.

## Runtime, frontends, and environment

Model the audio protocol as transitions among registered, queued, active,
pending, retired, and reclaimed owners. Prove owner conservation, FIFO deferral,
no final registered module drop on callback transitions, and shutdown ordering.
Keep safety separate from eventual reclamation: liveness needs fair worker
scheduling, cessation/release of owners, and functioning queues.

An interleaving model alone does not verify weak-memory Rust atomics or an
external ring buffer. Record the `Arc`, `rtrb`, CPAL stream-shutdown, and atomic
ordering contracts as external assumptions until separately justified. Module
reclamation does not establish that every callback allocation is absent; use
the existing H01 performance audit for measured allocation sites.

Prove physical-frame counting and channel mapping for arbitrary positive
strides, including incomplete buffers. Model the WASM adapter's left-buffer
length as its rendered-frame count and its explicit handling of unequal output
lengths. Frame-equivalence claims state the same rate, initial state, mixer mode,
controls, and number of engine steps.

UI/browser proofs cover pure controller state, cursor/selection bounds,
transport, and load/stop/reload generation handling. OS dialogs, GPU rendering,
audio drivers, JavaScript/WASM runtime behavior, and real-time deadlines remain
environmental validation concerns. Use the existing hardware/browser checks
alongside proofs rather than treating them as proof conclusions.

## MilkyTracker coverage

Use clean MilkyTracker revision
`e3ceb05105e8c5bdc907d6451245bf5a1926b1f9`, already pinned for RustyTracker's
fixture gate. Record submodule revisions, build flags, compiler, platform,
resampler, clock, sample rate, and input hashes. The app opened during this
session came from a different local working tree; it is not the pinned oracle.

Keep the reference source external. Build a small headless adapter against
`milkyplay` and the relevant editor services, extending its available CLI only
where it can express the required operation. Emit normalized module state,
edit observations, tick/row/channel traces, and bounded PCM without UI timing.

Define separate profiles for XM/FT2, MOD/ProTracker, tolerated malformed files,
and deliberate RustyTracker divergences. A relation aligns zero/one-based IDs,
global/local sample mapping, effect representation, and channel allocation.
Exact state relations must precede any proposed PCM tolerance.

The initial C++ track proves properties of a source-reviewed MilkyTracker Lean
model and tests it against the pinned executable. Later select a narrow
defined-behavior C++ subset and assess a semantics/translation route to Lean.
Track signed overflow, shifts, narrowing, pointer/lifetime requirements, and
platform-sized types explicitly. Sanitizer passes provide useful evidence but
do not prove absence of C++ undefined behavior. Neither model equivalence nor
test agreement certifies the whole original C++ application.

## Proof trust, coverage, and CI

Pin dependencies and build every published theorem through the root target.
Require a transitive axiom audit for each declaration. Allow only the explicitly
listed foundational axioms `propext`, `Quot.sound`, and `Classical.choice` when
needed; reject `sorryAx`, custom axioms, and native-evaluation axioms from
published proof claims. `#print axioms` exposes transitive dependencies, and
native evaluation can introduce compiler-trusting axioms.
[Lean axiom documentation](https://lean-lang.org/doc/reference/latest/Axioms/).

Executable generators/checkers can use compiled evaluation, but their results
are test evidence. Prefer kernel-checkable proof terms for published theorems.
Audit theorem hypotheses as well as axioms: a hypothesis asserting the desired
production correctness is not a binding proof. Unsupported external models and
environment contracts must remain visible.

The planned coverage manifest records:

- catalog ID, declaration, input profile, preconditions, and dependencies;
- proof status (`planned`, `proved`, `broken`, `stale`);
- binding level and explicit external assumptions;
- source paths/symbols and hashes of their dependency closure;
- toolchains, extraction revisions/options, generated-artifact hashes;
- conformance suites, reference revision, counterexamples, and evidence paths.

CI fails on missing declarations, disallowed axioms, stale bindings, silently
skipped required reference runs, or a theorem marked proved without audited
evidence. New source changes invalidate affected bindings even when old Lean
files still compile. Negative gate tests must verify those failures.

Keep the existing Rust tests, fixtures, PCM goldens, fuzzing/property tests where
added, and hardware smoke checks. Completion reports count proven declarations
and their domains/bindings; a theorem count or line count is not whole-system
coverage. M1 discharges six core model families with 53 declarations, plus the
separate bootstrap; 53 other families remain planned. Finite conformance is
reported separately and does not discharge production semantics bindings.
