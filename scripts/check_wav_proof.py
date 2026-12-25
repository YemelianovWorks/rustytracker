#!/usr/bin/env python3
"""Audit the M2 WAV refinement; native regeneration is required for production binding."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tomllib

import check_rust_extraction as extraction

ROOT = Path(__file__).resolve().parents[1]
RECORD = "formal/extraction/binding.json"
PATCH = "docs/formal/m2/lean434-final.patch"
PATCH_SHA = "c70ca2eb353766435c5c7f67f3c7eb18cc83c0032dc96855d25b7ad5e2511488"
AUDIT_SHA = "71bd7f7bbb90a7c852c01d2373cc77c101090a91a5f44d67431e29d34f408128"
LEAN = "leanprover/lean4:v4.34.1"
PUBLISHED = {"TrackerWav.wav_byte_len_refines", "TrackerWav.wav_byte_len_observation"}
AXIOMS = {"propext", "Quot.sound", "Classical.choice"}
DEPENDENCIES = {
    "mathlib": "d13f23b723b8a846827a245b89c10fc7d3f11612",
    "plausible": "118aa17ee84656b8bd727fef7c458ee8c833385c",
    "LeanSearchClient": "ddf04cf3949fa556442341e87d47f9f6e6074707",
    "importGraph": "e928b72544873815af278d38681b31c0293588e3",
    "proofwidgets": "106ff4fafc74ef4ac99d81dbf3ab399118f497a5",
    "aesop": "355695d523e41d0554926416cba2a2b3544fbbc9",
    "Qq": "6a489d9af5d0c47e5b259e2e8bcdfc1811b5a259",
    "batteries": "f2effa3d803fda822b1f97b806c47cf2adfbcbc2",
    "Cli": "e92c9f15fdfacc8536f31cfb3b7ad26c3c8cd204",
}
BINARY_SHA = {
    "aeneas": "b1c06145610f88b87d561dfbd32cc247f79b63af8cb39105dd93ea7d0cea6a2b",
    "charon": "05b74e9ba817db8f2e7cac185f858073e20071a5d8181111a96954cee30c6713",
    "charon-driver": "f98b301ee30cd5fa8bdf384fa2d35fc69b2205b9750059d0589b87d81f9b74aa",
}

# This independent anchor is compiled, so rehashing a weakened spec cannot promote it.
ANCHOR = '''import TrackerWav
import TrackerWav.Audit
namespace WavGateAnchor
open Aeneas Aeneas.Std Result
set_option backward.isDefEq.respectTransparency false
def gateSpec (frames : Nat) : Option Nat :=
  if 4 * frames + 36 ≤ 2^32 - 1 then some (4 * frames + 44) else none
def gateAgrees (frames : Nat)
    (r : core.result.Result U64 rustytracker_play.error.PlaybackError) : Prop :=
  match gateSpec frames, r with
  | some n, .Ok value => value.val = n
  | none, .Err .WavSizeOverflow => True
  | _, _ => False
example (frames : U64) :
    ∃ r, rustytracker_play.wav.wav_byte_len frames = ok r ∧ gateAgrees frames.val r := by
  exact TrackerWav.wav_byte_len_refines frames
example (frames : U64) :
    ∃ r, rustytracker_play.wav.wav_byte_len frames = ok r ∧ TrackerWav.observe r = gateSpec frames.val := by
  exact TrackerWav.wav_byte_len_observation frames
end WavGateAnchor
#wav_audit "TrackerWav.wav_byte_len_refines" "TrackerWav.wav_byte_len_observation"
'''

require = extraction.require
sha = extraction.sha
Error = extraction.ExtractionError


def run(argv: list[str], cwd: Path) -> str:
    env = {k: v for k, v in os.environ.items() if not (
        k.startswith(("LEAN_", "LAKE_")) or k in {"ELAN_TOOLCHAIN", "RUSTUP_TOOLCHAIN"})}
    result = subprocess.run(argv, cwd=cwd, env=env, capture_output=True, text=True, timeout=900)
    require(result.returncode == 0, f"command failed: {argv}\n{result.stdout}\n{result.stderr}")
    return result.stdout


def patch_content(patch: str) -> list[str]:
    """Drop blob-id lines: Git picks their abbreviation length per clone."""
    return [line for line in patch.splitlines(keepends=True) if not line.startswith("index ")]


def backend_matches_patch(root: Path, checkout: Path) -> bool:
    diff = run(["git", "diff", "--binary", "HEAD"], checkout)
    return patch_content(diff) == patch_content((root / PATCH).read_text())


def inputs(root: Path) -> dict[str, str]:
    package = root / "formal/extraction"
    files = {p.relative_to(root).as_posix() for p in package.rglob("*.lean")
             if ".lake" not in p.relative_to(package).parts}
    files.update({"formal/extraction/lean-toolchain", "formal/extraction/lakefile.toml",
                  "formal/extraction/lake-manifest.json", PATCH,
                  "scripts/check_wav_proof.py", "scripts/prepare_wav_backend.py"})
    return {p: sha(root / p) for p in sorted(files)}


def validate_binding(root: Path) -> dict:
    extraction.check(root)
    record = json.loads((root / RECORD).read_text())
    require(set(record) == {"schema_version", "binding", "family", "scope", "inputs", "published", "audit"},
            "unknown WAV binding schema")
    require(record["schema_version"] == 1 and record["binding"] == "rust_extracted" and
            record["family"] == "CODEC-11" and record["scope"] == "wav_byte_len only",
            "changed WAV proof scope")
    require(record["inputs"] == inputs(root), "stale WAV proof/source inventory")
    require(set(record["published"]) == PUBLISHED, "missing/extra published WAV theorem")
    require(sha(root / PATCH) == PATCH_SHA, "unreviewed Aeneas port")
    require(sha(root / "formal/extraction/TrackerWav/Audit.lean") == AUDIT_SHA,
            "changed compiled WAV auditor")
    require((root / "formal/extraction/lean-toolchain").read_text().strip() == LEAN,
            "changed WAV Lean pin")
    config = tomllib.loads((root / "formal/extraction/lakefile.toml").read_text())
    require(config.get("require") == [{"name": "aeneas", "path": "../.lake/aeneas/backends/lean"}] and
            config.get("packagesDir") == "../.lake/aeneas/backends/lean/.lake/packages",
            "redirected WAV dependencies")
    lock = json.loads((root / "formal/extraction/lake-manifest.json").read_text())
    require({p["name"]: p["rev"] for p in lock["packages"] if p["type"] == "git"} == DEPENDENCIES,
            "changed WAV dependency lock")
    require([p for p in lock["packages"] if p["type"] == "path"] == [{
        "type": "path", "scope": "", "name": "aeneas", "manifestFile": "lake-manifest.json",
        "inherited": False, "dir": "../.lake/aeneas/backends/lean", "configFile": "lakefile.lean"}],
        "redirected WAV backend lock")
    return record


def validate_backend(root: Path) -> Path:
    checkout = root / "formal/.lake/aeneas"
    backend = checkout / "backends/lean"
    require(run(["git", "rev-parse", "HEAD"], checkout).strip() == extraction.AENEAS,
            "wrong Aeneas backend revision")
    require(backend_matches_patch(root, checkout),
            "changed Aeneas backend source")
    require(not run(["git", "ls-files", "--others", "--exclude-standard"], checkout).strip(),
            "untracked Aeneas backend source")
    lock = json.loads((backend / "lake-manifest.json").read_text())
    require({p["name"]: p["rev"] for p in lock["packages"]} == DEPENDENCIES,
            "changed backend dependency lock")
    for package in lock["packages"]:
        path = backend / lock["packagesDir"] / package["name"]
        require(run(["git", "rev-parse", "HEAD"], path).strip() == package["rev"],
                f"wrong dependency revision: {package['name']}")
        require(not run(["git", "status", "--porcelain", "--untracked-files=normal"], path).strip(),
                f"dirty dependency: {package['name']}")
    return backend


def validate_audit(audit: dict, record: dict) -> None:
    require(audit["lean_version"] == "4.34.1", "wrong compiled Lean version")
    rows = {r["declaration"]: r for r in audit["theorems"]}
    require(len(rows) == len(audit["theorems"]) and set(rows) == set(record["audit"]),
            "missing/extra compiled WAV theorem")
    for name, row in rows.items():
        require(set(row["axioms"]) <= AXIOMS, f"forbidden axiom closure: {name}: {row['axioms']}")
        digest = hashlib.sha256(row["type"].encode()).hexdigest()
        require(digest == record["audit"][name] and row["module"] in {"TrackerWav.Spec", "TrackerWav.Proofs"},
                f"changed compiled theorem: {name}")
    for name in PUBLISHED:
        require(record["published"][name] == record["audit"][name], "changed published theorem contract")


def check(root: Path, aeneas_root: Path | None, kernel_only: bool) -> dict:
    report_path = root / "formal/.lake/wav-proof-report.json"
    report_path.unlink(missing_ok=True)
    record = validate_binding(root)
    backend = validate_backend(root)
    require(kernel_only or aeneas_root is not None, "production binding requires --aeneas-root")
    regenerated = None
    if not kernel_only:
        regenerated = extraction.regenerate(root, aeneas_root, False)
        require({Path(k).name: v for k, v in regenerated["binary_sha256"].items()} == BINARY_SHA,
                "unreviewed extractor binaries")
    # Rebuild the patched backend and local generated/proof modules. Reuse only
    # the pinned upstream dependency cache, which is an explicit trust input.
    shutil.rmtree(backend / ".lake/build", ignore_errors=True)
    shutil.rmtree(root / "formal/extraction/.lake/build", ignore_errors=True)
    package = root / "formal/extraction"
    run(["lake", "build", "TrackerWav", "TrackerWav.Audit"], package)
    entry = package / ".lake/WavAudit.lean"
    entry.parent.mkdir(parents=True, exist_ok=True)
    entry.write_text(ANCHOR)
    output = run(["lake", "env", "lean", str(entry)], package)
    markers = [line.removeprefix("WAV_AUDIT_JSON:") for line in output.splitlines()
               if line.startswith("WAV_AUDIT_JSON:")]
    require(len(markers) == 1, "missing/duplicate compiled audit")
    audit = json.loads(markers[0])
    validate_audit(audit, record)
    require(validate_binding(root) == record, "WAV proof/source changed during check")
    validate_backend(root)
    result = {
        "status": "kernel_checked" if kernel_only else "passed",
        "binding": "generated_artifact_only" if kernel_only else "rust_extracted",
        "family": "CODEC-11", "scope": "wav_byte_len only",
        "published": sorted(PUBLISHED), "audited_theorems": len(audit["theorems"]),
        "support_theorems": len(audit["theorems"]) - len(PUBLISHED),
        "lean_version": audit["lean_version"], "compiled_audit": audit,
        "inputs": record["inputs"], "regeneration": regenerated,
        "assumptions": ["Charon/Aeneas translation and the pinned native binaries are trusted.",
                        "Aeneas Rust standard-library models and the pinned upstream dependency cache are trusted inputs.",
                        "Rust extraction is nightly/default features/aarch64-apple-darwin, not the MSRV compiler or every target.",
                        "This leaf does not verify WAV file I/O, rendering, or the entire CODEC-11 family."],
    }
    report_path.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")
    return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--aeneas-root", type=Path)
    parser.add_argument("--kernel-only", action="store_true", help="no production-binding promotion")
    args = parser.parse_args()
    try:
        require(not (args.kernel_only and args.aeneas_root), "choose native regeneration or kernel-only")
        result = check(args.root.resolve(), args.aeneas_root.resolve() if args.aeneas_root else None, args.kernel_only)
        print(f"WAV proof {result['status']}: {len(PUBLISHED)} published, "
              f"{result['support_theorems']} support; binding={result['binding']}")
        return 0
    except (Error, OSError, ValueError, KeyError, subprocess.TimeoutExpired) as error:
        (args.root / "formal/.lake/wav-proof-report.json").unlink(missing_ok=True)
        print(f"WAV proof FAILED: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
