#!/usr/bin/env python3
"""Check/regenerate the M2 extraction inventory. This does not certify a proof."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
RECORD = "formal/extraction/manifest.json"
AENEAS = "d119a474f852781f8ae88a85424f2f8ba8407b82"
CHARON = "798016509139eb51f0d764645f76d068d34ba5f6"
RUST = "923c95cdf5ba65cea505aa2ea829f578e1506ed8"
SETTINGS = {
    "package": "rustytracker-play",
    "start_from": "crate::wav::wav_byte_len",
    "target": "aarch64-apple-darwin",
    "rust_toolchain": "nightly-2026-09-17",
    "preset": "aeneas",
    "sysroot": "default",
    "features": "default",
    "aeneas_options": ["-backend", "lean", "-split-files", "-subdir", "RustytrackerPlay",
                       "-use-lean-modules", "false", "-abort-on-error",
                       "-warnings-as-errors", "-no-progress-bar"],
}
ARTIFACTS = ["RustytrackerPlay/Types.lean", "RustytrackerPlay/Funs.lean"]


class ExtractionError(Exception):
    pass


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ExtractionError(message)


def sha(path: Path) -> str:
    require(path.is_file() and not path.is_symlink(), f"missing/linked input: {path}")
    return hashlib.sha256(path.read_bytes()).hexdigest()


def environment() -> dict[str, str]:
    # Do not let a caller silently change the extraction compilation.
    env = {k: v for k, v in os.environ.items() if not (
        k.startswith(("CARGO_", "CHARON_", "RUSTC_")) or
        k in {"RUSTFLAGS", "RUSTDOCFLAGS", "RUSTUP_TOOLCHAIN"})}
    env["RUSTUP_TOOLCHAIN"] = SETTINGS["rust_toolchain"]
    return env


def run(argv: list[str], cwd: Path, env: dict | None = None) -> str:
    try:
        result = subprocess.run(argv, cwd=cwd, env=env, text=True, capture_output=True,
                                timeout=180, check=False)
    except (OSError, subprocess.TimeoutExpired) as error:
        raise ExtractionError(f"unavailable/timed out: {argv}: {error}") from error
    require(result.returncode == 0,
            f"failed ({result.returncode}): {argv}\n{result.stdout}\n{result.stderr}")
    return result.stdout


def source_inputs(root: Path) -> dict[str, str]:
    """Conservative Cargo normal/build path-dependency closure, including unused code.

    Unsupported registry/git dependencies and external paths fail closed. All crate
    files are hashed, not just .rs files, so include_bytes!/build inputs are covered.
    Dev dependencies are excluded because the invocation extracts --lib, not tests.
    """
    root = root.resolve()
    metadata = json.loads(run(["cargo", "metadata", "--locked", "--offline", "--no-deps",
                               "--format-version", "1"], root))
    packages = {Path(p["manifest_path"]).resolve(): p for p in metadata["packages"]}
    target = next(p for p in packages.values() if p["name"] == SETTINGS["package"])
    visited: set[Path] = set()
    pending = [Path(target["manifest_path"]).resolve()]
    inputs = {"Cargo.toml", "Cargo.lock", "formal/lean-toolchain",
              "scripts/check_rust_extraction.py"}
    while pending:
        manifest = pending.pop()
        if manifest in visited:
            continue
        visited.add(manifest)
        require(manifest in packages, f"dependency outside workspace: {manifest}")
        crate = manifest.parent
        require(crate.is_relative_to(root.resolve()), f"external crate: {crate}")
        for file in crate.rglob("*"):
            require(not file.is_symlink(), f"linked crate input: {file}")
            if file.is_file():
                inputs.add(file.relative_to(root).as_posix())
        for dependency in packages[manifest]["dependencies"]:
            if dependency["kind"] == "dev":
                continue
            require(dependency.get("path") is not None and dependency["source"] is None,
                    f"registry/git dependency needs a closure policy: {dependency['name']}")
            pending.append(Path(dependency["path"]).resolve() / "Cargo.toml")
    for directory in [root / ".cargo"]:
        if directory.exists():
            inputs.update(p.relative_to(root).as_posix() for p in directory.rglob("*") if p.is_file())
    inputs.update(p.name for p in root.glob("rust-toolchain*"))
    return {relative: sha(root / relative) for relative in sorted(inputs)}


def check(root: Path) -> dict:
    record = json.loads((root / RECORD).read_text())
    require(set(record) == {"schema_version", "status", "proofs", "settings", "tools",
                            "inputs", "artifacts", "limitations"}, "unknown extraction schema")
    require(record["schema_version"] == 1 and record["status"] == "generated_unverified" and
            record["proofs"] == [], "M2 feasibility cannot promote a production proof")
    require(record["settings"] == SETTINGS, "changed extraction target/features/options")
    require(set(record["tools"]) == {"aeneas", "charon", "rust_commit", "aeneas_lean_toolchain"},
            "unknown extraction tool schema")
    require(record["tools"]["aeneas"] == AENEAS and record["tools"]["charon"] == CHARON and
            record["tools"]["rust_commit"] == RUST and
            record["tools"]["aeneas_lean_toolchain"] == "leanprover/lean4:v4.31.0",
            "changed extractor/compiler pin")
    require(record["inputs"] == source_inputs(root), "stale Rust dependency/source inventory")
    require(set(record["artifacts"]) == set(ARTIFACTS), "missing/extra generated artifact")
    for relative, expected in record["artifacts"].items():
        path = root / "formal/extraction" / relative
        require(sha(path) == expected, f"stale generated artifact: {relative}")
        require(re.search(r"\b(?:axiom|sorry|admit|opaque)\b", path.read_text()) is None,
                f"unsupported generated declaration: {relative}")
    return record


def regenerate(root: Path, aeneas_root: Path, write: bool) -> dict:
    # Build/install the binaries according to pinned upstream instructions before
    # calling this. Versions and source revisions are checked; bootstrap binary
    # provenance remains an explicit assumption of this unverified trial.
    charon_root = aeneas_root / "charon"
    for checkout, revision in [(aeneas_root, AENEAS), (charon_root, CHARON)]:
        require(run(["git", "rev-parse", "HEAD"], checkout).strip() == revision,
                f"wrong extractor checkout: {checkout}")
        require(not run(["git", "status", "--porcelain", "--untracked-files=normal"], checkout).strip(),
                f"dirty extractor checkout: {checkout}")
    require(CHARON in (aeneas_root / "charon-pin").read_text(), "incompatible Charon pin")
    aeneas = aeneas_root / "bin/aeneas"
    charon = charon_root / "bin/charon"
    require(AENEAS[:8] in run([str(aeneas), "-version"], root), "wrong Aeneas binary")
    require(CHARON in run([str(charon), "version"], root), "wrong Charon binary")
    rust = run(["rustc", f"+{SETTINGS['rust_toolchain']}", "-vV"], root)
    require(f"commit-hash: {RUST}\n" in rust and f"host: {SETTINGS['target']}\n" in rust,
            "wrong Rust compiler/host for this feasibility trial")
    before = source_inputs(root)
    report = root / "formal/.lake/extraction-report.json"
    report.parent.mkdir(parents=True, exist_ok=True)
    report.unlink(missing_ok=True)
    with tempfile.TemporaryDirectory(prefix="tracker-extraction-") as temporary:
        work = Path(temporary)
        env = environment()
        # Always force compilation; a reused Cargo build must not suppress Charon.
        env["CARGO_TARGET_DIR"] = str(work / "target")
        llbc = work / "rustytracker_play.llbc"
        run([str(charon), "cargo", "--preset=aeneas", "--sysroot", "default",
             "--start-from", SETTINGS["start_from"], "--dest-file", str(llbc), "--",
             "--locked", "--package", SETTINGS["package"], "--lib", "--target", SETTINGS["target"]],
            root, env)
        generated = work / "generated"
        run([str(aeneas), *SETTINGS["aeneas_options"], "-dest", str(generated), str(llbc)], root, env)
        artifacts = {name: sha(generated / name) for name in ARTIFACTS}
        for name in ARTIFACTS:
            text = (generated / name).read_text()
            require(not re.search(r"\b(?:axiom|sorry|admit|opaque)\b", text),
                    f"unsupported generated output: {name}")
        require(before == source_inputs(root), "source/dependency changed during extraction")
        if write:
            record = {
                "schema_version": 1, "status": "generated_unverified", "proofs": [],
                "settings": SETTINGS,
                "tools": {"aeneas": AENEAS, "charon": CHARON, "rust_commit": RUST,
                          "aeneas_lean_toolchain": (aeneas_root / "backends/lean/lean-toolchain").read_text().strip()},
                "inputs": before, "artifacts": artifacts,
                "limitations": ["This inventory gate alone certifies no refinement; use check_wav_proof.py for audited production binding.",
                                "Source translation uses nightly, not the application MSRV compiler.",
                                "Only aarch64-apple-darwin/default features/default sysroot were exercised.",
                                "The separate proof package uses the reviewed Lean/Mathlib 4.34.1 backend port.",
                                "Extractor binaries and shipped Rust standard-library models remain trusted inputs."],
            }
            for name in ARTIFACTS:
                dest = root / "formal/extraction" / name
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(generated / name, dest)
            (root / RECORD).write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
        else:
            record = check(root)
            require(artifacts == record["artifacts"], "regeneration changed Lean artifact")
        result = {"status": "regenerated_unverified", "proofs": [], "inputs": len(before),
                  "artifacts": artifacts, "rustc": rust,
                  "binary_sha256": {str(p): sha(p) for p in [aeneas, charon, charon_root / "bin/charon-driver"]},
                  "llbc_sha256": sha(llbc)}
        report.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")
        return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--aeneas-root", type=Path)
    parser.add_argument("--write", action="store_true", help="regenerate artifacts and reset trial fingerprints; no proof promotion")
    args = parser.parse_args()
    try:
        root = args.root.resolve()
        require(not args.write or args.aeneas_root is not None, "--write requires --aeneas-root")
        if args.aeneas_root is not None:
            result = regenerate(root, args.aeneas_root.resolve(), args.write)
            print(f"Extraction regenerated: {result['inputs']} inputs; inventory check alone certifies no proof")
        else:
            record = check(root)
            print(f"Extraction fingerprints valid: {len(record['inputs'])} inputs; inventory check alone certifies no proof")
        return 0
    except (ExtractionError, OSError, KeyError, ValueError, StopIteration) as error:
        (args.root / "formal/.lake/extraction-report.json").unlink(missing_ok=True)
        print(f"Extraction check FAILED: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
