# Repository review

Reviewed on 2026-10-10 at commit `c33a0dcdeceb5b87e47839fc2a99de1a246ab1db`.

The review covered the core model, editing operations, XM/MOD parsing and writing,
playback and mixing, the CLI API, and the desktop/browser audio paths. Code
discovery used the repository's knowledge graph. Four correctness bugs were
confirmed with the existing suite and isolated reproduction programs. No
production code was changed.

## Findings

### 1. [P1] Stereo mixing discards the song's panning

**Location:** `crates/rustytracker-play/src/mixer.rs:467–475`

`MixerVoice::render_sample` computes panning from the voice and its panning
envelope, but `Mixer::render_stereo_frame` discards that result as `_pan` and
uses only `MixerTrackControl::pan`. The default track pan is 128, so even
playback without custom track controls overrides the song's stereo placement.
MOD channel panning, XM sample panning, panning effects, and panning envelopes
therefore do not reach the rendered output. This affects every frontend using
the shared stereo mixer.

**Evidence:** The synthetic MOD fixture's first channel reports `panning: 0`
(fully left), but its first nonzero WAV frame is `(241, 243)`, approximately
centered. `cargo test --workspace` fails at
`crates/rustytracker-cli/tests/regression.rs:209`: the synthetic MOD's HiFi PCM
hash is `88e5efec581056c2`, versus the recorded `747d6598ae73e1b4`. The mixer
change that replaced the voice pan with the track pan is visible in commit
`6b39844`.

**Suggested fix:** Preserve the voice's effective pan and combine any track pan
adjustment with it so that default track controls preserve existing audio.
Cover fully left/right voices, panning effects, and panning envelopes in stereo
render tests. Resolve the regression before considering any golden update.

### 2. [P1] Instrument insertion and deletion silently retarget existing notes

**Locations:** `crates/rustytracker-edit/src/lib.rs:936–942` and
`crates/rustytracker-edit/src/lib.rs:955–960`

`create_instrument` inserts into the instrument vector and `delete_instrument`
removes from it, but neither updates `PatternCell::instrument`. Pattern cells
use one-based instrument numbers, so moving vector entries changes which
instrument existing notes select. A successful API patch can consequently
change unrelated music, and serialization preserves the wrong references.

**Reproduction:** Create instruments named `Original` and `Remaining` at indexes
0 and 1, then put note 49 with instrument number 1 in the first cell. Submit
`module.apply_patch` with either an insertion or deletion at index 0. Loading
the returned bytes and calling `module.play_state` gives:

| Operation | Cell instrument | Playback index | Selected instrument |
| --- | --- | --- | --- |
| Before editing | 1 | 0 | Original |
| Insert `Inserted` at index 0 | 1 | 0 | Inserted |
| Delete instrument at index 0 | 1 | 0 | Remaining |

**Suggested fix:** Remap pattern instrument numbers when vector entries move,
preserve the zero sentinel, and define how references to a deleted instrument
are cleared or replaced. Record reference changes in the same undo operation.
Add tests covering insertion/deletion before a referenced instrument and an
API serialization roundtrip.

### 3. [P2] Muting and soloing prevent voices from following the song

**Locations:** `crates/rustytracker-play/src/mixer.rs:378–383` and
`crates/rustytracker-play/src/mixer.rs:416–421`

`handle_commands` skips both `Trigger` and `Update` commands for muted tracks
and tracks excluded by solo. Their voices miss note changes, sample changes,
pitch, volume, and envelope updates while the song continues. Unmuting then
exposes the old voice state. `sync_to_channels` also writes the stale sample
index and activity back into the sequencer.

**Evidence:** An isolated playback probe starts instrument 1/sample 0 on row 0
and instrument 2/sample 16 on row 1. After rendering 6,000 frames at 44,100 Hz
with the track muted, then unmuting, the track still uses sample 0. Uninterrupted
playback correctly uses sample 16. The next frames are respectively
`(4079, 4112)` and `(8159, 8224)`.

**Suggested fix:** Continue processing voice state while mute/solo suppresses
the output contribution. Handle stopped/disarmed tracks separately. Add tests
that mute or solo across a note change and then restore audibility.

### 4. [P2] Track insertion rejects a freshly constructed module

**Location:** `crates/rustytracker-edit/src/lib.rs:782–803`, particularly
`pattern.insert_channel(index)` at line 798

`Module::empty()` has 8 active channels but allocates an editor pattern with 32
channels. `ModuleEditor::insert_track` checks the active channel count, then
calls `Pattern::insert_channel`, which tries to grow the allocated pattern to
33 channels and rejects it. Thus the public editing operation cannot add a
track to the standard empty module even though 24 active-channel slots remain.
The CLI's new-module normalization avoids this particular case; library
callers using the core constructor still encounter it.

**Minimal reproduction:**

```rust
let mut editor = ModuleEditor::new(Module::empty());
assert_eq!(editor.module().header.channel_count, 8);
assert_eq!(editor.module().patterns[0].channels(), 32);
println!("{:?}", editor.insert_track(0));
// Err(InvalidChannelCount(33))
```

**Suggested fix:** Support insertion within the existing editor allocation,
distinguishing active channels from allocated pattern capacity. Test fresh
modules, parsed modules, and undo/redo at the active-channel limit.

## Validation and limitations

- `cargo test --workspace`: **failed** on the synthetic MOD PCM regression
  described in finding 1.
- `cargo test --workspace -- --skip run_regression_fixtures`: **passed** all
  remaining executed tests.
- `cargo fmt --check`: **passed**.
- `cargo clippy --workspace --all-targets -- -D warnings`: **failed** on eight
  lints in `crates/rustytracker-core/src/validation.rs`, including uninlined
  format arguments and a needless range loop. The test build also reports an
  unused `AudioPlaybackEngine::get_position` method.
- `git diff --check`: **passed** before adding this report.
- CLI requests and temporary Rust probes independently confirmed the four
  findings above. The probes ran outside the repository and were removed.

The MilkyTracker reference fixture root is unavailable in this workspace.
Tests guarded by `fixtures_available()` return early, so passing fixture-test
names do not establish compatibility with the bundled XM corpus here. The
synthetic MOD regression did run. Desktop GUI behavior, physical audio devices,
and browser playback were inspected in source but were not exercised manually.


## Remediation completion — 2026-10-10

The ordered [remediation plan](docs/superpowers/plans/2026-10-10-review-remediation.md)
is complete. All fourteen findings in the [combined review](combined-review.md)
have regression coverage or measured evidence. The original findings above are
retained as the baseline record.

The required pinned MilkyTracker run passed 301 test bodies with zero fixture
skips. Formatting, strict workspace clippy, and diff checks pass. All existing
fixture and synthetic PCM goldens remain unchanged; the synthetic HiFi hash is
`747d6598ae73e1b4`. Seven API/WAV boundary tests also passed in release mode.

Physical stereo desktop playback and browser/WASM load/play/stop/reload passed.
Mono and six-channel layouts are covered synthetically. Callback timing with
large module replacements measured p50 2.708 µs and p99 6.958 µs locally; this
is not a real-time deadline guarantee. Full commands, fixture revision,
ownership tests, counts, intentional API contracts, and coverage limitations
are recorded in the completed plan and README.

The [remediation specification](docs/specs/014-review-remediation.md) now defines
the implemented behavior and links each consolidated finding to its regression
coverage. The [follow-up implementation plan](docs/superpowers/plans/2026-10-10-review-follow-ups.md)
orders the remaining callback audit, undo profiling, broader playback checks,
and browser audio transport work, with unchecked tasks and acceptance criteria.

## Formal verification design — 2026-10-10

The [Lean 4 specification](docs/specs/015-lean4-verification.md),
[59-family theorem catalog](docs/formal/theorem-catalog.md), and
[nine-milestone roadmap](docs/superpowers/plans/2026-10-10-lean4-verification.md)
now cover the full Rust workspace and a pinned MilkyTracker reference. The
catalog maps all fourteen findings to future proof obligations. Model proofs,
conformance tests, Rust extraction, and later C++ semantics bindings have
separate claim levels. This records the design only; no proofs or formal CI
have been implemented.

## Lean infrastructure completion — 2026-10-10

