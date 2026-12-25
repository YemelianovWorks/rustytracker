#!/usr/bin/env python3
"""Reject lost observations and malformed cases using fresh actual runner output."""
import copy
import gzip
import json
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import check_edit_conformance as edit
from check_formal_bindings import GateError


class EditorConformanceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        report = json.loads((ROOT / "formal/.lake/edit-conformance-report.json").read_text())
        if report["status"] != "passed" or report["source_inputs"] != edit.source_inputs(ROOT):
            raise AssertionError("run check_edit_conformance.py first; require fresh real-runner evidence")
        cls.cases = edit.dataset()
        evidence = ROOT / "formal/.lake/edit-conformance-evidence"
        cls.lean = json.loads(gzip.decompress((evidence / "lean-traces.json.gz").read_bytes()))
        cls.rust = json.loads(gzip.decompress((evidence / "rust-traces.json.gz").read_bytes()))

    def changed(self, change):
        output = self.rust.copy()
        output[0] = copy.deepcopy(output[0])
        change(output[0])
        return output

    def test_real_output_control(self):
        self.assertEqual(edit.compare(self.cases, self.lean, self.rust)["cases_equal"], len(self.cases))

    def test_every_meaningful_field_is_compared(self):
        index = next(n for n, c in enumerate(self.cases) if c["id"] == "attach-0-0-1")
        def mutate(path, value):
            output = self.rust.copy()
            output[index] = copy.deepcopy(output[index])
            target = output[index]["trace"][1]
            for key in path[:-1]: target = target[key]
            target[path[-1]] = value
            return output
        mutations = [
            (["module", "header", "speed"], 7),
            (["module", "patterns", 1, "cells", 63, 1], 99),
            (["module", "patterns", 0, "cells", 0, 0], 50),
            (["module", "patterns", 0, "cells", 0, 2], 9),
            (["module", "instruments", 0, "slots", 0], 0),
            (["module", "instruments", 0, "note_map", 0], None),
            (["module", "instruments", 0, "fadeout"], 0),
            (["module", "samples", 0, "name"], ""),
            (["module", "samples", 1, "pcm", 1], 8),
            (["module", "samples", 1, "loop_start"], 0),
            (["undo"], False),
        ]
        for path, value in mutations:
            with self.subTest(path=path), self.assertRaisesRegex(GateError, "mismatch"):
                edit.compare(self.cases, self.lean, mutate(path, value))

    def test_shared_lossy_adapters_cannot_omit_pcm(self):
        a, b = copy.deepcopy(self.lean), copy.deepcopy(self.rust)
        for output in [a, b]:
            for observation in output[next(n for n, c in enumerate(self.cases) if c["id"] == "track-failure-preserves-redo")]["trace"]:
                for sample in observation["module"]["samples"]: sample.pop("pcm")
        with self.assertRaisesRegex(GateError, "sample field inventory"):
            edit.compare(self.cases, a, b)

    def test_shared_lossy_adapters_cannot_drop_hidden_cells(self):
        a, b = copy.deepcopy(self.lean), copy.deepcopy(self.rust)
        for output in [a, b]:
            output[next(n for n, c in enumerate(self.cases) if c["id"] == "track-failure-preserves-redo")]["trace"][0]["module"]["patterns"][1]["cells"].pop()
        with self.assertRaisesRegex(GateError, "complete cell storage"):
            edit.compare(self.cases, a, b)

    def test_shared_lossy_adapters_cannot_drop_pcm_values(self):
        a, b = copy.deepcopy(self.lean), copy.deepcopy(self.rust)
        for output in [a, b]:
            output[next(n for n, c in enumerate(self.cases) if c["id"] == "track-failure-preserves-redo")]["trace"][0]["module"]["samples"][1]["pcm"].pop()
        with self.assertRaisesRegex(GateError, "complete PCM inventory"):
            edit.compare(self.cases, a, b)

    def test_explicit_sample_length_is_distinct_from_frames(self):
        index = next(n for n, c in enumerate(self.cases) if c["id"] == "pool-explicit-length")
        sample = self.rust[index]["trace"][1]["module"]["samples"][1]
        self.assertEqual((sample["length"], sample["frame_count"]), (5, 4))

    def test_signed_and_byte_domains(self):
        for field, value, kind, diagnostic in [("semitones", -129, "transpose", "semitone domain"),
                                               ("to", 256, "remap", "edit byte domain"),
                                               ("note", 97, "set_note", "canonical note domain")]:
            cases = copy.deepcopy(self.cases)
            op = next(op for c in cases for op in c["operations"] if op["op"] == kind)
            op[field] = value
            with self.subTest(field=field), self.assertRaisesRegex(GateError, diagnostic): edit.validate(cases)

    def test_range_loop_budget(self):
        cases = copy.deepcopy(self.cases)
        op = next(op for c in cases for op in c["operations"] if op["op"] == "transpose")
        op.update(start_channel=0, end_channel=65535, start_row=0, end_row=65535)
        with self.assertRaisesRegex(GateError, "range visit budget"): edit.validate(cases)

    def test_selection_endpoint_and_singleton_order(self):
        index = next(n for n, c in enumerate(self.cases) if c["id"] == "range-transpose-49-1")
        self.assertEqual(self.rust[index]["trace"][2]["module"]["patterns"][1]["cells"][63][0], 50)
        index = next(n for n, c in enumerate(self.cases) if c["id"] == "order-1-0")
        self.assertEqual(self.rust[index]["trace"][4]["module"]["orders"], [1])
        # Explicit singleton deletion, independent of preceding duplication.
        index = next(n for n, c in enumerate(self.cases) if c["id"] == "order-singleton-delete")
        self.assertEqual(self.rust[index]["trace"][1]["module"]["orders"], [0])

    def test_row_undo_recovers_loss_and_effect_slots(self):
        index = next(n for n, c in enumerate(self.cases) if c["id"] == "row-loss-versus-undo")
        trace = self.rust[index]["trace"]
        self.assertNotEqual(trace[0]["module"], trace[2]["module"])
        self.assertEqual(trace[0]["module"], trace[4]["module"])
        for slots in [1, 4]:
            index = next(n for n, c in enumerate(self.cases) if c["id"] == f"row-slots-{slots}-0")
            trace = self.rust[index]["trace"]
            self.assertEqual(trace[0]["module"], trace[2]["module"])
            self.assertEqual(trace[3]["module"], trace[5]["module"])
            self.assertEqual(trace[1]["module"]["patterns"][0]["cells"][0], [0] * (2 + 2 * slots))

    def test_shared_lossy_adapters_cannot_truncate_effect_slots(self):
        a, b = copy.deepcopy(self.lean), copy.deepcopy(self.rust)
        index = next(n for n, c in enumerate(self.cases) if c["id"] == "row-slots-4-0")
        for output in [a, b]:
            for observation in output[index]["trace"]:
                pattern = observation["module"]["patterns"][0]
                pattern["effect_slots"] = 2
                pattern["cells"] = [cell[:6] for cell in pattern["cells"]]
        with self.assertRaisesRegex(GateError, "independent pattern shape contract"):
            edit.compare(self.cases, a, b)

    def test_row_fixture_budget_and_profile(self):
        for fields, diagnostic in [({"initial_rows": 0}, "initial row domain"),
                                   ({"effect_slots": 0}, "effect-slot fixture domain"),
                                   ({"initial_rows": 64, "allocated": [32] * 256}, "initial cell budget"),
                                   ({"effect_slots": 4}, "variable-slot row profile")]:
            cases = copy.deepcopy(self.cases); cases[0].update(fields)
            with self.subTest(fields=fields), self.assertRaisesRegex(GateError, diagnostic): edit.validate(cases)

    def test_wrong_id(self):
        with self.assertRaisesRegex(GateError, "result id"):
            edit.compare(self.cases, self.lean, self.changed(lambda o: o.update(id="wrong")))

    def test_missing_transition(self):
        with self.assertRaisesRegex(GateError, "trace length"):
            edit.compare(self.cases, self.lean, self.changed(lambda o: o["trace"].pop()))

    def test_missing_output(self):
        with self.assertRaisesRegex(GateError, "result count"):
            edit.compare(self.cases, self.lean, self.rust[:-1])

    def test_history_result_cannot_be_integer(self):
        with self.assertRaisesRegex(GateError, "history result domain"):
            edit.compare(self.cases, self.lean, self.changed(lambda o: o["trace"][2].update(result={"ok": 1})))

    def test_boolean_reference_rejected(self):
        cases = copy.deepcopy(self.cases)
        cases[0]["refs"] = [True]
        with self.assertRaisesRegex(GateError, "reference domain"): edit.validate(cases)

    def test_all_resource_budgets_reject_before_execution(self):
        for key, value, diagnostic in [("allocated", [2, 33], "pattern shape budget"),
                                       ("instruments", 256, "pool budget"),
                                       ("operations", [{"op": "undo"}] * 211, "operation budget")]:
            with self.subTest(key=key):
                cases = copy.deepcopy(self.cases)
                cases[0][key] = value
                with self.assertRaisesRegex(GateError, diagnostic): edit.validate(cases)

    def test_unknown_operation_fields_rejected(self):
        cases = copy.deepcopy(self.cases)
        cases[0]["operations"][0]["extra"] = True
        with self.assertRaisesRegex(GateError, "operation fields"): edit.validate(cases)


if __name__ == "__main__": unittest.main()
