# M2 production WAV refinement — 2026-10-10

M2 now has a kernel-checked refinement of the actual production `wav_byte_len`
for every U64, plus its observational consequence. The separate proof package
publishes two `rust_extracted` theorems and inventories 23 support declarations.
The existing 54 M0/M1 published proofs retain `model_only`. The broader CODEC-11
stream/memory-equivalence family and C++ semantics bindings remain planned.

The reviewed Lean/Mathlib 4.34.1 Aeneas port builds with its upstream tests.
Native re-extraction and compiled-contract gates bind the proof to the recorded
arm64 macOS/default-features/nightly configuration. No production Rust/C++
behavior or global Lean default changed. Earlier failed feasibility attempts
below are retained as history; the completion record supersedes their pending status.

## Pins and exercised configuration

| Component | Observed revision/configuration |
| --- | --- |
| Aeneas | `d119a474f852781f8ae88a85424f2f8ba8407b82` (`aeneas d119a474`) |
| Charon | `798016509139eb51f0d764645f76d068d34ba5f6` (`0.1.281`), exactly Aeneas's `charon-pin` |
| Extraction Rust | `nightly-2026-09-17`, rustc 1.100.0-nightly, commit `923c95cdf5ba65cea505aa2ea829f578e1506ed8`, LLVM 23.1.1 |
| Application test compiler | Rust 1.88.0; workspace `rust-version = "1.88"` is an MSRV, not an extraction pin |
| Proof compiler | Lean 4.34.1, commit `5045d0056413266e57c625dcd7c365b10e377c52` |
| Upstream Aeneas Lean/Mathlib requirement | Lean 4.31.0 / Mathlib `fabf563a7c95a166b8d7b6efca11c8b4dc9d911f` |
| Attempted port Mathlib | v4.34.1, `d13f23b723b8a846827a245b89c10fc7d3f11612` |
| Target | `aarch64-apple-darwin`, default crate features, `--lib`, debug profile, default shipped sysroot |
| Charon settings | `--preset=aeneas --sysroot default --start-from crate::wav::wav_byte_len` |
| Aeneas settings | Lean backend, split files, `RustytrackerPlay` subdirectory, legacy non-module output, abort on errors and treat warnings as errors |

Existing clean, commit-pinned native extractor binaries were reused read-only
from a local toolchain. They were not freshly rebuilt in this task. Their
reported revisions, compiler output and exact SHA-256 digests are preserved
in [extraction-run.json](m2/extraction-run.json). Binary build provenance is
an explicit remaining trust assumption. The separate cloned backend port
and its caches are under ignored `formal/.lake/aeneas`; the project's Lean
pin, dependency manifest and global Elan default were left unchanged.