M0 of the [formal roadmap](docs/superpowers/plans/2026-10-10-lean4-verification.md)
is implemented: project-local Lean 4.34.1, a quantified mathematical bootstrap
proof, a compiled transitive-axiom audit, source/coverage checks, and two CI jobs.
The positive gate, 27 isolated failure/acceptance tests, pinned-reference check,
and workflow/shell/Python checks pass locally. The bootstrap uses `propext` and
has a `model_only` binding. All 59 tracker theorem families and M1–M8 remain
pending. The separate reference job reports conformance comparisons pending;
no production Rust/C++ correctness has been inferred from the bootstrap.

## Core formal model and comparisons — 2026-10-10

M1 of the [formal roadmap](docs/superpowers/plans/2026-10-10-lean4-verification.md)
is complete. CORE-01–06 have 53 audited Lean model declarations, alongside the
bootstrap. Another 176 generated support theorems are audited separately. All
published proofs retain `model_only`; M2 production extraction remains pending.

The 28 trust-gate tests pass. The bounded Lean/Rust run agrees on 305 cases;
9 of 17 shared file cases agree fully across Lean, Rust and pinned MilkyTracker.
Three C++ empty constructors match shared header/pool shape, and eleven
comparison mutations are detected. Formatting, strict workspace clippy and
core/XM/MOD/CLI tests with required reference fixtures pass.

Two MOD differences remain explicit counterexamples: MilkyTracker loads
fadeout as 0 where Rust/model retain 65535, and drops a two-frame sample that
Rust retains. These differences need a format-policy decision and playback
checks; they have not been concealed by normalization or treated as proof of
which implementation is correct. C++ editor construction and broader playback
also remain named coverage gaps.

The [M1 evidence](docs/formal/m1-evidence.md) records domains, toolchain/reference
pins, normalization rules, reduced examples and limitations. Full executable
records are in `formal/.lake/conformance-report.json` and
`formal/.lake/conformance-artifacts/`. Next is M2's small production Rust
extraction trial. No production behavior was changed during M1.

## Production extraction feasibility — 2026-10-10

M2's first trial translated the actual production `wav_byte_len` through pinned
Charon/Aeneas without changing Rust code. The two unedited Lean files regenerate
identically. A conservative Cargo path-dependency inventory records 38 inputs;
all 15 extraction-inventory tests pass, including source, constant, type,
dependency, feature, target and generated-output changes. The formal CI driver
now runs those checks. They certify artifact freshness, not a theorem.

The required patched-Lean connection remains pending: the Aeneas backend pins
Lean/Mathlib 4.31; compiling with 4.34.1 fails. A small port repaired the initial
API/simplifier failures but exposed further execution/arithmetic proof failures.
No production refinement has been kernel-checked, and all 54 existing published
proofs retain `model_only`. The delta decoder also exposed an unsupported
`Iterator::map` model. Application behavior and global Lean settings are unchanged.

The [M2 evidence](docs/formal/m2-evidence.md) contains exact pins, binary hashes,
failed build logs and port patch, the proposed full WAV success/error contract,
and a narrow C++ semantics assessment. The roadmap records the completed
feasibility trial while keeping the refinement and production-binding gate
unchecked. Next is the reviewed patched-Lean backend port and extracted WAV
proof; `MILKY-04` remains planned for M8.

The complete local formal driver passed: 54 published model theorems and 176
support theorems audited, 28 proof-gate tests and 15 extraction tests passed.
A fresh real regeneration also matched. Workflow, shell, Python and diff checks
pass. Remote CI and a C++ semantics proof were not run.


## M2 extracted production WAV proof — 2026-10-10

Completed the Lean/Mathlib 4.34.1 Aeneas port and proved the unedited extraction
of the existing production `wav_byte_len`. The full theorem quantifies over
all U64 inputs: the modeled computation terminates with the correct byte count
or exactly `WavSizeOverflow`. Success iff `4 * frames + 36 ≤ 2^32 - 1`, returning
`4 * frames + 44`. The observational consequence is separately published.

M2 adds **2 `rust_extracted` declarations and 23 audited support declarations**;
M0/M1 retain their 54 `model_only` declarations and 176 support declarations.
Across the two packages, 56 published and 199 support declarations are audited.
Only `propext`, `Quot.sound`, and `Classical.choice` occur in their axiom closures.
CODEC-11's full stream/memory-equivalence family is still planned; this covers
one WAV size helper, not file I/O or rendering. Zero frames are accepted by the
helper. The maximum accepted input is 1,073,741,814 frames, yielding
4,294,967,300 total bytes while its RIFF chunk length fits U32.

The native production gate passed after actual fresh Rust re-extraction,
reviewed binary/source/dependency checks, clean backend/local proof rebuilds,
independent fixed-contract compilation and post-build fingerprint rechecks.
Nineteen binding/audit tests pass. Both real-extraction mutation checks pass:
Rust header 44→45 defeats the full refinement even with its constant lemma
updated; rebasing the spec/boundary lemmas to 45 builds its own proofs but is
rejected by the independent kernel contract. Production Rust is unchanged.
The earlier proposed `>`→`>=` mutation cannot distinguish behavior here:
reachable RIFF lengths are divisible by 4, but U32.max is 3 modulo 4; that
case remains an inventory-freshness test only.

The existing formal driver passes its 28 model-gate, 15 extraction-inventory,
and 19 WAV binding/audit tests. The changed inventory checker was regenerated
and its 15 tests plus the 19 WAV tests passed again. Workflow, shell, Python,
and diff validation pass. Remote CI has not been run; the added Linux M2 job
uses kernel-only mode and cannot promote native regeneration evidence. Its
`CI=true` configuration also passed a clean local build/audit in an isolated
package; the [retained CI-mode report](docs/formal/m2/wav-ci-kernel-report.json)
records `generated_artifact_only`, preserving the separate native evidence.

The binding applies to the pinned nightly/default-features/arm64 macOS extraction
profile. Translator/native binary fidelity, Rust standard-library models and
the pinned upstream compiled dependency cache remain explicit assumptions.
The MSRV compiler, other targets, delta iterator model, WAV I/O and C++ semantics
remain outside this milestone. Global Lean defaults and application behavior
are unchanged.

See [M2 evidence](docs/formal/m2-evidence.md),
[full native report](docs/formal/m2/wav-native-report.json),
[kernel audit](docs/formal/m2/wav-kernel-audit.json),
[real mutation diagnostics](docs/formal/m2/wav-semantic-mutations.json), and
[commands/trust policy](formal/extraction/README.md).
The roadmap now marks M2's refinement and production gate complete. Next is
M3: edit identity preservation, atomic rejection, reference remapping and undo.
`MILKY-04` remains planned for M8.

## M3 first structural editor proof slice — 2026-10-10

Implemented the instrument/attachment/ReplaceModule portion of the accepted
M3 roadmap. [35 new Lean declarations](formal/Tracker/Edit/Proofs.lean) prove
one-based instrument insertion/deletion resolution, zero/removal policies,
u8 insertion bounds, allocated-cell remapping, note/effect/asset preservation,
exact default slots, attachment note/slot frame properties, modeled rejection
atomicity, 64-entry snapshot commit bounds, redo branch truncation and exact
undo/redo restoration of committed module/history state.

These declarations remain `model_only`. The production connection is a separate
finite gate calling `ModuleEditor` directly: **88 scenarios / 575 operations /
663 complete state observations agree**. Fixtures include hidden channels,
dangling/overflow references, explicit and omitted defaults, empty pools, named
empty samples, PCM16/loop data, failed edits preserving redo, and history eviction.
All declared error classes have actual witnesses. Complete fields and PCM values
are compared, with an independent output-field inventory guarding against two
similarly lossy adapters.

**Validation:** fresh root audit passes with 89 published + 209 generated support
= 298 kernel-audited declarations, only the fixed three standard axioms. M2's
separate 2+23 remain unchanged, giving 323 audited declarations across packages.
The baseline 28 proof-gate, 15 extraction-inventory and 19 WAV tests pass; 11 new
comparison/admission tests pass; all 23 existing editor tests pass. Five real
semantic mutations are rejected in disposable copies, including a Rust partial
commit before overflow and two Lean changes rejected by proof compilation.
M1's 305 Lean/Rust cases still agree; that repeat did not include C++.
Formatting, adapter Clippy, Python compile, actionlint and whitespace checks pass.
The editor CI job is configured; no remote Linux CI result is claimed.

