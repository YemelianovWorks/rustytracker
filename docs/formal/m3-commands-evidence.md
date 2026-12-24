# M3 command representation, history stacks & storage invariants — 2026-10-10

This extends the historical [docs/formal/m3-samples-evidence.md](docs/formal/m3-samples-evidence.md).
The declarations in [formal/Tracker/Edit/CommandProofs.lean](formal/Tracker/Edit/CommandProofs.lean) remain
`model_only`; production correspondence is separately recorded finite conformance.
No extracted Rust or C++ edit command is asserted.

## Command representations and history stacks

The algebraic command model [formal/Tracker/Edit/Commands.lean](formal/Tracker/Edit/Commands.lean) formalizes
the discrete edit commands supported by `ModuleEditor`:
- Cell edits: `setNote`, `setInstrument`, `setEffect`, `clearCell`
- Order edits: `setOrder`, `moveOrder`
- Row shifts: `insertRow`, `deleteRow`
- Snapshots: `replaceModule`
- Compound atomic operations: `editInstrumentAndSample`

Every atomic command admits an exact algebraic inversion `EditCommand.invert`.
Theorem `invert_involutive` proves that inversion is an exact mathematical involution:
`cmd.invert.invert = cmd` for every command in the type domain.

The relationship between forward execution, inversion, and undo is proved via explicit equivalence
theorems (`set_note_undo_invert`, `set_instrument_undo_invert`, `set_effect_undo_invert`,
`clear_cell_undo_invert`, `set_order_undo_invert`, `move_order_undo_invert`,
`replace_module_undo_invert`, and `edit_instrument_and_sample_undo_invert`), demonstrating that
applying the inverse command in the forward direction is extensionally identical to applying undo.

The command history stack `CommandHistory` models undo and redo stacks with a maximum retained
capacity of 64 entries. Operations preserve key stack invariants:
- `history_push_limit`: The undo stack never exceeds the bounded capacity of 64 entries.
- `history_push_clears_redo`: Pushing a new command invalidates and clears the redo stack.
- `history_push_can_undo`: Pushing a command guarantees that undo is available.
- `history_empty_undo` / `history_empty_redo`: Empty history stacks safely reject undo and redo.
- `history_undo_step` / `history_redo_step`: History transitions correctly move commands between stacks.
- `history_undo_redo_roundtrip`: Performing an undo immediately followed by a redo restores the original history stack state.

## Global module storage invariants

The global storage invariant `ModuleStorageInvariant` captures structural validity across all module fields:
1. `InBoundsCellInstruments`: Every referenced instrument index in every pattern cell is within the instrument pool bound (`< m.instruments.length`).
2. `InBoundsSampleSlots`: Every instrument's sample slot table references only existing sample pool indices (`< m.samples.length`).
3. `InBoundsNoteMap`: Every instrument note map entry references only valid sample slot indices (`< 16`).
4. `InBoundsOrders`: Every order entry references a valid pattern index (`< m.patterns.length`).
5. `ValidPatternDimensions`: Every pattern satisfies the rectangular dimension consistency (`cells.length = rows * allocated`).

The canonical empty module `emptyModule` is proved to satisfy all component invariants:
`empty_module_inbounds_cell_instruments`, `empty_module_inbounds_sample_slots`,
`empty_module_inbounds_note_map`, `empty_module_inbounds_orders`, `empty_module_pattern_dimensions`,
and the unified `empty_module_storage_invariant`.

Furthermore, sample transformations (setting loop parameters, cropping waveforms, and reversing samples)
are proved to preserve the global module storage invariant and all constituent sub-invariants:
`set_sample_loop_preserves_storage_invariant`, `reverse_sample_preserves_storage_invariant`,
and `crop_sample_preserves_storage_invariant`.

## Validation and retained evidence

The fresh kernel gate passes **299 published model-only declarations + 467 support declarations = 766 root-audited declarations**,
with only `propext`, `Quot.sound`, and `Classical.choice` allowed. The new leaf publishes 43 command and storage invariant
proofs; there are now 245 editor declarations. Unchanged M2 adds 2+23 separately audited declarations, giving 703 across both packages.

The native gate passes **375 scenarios / 2360 complete observations**, retaining all previous scenarios.
It exercises real `ModuleEditor` methods, including native undo/redo, and observes complete PCM frames, lengths,
loop points, instruments, orders, and pattern cells.

**37 actual semantic mutations are rejected**, comprising 21 Rust observation mismatches and 16 Lean kernel compilation failures.
Original source fingerprints remain unchanged throughout the disposable mutation runs.

Retained evidence:
[docs/formal/m3-commands/model-proof-report.json](docs/formal/m3-commands/model-proof-report.json),
[docs/formal/m3-commands/kernel-audit.json](docs/formal/m3-commands/kernel-audit.json),
[docs/formal/m3-commands/native-conformance-report.json](docs/formal/m3-commands/native-conformance-report.json),
[docs/formal/m3-commands/semantic-mutations.json](docs/formal/m3-commands/semantic-mutations.json),
[docs/formal/m3-commands/cases.json](docs/formal/m3-commands/cases.json), and full gzip-compressed
[docs/formal/m3-commands/lean-traces.json.gz](docs/formal/m3-commands/lean-traces.json.gz) /
[docs/formal/m3-commands/rust-traces.json.gz](docs/formal/m3-commands/rust-traces.json.gz) traces.
