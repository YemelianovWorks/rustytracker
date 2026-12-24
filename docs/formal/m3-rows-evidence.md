# M3 row shifts and lost-row undo — 2026-10-10

This extends the historical [cell/range/order/pattern leaf](m3-cells-structure-evidence.md).
The declarations in [RowProofs](../../formal/Tracker/Edit/RowProofs.lean) remain
`model_only`; production correspondence is separately recorded finite conformance.
No extracted Rust or C++ row command is asserted.

Insertion retains the pattern dimensions, clears the selected row and shifts
later rows down, dropping the original final row. Deletion shifts later rows up
and clears the final row. Every allocated column participates, including hidden
columns. Blank cells use the pattern's actual effect-slot count. Coordinate
proofs preserve complete surviving Cell values, with their notes, instruments
and every effect, and leave preceding rows unchanged.

Undo is modeled separately from an opposite edit. captureRow stores only one
allocated row: the final row for insert, or the selected row for delete. The
published roundtrip proofs establish exact Pattern equality from rectangular
storage and a valid row index, including every cell and all shape fields.
No effect-slot count of two is assumed by these mathematical row proofs. An
additional theorem proves delete-after-insert cannot restore a nonblank discarded
tail. The operations are lossy without the saved row payload.

Production admission validates pattern before row, rejects index >= rows, and
keeps the module/history unchanged on these errors. Accepted shifts retain the
height, including single-row patterns. Native tests cover 1/2/4/64 rows, allocated
widths 1/2/32, first/middle/final/out-of-range rows, hidden columns, 1/2/4 effect
slots, repeated operations, undo/redo and mixed command histories. Variable-slot
fixtures are restricted to row operations/history; other editor leaves keep
their existing two-slot profile. The runner separately bounds initial cells and
independently checks shape evolution, preventing two adapters from agreeing after
silently truncating effect slots or hidden storage.

The saved-row model reflects command data dependencies but is not a mechanized
translation of Rust EditCommand or its in-place loops. Native history is still
observed through full module states and undo/redo availability. External module_mut
interference, malformed private storage, arbitrary allocation/panic behavior,
full command-representation proofs, waveform/loop transforms and wider storage
invariants remain pending. Full M3 remains open.

## Validation and retained evidence

The fresh kernel gate passes **220 published model-only declarations + 345
support declarations = 565 root-audited declarations**, with only propext,
Quot.sound and Classical.choice allowed. The new leaf publishes 24 row proofs;
there are now 166 editor declarations. Unchanged M2 adds 2+23 separately audited
declarations, giving 590 across both packages. No binding is promoted by this
finite comparison.

The native gate passes **357 scenarios / 1922 operations / 2279 complete
observations**, retaining the previous 301 cases and adding 56 row scenarios.
It calls real ModuleEditor methods, including native row undo/redo, and compares
all allocated cells/effects, asset fields and PCM frames, advertised lengths,
orders/header and history availability. Both insert/delete have accepted and
invalid-pattern/invalid-row witnesses. The new independent shape/history
inventory checks rows, allocation and slot counts against fixtures and allowed
shape transitions; two adapters truncating a four-slot row to two are rejected.

**31 actual semantic mutations are rejected**, comprising 18 Rust observation
mismatches and 13 Lean kernel compilation failures. Six new Rust mutations cover
corrupting forward iteration, omitted hidden columns, hardcoded blank slot count
and column aliasing in both saved-row undo paths. Four new Lean mutations cover
blank slots, both shift mappings and capture of the wrong row. A separate native
delete-first witness uses nonblank distinct columns, so a saved-column alias
cannot hide behind a freshly inserted blank row. Original source fingerprints
remain unchanged throughout the disposable mutation runs.

Nineteen comparison/admission tests, all 23 existing Rust editor tests and the
28/15/19 baseline proof/extraction/WAV tests pass. Rustfmt, adapter Clippy with
warnings denied, Python compilation and whitespace checks pass. Local native
execution uses Rust 1.88.0 / aarch64-apple-darwin and Lean 4.34.1. Application
production sources, Cargo manifests/locks and M2 proof/extraction inputs remain
unchanged. Existing editor CI runs the expanded gates; remote Linux CI is not
claimed as executed locally.

Retained evidence:
[proof report](m3-rows/model-proof-report.json),
[kernel inventory](m3-rows/kernel-audit.json),
[native comparison report](m3-rows/native-conformance-report.json),
[mutation diagnostics](m3-rows/semantic-mutations.json),
[cases](m3-rows/cases.json), and full gzip-compressed
[Lean](m3-rows/lean-traces.json.gz) /
[Rust](m3-rows/rust-traces.json.gz) traces. Reports include source fingerprints
and trace digests. Regenerate with the five validation commands documented in
the historical pool/track evidence. Next: sample waveform and loop transforms;
full M3 stays open.