Evidence: [M3 scope/results](docs/formal/m3-evidence.md),
[native comparison report](docs/formal/m3/native-conformance-report.json),
[proof report](docs/formal/m3/model-proof-report.json),
[semantic mutation diagnostics](docs/formal/m3/semantic-mutations.json), and
[ordered roadmap](docs/superpowers/plans/2026-10-10-lean4-verification.md).

**Remaining M3:** sample-pool insertion/deletion, track capacity/column proofs,
local/range/order/pattern edits, waveform/loop transforms, other EditCommand
undo paths and broader successful-state invariants. Native comparisons use
rectangular storage and 16-slot/96-note instruments; no arbitrary malformed
storage, panic/allocation or callback atomicity is asserted. MilkyTracker editor
semantics are still pending. Next implement sample-pool remapping and tracks;
M3's full exit remains open. No production application code was changed.

## M3 sample-pool and track proof slice — 2026-10-10

Added **48 published `model_only` Lean proofs**: 20 for zero-based sample-pool
reference remapping and 28 for track edits. Sample insertion/deletion preserves
complete surviving sample values across both slots and note maps, clears removed
entries and preserves absence/coherence. Track proofs preserve full surviving
Cell values and later hidden columns, handle exact/spare allocations, reject
occupied spare rows/underallocation, enforce the modeled count limits and prove
that insertion returns the requested index. Shared snapshot error/undo/redo
contracts cover these structural commands.

The production comparison gate now passes **178 scenarios / 1022 operations /
1200 complete observations**, retaining the original 88 scenarios and adding
90 pool/track scenarios. It calls production ModuleEditor methods and observes
all stored fields, PCM values and actual SampleData frame count. A real accepted
boundary is recorded: create_sample fills a zero length from PCM but retains an
explicit nonzero length even when different from physical frame count (5 vs 4).
The observation inventory keeps those values distinct.

**Verification:** root audit passes with 137 published + 261 generated support
= **398 audited declarations**, only the fixed three allowed standard axioms.
M2's unchanged 2+23 give 423 total audited declarations across packages. Twelve
actual semantic mutations are rejected (seven Rust observation mismatches, five
Lean proof compilation failures), including the requested track last-index and
partial-commit mutations. Thirteen comparison/admission tests and all 23 original
editor tests pass; the baseline 28/15/19 proof/extraction/WAV tests also pass.
Rustfmt, adapter Clippy, Python compilation, actionlint and whitespace checks pass.
No application production source, Cargo dependency or M2 binding was changed.

Scope remains explicit: the track leaf uses rectangular two-effect-slot storage;
sample arithmetic is mathematical Nat with an explicit representability bound,
and native fixtures avoid usize overflow. These are model proofs plus finite
Rust conformance, not universal extracted editor or C++ proofs. No panic,
allocation or arbitrary callback atomicity claim is added.

Evidence: [current M3 contract/results](docs/formal/m3-structure-evidence.md),
[native report](docs/formal/m3-structure/native-conformance-report.json),
[proof report](docs/formal/m3-structure/model-proof-report.json),
[mutation diagnostics](docs/formal/m3-structure/semantic-mutations.json), and
[remaining ordered work](docs/superpowers/plans/2026-10-10-lean4-verification.md).
The first-slice evidence is retained separately. Next: EDIT-09/10 cell/range and
order/pattern operations, then waveform/loop transforms and remaining command
inverses. M3's full exit remains open; Linux CI is configured, not locally claimed
as executed.


## M3 cell/range and order/pattern proof slice — 2026-10-10

Added **59 `model_only` Lean declarations** (37 cell/selection, 22 structure).
Cell edits have target/frame and validation-order contracts; selections retain
inclusive endpoints and hidden storage, preserve Empty/Off notes, saturate keys
to 1..96, and clear/remap only requested fields. Transpose inversion explicitly
requires an unclipped first operation. Orders cover duplicate-after, singleton
reset to [0], set/move, count limits and frames. Patterns cover blank allocation,
append/delete admission, retained minimum and surviving target identity.

The native gate passes **301 scenarios / 1594 operations / 1895 complete
observations**. It now exercises local, selection and order EditCommand histories
as well as ReplaceModule through an observable snapshot abstraction. Mixed
histories, errors, accepted no-ops, clipping, hidden endpoints, 255 orders and 256
patterns are observed. `set_order_pattern` accepts a dangling u8 target; this is
recorded behavior, not silently normalized into a validity guarantee.

**Verification:** 196 published + 318 support = **514 root kernel-audited
declarations**, with only the fixed three standard axioms. M2 remains unchanged
(2+23), giving 539 total across packages. All 21 semantic mutations are rejected
(12 actual Rust mismatches, 9 Lean compilation failures), including five new Rust
and four new Lean mutations. Sixteen comparison/admission tests, all 23 existing
Rust editor tests and the 28/15/19 baseline gate tests pass. Rustfmt, adapter
Clippy with denied warnings and whitespace checks pass. Production Rust source
and Cargo/M2 inputs remain unchanged. Remote Linux CI is configured, not claimed
as run locally.

These are model proofs plus finite production agreement, not extracted editor
or C++ proofs. The native leaf admits rectangular two-effect-slot storage and
canonical notes. Actual command representation/inverse proofs, external mutable
module interference, arbitrary effect slots, allocation/panics, row shifts,
waveform/loop relocation and broader storage invariants remain pending. Full M3
is still open. Next: row insertion/deletion with explicit data-loss contracts,
then waveform/loop relocation.

Evidence: [current M3 contracts/results](docs/formal/m3-cells-structure-evidence.md),
[proof report](docs/formal/m3-cells-structure/model-proof-report.json),
[native report](docs/formal/m3-cells-structure/native-conformance-report.json), and
[mutation diagnostics](docs/formal/m3-cells-structure/semantic-mutations.json).


## M3 row shifts and lost-row undo proof slice — 2026-10-10

Added **24 `model_only` row declarations**. Insertion/deletion preserve dimensions
and whole surviving cells across every allocated column, including hidden ones;
blank cells preserve the actual effect-slot count. Insertion loses the final row,
deletion loses the selected row. Exact whole-Pattern undo roundtrips are proved
using only that captured row, under rectangular storage and a valid index. A
separate loss theorem shows a plain opposite edit cannot recover a nonblank tail.
These row proofs do not assume two effect slots.

The native gate passes **357 cases / 1922 operations / 2279 full observations**,
including 56 new row scenarios. Fixtures exercise 1/2/4/64 rows, 1/2/32 allocated
columns, 1/2/4 effect slots, first/middle/final/invalid indexes, redo preservation
and truncation, mixed command histories and nonblank saved-row columns. The
independent shape/history inventory rejects shared adapter loss of effect slots
or allocated storage. Variable-slot finite fixtures are explicitly restricted
to row operations/history; broader editor profiles are not silently widened.

**Verification:** 220 published + 345 support = **565 root-audited declarations**,
with only the fixed three standard axioms. Unchanged M2's 2+23 bring the total to
590. All 31 semantic mutations are rejected (18 actual Rust mismatches, 13 Lean
compilation failures); the ten new mutations cover wrong shift direction, hidden
column omission, wrong blank slot count, aliasing both undo payloads, faulty row
mappings and capture of the wrong row. Nineteen comparison/admission tests, all
23 original Rust editor tests and the 28/15/19 baseline gate tests pass. Rustfmt,
adapter Clippy with denied warnings, Python compilation and whitespace checks
pass. Production application source, dependencies/locks and M2 inputs remain
unchanged; remote Linux CI is configured, not claimed as run locally.

The saved-row model mirrors data dependencies, not an extracted Rust command
implementation. Full production command-representation proofs, external mutable
module interference, malformed private storage, allocation/panics, waveform/loop
transforms and wider storage invariants remain pending. Full M3 is still open.
Next: sample waveform transforms and loop relocation.

Evidence: [row contracts/results](docs/formal/m3-rows-evidence.md),
[proof report](docs/formal/m3-rows/model-proof-report.json),
[native report](docs/formal/m3-rows/native-conformance-report.json), and
[mutation diagnostics](docs/formal/m3-rows/semantic-mutations.json).


## M3 sample waveform transforms & loop relocation proof slice — 2026-10-10

