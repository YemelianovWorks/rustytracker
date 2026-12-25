# M3 first structural editor leaf

This is the retained first-slice record. [The second structural leaf](m3-structure-evidence.md)
adds sample-pool/track proofs and expands the comparison gate to 178 scenarios.
The archived reports below keep the original 88-case source fingerprints.

This first M3 slice covers instrument insertion/deletion, attachment/default
construction and ReplaceModule history. The roadmap's full M3 exit is pending.
The Lean package is dependency free, pinned to 4.34.1 and `model_only`.
Production correspondence is finite comparison evidence from actual Rust APIs.

The model stores every allocated pattern cell, including hidden channels;
instruments retain complete records and samples retain full PCM and metadata.
Insertion shifts one-based nonzero references above the insertion position;
deletion clears only the removed number and shifts surviving numbers. Zero
stays zero and notes/effects stay unchanged. Identity statements compare entire
instrument records at resolved pool positions, rather than comparing names.
They do not assert preservation of runtime playback instrument memory.

Successful creation validates pool/index/default-sample bounds and rejects any
increment of reference 255. Omitted default chooses sample zero when the pool
is nonempty; otherwise all slots/maps remain absent. A newly created instrument
has 16 slots with exactly slot zero occupied and 96 notes mapped to its sample.
This differs from the original core constructor's 16 occupied default slots.
Attachment replaces only the selected slot; mapped notes following its former
sample follow the new one. Slot zero additionally initializes absent note-map
entries even when its former sample was present. Other entries/slots survive.

The snapshot model only describes ReplaceModule commands, newest first with
capacity 64. Errors preserve the complete model state, including both history
branches. Successful commit truncates redo, evicts oldest past snapshots, and
undo followed by redo restores the exact committed module and history state.
PCM is a value in the model; native Arc storage is compared by its entire payload.
No claim is made about arbitrary callbacks, allocation/panic behavior or failed
undo of other command variants. Production fixtures use rectangular Pattern::new
storage, 16 slots, 96 notes and valid u8 fields, including dangling references.
No full StorageValid-preservation theorem is claimed in this leaf.

Run from the repository root:

```sh
./scripts/check_formal.sh
python3 scripts/check_edit_conformance.py
python3 scripts/tests/test_edit_semantics.py
cargo test --locked -p rustytracker-edit
```

The comparison gate uses a fixed seed, validated budgets, source fingerprints
before/after execution and separate compiler observations. It compares every
header, order, allocated cell, effect, instrument field/slot/note map, sample
field and full PCM value after each operation. History is observed through
undo/redo availability and action sequences; private native stack internals are
not read. This cannot promote a model proof to rust_extracted.

Pending M3: global sample-pool insert/delete and waveform transforms; track
insert/delete with spare/exact/mixed capacities; local/range/order/pattern edits;
all non-ReplaceModule inverse proofs; broader successful-state invariants;
and pinned C++ editor correspondence. Track partial-commit/last-index mutations
remain pending with that track leaf. The independent M2 WAV extraction binding
is unchanged by this work.

## Recorded results — 2026-10-10

- 35 new published editor proofs; the dependency-free root now has 89 published
  and 209 generated support declarations, 298 audited total. Only the three
  allowed standard axioms occur. M2 independently retains 2+23; combined 323.
- 88 scenarios, 575 production operations and 663 complete observations agree.
  This includes 58 creates, 39 deletes, 139 attachments, 166 undos and 173 redos.
  All four declared error classes have actual witnesses: instrument, sample,
  slot and reference overflow. The run uses Rust 1.88.0 on aarch64-apple-darwin
  and Lean 4.34.1; seed 1381256499.
- Five semantic mutations are rejected: actual Rust stale instrument numbers,
  all-default-slot population and partial commit before overflow; analogous
  stale-number and all-default-slot Lean changes fail proof compilation.
  All mutations run in temporary copies and production sources are unchanged.
- Eleven comparison/admission tests reject field loss, hidden-cell loss, PCM
  loss (even if both adapters omit it), wrong IDs/counts/result types and budgets.
  The field-loss test exercises eleven separate meaningful field mutations.
- The 23 existing Rust editor tests pass. The full baseline audit driver passes
  28 proof-gate, 15 extraction-inventory and 19 WAV audit/binding tests. The
  existing M1 Lean/Rust adapter still agrees on 305 cases and detects its 11
  mutations; that repeat ran without a C++ reference, so its prior three-way
  MilkyTracker evidence was not refreshed in this slice.
- Formatting, new Rust adapter Clippy with warnings denied, Python compilation,
  workflow actionlint and whitespace checks pass. The new CI editor job is
  configured; remote Linux CI was not executed locally.

Retained [native report](m3/native-conformance-report.json) fingerprints all
model/adapter/checker/production inputs and the complete
[cases](m3/cases.json), [Lean traces](m3/lean-traces.json.gz) and
[Rust traces](m3/rust-traces.json.gz). Both trace files are deterministic gzip
JSON; decompress them to inspect all data, without relying on hashes as semantic
identity. The [fresh proof report](m3/model-proof-report.json),
[kernel inventory](m3/kernel-audit.json) and
[actual mutation diagnostics](m3/semantic-mutations.json) retain the verification
results. No model theorem is promoted to a universal Rust or C++ binding.
