#!/usr/bin/env python3
"""Mutation checks for the unverified extraction inventory, not theorem tests."""

from __future__ import annotations

import importlib.util
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("extraction", ROOT / "scripts/check_rust_extraction.py")
extraction = importlib.util.module_from_spec(spec)
spec.loader.exec_module(extraction)


class ExtractionTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="tracker-extraction-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        for relative in ["crates", "formal/extraction"]:
            shutil.copytree(ROOT / relative, self.root / relative,
                            ignore=shutil.ignore_patterns(".lake", "__pycache__"))
        for relative in ["Cargo.toml", "Cargo.lock", "formal/lean-toolchain",
                         "scripts/check_rust_extraction.py"]:
            dest = self.root / relative
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / relative, dest)
        if (ROOT / ".cargo").exists():
            shutil.copytree(ROOT / ".cargo", self.root / ".cargo")
        for source in ROOT.glob("rust-toolchain*"):
            shutil.copyfile(source, self.root / source.name)
        self.record_path = self.root / extraction.RECORD
        self.record = json.loads(self.record_path.read_text())

    def reject(self, reason):
        with self.assertRaisesRegex(extraction.ExtractionError, reason):
            extraction.check(self.root)

    def change(self, relative, old, new):
        path = self.root / relative
        text = path.read_text()
        self.assertIn(old, text)
        path.write_text(text.replace(old, new, 1))

    def write_record(self):
        self.record_path.write_text(json.dumps(self.record))

    def test_positive_remains_unverified(self):
        record = extraction.check(self.root)
        self.assertEqual(record["proofs"], [])
        self.assertEqual(record["status"], "generated_unverified")

    def test_function_mutation(self):
        self.change("crates/rustytracker-play/src/wav.rs", "riff >", "riff >=")
        self.reject("stale Rust")

    def test_constant_mutation(self):
        self.change("crates/rustytracker-play/src/wav.rs", "u64 = 4;", "u64 = 8;")
        self.reject("stale Rust")

    def test_type_mutation(self):
        self.change("crates/rustytracker-play/src/error.rs", "tick_speed: u16", "tick_speed: u32")
        self.reject("stale Rust")

    def test_transitive_crate_mutation(self):
        with (self.root / "crates/rustytracker-core/src/lib.rs").open("a") as output:
            output.write("\npub const EXTRACTION_MUTATION: u8 = 1;\n")
        self.reject("stale Rust")

    def test_new_source(self):
        (self.root / "crates/rustytracker-play/src/new.rs").write_text("pub const NEW: u8 = 1;\n")
        self.reject("stale Rust")

    def test_removed_source(self):
        (self.root / "crates/rustytracker-play/tests/cursor/render.rs").unlink()
        self.reject("stale Rust")

    def test_feature_mutation(self):
        with (self.root / "crates/rustytracker-play/Cargo.toml").open("a") as output:
            output.write("\n[features]\nextra = []\n")
        self.reject("stale Rust")

    def test_dependency_mutation(self):
        with (self.root / "crates/rustytracker-play/Cargo.toml").open("a") as output:
            output.write('rustytracker-xm = { path = "../rustytracker-xm" }\n')
        self.reject("stale Rust")

    def test_target_mutation(self):
        self.record["settings"]["target"] = "wasm32-unknown-unknown"
        self.write_record()
        self.reject("changed extraction target")

    def test_artifact_mutation(self):
        self.change("formal/extraction/RustytrackerPlay/Funs.lean", "44#u64", "45#u64")
        self.reject("stale generated artifact")

    def test_unsupported_output_with_updated_hash(self):
        relative = "RustytrackerPlay/Funs.lean"
        path = self.root / "formal/extraction" / relative
        with path.open("a") as output:
            output.write("\naxiom unsupported : Nat\n")
        self.record["artifacts"][relative] = extraction.sha(path)
        self.write_record()
        self.reject("unsupported generated declaration")

    def test_forged_proof_promotion(self):
        self.record["status"] = "rust_extracted"
        self.write_record()
        self.reject("cannot promote")

    def test_changed_extractor_pin(self):
        self.record["tools"]["aeneas"] = "0" * 40
        self.write_record()
        self.reject("changed extractor")

    def test_failure_removes_old_report(self):
        report = self.root / "formal/.lake/extraction-report.json"
        report.parent.mkdir(parents=True)
        report.write_text('{"status":"regenerated_unverified"}')
        self.change("crates/rustytracker-play/src/wav.rs", "riff >", "riff >=")
        result = subprocess.run([sys.executable, str(self.root / "scripts/check_rust_extraction.py")],
                                capture_output=True, text=True, timeout=30)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(report.exists())


if __name__ == "__main__":
    unittest.main()