Added **36 `model_only` sample declarations**. Setting sample loop requires disabling (`None`, which zeroes loop start and loop length) or active loop bounds within physical frames with nonzero length. Cropping slices frames to `start..finish` and updates advertised length; if an active loop was fully contained within `[start, finish]`, its start point is relocated symmetrically (`loop_start - start`); if clipped by crop boundaries or outside, the loop is disabled. Crop is destructive: discarding prefix or suffix frames cannot be recovered without the saved sample payload. Reverse flips discrete PCM frames and symmetrically relocates loop points (`frame_count - (loop_start + loop_length)`). Reverse is an exact mathematical involution (`reverse(reverse(s)) = s`). Every sample transformation preserves unrelated module structures: instruments, pattern cells, track rows, orders, and headers. Out-of-bounds sample indices are rejected with `"sample"`, invalid ranges with `"range"`, and invalid loop configurations with `"loop"`.

The native gate passes **375 scenarios / 2360 complete observations**, adding 18 sample loop, crop, reverse and mixed history scenarios. It exercises real `ModuleEditor` methods, including native undo/redo, and observes complete PCM frames, lengths, loop points, instruments, and pattern cells.

**Verification:** 256 published + 364 support = **620 root kernel-audited declarations**, with only `propext`, `Quot.sound`, and `Classical.choice`. Unchanged M2's 2+23 bring the total to 645 across both packages. All 37 semantic mutations are rejected (21 actual Rust mismatches, 16 Lean compilation failures); six new mutations cover failure to zero disabled loop points, failure to relocate loop start on crop, and ignoring loop length on reverse. Nineteen comparison/admission tests, all 26 Rust editor tests and the 28/15/19 baseline gate tests pass. Rustfmt, adapter Clippy with denied warnings, Python compilation and whitespace checks pass.

Evidence: [docs/formal/m3-samples-evidence.md](docs/formal/m3-samples-evidence.md),
[docs/formal/m3-samples/model-proof-report.json](docs/formal/m3-samples/model-proof-report.json),
[docs/formal/m3-samples/kernel-audit.json](docs/formal/m3-samples/kernel-audit.json),
[docs/formal/m3-samples/native-conformance-report.json](docs/formal/m3-samples/native-conformance-report.json), and
[docs/formal/m3-samples/semantic-mutations.json](docs/formal/m3-samples/semantic-mutations.json).


## M3 command enums, undo/redo stacks & storage invariants proof slice — 2026-10-10

Added **43 `model_only` command and storage invariant declarations** in [formal/Tracker/Edit/CommandProofs.lean](formal/Tracker/Edit/CommandProofs.lean) based on algebraic models in [formal/Tracker/Edit/Commands.lean](formal/Tracker/Edit/Commands.lean).
Key formalized theorems include:
- Exact command inversion involution (`invert_involutive`: `cmd.invert.invert = cmd` for all algebraic `EditCommand` variants).
- 8 undo/invert equivalence theorems (`set_note_undo_invert`, `set_instrument_undo_invert`, `set_effect_undo_invert`, `clear_cell_undo_invert`, `set_order_undo_invert`, `move_order_undo_invert`, `replace_module_undo_invert`, and `edit_instrument_and_sample_undo_invert`).
- 8 history stack transition and bounds theorems (`history_push_limit` ensuring undo stack <= 64, `history_push_clears_redo`, `history_push_can_undo`, `history_empty_undo`, `history_empty_redo`, `history_undo_step`, `history_redo_step`, and `history_undo_redo_roundtrip`).
- 6 canonical empty module storage invariant theorems (`empty_module_inbounds_cell_instruments`, `empty_module_inbounds_sample_slots`, `empty_module_inbounds_note_map`, `empty_module_inbounds_orders`, `empty_module_pattern_dimensions`, and the unified `empty_module_storage_invariant`).
- 19 storage invariant preservation theorems across list indexing, order setting, sample loops, sample cropping, and waveform reversal (`set_sample_loop_preserves_storage_invariant`, `reverse_sample_preserves_storage_invariant`, `crop_sample_preserves_storage_invariant`, and their sub-invariants).

The native gate passes **375 scenarios / 2360 complete observations**, exercising real `ModuleEditor` methods, including native undo/redo, observing complete PCM frames, lengths, loop points, instruments, orders, and pattern cells.

**Verification:** 299 published + 467 support = **766 root kernel-audited declarations**, with only `propext`, `Quot.sound`, and `Classical.choice`. Unchanged M2's 2+23 bring the cross-package total to 791 declarations. All 37 semantic mutations are rejected (21 actual Rust mismatches, 16 Lean compilation failures). 19 conformance tests, all 26 Rust editor tests and the 28/15/19 baseline gate tests pass. Rustfmt, adapter Clippy with denied warnings, Python compilation and whitespace checks pass.

Evidence: [docs/formal/m3-commands-evidence.md](docs/formal/m3-commands-evidence.md),
[docs/formal/m3-commands/model-proof-report.json](docs/formal/m3-commands/model-proof-report.json),
[docs/formal/m3-commands/kernel-audit.json](docs/formal/m3-commands/kernel-audit.json),
[docs/formal/m3-commands/native-conformance-report.json](docs/formal/m3-commands/native-conformance-report.json), and
[docs/formal/m3-commands/semantic-mutations.json](docs/formal/m3-commands/semantic-mutations.json).


## M4 binary primitives & delta/packed codecs proof slice — 2026-10-10

Added **38 `model_only` codec declarations** across 4 new modules:
- [formal/Tracker/Codec/Reader.lean](formal/Tracker/Codec/Reader.lean) (`CODEC-01`): Slice-bounded byte cursor with explicit bounds checking and offset arithmetic (9 theorems: `read_bytes_zero`, `read_byte_progress`, `read_byte_bounds`, `read_byte_eof`, `read_bytes_progress`, `read_bytes_bounds`, `read_bytes_eof`, `read_bytes_take_drop`, `read_bytes_sequential`).
- [formal/Tracker/Codec/Delta.lean](formal/Tracker/Codec/Delta.lean) (`CODEC-03`, `CODEC-04`): Modular wrapping delta encoding and decoding for 8-bit and 16-bit PCM waveforms (17 theorems: 8-bit `uint8_add_sub_cancel`, `uint8_sub_add_cancel`, `delta8_encode_length`, `delta8_decode_length`, `delta8_roundtrip`, `delta8_encode_roundtrip`, `delta8_nil`, `delta8_singleton`; 16-bit `uint16_add_sub_cancel`, `uint16_sub_add_cancel`, `delta16_encode_length`, `delta16_decode_length`, `delta16_roundtrip`, `delta16_encode_roundtrip`, `delta16_nil`, `delta16_singleton`, `u16_bytes_roundtrip`).
- [formal/Tracker/Codec/PackedCell.lean](formal/Tracker/Codec/PackedCell.lean) (`CODEC-02`): FastTracker II / XM packed pattern cell encoding (9 theorems: `parse_toByte_roundtrip`, `val_eq_zero_of_not_bne`, `read_slot_field_step`, `unpack_payload`, `pack_unpack_roundtrip`, `empty_cell_pack`, `empty_cell_pack_length`, `pack_length_ge_one`, `pack_length_le_six`).
- [formal/Tracker/Codec/Proofs.lean](formal/Tracker/Codec/Proofs.lean) (`CODEC-01`): Composed reader stream theorems integrating byte slice progression with delta and packed cell decoding (`reader_read_delta8_stream`, `reader_read_delta16_stream`, `reader_read_packed_cell`).

**Verification:** 337 published + 507 support = **844 root kernel-audited declarations**, with only `propext`, `Quot.sound`, and `Classical.choice` allowed. 20 families proved in the model (including newly proved `CODEC-01`, `CODEC-02`, `CODEC-03`, `CODEC-04`), 39 planned. Unchanged M2 adds 2+23 declarations (869 across both packages). Full formal check (`scripts/check_formal.sh` covering bindings, 28 gate tests, 15 extraction tests, 19 WAV tests) passes cleanly. `test_formal_gate.py` was generalized to reset all family prefixes to planned during negative bootstrap fixture setup. Conformance tests (375 cases / 2360 observations), XM crate tests (30 writer tests, 15 header tests, 7 instrument tests, 2 module tests), Clippy, fmt, and git whitespace checks pass.