The [upstream README](https://github.com/AeneasVerif/aeneas/tree/d119a474f852781f8ae88a85424f2f8ba8407b82#usage)
describes the required Charon preset, Lean support library, toolchain selection
and external-model templates. Those requirements were inspected at this pin.

## Actual reachable target

The unchanged [Rust function](../../crates/rustytracker-play/src/wav.rs) is
called by `validate_wav_render`, which preflights offline WAV rendering.
Its public crate re-export stays intact. No helper isolation was necessary.

The generated closure contains the function, three production constants
(`WAV_FRAME_BYTES = 4`, `RIFF_OVERHEAD = 36`, `WAV_HEADER_SIZE = 44`),
`PlaybackError`, and the referenced standard-library `ErrorKind` enum.
The latter includes otherwise irrelevant variants because it occurs in
`PlaybackError::WavWriteFailed`; this does not prove I/O behavior.
External operations required by the function are unsigned 64-bit checked
multiply/add, `Option::ok_or`, `Result`'s `Try::branch`/residual conversion,
identity error conversion, widening `u32` to `u64`, `u32::MAX`, comparison,
and the Aeneas result/lift/monadic execution infrastructure. These have
upstream models; successful generation is not an audit of their semantics.

Overflow becomes a Rust `Err(WavSizeOverflow)`, not an Aeneas panic. The
translation preserves the early `?` error branches and the RIFF-size check.
The target is straight-line and nonrecursive, so it needs no loop termination
measure. Proving termination and absence of Aeneas failure still requires
reasoning about its external models. No allocator, floating-point arithmetic,
audio device, unsafe code, concurrency or playback transition was exercised.

The two unedited [generated files](../../formal/extraction/README.md) have
hashes recorded in the manifest and run evidence. No external-template files
were emitted. A supplemental text scan rejects `axiom`, `sorry`, `admit` and
`opaque`; this does not replace a compiled transitive-axiom audit.

## Patched-Lean feasibility and observed failures

A clean source checkout at the Aeneas pin was tried with only its
`lean-toolchain` and Mathlib requirement moved to 4.34.1. The updated full
dependency lock is [port-lake-manifest.json](m2/port-lake-manifest.json).
`lake update mathlib` succeeded and downloaded the 4.34.1 cache.
`lake build Aeneas` failed in three upstream modules:

- `AeneasMeta.BvEnumToBitVec`: removed Lean frontend module path.
- `AeneasMeta.Simp.Simp`: option inference and hash-set type inference failures.
- `Aeneas.Data.Coinductive.CoInd`: changed simplifier/transparency behavior.

The [baseline log](m2/lean434-baseline.log) records the errors. A small
[port patch](m2/lean434-port.patch) adapted the enum module import, made
optional results/hash-set types explicit, and repaired five proof bodies
without changing theorem statements. Those three modules subsequently built.
The next full build still failed in:

- `Aeneas.Data.Coinductive.ITree`: eight proof failures involving approximation,
  order and lawful-monad lemmas.
- `Aeneas.Tactic.Simproc.ReduceZMod.ReduceZMod`: missing `Monoid.toPow`.
- `Aeneas.Tactic.Solver.Arith.Lemmas`: missing
  `AddLeftCancelMonoid.add_eq_zero`.

The [port log](m2/lean434-port.log) preserves all observed failures. Log paths
are normalized to `$REPO`/`$ELAN`; diagnostics and goals are retained. This is
a failed experimental port, not a supported dependency or a proof result.
Later failures may remain behind these dependencies. No claim is made that
porting is impossible, or that any failure establishes a soundness bug.
Finishing and auditing that backend port is the next M2 task. Lean 4.31 was
not adopted for this project's proofs, and no custom axioms were allowed.

A second actual-production probe, `parser::decode_delta8`, emitted LLBC but
failed Aeneas with `Iterator::map` missing from the Lean iterator model.
[Its diagnostic](m2/delta8.log) records the pinned failure. The decoder uses
a mutable accumulator in `.iter().map(...).collect()`; explicit-loop
isolation may help, but was not performed merely to widen this trial.
The scalar editor-remapping candidate was not extracted; it remains pending.

## Regeneration and mutation evidence

[check_rust_extraction.py](../../scripts/check_rust_extraction.py) discovers
the normal/build Cargo path-dependency closure of `rustytracker-play`, including
`rustytracker-core`. It hashes every file in those crates, even unused source
and tests, plus root Cargo files, repository build/toolchain configuration and
the regeneration driver. New or removed files invalidate the inventory.
Registry/git dependencies, dependencies outside the workspace and symlinks
fail closed until their closure policy is implemented. This is a conservative
crate closure, not a minimal rustc item graph. External sysroot semantics are
pinned through the nightly compiler and remain trusted, not proved.

There are 38 current inputs. The manifest also fixes entry point, target,
default features, compiler/extractor revisions and all generation options.
The optional full runner strips overriding Rust/Cargo/Charon settings,
compiles in a fresh temporary target directory, regenerates both files,
checks exact output hashes and rechecks inputs afterward. It removes old
success evidence on failure. `--write` resets only an unverified trial record;
the manifest requires zero proofs and rejects a forged production status.

All 15 isolated checks pass: one positive and 14 failure/invalidity checks,
including function, constant, type, transitive source, added/removed source,
feature, dependency, target, output and extractor changes, unsupported output,
forged proof promotion and stale-report deletion. These demonstrate stale
artifact rejection; they are not semantic mutations defeating a refinement
theorem, since that theorem has not been proved. A fresh real regeneration
also matched the retained artifacts. The formal CI driver runs inventory and
mutation checks; full extraction was exercised locally only on the pinned
macOS target. Remote CI was not executed in this task.

The complete local `check_formal.sh` driver passed: all 54 published model
theorems and 176 support theorems were rebuilt/audited, all 28 proof-gate tests
passed, then the 38-input extraction check and all 15 extraction tests passed.
Actionlint, shellcheck, Python compilation, documentation-link and diff checks
also passed. These successes are separate from the failed Aeneas backend build.

## Proposed full WAV refinement and continuation order

The intended independent mathematical observation for every `u64` frame count
is success with byte length `4 * frames + 44` exactly when
`frames ≤ 1073741814`; otherwise it is `WavSizeOverflow`. The boundary derives
from `4 * frames + 36 ≤ 2^32 - 1`. Zero frames are accepted by this helper;
the higher-level render validator rejects zero separately. The largest
accepted file length is `4294967300`, so a proof must not incorrectly impose
a `u32` bound on the whole file length. This is the specification to prove,
not a published theorem.

Next, in order:

1. Finish the pinned backend port on Lean 4.34.1; rebuild its dependencies and
   audit the imported arithmetic, error, execution and tactic trust closure.
   Preserve the failed-port patch as the starting point.
2. Prove the generated function's success/error refinement for all `U64`
   inputs, including termination/no-Aeneas-failure, and connect the observation
   to the independent model. Retain explicit compiler/extraction assumptions.
3. Extend the compiled gate/schema to inventory the pinned external library
   and generated definitions; accept `rust_extracted` only after regeneration,
   dependency checks and transitive-axiom audit succeed. Use the real Rust header mutation `44 → 45` for the semantic proof check.
   Changing `>` to `>=` is only a freshness mutation because the exact U32.max
   boundary is unreachable: RIFF lengths are divisible by 4.
4. Then expand extraction to discrete editor operations for M3. Keep the
   iterator limitation explicit until a production-used decoder isolation and
   its behavior checks justify another trial.

## Narrow C++ semantics assessment

The concrete first candidate is `LittleEndian::GET_WORD` in MilkyTracker's
`src/milkyplay/LittleEndian.cpp` at pinned reference
`e3ceb05105e8c5bdc907d6451245bf5a1926b1f9`, with types from
`MilkyPlayTypes.h`: unsigned char bytes and unsigned short words. For a pointer
to a live readable two-byte array, the proposed postcondition is
`result = byte[0] + 256 * byte[1]` and unchanged memory.

The defined-behavior domain must pin `CHAR_BIT = 8`, 16-bit unsigned short,
at least 32-bit `int`, object lifetime/provenance and readability of both
bytes. The integral promotions/shift result then fit in `int`, and the final
conversion fits the unsigned word. A mathematical byte formula alone cannot
establish those memory and language obligations for the original function.

[BRiCk](https://github.com/SkyLabsAI/BRiCk/blob/main/rocq-skylabs-brick/README.md)
provides C++ syntax/semantics and a program logic in Rocq;
[cpp2v](https://github.com/SkyLabsAI/BRiCk/blob/main/rocq-skylabs-cpp2v/README.md)
is a potential AST translation route. Using it here would require pinned
translator/Clang/Rocq dependencies, an axiom audit, a checked defined-behavior
proof and an explicit bridge or additional trusted boundary to Lean's shared
observation. No cpp2v build or C++ proof was run in M2.

[Alive2](https://github.com/AliveToolkit/alive2#readme) verifies LLVM
transformations. It could provide additional IR refinement evidence, but does
not by itself discharge the C++ frontend/memory semantics or provide a Lean
theorem about this source function. Aeneas is a Rust route. `MILKY-04` stays
planned until the M8 semantics-binding gate succeeds; M1 executable comparisons
remain finite tests. This assessment chooses a bounded first experiment and
records its trust obligations, rather than claiming whole-loader equivalence.


## Completed extracted refinement and production gate

- Production target: the existing `rustytracker_play::wav::wav_byte_len`; no Rust
  helper copy or source refactor was introduced. `Types.lean` and `Funs.lean`
  remain byte-identical to fresh output from the pinned native translators.
- Specification: `TrackerWav.wavBytes` uses unbounded Nat arithmetic. Success
  iff `4 * frames + 36 ≤ 2^32 - 1`, with `4 * frames + 44` returned bytes;
  all other inputs return exactly `PlaybackError.WavSizeOverflow`. The theorem
  equates the Aeneas computation to `Result.ok` of a Rust result, excluding
  modeled failure/divergence. It quantifies over all U64 with no extra precondition.
- Zero frames return 44. Maximum accepted frames are 1,073,741,814 and the total
  WAV byte count is 4,294,967,300; that total can exceed U32.max while the RIFF
  chunk length fits. The next frame count is rejected. Render validation and
  actual sink operations remain outside the helper's scope.
- Published: `TrackerWav.wav_byte_len_refines` and
  `TrackerWav.wav_byte_len_observation`. All 25 local theorem declarations,
  including generated support, have a compiled type/origin inventory and
  transitive axiom audit. Only `propext`, `Quot.sound`, `Classical.choice` occur.
  [Retained kernel audit](m2/wav-kernel-audit.json) records the actual environment.
- [Final port](m2/lean434-final.patch): 22 files, including version/lock changes,
  renamed Lean APIs, elaborator compatibility, proof bodies, expose/reducibility
  attributes, and diagnostic tests. Definitions retain their mathematical
  bodies; no axiom, `sorry`, or proof bypass is introduced by the port. The
  elaborator compatibility option changes proof search transparency, with all
  resulting terms checked by Lean's kernel. Bit-vector projections are
  generalized to literal-width variables for Lean 4.34's reifier. The earlier
  trial patch/logs stay separate from this final patch.
- External policy: exact Aeneas Git revision + patch digest, all nine dependency
  Git revisions and clean source trees, reviewed native binary digests, the
  extraction settings, the full Rust source inventory and every local Lean/
  configuration input are checked. The backend and local modules rebuild from
  source; the pinned upstream dependency cache is reused as a trusted input.
- `check_wav_proof.py` compiles a fixed independent contract before auditing.
  Rehashing a modified spec cannot redefine that contract. It compares exact
  compiled names/types/origins and rejects any transitive nonstandard axiom.
  Full mode also regenerates Rust before promoting `rust_extracted`; kernel-only
  mode explicitly reports `generated_artifact_only`. Inputs are checked again
  before writing success; failures remove prior success reports.
- Nineteen binding/audit tests pass. Two real-extraction mutations pass: header
  44→45 with an updated constant lemma fails the full refinement; rebasing the
  spec/boundary lemmas to 45 makes the mutated package build but the independent
  contract anchor fails. [Mutation evidence](m2/wav-semantic-mutations.json)
  retains the actual diagnostics. Temporary copies preserve production Rust.
- [Native production report](m2/wav-native-report.json) records the successful
  full gate and its actual regeneration/audit evidence.
- Linux CI now provisions the pinned backend and performs the kernel-only gate.
  Its `CI=true` configuration passed a clean isolated local build/audit; the
  [retained report](m2/wav-ci-kernel-report.json) explicitly records artifact-only
  verification. The native regeneration gate is locally exercised on the
  specified profile; no remote Linux CI run or all-target/MSRV extraction
  equivalence is claimed.

Run commands and assumptions are in [the extraction README](../../formal/extraction/README.md).
The next milestone is M3 edit identity, atomicity and undo. The delta iterator
model limitation and `MILKY-04` C++ semantics work remain open.
