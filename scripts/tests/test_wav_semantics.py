#!/usr/bin/env python3
"""Real Rust re-extraction mutations, followed by Lean proof and fixed-contract checks."""

import argparse
import json
from pathlib import Path
import shutil
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import check_wav_proof as proof


def replace(path: Path, old: str, new: str) -> None:
    source = path.read_text()
    proof.require(old in source, f"missing mutation target: {path}: {old}")
    path.write_text(source.replace(old, new, 1))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--aeneas-root", type=Path, required=True)
    args = parser.parse_args()
    report_path = ROOT / "formal/.lake/wav-semantic-mutations.json"
    report_path.unlink(missing_ok=True)
    original = proof.extraction.source_inputs(ROOT)
    try:
        backend = proof.validate_backend(ROOT)
        with tempfile.TemporaryDirectory(prefix="tracker-wav-semantic-") as temporary:
            root = Path(temporary)
            for relative in ["crates", "formal/extraction"]:
                shutil.copytree(ROOT / relative, root / relative,
                                ignore=shutil.ignore_patterns(".lake", "__pycache__"))
            for relative in ["Cargo.toml", "Cargo.lock", "formal/lean-toolchain",
                             "scripts/check_rust_extraction.py"]:
                dest = root / relative
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(ROOT / relative, dest)
            if (ROOT / ".cargo").exists():
                shutil.copytree(ROOT / ".cargo", root / ".cargo")
            for source in ROOT.glob("rust-toolchain*"):
                shutil.copyfile(source, root / source.name)
            cache = root / "formal/.lake"
            cache.mkdir(parents=True, exist_ok=True)
            (cache / "aeneas").symlink_to(backend.parents[1], target_is_directory=True)
            replace(root / "crates/rustytracker-play/src/wav.rs",
                    "WAV_HEADER_SIZE: u64 = 44;", "WAV_HEADER_SIZE: u64 = 45;")
            regenerated = proof.extraction.regenerate(root, args.aeneas_root.resolve(), True)
            proof.require(regenerated["artifacts"] != proof.extraction.check(ROOT)["artifacts"],
                          "real Rust mutation did not alter the generated artifact")
            package = root / "formal/extraction"
            # Permit the true new production constant. The independent 44-byte
            # specification must still reject the mutated full refinement.
            replace(package / "TrackerWav/Proofs.lean", "wav.WAV_HEADER_SIZE.val = 44", "wav.WAV_HEADER_SIZE.val = 45")
            proof.run(["lake", "update"], package)
            try:
                proof.run(["lake", "build", "TrackerWav", "TrackerWav.Audit"], package)
            except proof.Error as error:
                diagnostic = str(error).replace(temporary, "$MUTATION").replace(str(ROOT), "$REPO")
                proof.require("TrackerWav/Proofs.lean" in diagnostic and "omega" in diagnostic,
                              "mutation failed for an unrelated reason")
            else:
                raise proof.Error("mutated production WAV function unexpectedly satisfied the original spec")
            # Now maliciously rebase the mathematical spec and boundary values.
            # Its own theorems compile; the independent gate anchor must fail.
            replace(package / "TrackerWav/Spec.lean", "+ 44", "+ 45")
            replace(package / "TrackerWav/Proofs.lean", "wavBytes 0 = some 44", "wavBytes 0 = some 45")
            replace(package / "TrackerWav/Proofs.lean", "some 4294967300", "some 4294967301")
            proof.run(["lake", "build", "TrackerWav", "TrackerWav.Audit"], package)
            entry = package / ".lake/MutationAnchor.lean"
            entry.write_text(proof.ANCHOR)
            try:
                proof.run(["lake", "env", "lean", str(entry)], package)
            except proof.Error as error:
                anchor_diagnostic = str(error).replace(temporary, "$MUTATION").replace(str(ROOT), "$REPO")
                proof.require("Type mismatch" in anchor_diagnostic and "gateAgrees" in anchor_diagnostic,
                              "rebased-spec anchor failed for an unrelated reason")
            else:
                raise proof.Error("rebased specification bypassed the independent kernel anchor")
        proof.require(original == proof.extraction.source_inputs(ROOT), "production source changed during mutation test")
        proof.validate_backend(ROOT)
        report = {"status": "passed", "cases": [
            {"mutation": "Rust WAV_HEADER_SIZE 44 -> 45; constant lemma updated to 45",
             "regenerated_artifacts": regenerated["artifacts"], "result": "full refinement rejected",
             "diagnostic": diagnostic},
            {"mutation": "rebase spec and boundary theorems to 45 after the Rust mutation",
             "result": "mutated package builds; independent kernel anchor rejects",
             "diagnostic": anchor_diagnostic}], "original_rust_unchanged": True}
        report_path.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
        print("WAV semantic mutations: both real-extraction cases rejected; production Rust unchanged")
        return 0
    except (proof.Error, OSError, KeyError, ValueError) as error:
        print(f"WAV semantic mutations FAILED: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