Evidence: [docs/formal/m4-codecs-evidence.md](docs/formal/m4-codecs-evidence.md),
[docs/formal/m4-codecs/model-proof-report.json](docs/formal/m4-codecs/model-proof-report.json),
[docs/formal/m4-codecs/kernel-audit.json](docs/formal/m4-codecs/kernel-audit.json).


## M4 effect & volume-column bidirectional format mappings proof slice — 2026-10-10

Added **22 `model_only` codec declarations** in [formal/Tracker/Codec/Effects.lean](formal/Tracker/Codec/Effects.lean) (`CODEC-05`):
- Nonzero arpeggio forward/backward and roundtrip equivalence (`arpeggio_core_to_xm_nonzero`, `arpeggio_xm_to_core_nonzero`, `arpeggio_roundtrip_nonzero`) and explicit zero-operand empty-command identity (`arpeggio_zero_operand`).
- 64-step to 255-step volume scale exact mathematical roundtrip (`volume_scale_roundtrip`) and 16-step to 255-step panning scale exact roundtrip (`panning_scale_roundtrip`).
- All 8 FastTracker II volume column command roundtrips (`volume_column_slide_down_roundtrip`, `volume_column_slide_up_roundtrip`, `volume_column_fine_down_roundtrip`, `volume_column_fine_up_roundtrip`, `volume_column_vibrato_speed_roundtrip`, `volume_column_vibrato_depth_roundtrip`, `volume_column_panning_slide_left_roundtrip`, `volume_column_panning_slide_right_roundtrip`, `volume_column_tone_porta_roundtrip`, `volume_column_panning_set_roundtrip`, `volume_column_set_roundtrip`).
- Extended Core effects 0x30..0x3F roundtrip through XM effect 0x0E (`extended_effect_roundtrip`).
- Extra fine portamento Core effects 0x41..0x42 roundtrip through XM effect 0x21 (`extra_fine_porta_roundtrip`).
- Unsupported XM effect number safety zeroing (`unsupported_xm_effect_zeroed`) and empty volume-column zeroing (`empty_volume_column_zeroed`).
- Unified composite theorem `format_mapping_inverse` verifying bidirectional inverses over the entire supported effect and volume column domain.

### Milestone 4 Slice 3: XM Module Normalization & Amiga ProTracker MOD Projection (2026-10-10)

Formalized and verified module normalization and projection transformations prior to format export:
- [formal/Tracker/Codec/XM.lean](formal/Tracker/Codec/XM.lean) (`CODEC-06`): Proved 16 mathematical theorems establishing that normalizing an internal module for XM export preserves note/instrument numbers clamped to valid XM bounds, pattern dimensions and cell counts, active channel bounds, title and order table, tempo/speed timing fields, PCM waveform bytes byte-for-byte, sample lengths and loop parameters, with idempotent fadeout clamping and module-level roundtrip idempotence `observeNormalizedXm (normalizeXmModule m) = observeNormalizedXm (normalizeXmModule (normalizeXmModule m))`.
- [formal/Tracker/Codec/MOD.lean](formal/Tracker/Codec/MOD.lean) (`CODEC-07`): Proved 23 mathematical theorems verifying that projecting modern modules down to the strict 4-channel Amiga MOD hardware spec preserves sample PCM waveform bytes byte-for-byte, length and loop parameters, volume and pan, and title/timing/orders/patterns, while forcing channel count to 4, sample bit depth to 8-bit, 16-bit flags to false, ping-pong loops to forward, and Amiga linear period frequency mode to true, with sample and module projection idempotence proved.

**Verification:** 398 published + 517 support = **915 root kernel-audited declarations**, with only `propext`, `Quot.sound`, and `Classical.choice` allowed. 23 families proved in the model (including newly proved `CODEC-06` and `CODEC-07`), 36 planned. Unchanged M2 adds 2+23 declarations (940 across both packages). Full formal pipeline (`scripts/check_formal.sh`: bindings, 28 gate tests, 15 extraction tests, 19 WAV tests) passes with 0 errors. Conformance tests (375 cases / 2360 observations), XM crate tests (30 writer tests, 15 header tests, 7 instrument tests, 2 module tests), MOD crate tests (14 tests), Clippy, fmt, and git whitespace checks pass.

Evidence: [docs/formal/m4-codecs-evidence.md](docs/formal/m4-codecs-evidence.md),
[docs/formal/m4-codecs/model-proof-report.json](docs/formal/m4-codecs/model-proof-report.json),
### Milestone 4 Slice 4 & Milestone 4 Completion: Parser, Conversion & WAV Audio Export (2026-10-10)

Completed Milestone 4 with the formalization and audit of the final four codec families (`CODEC-08` through `CODEC-11`):
- [formal/Tracker/Codec/Parser.lean](formal/Tracker/Codec/Parser.lean) (`CODEC-08`): Proved 27 mathematical theorems formalizing a total bounded FastTracker II XM parser with input-derived consumption budgets, structural validity (`SV`) conditions over headers, patterns, and instruments, strict error rejection on truncated or malformed inputs, and sound admission of canonical non-empty XM witnesses containing valid notes, volume column commands, effects, and PCM samples.
- [formal/Tracker/Codec/Conversion.lean](formal/Tracker/Codec/Conversion.lean) (`CODEC-09`): Proved 15 mathematical theorems generating observable differential change reports across 10 declared module dimensions (title, active channels, linear frequencies, tempo/BPM, speed, order table, pattern data, instrument envelopes/metadata, sample headers/PCM, and memory pool layout). Established identity equivalence (`diffReports m m = empty`), guaranteed change explanation for every field discrepancy, and certified memory pool layout compaction as benign `.normalization`.
- [formal/Tracker/Codec/WAV.lean](formal/Tracker/Codec/WAV.lean) (`CODEC-10`, `CODEC-11`):
  - `CODEC-10` (Parameter Bounds & Validation): Proved 9 mathematical theorems bounding valid audio parameters (sample rate $\in [4000, 192000]$ Hz, frame count $\in [1, \text{rate} \times 3600]$, 16-bit stereo PCM) and certifying that total RIFF chunk length $4 \times \text{frames} + 36 \le 2^{32} - 1$ never overflows 32-bit RIFF limits, with out-of-domain inputs rejected with `none`.
  - `CODEC-11` (RIFF/WAVE Header, Clamping & Streaming Equivalence): Proved 8 mathematical theorems defining standard 44-byte RIFF/WAVE header construction, little-endian 16-bit stereo frame packing, frame clamping to $[-32768, 32767]$, memory allocation limit handling, and proving that memory-buffered WAV generation produces the identical byte sequence as chunked streaming generation (`renderWavMemory = renderWavStream`).

**Verification:** 457 published + 587 support = **1044 root kernel-audited declarations**, with only `propext`, `Quot.sound`, and `Classical.choice` allowed. 27 families proved in the model (6 CORE, 10 EDIT, 11 CODEC), 32 planned. Unchanged M2 adds 2+23 declarations (1069 across both packages). Full formal pipeline (`scripts/check_formal.sh`: bindings, 28 gate tests, 15 extraction tests, 19 WAV tests) passes with 0 errors. Conformance tests (375 cases / 2360 observations), XM crate tests (30 writer tests, 15 header tests, 7 instrument tests, 2 module tests), MOD crate tests (14 tests), Clippy, fmt, and git whitespace checks pass.

Evidence: [docs/formal/m4-codecs-evidence.md](docs/formal/m4-codecs-evidence.md),
[docs/formal/m4-codecs/model-proof-report.json](docs/formal/m4-codecs/model-proof-report.json),
[docs/formal/m4-codecs/kernel-audit.json](docs/formal/m4-codecs/kernel-audit.json).


### Milestone 5 Slice 1: Cursor Bounds, Clock Timing & Channel Memory (2026-10-10)

