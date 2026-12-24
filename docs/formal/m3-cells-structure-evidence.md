# M3 cells, selections, orders and patterns — 2026-10-10

Historical third slice: see [current row-shift evidence](m3-rows-evidence.md) for the expanded gate.

This extends the historical [pool/track leaf](m3-structure-evidence.md).
CellProofs and StructureProofs publish model-only declarations. Actual production
ModuleEditor correspondence is finite conformance, recorded separately. No Rust
or C++ extraction is asserted. Full M3 remains open.

Local operations validate pattern, allocated channel, row and finally effect
slot, in that order. Active-channel count does not restrict cell access. The
admitted storage is rectangular with two effect slots and canonical Empty,
Key(1..96), Off notes. Mathematical helper proofs support arbitrary lengths;
production observation fixtures use bounded machine values. Raw invalid Key
variants, damaged private storage and allocation/panic behavior are excluded.

Selections use inclusive bounds, skip out-of-storage coordinates, and may be
inverted or empty. Accepted no-ops still create history entries. Transpose changes
only keys and saturates to 1..96 after signed widening; Empty and Off survive.
Inverse transpose is proved only when the first operation does not clip.
Remapping includes the instrument-memory sentinel zero. Clear flags act
independently and effect clearing preserves slot count. Frame proofs preserve
cells outside the selected region, non-target effect slots and unrelated fields.
The runner admits at most 131072 coordinate visits per selection operation.

Order duplication inserts after the selected index, up to 255 entries. Deleting
the sole order resets it to [0]. Moves remove then insert at the final index.
set_order_pattern intentionally accepts a dangling u8 target; proofs do not
assert that this API alone preserves all target-validity invariants.
Pattern creation appends exact active-channel storage, defaults to 64 rows,
rejects zero rows, and respects 256 patterns. Deletion retains at least one
pattern, redirects removed targets to zero and shifts higher targets; surviving
targets retain complete pattern identity. Pre-existing dangling targets remain
outside target-validity guarantees and are nevertheless observed in fixtures.

The reused history is an observable before/after snapshot abstraction. Native
conformance exercises SetNote, SetInstrument, SetEffect, ClearCell, selection
commands, order commands and ReplaceModule, including mixed histories. This
establishes finite extensional agreement, not a universal proof of production
EditCommand representations or inverses. Arbitrary external module_mut changes
between commands are outside the abstraction. Row insertion/deletion, sample
waveform/loop relocation, broader storage invariants and remaining command
representation proofs remain pending.

## Validation and retained evidence

The fresh root kernel audit passes with **196 published model-only proofs + 318
support declarations = 514 audited declarations**; only propext, Quot.sound and
Classical.choice occur. This leaf adds 37 cell/selection and 22 structure proofs,
for 59 new published declarations and 142 editor declarations in total. M2's
unchanged separate 2+23 declarations bring the cross-package total to 539.

The fixed-seed native gate passes **301 cases / 1594 operations / 1895 complete
observations**, including the prior 178 cases. Both adapters preserve full module
fields, every allocated cell/effect, all PCM frames, advertised sample lengths
and undo/redo availability. Results include accepted and rejected witnesses for
all declared operation/failure classes. Pattern fixtures include 256 patterns,
order fixtures reach 255 entries, and new-pattern default rows are 64. The native
profile is local Rust 1.88.0 / aarch64-apple-darwin and Lean 4.34.1.

**21 actual semantic mutations are rejected** in disposable source copies:
12 Rust mutations produce full observation mismatches and 9 Lean mutations fail
kernel proof compilation. New witnesses detect clipping to 95, excluding the
inclusive endpoint, clearing effects under the wrong flag, retaining a nonzero
singleton order and redirecting a removed pattern to one. Original source hashes
remain unchanged throughout mutation runs. Sixteen adapter/admission tests and
all 23 existing Rust editor tests pass. Baseline proof/extraction/WAV checks pass
28/15/19 tests; Rustfmt, adapter Clippy with denied warnings and whitespace checks
pass. The existing editor CI job covers the expanded gates; remote Linux CI has
not been executed in this local run. Production application sources, dependency
locks and M2 extraction/proof inputs are unchanged.

Retained evidence:
[proof report](m3-cells-structure/model-proof-report.json),
[kernel inventory](m3-cells-structure/kernel-audit.json),
[native comparison report](m3-cells-structure/native-conformance-report.json),
[mutation diagnostics](m3-cells-structure/semantic-mutations.json),
[cases](m3-cells-structure/cases.json), and gzip-compressed full
[Lean](m3-cells-structure/lean-traces.json.gz) /
[Rust](m3-cells-structure/rust-traces.json.gz) traces. Source fingerprints and
trace digests are recorded in the reports. Run the same five commands listed in
the historical pool/track evidence to regenerate the current gates.
