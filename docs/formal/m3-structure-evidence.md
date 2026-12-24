# M3 sample-pool and track editor leaf — 2026-10-10

Historical second slice: see [current cell/range/order/pattern evidence](m3-cells-structure-evidence.md) for the expanded gate.

This extends the [first M3 leaf](m3-evidence.md) with sample-pool insertion/deletion
and track insertion/deletion. The actual declarations are in
[PoolProofs](../../formal/Tracker/Edit/PoolProofs.lean) and
[TrackProofs](../../formal/Tracker/Edit/TrackProofs.lean). All remain `model_only`;
production correspondence is separately recorded finite conformance.

## Sample pool contract

Global sample positions are zero based. `none` means absent; `some 0` means the
first sample. Insertion shifts positions at/above the insertion index in both
instrument slots and note maps. Deletion clears references to the removed entry
and shifts higher positions. Proofs compare the complete surviving Sample value,
including identity, metadata and PCM, and preserve absent entries, list lengths,
instrument metadata and note/slot coherence. Validation errors leave the modeled
module and both history branches unchanged through the shared applyResult rule.

New sample normalization fills only a zero advertised length from PCM frames.
A nonzero length is retained even when different from the PCM frame count. The
native comparison therefore observes advertised `length`, production
`SampleData.frame_count()`, and every PCM value separately. An empty name remains
empty because SampleName::default is empty. Named empty samples are observable.

The arithmetic model uses Nat. Machine correspondence requires positions whose
increments fit usize; a generic bound theorem states that requirement explicitly.
Native fixtures include dangling references through 65535, within both 32-bit
and 64-bit usize. No all-usize extraction, allocation, overflow-panic or arbitrary
callback atomicity proof is asserted. This leaf describes structural pool edits;
waveform transformations and loop relocation remain later M3 obligations.

## Track contract

For active counts 1–32 and the rectangular two-effect-slot profile, exact-capacity
insertion grows storage by one column, while spare-capacity insertion keeps the
allocation. It shifts surviving active columns and leaves the inserted column
empty. All later hidden columns survive. Every row's first spare column must be
fully default; any note, reference or effect makes it occupied and rejects the
entire module operation. Different patterns may use exact/spare allocations.
An underallocated pattern rejects with channel error; counts/index validation
precedes pattern iteration. Successful insertion returns the requested index.

Deletion preserves surviving active columns and later hidden data. Exact storage
shrinks; spare storage keeps its width and clears the final previously active
column. The minimum active count is one. Theorems prove row-major coordinate
lookups and whole Cell equality, so notes, instruments and all modeled effects
are preserved together. Shape proofs establish exact cells = rows × allocation.
Rejected transitions preserve the full snapshot state. ReplaceModule undo/redo
proofs from the first leaf apply to these operations too.

The Lean generator is a declarative mathematical transition, not extracted Rust
loops. Actual finite comparisons call ModuleEditor directly, including late-row
and late-pattern failures after earlier work. Arbitrary effect-slot counts,
nonrectangular private storage, machine allocation/panic behavior and C++ editor
semantics are outside this leaf. These are explicit scope limits, not universal
Rust refinements.

Run from the repository root:

```sh
./scripts/check_formal.sh
python3 scripts/check_edit_conformance.py
python3 scripts/tests/test_edit_conformance.py
python3 scripts/tests/test_edit_semantics.py
cargo test --locked -p rustytracker-edit
```

The editor CI job already runs these gates. Remote Linux CI results are separate
from local macOS evidence. The wider M3 exit still requires cell/range edits,
order/pattern operations, sample transforms/loops and other EditCommand inverses.

## Recorded results

- **48 new published model proofs:** 20 for sample-pool references/normalization
  and 28 for tracks. The dependency-free root now has 137 published and 261
  generated support declarations, **398 kernel-audited declarations**. Only
  `propext`, `Quot.sound`, and `Classical.choice` occur in their axiom closures.
  M2 independently remains 2+23; combined totals are 139 published + 284 support
  = 423 audited declarations. Fourteen families have explicitly scoped model
  leaves, 45 remain planned; this does not close every broader family contract.
- **178 scenarios / 1022 operations / 1200 complete observations agree.** The
  previous 88 scenarios remain, with 90 new sample/track scenarios. The added
  scenarios include absent/zero/dangling positions, named empty samples, explicit
  lengths, pool edits across undo/redo, track boundary indexes at 1/2/8/31/32
  active counts, exact/spare/mixed allocations, occupied late rows, late
  underallocated/occupied patterns and rejection preserving redo.
- **Twelve actual semantic mutations are rejected:** seven compiled Rust changes
  give full observation mismatches and five Lean model changes fail their kernel
  proof compilation. Seven new mutations cover sample insertion/deletion note
  maps, track last-index return, track partial commit, and Lean sample-note-map,
  last-index and later-hidden-column behavior. All run in temporary copies; the
  original application sources remain unchanged.
- Thirteen comparison/admission tests pass, including both adapters dropping PCM
  values while retaining frame count, or omitting complete fields/cells. The
  explicit-length fixture confirms native length 5 with 4 physical PCM frames.
- All 23 existing Rust editor tests pass. The baseline driver passes its 28
  proof-gate, 15 extraction-inventory and 19 WAV binding/audit tests. Rust adapter
  Clippy with warnings denied, rustfmt, Python compilation, actionlint and
  whitespace checks pass. No remote Linux CI result is claimed.

The run uses Rust 1.88.0 on aarch64-apple-darwin and Lean 4.34.1, seed 1381256499.
The [native report](m3-structure/native-conformance-report.json) fingerprints
current model/adapter/production/checker inputs and the retained
[cases](m3-structure/cases.json), [Lean traces](m3-structure/lean-traces.json.gz)
and [Rust traces](m3-structure/rust-traces.json.gz). Trace files are deterministic
gzip JSON; decompress them for full payload inspection. The
[proof report](m3-structure/model-proof-report.json),
[kernel inventory](m3-structure/kernel-audit.json) and
[real mutation diagnostics](m3-structure/semantic-mutations.json) record actual
results. The first-leaf archived evidence remains unchanged as a historical
source snapshot. M2's extraction source/binding fingerprints are unchanged.

**Next:** EDIT-09/10 cell/range and order/pattern operations, then sample waveform
transforms/loop relocation and the remaining command inverses. M3's full exit
and MilkyTracker editor binding remain open.