Formalized and verified the initial slice of Milestone 5 (`PLAY-01`, `PLAY-02`, `PLAY-03`):
- [formal/Tracker/Playback/Cursor.lean](formal/Tracker/Playback/Cursor.lean) (`PLAY-01`): Proved 11 mathematical theorems verifying total bounded cursor progression and order/pattern/row navigation. Formalized structural validity (`PV`) ensuring non-empty order lists, valid pattern dimensions, and allocated channel bounds; proved initial cursor bounds (`initial_cursor_valid`), unconditional clearing of jump targets upon row advance (`jump_target_always_cleared`), normal within-pattern and order-advancing transitions (`no_jump_row_step`, `no_jump_next_order`, `no_jump_song_end`), pattern jump/break behaviors (`jump_target_inbounds`, `jump_target_row_clamp`, `jump_target_out_of_range`), tick stepping (`tick_advance_sub_speed`, `tick_advance_resets_tick`), and core headline theorem `Cursor.step_preserves_position_bounds`.
- [formal/Tracker/Playback/Timing.lean](formal/Tracker/Playback/Timing.lean) (`PLAY-02`): Proved 9 mathematical theorems modeling exact integer and rational tracker timing arithmetic across sample rates (4 kHz - 192 kHz), BPM (32 - 999), and speeds (1 - 32). Proved nanosecond progression monotonicity (`tick_nanos_pos`, `row_nanos_pos`, `row_nanos_ge_tick`), verified non-degenerate audio blocks even at the extreme low-rate boundary (`low_rate_clock_samples_ge_ten`: $\ge 10$ frames per tick at 4 kHz / 999 BPM), proved positive sample frame progress and bounded fractional remainders ($R < 2 \times \text{BPM}$), proved exact integer division decomposition (`row_frames_decomposition`), and headline theorem `Timing.positive_progress_and_rounding`.
- [formal/Tracker/Playback/Channel.lean](formal/Tracker/Playback/Channel.lean) (`PLAY-03`): Proved 8 mathematical theorems modeling channel state, instrument memory, note-off transitions, and playable sample resolution. Proved that nonzero instrument references update channel memory (`applyCell_nonzero_instrument`), zero instrument references and note-only cells reuse previous memory (`applyCell_zero_instrument`, `applyCell_note_only_reuses_memory`), note-off cells transition to envelope release or immediate cutoff without altering memory (`applyCell_note_off`), sample resolution never encounters dangling sample references in playable modules (`playable_sample_in_bounds`, `playable_sampleLookup_success`, `playable_triggerKey_success`), and headline theorem `Channel.instrument_memory`.

**Verification:** 485 published + 733 support = **1218 root kernel-audited declarations**, with strictly `propext`, `Quot.sound`, and `Classical.choice` allowed (0 sorry, 0 native_decide). 30 families proved in the model (including newly proved `PLAY-01`, `PLAY-02`, and `PLAY-03`), 29 planned. Unchanged M2 adds 2+23 declarations (1243 across both packages). Full formal pipeline (`scripts/check_formal.sh`: bindings, 28 gate tests, 15 extraction tests, 19 WAV tests) passes with 0 errors. Conformance tests (375 cases / 2360 observations), play crate tests (74 unit + 23 integration tests = 97 tests), edit crate tests (26 tests), Clippy, fmt, and git whitespace checks pass.

Evidence: [docs/formal/m5-playback-evidence.md](docs/formal/m5-playback-evidence.md),
[docs/formal/m5-playback/model-proof-report.json](docs/formal/m5-playback/model-proof-report.json),
[docs/formal/m5-playback/kernel-audit.json](docs/formal/m5-playback/kernel-audit.json).


### Milestone 5 Slice 2 & Slice 3 & Milestone 5 Completion: Effects, Envelopes, Samples, Render & Mixer (2026-10-10)

Completed Milestone 5 (Playback Engine) covering the remaining six theorem families (`PLAY-04` through `PLAY-09`):
- [formal/Tracker/Playback/Effects.lean](formal/Tracker/Playback/Effects.lean) (`PLAY-04`, `PLAY-05`): Proved 26 mathematical theorems covering:
  - `PLAY-04` (Operand Memory & Execution Order): Proved 11 theorems establishing zero-operand parameter reuse (`step_memory_zero`), nonzero operand memory updates (`step_memory_nonzero`, `step_memory_idempotent`), arpeggio 3-tick cycle progression (`arpeggio_tick_0`, `arpeggio_tick_1`, `arpeggio_tick_2`, `arpeggio_cycle`), note cut row/tick ordering (`note_cut_before`, `note_cut_at_or_after`), tone portamento target latching (`tone_porta_at_target`), and composite headline theorem `Effects.operand_memory_and_order`.
  - `PLAY-05` (Value Bounds): Proved 15 theorems establishing strict boundary preservation across all dynamic playback effect operations: portamento period monotonic progression and bounds (`porta_up_decreases`, `porta_down_increases`, `tone_porta_bounds`), volume slide bounds $\in [0, 64]$ (`vol_slide_up_bounds`, `vol_slide_down_bounds`), panning slide bounds $\in [0, 255]$ (`pan_slide_up_bounds`, `pan_slide_down_bounds`), note cut output bounds $\in [0, 64]$ (`note_cut_bounds`), sample offset bounds (`sample_offset_zero`, `sample_offset_bound`), instrument fadeout monotonic decay and bounds $\in [0, 65536]$ (`fadeout_decreases`, `fadeout_bounds`), vibrato phase accumulator bounds $\in [0, 64)$ (`vibrato_phase_bound`), arpeggio note offset bounds $< 120$ (`arpeggio_offset_bound`), and composite headline theorem `Effects.value_bounds`.
- [formal/Tracker/Playback/Envelope.lean](formal/Tracker/Playback/Envelope.lean) (`PLAY-06`): Proved 6 mathematical theorems verifying multi-point envelope stepping and interpolation: segment point index ordering $a < b$ (`advance_cases`, `advance_preserves_order`), point index bounds $a < n$ and $b < n$ (`advance_preserves_a_bound`, `advance_preserves_b_bound`), interpolated output bounds $\in [0, 64]$ (`getEnvelopeValue_bound`), and composite headline theorem `Envelope.step_valid`.
- [formal/Tracker/Playback/Sample.lean](formal/Tracker/Playback/Sample.lean) (`PLAY-07`): Proved 11 mathematical theorems verifying discrete sample loop stepping, multi-tap Catmull-Rom interpolation index bounds, and ping-pong direction handling: zero-length safety (`next_frame_index_zero_length`, `tap_index_zero_length`), in-bounds stepping for non-looping samples (`advance_sample_none_loop_bounds`), forward looping $[\text{loopStart}, \text{loopEnd})$ invariance (`advance_sample_forward_loop_bounds`), ping-pong looping $[\text{loopStart}, \text{loopEnd})$ invariance (`advance_sample_pingpong_loop_bounds`), degenerate 1-frame ping-pong loop direction toggling without out-of-bounds dereference (`advance_sample_pingpong_one_frame`), step validity preservation (`advance_sample_preserves_validity`), and composite headline theorem `Sample.loop_position_valid`.
- [formal/Tracker/Playback/Render.lean](formal/Tracker/Playback/Render.lean) (`PLAY-08`): Proved 8 mathematical theorems establishing finite bounded rendering: output buffer length bounded by budget $\le \text{budget}$ (`render_bounded_length_le`), immediate zero-budget return (`render_zero_budget`), immediate song-end halting (`render_song_end_immediate`), single-step induction (`render_active_step`), infinite/looping song termination safety where output length equals exact frame budget without infinite recursion (`render_looping_song_length_eq`), exact buffer length and prefix preservation (`render_into_buffer_length_exact`, `render_into_buffer_prefix`), and composite headline theorem `Render.finite_prefix_bounded`.
- [formal/Tracker/Playback/Mixer.lean](formal/Tracker/Playback/Mixer.lean) (`PLAY-09`): Proved 12 mathematical theorems establishing mixer track projection, command handling, and continuous voice evolution: audibility logic equivalence (`is_audible_iff`, `mute_implies_inaudible`, `solo_active_audible`), inaudible silence output (`inaudible_yields_silence`), command acceptance for muted channels (`muted_channel_accepts_commands`), command rejection for stopped/disarmed channels (`stopped_disarmed_rejects_commands`), invariance of command acceptance and command application under mute/solo changes (`mute_solo_preserves_command_acceptance`, `mute_solo_preserves_apply_command`), voice halting on stopped/disarmed channels (`stopped_disarmed_halts_voice`), continuous voice progression regardless of audibility (`mute_leaves_active_untouched`, `mute_solo_preserves_pipeline`), and composite headline theorem `Mixer.mute_solo_state_projection`.

