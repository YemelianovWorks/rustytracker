#!/usr/bin/env python3
"""Exercise proof-gate failures in disposable packages through its real CLI."""

import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[2]
PROOF = "formal/Tracker/Proofs/Bootstrap.lean"


class FormalGateTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="tracker-formal-negative-")
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        shutil.copytree(REPO / "formal", self.root / "formal", ignore=shutil.ignore_patterns(".lake"))
        # A small bootstrap fixture exercises the trust gate independently of
        # later milestones. The real package is audited by check_formal.sh first.
        manifest = self.root / "formal/coverage.toml"
        text = manifest.read_text()
        second_proof = text.find("[[proofs]]", text.index("[[proofs]]") + 1)
        if second_proof != -1:
            text = text[:second_proof] + text[text.index("[[families]]"):]
        text = re.sub(r'(id = "[A-Z]+-\d+"\nstatus = )"proved"', r'\1"planned"', text)
        inventory = self.root / "formal/auxiliary-theorems.json"
        inventory.write_text('{"schema_version":1,"declarations":[]}\n')
        text = re.sub(r'auxiliary_inventory = .*',
                      'auxiliary_inventory = { path = "formal/auxiliary-theorems.json", sha256 = "' +
                      hashlib.sha256(inventory.read_bytes()).hexdigest() + '" }', text)
        manifest.write_text(text)
        (self.root / "formal/Tracker.lean").write_text("import Tracker.Proofs.Bootstrap\n")
        for child in (self.root / "formal/Tracker").iterdir():
            if child.is_dir() and child.name != "Proofs":
                shutil.rmtree(child)
        for child in (self.root / "formal/Tracker/Proofs").glob("*.lean"):
            if child.name != "Bootstrap.lean":
                child.unlink()
        for relative in ("scripts/check_formal_bindings.py", "docs/formal/theorem-catalog.md"):
            target = self.root / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(REPO / relative, target)
        self.env = os.environ.copy()
        self.env.pop("MILKYTRACKER_ROOT", None)

    def replace_manifest(self, before, after):
        path = self.root / "formal/coverage.toml"
        original = path.read_text()
        self.assertIn(before, original)
        path.write_text(original.replace(before, after, 1))

    def change_proof(self, source, refresh=True):
        path = self.root / PROOF
        old = hashlib.sha256(path.read_bytes()).hexdigest()
        path.write_text(source)
        if refresh:
            new = hashlib.sha256(path.read_bytes()).hexdigest()
            self.replace_manifest(old, new)

    def gate(self, diagnostic=None, *args):
        evidence = self.root / "formal/.lake/formal-report.json"
        evidence.parent.mkdir(parents=True, exist_ok=True)
        evidence.write_text('{"status":"old success"}\n')
        result = subprocess.run([sys.executable, str(self.root / "scripts/check_formal_bindings.py"), *args],
                                cwd=self.root, env=self.env, text=True, capture_output=True, timeout=240)
        output = result.stdout + result.stderr
        if diagnostic is None:
            self.assertEqual(result.returncode, 0, output)
            report = json.loads(evidence.read_text())
            self.assertEqual(report["bootstrap_proofs"], 1)
            self.assertEqual(report["families_by_status"], {"planned": 59})
            self.assertEqual(report["proofs_by_binding"], {"model_only": 1})
            self.assertEqual(report["conformance"]["executed_cases"], 0)
            self.assertEqual(report["audit"]["theorems"][0]["axioms"], ["propext"])
        else:
            self.assertNotEqual(result.returncode, 0, output)
            self.assertIn(diagnostic, output)
            self.assertFalse(evidence.exists(), "failed gate retained stale success evidence")

    def audit_program(self, body):
        (self.root / "formal/Tracker/Audit.lean").write_text(
            'import Lean\nopen Lean Elab Command\n'
            'elab "#tracker_audit" requested:str* : command => do\n' + body + '\n')

    def test_clean_package_has_real_audited_proof(self):
        self.gate()

    def test_private_transitive_sorry_is_rejected(self):
        self.change_proof('''import Std
namespace Tracker.Bootstrap
private theorem unfinished : False := by sorry
theorem linear_index_lt : 1 = 2 := False.elim unfinished
end Tracker.Bootstrap
''')
        self.gate("sorryAx")

    def test_custom_axiom_is_rejected(self):
        self.change_proof('''import Std
namespace Tracker.Bootstrap
private axiom hiddenFalse : False
theorem linear_index_lt : 1 = 2 := False.elim hiddenFalse
end Tracker.Bootstrap
''')
        self.gate("disallowed transitive axioms")

    def test_native_proof_axiom_is_rejected(self):
        self.change_proof('''import Std
namespace Tracker.Bootstrap
theorem linear_index_lt : 2 + 2 = 4 := by native_decide
end Tracker.Bootstrap
''')
        self.gate("disallowed transitive axioms")

    def test_missing_root_import_is_rejected(self):
        (self.root / "formal/Tracker.lean").write_text("import Std\n")
        self.gate("missing declaration")

    def test_deleted_declaration_is_rejected(self):
        self.change_proof((self.root / PROOF).read_text().replace("linear_index_lt", "renamed"))
        self.gate("missing declaration")

    def test_definition_cannot_substitute_for_theorem(self):
        self.change_proof('import Std\nnamespace Tracker.Bootstrap\ndef linear_index_lt := true\nend Tracker.Bootstrap\n')
        self.gate("is not a theorem")

    def test_unlisted_published_theorem_is_rejected(self):
        self.change_proof((self.root / PROOF).read_text() +
                          "\nnamespace Tracker.Bootstrap\ntheorem unlisted : True := True.intro\nend Tracker.Bootstrap\n")
        self.gate("unlisted or missing published theorem")

    def test_unlisted_theorem_in_root_is_rejected(self):
        path = self.root / "formal/Tracker.lean"
        path.write_text(path.read_text() + "\nnamespace Tracker\ntheorem unlisted : True := True.intro\nend Tracker\n")
        self.gate("unlisted or missing published theorem")

    def test_unimported_module_is_rejected(self):
        (self.root / "formal/Tracker/Proofs/Unimported.lean").write_text(
            "namespace Tracker\ntheorem orphan : True := True.intro\nend Tracker\n")
        self.gate("proof root does not import module")

    def test_changed_source_fingerprint_is_rejected(self):
        self.change_proof((self.root / PROOF).read_text() + "\n-- changed dependency\n", refresh=False)
        self.gate("stale source binding")

    def test_changed_dependency_lock_is_rejected(self):
        path = self.root / "formal/lake-manifest.json"
        path.write_text(path.read_text() + "\n")
        self.gate("stale Lake dependency manifest")

    def test_changed_auxiliary_inventory_is_rejected(self):
        path = self.root / "formal/auxiliary-theorems.json"
        path.write_text(path.read_text() + "\n")
        self.gate("stale auxiliary inventory")

    def test_missing_required_reference_is_rejected(self):
        self.gate("required MilkyTracker reference is absent", "--require-reference")

    def test_wrong_reference_revision_is_rejected(self):
        reference = self.root / "reference"
        reference.mkdir()
        for command in (["git", "init", "-q"], ["git", "-c", "user.name=Formal gate",
                        "-c", "user.email=formal@example.invalid", "commit", "-q", "--allow-empty", "-m", "test reference"]):
            subprocess.run(command, cwd=reference, check=True, capture_output=True)
        self.env["MILKYTRACKER_ROOT"] = str(reference)
        self.gate("reference revision mismatch", "--require-reference")

    def test_dirty_reference_is_rejected(self):
        reference = self.root / "reference"
        reference.mkdir()
        for command in (["git", "init", "-q"], ["git", "-c", "user.name=Formal gate",
                        "-c", "user.email=formal@example.invalid", "commit", "-q", "--allow-empty", "-m", "test reference"]):
            subprocess.run(command, cwd=reference, check=True, capture_output=True)
        revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=reference, text=True).strip()
        self.replace_manifest("e3ceb05105e8c5bdc907d6451245bf5a1926b1f9", revision)
        (reference / "untracked.txt").write_text("dirty reference\n")
        self.env["MILKYTRACKER_ROOT"] = str(reference)
        self.gate("reference is dirty", "--require-reference")

    def test_empty_proof_inventory_is_rejected(self):
        manifest = self.root / "formal/coverage.toml"
        text = re.sub(r"\[\[proofs\]\].*?(?=\[\[families\]\])", "", manifest.read_text(), flags=re.S)
        text = text.replace("[reference]", "proofs = []\n\n[reference]", 1)
        manifest.write_text(text)
        self.gate("no published proofs")

    def test_missing_catalog_family_is_rejected(self):
        self.replace_manifest('\n[[families]]\nid = "CORE-01"\nstatus = "planned"\n', "\n")
        self.gate("coverage families differ")

    def test_expanded_axiom_allowlist_is_rejected(self):
        self.replace_manifest('"Quot.sound", "Classical.choice"]', '"Quot.sound", "Classical.choice", "anything"]')
        self.gate("fixed trust policy")

    def test_production_binding_claims_require_real_adapters(self):
        for binding in ("conformance_tested", "rust_extracted", "cpp_semantics_bound"):
            with self.subTest(binding=binding):
                self.replace_manifest('binding = "model_only"', f'binding = "{binding}"')
                self.gate("production binding verification is pending")
                self.replace_manifest(f'binding = "{binding}"', 'binding = "model_only"')

    def test_unknown_metadata_field_is_rejected(self):
        self.replace_manifest('profile = "natural-number-row-major-index"',
                              'profile = "natural-number-row-major-index"\nignore_failures = true')
        self.gate("missing/unknown fields")

    def test_wrong_toolchain_is_rejected_before_install(self):
        (self.root / "formal/lean-toolchain").write_text("leanprover/lean4:v4.33.1\n")
        self.gate("project toolchain differs")

    def test_wrong_compiler_commit_is_rejected(self):
        self.replace_manifest('5045d0056413266e57c625dcd7c365b10e377c52', "0" * 40)
        self.gate("actual Lean compiler differs")

    def test_build_error_is_rejected(self):
        self.change_proof((self.root / PROOF).read_text() + "\nthis is invalid Lean\n")
        self.gate("command failed")

    def test_auditor_crash_is_rejected(self):
        self.audit_program('  liftIO <| throw <| IO.userError "deliberate auditor crash"')
        self.gate("deliberate auditor crash")

    def test_no_auditor_report_is_rejected(self):
        self.audit_program('  liftIO <| IO.println "not an audit report"')
        self.gate("auditor produced no unique structured report")

    def test_malformed_auditor_report_is_rejected(self):
        self.audit_program('  liftIO <| IO.println "TRACKER_AUDIT_JSON:{invalid"')
        self.gate("Expecting property name")

    def test_path_escape_is_rejected(self):
        self.replace_manifest('evidence = ["formal/README.md"]', 'evidence = ["../outside.md"]')
        self.gate("unsafe path")


if __name__ == "__main__":
    unittest.main(verbosity=2)
