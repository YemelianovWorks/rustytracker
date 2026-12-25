#!/usr/bin/env python3
"""Negative checks for M2 source bindings and compiled theorem/axiom inventories."""

from pathlib import Path
import copy
import json
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import check_wav_proof as proof


class WavProofTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="tracker-wav-gate-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        for relative in ["crates", "formal/extraction"]:
            shutil.copytree(ROOT / relative, self.root / relative,
                            ignore=shutil.ignore_patterns(".lake", "__pycache__"))
        for relative in ["Cargo.toml", "Cargo.lock", "formal/lean-toolchain", proof.PATCH,
                         "scripts/check_rust_extraction.py", "scripts/check_wav_proof.py",
                         "scripts/prepare_wav_backend.py"]:
            dest = self.root / relative
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / relative, dest)
        if (ROOT / ".cargo").exists():
            shutil.copytree(ROOT / ".cargo", self.root / ".cargo")
        for source in ROOT.glob("rust-toolchain*"):
            shutil.copyfile(source, self.root / source.name)
        self.record_path = self.root / proof.RECORD
        self.record = json.loads(self.record_path.read_text())

    def change(self, relative, old, new):
        path = self.root / relative
        source = path.read_text()
        self.assertIn(old, source)
        path.write_text(source.replace(old, new, 1))

    def rehash(self):
        self.record["inputs"] = proof.inputs(self.root)
        self.record_path.write_text(json.dumps(self.record))

    def reject(self, reason):
        with self.assertRaisesRegex(proof.Error, reason):
            proof.validate_binding(self.root)

    def fixture_audit(self):
        # Exact declarations/types come from the retained real kernel audit.
        return json.loads((ROOT / "docs/formal/m2/wav-kernel-audit.json").read_text())

    def reject_audit(self, mutation, reason):
        audit = copy.deepcopy(self.fixture_audit())
        mutation(audit)
        with self.assertRaisesRegex(proof.Error, reason):
            proof.validate_audit(audit, self.record)

    def test_valid_source_binding(self):
        proof.validate_binding(self.root)

    def test_valid_real_kernel_inventory(self):
        proof.validate_audit(self.fixture_audit(), self.record)

    def test_stale_proof(self):
        self.change("formal/extraction/TrackerWav/Proofs.lean", "theorem wav_byte_len_refines", "theorem weakened")
        self.reject("stale WAV")

    def test_stale_spec(self):
        self.change("formal/extraction/TrackerWav/Spec.lean", "+ 44", "+ 45")
        self.reject("stale WAV")

    def test_extra_module(self):
        (self.root / "formal/extraction/TrackerWav/Hidden.lean").write_text("axiom hidden : False\n")
        self.reject("stale WAV")

    def test_changed_auditor_despite_rehash(self):
        with (self.root / "formal/extraction/TrackerWav/Audit.lean").open("a") as output:
            output.write("\n-- changed auditor\n")
        self.rehash()
        self.reject("changed compiled WAV auditor")

    def test_changed_port_despite_rehash(self):
        with (self.root / proof.PATCH).open("a") as output:
            output.write("\n-- unreviewed patch\n")
        self.rehash()
        self.reject("unreviewed Aeneas port")

    def test_changed_lean_pin_despite_rehash(self):
        (self.root / "formal/extraction/lean-toolchain").write_text("leanprover/lean4:v4.31.0\n")
        self.rehash()
        self.reject("changed WAV Lean pin")

    def test_changed_dependency_despite_rehash(self):
        self.change("formal/extraction/lake-manifest.json", proof.DEPENDENCIES["mathlib"], "0" * 40)
        self.rehash()
        self.reject("changed WAV dependency lock")

    def test_redirected_backend_despite_rehash(self):
        self.change("formal/extraction/lakefile.toml", 'path = "../.lake/aeneas/backends/lean"', 'path = "/tmp/forged"')
        self.rehash()
        self.reject("redirected WAV dependencies")

    def test_forged_scope(self):
        self.record["scope"] = "entire WAV renderer"
        self.record_path.write_text(json.dumps(self.record))
        self.reject("changed WAV proof scope")

    def test_missing_published(self):
        self.record["published"].pop(next(iter(proof.PUBLISHED)))
        self.record_path.write_text(json.dumps(self.record))
        self.reject("missing/extra published")

    def test_missing_compiled_support(self):
        self.reject_audit(lambda a: a["theorems"].pop(), "missing/extra compiled")

    def test_wrong_compiled_type(self):
        self.reject_audit(lambda a: a["theorems"][0].update(type="True"), "changed compiled theorem")

    def test_wrong_compiled_origin(self):
        self.reject_audit(lambda a: a["theorems"][0].update(module="Forged"), "changed compiled theorem")

    def test_custom_axiom(self):
        self.reject_audit(lambda a: a["theorems"][0]["axioms"].append("customAx"), "forbidden axiom")

    def test_native_axiom(self):
        self.reject_audit(lambda a: a["theorems"][0]["axioms"].append("Lean.ofReduceBool"), "forbidden axiom")

    def test_sorry_axiom(self):
        self.reject_audit(lambda a: a["theorems"][0]["axioms"].append("sorryAx"), "forbidden axiom")

    def test_failure_removes_success_report(self):
        report = self.root / "formal/.lake/wav-proof-report.json"
        report.parent.mkdir(parents=True)
        report.write_text('{"status":"passed"}')
        self.change("formal/extraction/TrackerWav/Spec.lean", "+ 44", "+ 45")
        result = subprocess.run([sys.executable, str(self.root / "scripts/check_wav_proof.py"), "--kernel-only"],
                                capture_output=True, text=True, timeout=30)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(report.exists())


class PatchComparisonTests(unittest.TestCase):
    PATCH = "diff --git a/x b/x\nindex 1234567..89abcde 100644\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-old\n+new\n"

    def test_blob_id_length_is_ignored(self) -> None:
        longer = self.PATCH.replace("1234567..89abcde", "12345678..89abcdef")
        self.assertEqual(proof.patch_content(self.PATCH), proof.patch_content(longer))

    def test_content_change_is_detected(self) -> None:
        for old, new in (("+new", "+other"), ("+new", "+index new"), ("b/x\n@@", "b/y\n@@")):
            changed = self.PATCH.replace(old, new)
            self.assertNotEqual(proof.patch_content(self.PATCH), proof.patch_content(changed))


if __name__ == "__main__":
    unittest.main()