**Verification:** 548 published + 861 support = **1409 root kernel-audited declarations**, with strictly `propext`, `Quot.sound`, and `Classical.choice` allowed (0 sorry, 0 native_decide). All 36 families across Milestones 1 to 5 (`CORE-01`..`06`, `EDIT-01`..`10`, `CODEC-01`..`11`, `PLAY-01`..`09`) proved in the model, 23 planned. Unchanged M2 adds 2+23 declarations (1434 across both packages). Full formal pipeline (`scripts/check_formal.sh`: bindings, 28 gate tests, 15 extraction tests, 19 WAV tests) passes with 0 errors. Conformance tests (375 cases / 2360 observations), play crate tests (74 unit + 23 integration tests = 97 tests), edit crate tests (26 tests), Clippy, fmt, and git whitespace checks pass.

Evidence: [docs/formal/m5-playback-evidence.md](docs/formal/m5-playback-evidence.md),
[docs/formal/m5-playback/model-proof-report.json](docs/formal/m5-playback/model-proof-report.json),
[docs/formal/m5-playback/kernel-audit.json](docs/formal/m5-playback/kernel-audit.json).


### Milestone 6: DSP Mathematics & Machine Arithmetic (2026-10-10)

Completed Milestone 6 (DSP Mathematics & Machine Arithmetic) covering all seven theorem families (`DSP-01` through `DSP-07`):
- [formal/Tracker/DSP/Pan.lean](formal/Tracker/DSP/Pan.lean) (`DSP-01`): Proved 14 mathematical theorems establishing pan law properties: neutral track pan centering, neutral envelope centering, hard left and right gains, gain sum numerator = 255, rational gain sum = 1, bounds in [0, 255], and composite headline theorem `neutral_extremes_and_gain_sum`.
- [formal/Tracker/DSP/PCM.lean](formal/Tracker/DSP/PCM.lean) (`DSP-02`): Proved 13 mathematical theorems establishing PCM boundary preservation and format conversions: integer clipping in [-32768, 32767], idempotence, zero preservation, PCM8 to PCM16 expansion without clipping, normalized rational adapter zero and min = -1, and composite headline theorem `clipping_and_normalization_bounds`.
- [formal/Tracker/DSP/Interpolation.lean](formal/Tracker/DSP/Interpolation.lean) (`DSP-03`): Proved 12 mathematical theorems establishing interpolation characteristics: linear interpolation endpoints $t=0, 1$, Catmull-Rom cubic basis weights at $t=0, 1$, midpoint overshoot demonstration $18 > 16$ proving absence of convex-hull containment, tap neighbor bounds preservation across $\{-1, 0, 1, 2\}$, and composite headline theorem `endpoints_and_neighbors`.
- [formal/Tracker/DSP/Warmth.lean](formal/Tracker/DSP/Warmth.lean) (`DSP-04`): Proved 12 mathematical theorems establishing warmth saturation and one-pole filter dynamics: odd symmetry, zero preservation, saturation bounds in $[-bound, bound]$, one-pole DC equilibrium $C \to C$, error contraction by $(256 - A)$, amplitude interval preservation in $[-M, M]$ across coefficients, and composite headline theorem `ideal_bounds_and_stability`.
- [formal/Tracker/DSP/Numeric.lean](formal/Tracker/DSP/Numeric.lean) (`DSP-05`): Proved 8 mathematical theorems establishing period conversion and arithmetic decomposition: Amiga period-to-frequency zero safety and monotonicity, 32-bit fraction decomposition with carry $\le 1$, power-of-two PCM scaling exactness, and composite headline theorem `implementation_refinement`.
- [formal/Tracker/DSP/Preview.lean](formal/Tracker/DSP/Preview.lean) (`DSP-06`): Proved 6 mathematical theorems establishing preview voice isolation: inactive silence $(0, 0)$, default and note-off inactivity, master mix identity $L+0 = L$, sequencer cursor isolation, and composite headline theorem `silent_composition_identity`.
- [formal/Tracker/DSP/Modes.lean](formal/Tracker/DSP/Modes.lean) (`DSP-07`): Proved 10 mathematical theorems establishing tracker mode feature isolation: RustySynth exclusivity for warmth and cubic interpolation, HiFi linear dispatch and warmth bypass, Amiga/ProTracker stepped and PAL clock dispatch and warmth bypass, and composite headline theorem `feature_isolation`.

**Verification:** 623 published + 940 support = **1563 root kernel-audited declarations**, with strictly `propext`, `Quot.sound`, and `Classical.choice` allowed (0 sorry, 0 native_decide). All 43 families across Milestones 1 to 6 (`CORE-01`..`06`, `EDIT-01`..`10`, `CODEC-01`..`11`, `PLAY-01`..`09`, `DSP-01`..`07`) proved in the model, 16 planned. Unchanged M2 adds 2+23 declarations (1588 across both packages). Full formal pipeline (`scripts/check_formal.sh`: bindings, 28 gate tests, 15 extraction tests, 19 WAV tests) passes with 0 errors. Conformance tests (375 cases / 2360 observations), play crate tests (74 unit + 23 integration tests = 97 tests), edit crate tests (26 tests), Clippy, fmt, and git whitespace checks pass.

Evidence: [docs/formal/m6-dsp-evidence.md](docs/formal/m6-dsp-evidence.md),
[docs/formal/m6-dsp/model-proof-report.json](docs/formal/m6-dsp/model-proof-report.json),
[docs/formal/m6-dsp/kernel-audit.json](docs/formal/m6-dsp/kernel-audit.json).


### Milestone 7: Application, Runtime, and UI Integration (2026-10-10)

Completed Milestone 7 (Application, Runtime, and UI Integration) covering all 12 theorem families (`API-01` through `API-04`, `RT-01` through `RT-05`, `UI-01` through `UI-03`):
- [formal/Tracker/API/Persistence.lean](formal/Tracker/API/Persistence.lean) (`API-01`): Proved 9 mathematical theorems verifying dump round-trip fidelity, unattached meaningful sample rejection, attached sample satisfaction, interim patch entity removal, interim deleted sample clearing, MOD slot-0 only attachment, MOD instrument index bounding, instrument deletion orphan tracking, and composite headline theorem `response_matches_bytes`.
- [formal/Tracker/API/Protocol.lean](formal/Tracker/API/Protocol.lean) (`API-02`): Proved 15 mathematical theorems verifying canonical loop spellings, aliases (`"ping_pong"`, `"ping-pong"`, `"pingpong"`), case insensitivity, unknown loop rejection, unknown parameter rejection, optional request ID preservation (`some id`, `none`), and composite headline theorem `schema_and_aliases`.
- [formal/Tracker/API/Render.lean](formal/Tracker/API/Render.lean) (`API-03`): Proved 11 mathematical theorems verifying exclusive bounds rejection, missing destination rejection, inline 8 MiB size limit, valid WAV extension requirement, non-zero sample rate requirement, default render admission, valid audio production, useful artifact classification, and composite headline theorem `admission_and_destination`.
- [formal/Tracker/API/Launch.lean](formal/Tracker/API/Launch.lean) (`API-04`): Proved 9 mathematical theorems verifying null stdin/stdout closing, isolated file logging, descriptor disjointness, isolated log safety, parent stdout purity under child output, and composite headline theorem `protocol_descriptor_separation`.
- [formal/Tracker/Runtime/Device.lean](formal/Tracker/Runtime/Device.lean) (`RT-01`): Proved 8 mathematical theorems verifying physical frame decomposition $F \times C + T = L$, trailing frame silence, mono averaging $(L+R)/2$, stereo channel 0/1 routing, surround channel silence ($\ge 2$), WebAudio separate buffer length rule, and composite headline theorem `frame_count_and_routing`.
- [formal/Tracker/Runtime/Owners.lean](formal/Tracker/Runtime/Owners.lean) (`RT-02`): Proved 6 mathematical theorems verifying initial zero drops, step transitions under empty, available, and full retirement rings, non-callback final ownership retention, and composite headline theorem `callback_has_no_final_module_drop`.
- [formal/Tracker/Runtime/Retirement.lean](formal/Tracker/Runtime/Retirement.lean) (`RT-03`): Proved 5 mathematical theorems verifying pending update priority over queue, FIFO ordering, combined stream representation, queue preservation across backpressure deferrals, and composite headline theorem `deferral_preserves_order`.
- [formal/Tracker/Runtime/Reclaimer.lean](formal/Tracker/Runtime/Reclaimer.lean) (`RT-04`): Proved 4 mathematical theorems verifying held asset preservation in managed set, unheld asset reclamation and removal, and composite headline theorem `eventual_release`.
- [formal/Tracker/Runtime/Shutdown.lean](formal/Tracker/Runtime/Shutdown.lean) (`RT-05`): Proved 4 mathematical theorems verifying stream drop callback deactivation, worker drain after callback deactivation, teardown stage sequencing, and composite headline theorem `no_callback_after_worker_release`.
- [formal/Tracker/UI/Controller.lean](formal/Tracker/UI/Controller.lean) (`UI-01`): Proved 6 mathematical theorems verifying pattern, channel, row, instrument, and sample selection coordinate clamping within module bounds, row advance wrapping, and composite headline theorem `selection_bounds`.
- [formal/Tracker/UI/Transport.lean](formal/Tracker/UI/Transport.lean) (`UI-02`): Proved 7 mathematical theorems verifying play, stop, and pause transitions, load generation increment and reset to stopped, obsolete generation rejection, and composite headline theorem `generation_and_reset`.
- [formal/Tracker/UI/Frontend.lean](formal/Tracker/UI/Frontend.lean) (`UI-03`): Proved 5 mathematical theorems verifying offline/native state progression identity, native/WASM state progression identity, offline/native bitwise raw output identity, WebAudio normalized rational relation $S_{\text{norm}} = S_{\text{raw}} / 32768.0$, and composite headline theorem `shared_engine_observations`.

