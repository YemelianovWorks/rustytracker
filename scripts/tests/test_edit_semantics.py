#!/usr/bin/env python3
"""Compile real editor/model mutations in disposable copies and retain failures."""
import json
from pathlib import Path
import shutil
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import check_edit_conformance as edit
from check_formal_bindings import GateError, require, run


def replace(source, old, new):
    require(source.count(old) == 1, f"mutation target not unique: {old}")
    return source.replace(old, new, 1)


def main():
    report_path = ROOT / "formal/.lake/edit-semantic-mutations.json"
    report_path.unlink(missing_ok=True)
    inputs = edit.source_inputs(ROOT)
    cases = edit.dataset()
    results = []
    with tempfile.TemporaryDirectory(prefix="tracker-edit-mutations-") as temporary:
        root = Path(temporary)
        for relative in ["crates", "formal"]:
            shutil.copytree(ROOT / relative, root / relative,
                            ignore=shutil.ignore_patterns(".lake", "extraction", "__pycache__"))
        for relative in ["Cargo.toml", "Cargo.lock"]:
            shutil.copyfile(ROOT / relative, root / relative)
        if (ROOT / ".cargo").exists(): shutil.copytree(ROOT / ".cargo", root / ".cargo")
        for p in ROOT.glob("rust-toolchain*"): shutil.copyfile(p, root / p.name)
        run(["lake", "build", "Tracker"], root / "formal", 240)
        run(["cargo", "build", "--locked", "-p", "rustytracker-cli", "--example", "formal_edit_observer"], root, 240)
        work = root / "formal/.lake/mutation-inputs"
        work.mkdir(parents=True)
        selected = [next(c for c in cases if c["id"] == name) for name in
                    ["insert-3-0", "default-2-None", "overflow-after-valid-remaps", "attach-0-0-1",
                     "pool-insert-2-0-False", "pool-delete-2-0", "track-exact-2-0", "track-occupied-late-pattern",
                     "range-transpose-96-127", "range-transpose-49-1", "range-clear-flags-4",
                     "order-singleton-delete", "pattern-delete-3-1",
                     "row-4-32-0", "row-slots-1-0", "row-delete-payload-columns",
                     "sample-loop-disable", "sample-crop-exact", "sample-reverse-involution"]]
        expected, baseline = edit.observe(root, selected, work)
        require(not edit.differences(expected, baseline), "mutation baseline differs")
        production = root / "crates/rustytracker-edit/src/lib.rs"
        original = production.read_text()
        start = original.index("    pub fn create_instrument(")
        end = original.index("    pub fn delete_instrument(", start)
        create = original[start:end]
        mutations = [
            ("Rust insertion retains stale numbers", "insert-3-0", replace(create,
                "if cell.instrument != 0 && usize::from(cell.instrument) > index {",
                "if false && cell.instrument != 0 && usize::from(cell.instrument) > index {")),
            ("Rust new instrument populates every default slot", "default-2-None", replace(create,
                "instrument.sample_slots[0] = Some(sample_index);",
                "instrument.sample_slots.fill(Some(sample_index));")),
            ("Rust overflow partially commits remapped pattern cells", "overflow-after-valid-remaps",
                replace(replace(create, "for pattern in &mut updated.patterns {",
                    "for pattern in &mut self.module.patterns {"),
                    "updated.instruments.insert(index, instrument);",
                    "updated.patterns = self.module.patterns.clone();\n        updated.instruments.insert(index, instrument);")),
        ]
        for label, witness, changed in mutations:
            production.write_text(original[:start] + changed + original[end:])
            index = [c["id"] for c in selected].index(witness)
            input_path = work / "cases.json"
            output = json.loads(run(["cargo", "run", "--quiet", "--locked", "-p", "rustytracker-cli",
                                     "--example", "formal_edit_observer", "--", str(input_path)], root, 120))
            diffs = edit.differences(expected[index], output[index], limit=4)
            require(diffs, f"undetected production mutation: {label}")
            results.append({"mutation": label, "witness": witness, "result": "complete observation mismatch",
                            "differences": diffs})
        production.write_text(original)
        structural_mutations = []
        start_sample = original.index("    pub fn create_sample(")
        end_sample = original.index("    pub fn delete_sample(", start_sample)
        create_sample = original[start_sample:end_sample]
        structural_mutations.append(("Rust sample insertion leaves stale note-map positions", "pool-insert-2-0-False",
            original[:start_sample] + replace(create_sample,
                "for slot in &mut instrument.note_sample_map {",
                "for slot in &mut Vec::<Option<usize>>::new() {") + original[end_sample:]))
        end_delete_sample = original.index("    pub fn rename_sample(", end_sample)
        delete_sample = original[end_sample:end_delete_sample]
        notes_start = delete_sample.index("for slot in &mut instrument.note_sample_map {")
        structural_mutations.append(("Rust sample deletion retains removed note-map positions", "pool-delete-2-0",
            original[:end_sample] + delete_sample[:notes_start] +
            replace(delete_sample[notes_start:], "                        None", "                        Some(slot_index)") + original[end_delete_sample:]))
        start_track = original.index("    pub fn insert_track(")
        end_track = original.index("    pub fn delete_track(", start_track)
        insert_track = original[start_track:end_track]
        structural_mutations.append(("Rust track insertion returns last index", "track-exact-2-0",
            original[:start_track] + replace(insert_track, "Ok(usize::from(index))",
                "Ok(usize::from(self.module.header.channel_count - 1))") + original[end_track:]))
        structural_mutations.append(("Rust track insertion partially commits before later pattern failure", "track-occupied-late-pattern",
            original[:start_track] + replace(replace(insert_track,
                "for pattern in &mut updated.patterns {", "for pattern in &mut self.module.patterns {"),
                "updated.header.channel_count += 1;",
                "updated.patterns = self.module.patterns.clone();\n        updated.header.channel_count += 1;") + original[end_track:]))
        for method, next_method, old, new, label, witness in [
            ("transpose_raw_note", None, "val = MAX_XM_NOTES as i16;", "val = MAX_XM_NOTES as i16 - 1;",
             "Rust transpose clips to 95", "range-transpose-96-127"),
            ("transpose_selection", "remap_instrument_selection", "..=selection.end_channel", "..selection.end_channel",
             "Rust transpose excludes inclusive final channel", "range-transpose-49-1"),
            ("clear_selection", "insert_row", "if clear_effects {", "if clear_instruments {",
             "Rust effect clearing follows wrong flag", "range-clear-flags-4"),
            ("delete_order", "set_order_pattern", "self.module.orders[0] = 0;", "self.module.orders[0] = 1;",
             "Rust singleton order retains nonzero target", "order-singleton-delete"),
            ("delete_pattern", "create_instrument", "*order = 0;", "*order = 1;",
             "Rust deleted pattern retargets to one", "pattern-delete-3-1"),
        ]:
            start_method = original.index("fn " + method + "(")
            end_method = original.index("fn " + next_method + "(", start_method) if next_method else len(original)
            body = original[start_method:end_method]
            require(old in body, "new mutation target absent")
            structural_mutations.append((label, witness,
                original[:start_method] + body.replace(old, new) + original[end_method:]))
        for method, next_method, old, new, label, witness in [
            ("insert_row", "delete_row", "for row in (row_idx + 1..rows).rev() {", "for row in row_idx + 1..rows {",
             "Rust insertion shifts in corrupting ascending order", "row-4-32-0"),
            ("delete_row", None, "for row in row_idx..rows - 1 {", "for row in (row_idx..rows - 1).rev() {",
             "Rust deletion shifts in corrupting descending order", "row-4-32-0"),
            ("insert_row", "delete_row", "for ch in 0..chs {\n                let cell_above", "for ch in 0..self.module.header.channel_count {\n                let cell_above",
             "Rust insertion shift omits hidden allocated columns", "row-4-32-0"),
            ("insert_row", "delete_row", "usize::from(slots)", "usize::from(DEFAULT_EFFECT_SLOTS)",
             "Rust insertion hardcodes default effect-slot count", "row-slots-1-0"),
        ]:
            start_method = original.index("    pub fn " + method + "(")
            end_method = original.index("    pub fn " + next_method + "(", start_method) if next_method else len(original)
            body = original[start_method:end_method]
            structural_mutations.append((label, witness,
                original[:start_method] + replace(body, old, new) + original[end_method:]))
        for method, next_method, old, new, label, witness in [
            ("set_sample_loop", "crop_sample",
             "sample.loop_start = 0;\n            sample.loop_length = 0;",
             "sample.loop_start = 1;\n            sample.loop_length = 1;",
             "Rust disabled loop retains nonzero points", "sample-loop-disable"),
            ("crop_sample", "reverse_sample",
             "sample.loop_start = (loop_start - start) as u32;",
             "sample.loop_start = loop_start as u32;",
             "Rust crop fails to relocate loop start", "sample-crop-exact"),
            ("reverse_sample", "set_note",
             "sample.loop_start = (frame_count - loop_end) as u32;",
             "sample.loop_start = (frame_count - loop_start) as u32;",
             "Rust reverse relocates without loop length", "sample-reverse-involution"),
        ]:
            start_method = original.index("    pub fn " + method + "(")
            end_method = original.index("    pub fn " + next_method + "(", start_method) if next_method else len(original)
            body = original[start_method:end_method]
            structural_mutations.append((label, witness,
                original[:start_method] + replace(body, old, new) + original[end_method:]))
        undo_start = original.index("    pub fn undo(&self, module:")
        undo_end = original.index("    pub fn redo(&self, module:", undo_start)
        undo_body = original[undo_start:undo_end]
        for payload, label in [("discarded_row_cells", "Rust insert undo aliases saved columns"),
                               ("deleted_row_cells", "Rust delete undo aliases saved columns")]:
            structural_mutations.append((label, "row-4-32-0" if payload == "discarded_row_cells" else "row-delete-payload-columns",
                original[:undo_start] + replace(undo_body, payload + "[ch as usize].clone()",
                    payload + "[0].clone()") + original[undo_end:]))
        for label, witness, changed in structural_mutations:
            production.write_text(changed)
            index = [c["id"] for c in selected].index(witness)
            output = json.loads(run(["cargo", "run", "--quiet", "--locked", "-p", "rustytracker-cli",
                                     "--example", "formal_edit_observer", "--", str(work / "cases.json")], root, 120))
            diffs = edit.differences(expected[index], output[index], limit=4)
            require(diffs, f"undetected production mutation: {label}")
            results.append({"mutation": label, "witness": witness, "result": "complete observation mismatch", "differences": diffs})
        production.write_text(original)
        model = root / "formal/Tracker/Edit/Model.lean"
        model_original = model.read_text()
        model_mutations = [
            ("Lean insertion retains stale numbers", replace(model_original,
                "if number > index then number + 1 else number", "if number > index then number else number")),
            ("Lean new instrument populates every default slot", replace(model_original,
                "slots := sample :: List.replicate 15 none", "slots := List.replicate 16 sample")),
        ]
        for label, changed in model_mutations:
            model.write_text(changed)
            try:
                run(["lake", "build", "Tracker"], root / "formal", 240)
            except GateError as error:
                diagnostic = str(error).replace(temporary, "$MUTATION")
                require("Tracker/Edit/Proofs.lean:" in diagnostic and
                        any(s in diagnostic for s in ["unsolved goals", "Type mismatch", "Tactic", "failed"]),
                        "model mutation failed for unrelated infrastructure")
                results.append({"mutation": label, "result": "kernel proof compilation rejected", "diagnostic": diagnostic})
            else:
                raise GateError(f"mutated model unexpectedly satisfied published contracts: {label}")
        model.write_text(model_original)
        for relative, old, new, label, proof_file in [
            ("Pool.lean", "noteMap := i.noteMap.map f", "noteMap := i.noteMap",
             "Lean sample remapping leaves stale note maps", "PoolProofs.lean"),
            ("Tracks.lean", "return ({ m with active := m.active + 1, patterns }, index)",
             "return ({ m with active := m.active + 1, patterns }, m.active)",
             "Lean track insertion returns last index", "TrackProofs.lean"),
            ("Tracks.lean", "index < column ∧ column ≤ active", "index < column",
             "Lean track insertion shifts later hidden data", "TrackProofs.lean"),
            ("Cells.lean", "min 96 (max 1", "min 95 (max 1",
             "Lean transpose clips to 95", "CellProofs.lean"),
            ("Cells.lean", "column ≤ s.endChannel", "column < s.endChannel",
             "Lean selection excludes inclusive end", "CellProofs.lean"),
            ("Structure.lean", "if target = index then 0", "if target = index then 1",
             "Lean deleted pattern retargets to one", "StructureProofs.lean"),
            ("Structure.lean", "if m.orders.length = 1 then [0]", "if m.orders.length = 1 then [1]",
             "Lean singleton order keeps nonzero target", "StructureProofs.lean"),
            ("Rows.lean", "List.replicate p.effectSlots (0, 0)", "List.replicate 2 (0, 0)",
             "Lean row blank hardcodes two slots", "RowProofs.lean"),
            ("Rows.lean", "if row = index then rowBlank p\n  else rowRead p (if index < row then row - 1 else row) column", "if row = index then rowBlank p\n  else rowRead p (if index < row then row else row) column",
             "Lean insertion leaves surviving rows unshifted", "RowProofs.lean"),
            ("Rows.lean", "if row = p.rows - 1 then rowBlank p\n  else rowRead p (if index ≤ row then row + 1 else row) column", "if row = p.rows - 1 then rowBlank p\n  else rowRead p (if index ≤ row then row else row) column",
             "Lean deletion leaves surviving rows unshifted", "RowProofs.lean"),
            ("Rows.lean", ".map (rowRead p row)", ".map (rowRead p 0)",
             "Lean capture retains the wrong row", "RowProofs.lean"),
            ("Samples.lean", "(kind, loopStart - start, loopLength)", "(kind, loopStart, loopLength)",
             "Lean cropLoop does not shift loop start", "SampleProofs.lean"),
            ("Samples.lean", "frameCount - (loopStart + loopLength)", "frameCount - loopStart",
             "Lean reverseLoop ignores loop length", "SampleProofs.lean"),
            ("Samples.lean", ".ok { s with loopKind := .none, loopStart := 0, loopLength := 0 }",
             ".ok { s with loopKind := .none, loopStart := loopStart, loopLength := loopLength }",
             "Lean setSampleLoop retains loop points when disabled", "SampleProofs.lean"),
        ]:
            path = root / "formal/Tracker/Edit" / relative
            clean = path.read_text()
            path.write_text(replace(clean, old, new))
            try:
                run(["lake", "build", "Tracker"], root / "formal", 240)
            except GateError as error:
                diagnostic = str(error).replace(temporary, "$MUTATION")
                require("Tracker/Edit/" + proof_file + ":" in diagnostic,
                        "structural model mutation failed outside its proof obligations")
                results.append({"mutation": label, "result": "kernel proof compilation rejected", "diagnostic": diagnostic})
            else:
                raise GateError(f"mutated structural model unexpectedly satisfied contracts: {label}")
            path.write_text(clean)
            run(["lake", "build", "Tracker"], root / "formal", 240)
        run(["lake", "build", "Tracker"], root / "formal", 240)
    require(inputs == edit.source_inputs(ROOT), "original sources changed during mutation checks")
    report_path.write_text(json.dumps({"schema_version": 1, "status": "passed", "source_inputs": inputs,
        "cases": results, "original_sources_unchanged": True,
        "pending": ["Broader variable-slot editor operations and production command representation proofs remain pending."]}, indent=2) + "\n")
    print(f"M3 semantic mutations: {len(results)} rejected; original sources unchanged")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (GateError, OSError, KeyError, ValueError) as error:
        print(f"editor mutation checks FAILED: {error}", file=sys.stderr)
        raise SystemExit(1)