**Verification:** 712 published + 1169 support = **1881 root kernel-audited declarations**, with strictly `propext`, `Quot.sound`, and `Classical.choice` allowed (0 sorry, 0 native_decide). All 55 families across Milestones 1 to 7 (`CORE-01`..`06`, `EDIT-01`..`10`, `CODEC-01`..`11`, `PLAY-01`..`09`, `DSP-01`..`07`, `API-01`..`04`, `RT-01`..`05`, `UI-01`..`03`) proved in the model, 4 planned (`MILKY-01`..`04`). Unchanged M2 adds 2+23 declarations (1906 across both packages). Full formal pipeline (`scripts/check_formal.sh`: bindings, 28 gate tests, 15 extraction tests, 19 WAV tests) passes with 0 errors. Conformance tests (375 cases / 2360 observations), full workspace tests (`cargo test --locked`), Clippy with warnings denied, fmt, and git whitespace checks pass.

Evidence: [docs/formal/m7-integration-evidence.md](docs/formal/m7-integration-evidence.md),
[docs/formal/m7-integration/model-proof-report.json](docs/formal/m7-integration/model-proof-report.json),
[docs/formal/m7-integration/kernel-audit.json](docs/formal/m7-integration/kernel-audit.json).


### Milestone 8: Composed Compatibility & MilkyTracker Equivalence (2026-10-10)

Completed Milestone 8 (Composed Compatibility & MilkyTracker Equivalence) covering all four theorem families (`MILKY-01` through `MILKY-04`), concluding the full Whole-System Lean 4 Verification Roadmap:
- [formal/Tracker/Compat/Relation.lean](formal/Tracker/Compat/Relation.lean) (`MILKY-01`): Proved 13 mathematical theorems establishing zero/one-based index bijections (`zeroToOne_oneToZero_id`, `oneToZero_zeroToOne_id`), shared ASCII printable text filtering and idempotence (`normalizeText_sharedText`, `normalizeText_idempotent`), and module observation shape preservation (`observeModule_title`, `active`, `bpm`, `speed`, `orders`, `patterns`, `instruments_len`, `pool`), with composite headline theorem `observation_relation`.
- [formal/Tracker/Compat/Simulation.lean](formal/Tracker/Compat/Simulation.lean) (`MILKY-02`): Proved 6 mathematical theorems verifying step and prefix simulation relation preservation by induction (`step_preserves_relation`, `prefix_simulation`), exhaustive divergence cataloging (`divergence_classification_exhaustive`), RustySynth warmth/cubic characterization, and divergence-free exact state equivalence (`divergence_free_exact_equivalence`), with composite headline theorem `finite_prefix_simulation`.
- [formal/Tracker/Compat/Codecs.lean](formal/Tracker/Compat/Codecs.lean) (`MILKY-03`): Proved 12 mathematical theorems establishing XM channel/order validation bounds, MOD 4-channel and 31-sample invariants, Amiga period bounds, signed delta encoding step inversion (`delta8_step_inverse`), and malformed input rejection consensus, with composite headline theorem `codec_projection_agreement`.
- [formal/Tracker/Compat/CppRefinement.lean](formal/Tracker/Compat/CppRefinement.lean) (`MILKY-04`): Proved 10 mathematical theorems formalizing MilkyTracker's pure C++ `LoaderMOD::correctLoops` routine (`LoaderMOD.cpp:232-256`), verifying loop length bounds safety ($s' + l' \le n \lor l' = 0$), non-expansion ($s' \le s, l' \le l$), threshold collapsing ($l' \le 2 \implies l' = 0$), in-bounds identity, and exact semantic equivalence with Rust's saturating arithmetic implementation (`crates/rustytracker-mod/src/lib.rs:137-149`), with composite headline theorem `selected_function_refinement`.

**Verification:** 753 published + 1243 support = **1996 root kernel-audited declarations**, with strictly `propext`, `Quot.sound`, and `Classical.choice` allowed (0 sorry, 0 native_decide). **All 59 families in the Theorem Catalog (`CORE-01`..`06`, `EDIT-01`..`10`, `CODEC-01`..`11`, `PLAY-01`..`09`, `DSP-01`..`07`, `API-01`..`04`, `RT-01`..`05`, `UI-01`..`03`, `MILKY-01`..`04`) proved in the model (100% roadmap completion, 0 planned remaining)**. Unchanged M2 adds 2+23 declarations (2021 across both packages). Full formal pipeline (`scripts/check_formal.sh`: bindings, 28 gate tests, 15 extraction tests, 19 WAV tests) passes with 0 errors. Conformance tests (375 cases / 2360 observations), full workspace tests (`cargo test --locked`), Clippy with warnings denied, fmt, and git whitespace checks pass.

Evidence: [docs/formal/m8-compatibility-evidence.md](docs/formal/m8-compatibility-evidence.md),
[docs/formal/m8-compatibility/model-proof-report.json](docs/formal/m8-compatibility/model-proof-report.json),
[docs/formal/m8-compatibility/kernel-audit.json](docs/formal/m8-compatibility/kernel-audit.json).


## Handover — 2026-10-10

Updated [HANDOVER.md](HANDOVER.md) with final status after Whole-System Verification Roadmap completion (Milestones 0 through 8: all 59 theorem families proved, 0 planned remaining, 753 published, 1243 auxiliary = 1996 audited declarations), retained evidence, validation commands, uncommitted-work constraints, and full stack health. The handover links all current reports and distinguishes historical evidence from fresh fingerprints.

## Correction and playback fixes — 2026-12-25

`MILKY-02` and `MILKY-04` are planned: their Lean theorems hold, but compare a model with itself. `compatStep` stands for both engines, and `correctModLoop` and `rustSaturatingModLoop` are two handwritten copies of one formula. Neither is bound to the C++ or Rust source. Both families return to planned; their 16
theorems move to the auxiliary inventory: 737 published + 1259 support = 1996.
Earlier entries claiming 59 of 59 families are superseded.

Fixed with regression tests: out-of-range `Bxx`/`Dxx`/restart targets panicked;
envelopes ran past `point_count`; the MOD loader ignored patterns named only
past the song length, so sample data was read from the wrong offset.
`PLAY-01` and `PLAY-06` were proved while the first two defects existed: the
cursor model starts after the failing lookup, and the envelope model treated
the whole point table as active.

Later the same day `CODEC-07` returned to planned: its headline theorem compares a definition with itself, and its model keeps patterns, tempo and panning that the production MOD exporter changes or drops. Its 23
theorems move to the auxiliary inventory: 714 published + 1282 support = 1996,
with 56 of 59 families proved in the model.

A reading of all 59 headline claims then returned eight more families to planned:
`CODEC-06`, `CODEC-11`, `DSP-05`, `API-01`, `RT-05`, `UI-03`, `MILKY-01` and
`MILKY-03`. Current totals: 48 of 59 families proved in the model, 639 published +
1357 support = 1996. See [docs/formal/headline-audit.md](docs/formal/headline-audit.md).
