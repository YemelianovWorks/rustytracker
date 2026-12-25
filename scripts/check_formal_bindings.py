#!/usr/bin/env python3
"""Build and audit published Lean proofs; validate recorded source bindings."""

from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import tomllib

ALLOWED_AXIOMS = {"propext", "Quot.sound", "Classical.choice"}
BINDINGS = {"model_only", "conformance_tested", "rust_extracted", "cpp_semantics_bound"}
STATUSES = {"planned", "proved", "broken", "stale"}
NAME = re.compile(r"[A-Za-z_][A-Za-z_0-9]*(?:\.[A-Za-z_][A-Za-z_0-9]*)*\Z")
SHA256 = re.compile(r"[0-9a-f]{64}\Z")
REVISION = re.compile(r"[0-9a-f]{40}\Z")
AUDIT_PREFIX = "TRACKER_AUDIT_JSON:"


class GateError(Exception):
    """A failed proof/metadata/reference gate."""


def require(condition: bool, message: str) -> None:
    if not condition:
        raise GateError(message)


def fields(value: object, expected: set[str], context: str) -> dict:
    require(isinstance(value, dict), f"{context}: expected table")
    require(set(value) == expected, f"{context}: missing/unknown fields: {set(value) ^ expected}")
    return value


def strings(value: object, context: str) -> list[str]:
    require(isinstance(value, list) and all(isinstance(x, str) and x for x in value),
            f"{context}: expected list of nonempty strings")
    require(len(value) == len(set(value)), f"{context}: duplicate entries")
    return value


def local_path(root: Path, relative: str) -> Path:
    require(isinstance(relative, str) and bool(relative), "expected relative path")
    path = Path(relative)
    require(not path.is_absolute() and ".." not in path.parts, f"unsafe path: {relative}")
    resolved = (root / path).resolve()
    require(resolved.is_relative_to(root.resolve()), f"path escapes repository: {relative}")
    return resolved


def digest(path: Path) -> str:
    require(path.is_file(), f"missing source/evidence file: {path}")
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run(argv: list[str], cwd: Path, timeout: int = 180) -> str:
    try:
        result = subprocess.run(argv, cwd=cwd, text=True, capture_output=True,
                                timeout=timeout, check=False)
    except (OSError, subprocess.TimeoutExpired) as error:
        raise GateError(f"command unavailable/timed out: {argv}: {error}") from error
    require(result.returncode == 0,
            f"command failed ({result.returncode}): {' '.join(argv)}\n"
            f"{result.stdout}\n{result.stderr}")
    return result.stdout


def load_manifest(root: Path) -> dict:
    config = tomllib.loads((root / "formal/coverage.toml").read_text())
    fields(config, {"schema_version", "catalog", "root_module", "audit_module", "toolchain",
                    "compiler_commit", "lake_manifest_sha256", "allowed_axioms", "reference",
                    "families", "proofs", "auxiliary_inventory"}, "coverage")
    require(type(config["schema_version"]) is int and config["schema_version"] == 1,
            "unsupported coverage schema")
    require(config["root_module"] == "Tracker" and config["audit_module"] == "Tracker.Audit",
            "unexpected proof root/auditor")
    require(set(strings(config["allowed_axioms"], "allowed_axioms")) == ALLOWED_AXIOMS,
            "axiom allowlist must match the fixed trust policy")
    pin = config["toolchain"]
    require(isinstance(pin, str) and re.fullmatch(r"leanprover/lean4:v\d+\.\d+\.\d+", pin),
            "toolchain must pin a stable Lean release")
    require((root / "formal/lean-toolchain").read_text().strip() == pin,
            "project toolchain differs from coverage pin")
    require(isinstance(config["compiler_commit"], str) and REVISION.fullmatch(config["compiler_commit"]),
            "compiler commit must be pinned")
    require(isinstance(config["lake_manifest_sha256"], str) and
            SHA256.fullmatch(config["lake_manifest_sha256"]), "invalid Lake manifest fingerprint")
    lake_manifest = root / "formal/lake-manifest.json"
    require(digest(lake_manifest) == config["lake_manifest_sha256"], "stale Lake dependency manifest")
    # M0 intentionally has no external Lean dependencies. Adding one requires a schema/policy review.
    require(json.loads(lake_manifest.read_text())["packages"] == [],
            "external Lean dependencies not supported by the M0 trust inventory")
    catalog = local_path(root, config["catalog"]).read_text()
    ids = re.findall(r"^\| ((?:CORE|EDIT|CODEC|PLAY|DSP|API|RT|UI|MILKY)-\d{2}) \|", catalog, re.M)
    require(bool(ids) and len(ids) == len(set(ids)), "catalog IDs missing/duplicated")
    require(isinstance(config["families"], list), "families must be an array")
    families = {}
    for entry in config["families"]:
        fields(entry, {"id", "status"}, "family")
        require(isinstance(entry["id"], str) and entry["id"] not in families, "duplicate family")
        require(entry["status"] in STATUSES, f"{entry['id']}: unknown status")
        require(entry["status"] not in {"broken", "stale"}, f"{entry['id']}: broken/stale family")
        families[entry["id"]] = entry["status"]
    require(set(families) == set(ids), "coverage families differ from theorem catalog")
    fields(config["reference"], {"revision", "required"}, "reference")
    require(isinstance(config["reference"]["revision"], str) and
            REVISION.fullmatch(config["reference"]["revision"]), "reference revision must be pinned")
    require(type(config["reference"]["required"]) is bool, "reference.required must be boolean")
    require(isinstance(config["proofs"], list) and bool(config["proofs"]), "no published proofs")
    declarations = set()
    for proof in config["proofs"]:
        fields(proof, {"id", "declaration", "module", "status", "binding", "profile", "preconditions",
                       "assumptions", "dependencies", "sources", "targets", "toolchain",
                       "build_settings", "extraction", "evidence"}, "proof")
        require(proof["id"] == "BOOTSTRAP-01" or proof["id"] in families, "unknown proof family")
        require(proof["status"] == "proved", "published proof must have proved status")
        for key in ("declaration", "module"):
            require(isinstance(proof[key], str) and NAME.fullmatch(proof[key]), f"invalid {key}")
            require(proof[key].startswith("Tracker.") and not proof[key].startswith("Tracker.Audit"),
                    f"{key}: must belong to proof package")
        require(proof["declaration"] not in declarations, "duplicate proof declaration")
        declarations.add(proof["declaration"])
        require(proof["binding"] in BINDINGS, "unknown binding level")
        require(proof["binding"] == "model_only",
                "production binding verification is pending: only model_only declaration records are accepted; "
                "M1 finite conformance has a separate report")
        require(isinstance(proof["profile"], str) and proof["profile"], "proof profile missing")
        for key in ("preconditions", "assumptions", "dependencies", "evidence"):
            strings(proof[key], key)
        require(set(proof["dependencies"]) <= set(families), "unknown family dependency")
        require(proof["toolchain"] == pin, "proof toolchain differs from package pin")
        require(isinstance(proof["build_settings"], dict) and proof["build_settings"],
                "missing build settings")
        require(isinstance(proof["extraction"], dict) and proof["extraction"], "missing extraction record")
        require(proof["evidence"], "published proof has no evidence references")
        for evidence in proof["evidence"]:
            digest(local_path(root, evidence))
        require(isinstance(proof["sources"], list) and proof["sources"], "proof has no source fingerprints")
        source_keys = set()
        for source in proof["sources"]:
            fields(source, {"origin", "path", "sha256"}, "source")
            require(source["origin"] in {"repo", "reference"}, "unknown source origin")
            require(isinstance(source["sha256"], str) and SHA256.fullmatch(source["sha256"]),
                    "invalid source fingerprint")
            local_path(root, source["path"])
            key = (source["origin"], source["path"])
            require(key not in source_keys, "duplicate source fingerprint")
            source_keys.add(key)
        own_source = "formal/" + proof["module"].replace(".", "/") + ".lean"
        require(("repo", own_source) in source_keys, "proof module lacks source fingerprint")
        require(isinstance(proof["targets"], list), "targets must be an array")
        for target in proof["targets"]:
            fields(target, {"origin", "path", "symbol"}, "production target")
            require((target["origin"], target["path"]) in source_keys, "target lacks source fingerprint")
            require(isinstance(target["symbol"], str) and target["symbol"], "target symbol missing")
        require(proof["extraction"] == {"tool": "none"},
                "model-only proof must not claim an implemented extractor")
    require(any(p["id"] == "BOOTSTRAP-01" for p in config["proofs"]), "missing bootstrap proof")
    for family, status in families.items():
        proved = any(p["id"] == family for p in config["proofs"])
        require(proved == (status == "proved"), f"{family}: family/proof status mismatch")
    fields(config["auxiliary_inventory"], {"path", "sha256"}, "auxiliary inventory")
    auxiliary_path = local_path(root, config["auxiliary_inventory"]["path"])
    require(digest(auxiliary_path) == config["auxiliary_inventory"]["sha256"], "stale auxiliary inventory")
    auxiliary = fields(json.loads(auxiliary_path.read_text()), {"schema_version", "declarations"}, "auxiliary file")
    require(auxiliary["schema_version"] == 1 and isinstance(auxiliary["declarations"], list), "auxiliary schema")
    auxiliary_names = set()
    fingerprinted = {(s["origin"], s["path"]) for p in config["proofs"] for s in p["sources"]}
    for entry in auxiliary["declarations"]:
        fields(entry, {"declaration", "module"}, "auxiliary theorem")
        require(all(isinstance(entry[k], str) and NAME.fullmatch(entry[k]) for k in entry), "invalid auxiliary name")
        require(entry["declaration"].startswith("Tracker.") and entry["module"].startswith("Tracker.") and
                not entry["module"].startswith("Tracker.Audit"), "auxiliary outside proof package")
        require(entry["declaration"] not in declarations | auxiliary_names, "duplicate auxiliary theorem")
        auxiliary_names.add(entry["declaration"])
        own_source = "formal/" + entry["module"].replace(".", "/") + ".lean"
        require(("repo", own_source) in fingerprinted, "auxiliary module lacks source fingerprint")
    return config


def check_reference(config: dict, force: bool) -> tuple[Path | None, dict]:
    required = force or config["reference"]["required"] or any(
        s["origin"] == "reference" for p in config["proofs"] for s in p["sources"])
    directory = os.environ.get("MILKYTRACKER_ROOT")
    if not directory:
        require(not required, "required MilkyTracker reference is absent (set MILKYTRACKER_ROOT)")
        return None, {"status": "not_requested", "required": False,
                      "expected_revision": config["reference"]["revision"]}
    path = Path(directory).resolve()
    require(path.is_dir(), "MilkyTracker reference directory is absent")
    require(Path(run(["git", "rev-parse", "--show-toplevel"], path).strip()).resolve() == path,
            "MilkyTracker reference path must be the checkout root")
    revision = run(["git", "rev-parse", "HEAD"], path).strip()
    require(revision == config["reference"]["revision"], "MilkyTracker reference revision mismatch")
    require(not run(["git", "status", "--porcelain", "--untracked-files=normal",
                     "--ignore-submodules=none"], path).strip(),
            "MilkyTracker reference is dirty")
    submodules = run(["git", "submodule", "status", "--recursive"], path).splitlines()
    # Fixture-only M0 does not need initialized C++ build dependencies; report them explicitly.
    require(all(line.startswith((" ", "-")) for line in submodules), "reference submodule revision mismatch")
    return path, {"status": "revision_checked", "required": required, "revision": revision,
                  "submodules": submodules, "cpp_build": "separate_conformance_gate"}


def check_sources(root: Path, config: dict, reference: Path | None) -> None:
    for proof in config["proofs"]:
        for source in proof["sources"]:
            base = root if source["origin"] == "repo" else reference
            require(base is not None, "source binding requires MilkyTracker reference")
            path = local_path(base, source["path"])
            require(digest(path) == source["sha256"],
                    f"stale source binding: {source['origin']}:{source['path']}")


def check_proofs(root: Path, config: dict) -> dict:
    formal = root / "formal"
    version = run(["lake", "env", "lean", "--version"], formal).strip()
    expected_version = config["toolchain"].rsplit(":v", 1)[1]
    require(f"version {expected_version}," in version and config["compiler_commit"] in version,
            "actual Lean compiler differs from pinned release/commit")
    # Rebuild source instead of trusting old project oleans or cached axiom metadata.
    run(["lake", "clean"], formal)
    run(["lake", "build", "Tracker", "Tracker.Audit"], formal)
    declarations = [p["declaration"] for p in config["proofs"]]
    program = "import Tracker\nimport Tracker.Audit\n#tracker_audit " + " ".join(
        json.dumps(name) for name in declarations) + "\n"
    with tempfile.TemporaryDirectory(prefix="audit-", dir=formal / ".lake") as directory:
        probe = Path(directory) / "AuditRun.lean"
        probe.write_text(program)
        output = run(["lake", "env", "lean", str(probe)], formal)
    lines = [line.removeprefix(AUDIT_PREFIX) for line in output.splitlines() if line.startswith(AUDIT_PREFIX)]
    require(len(lines) == 1, "auditor produced no unique structured report")
    report = json.loads(lines[0])
    fields(report, {"schema_version", "lean_version", "modules", "theorems"}, "audit report")
    require(report["schema_version"] == 1 and report["lean_version"] == expected_version,
            "unexpected auditor schema/toolchain")
    imported = set(strings(report["modules"], "imported modules"))
    for source in (formal / "Tracker").rglob("*.lean"):
        module = ".".join(source.relative_to(formal).with_suffix("").parts)
        if not module.startswith("Tracker.Audit"):
            require(module in imported, f"proof root does not import module {module}")
    require(isinstance(report["theorems"], list), "auditor theorem inventory missing")
    audited = {}
    for theorem in report["theorems"]:
        fields(theorem, {"declaration", "module", "type", "axioms"}, "audited theorem")
        name = theorem["declaration"]
        require(isinstance(name, str) and name not in audited, "duplicate audited theorem")
        forbidden = set(strings(theorem["axioms"], "axioms")) - ALLOWED_AXIOMS
        require(not forbidden, f"{name}: disallowed transitive axioms: {sorted(forbidden)}")
        audited[name] = theorem
    auxiliary = json.loads(local_path(root, config["auxiliary_inventory"]["path"]).read_text())["declarations"]
    expected = set(declarations) | {p["declaration"] for p in auxiliary}
    require(set(audited) == expected, "unlisted or missing published theorem in proof root")
    for proof in config["proofs"] + auxiliary:
        require(audited[proof["declaration"]]["module"] == proof["module"], "proof module mismatch")
    report["published_count"] = len(declarations)
    report["auxiliary_count"] = len(auxiliary)
    report["compiler"] = version
    return report


def check(root: Path, require_reference: bool = False) -> dict:
    # Remove stale success evidence even if validation subsequently fails.
    report_path = root / "formal/.lake/formal-report.json"
    report_path.unlink(missing_ok=True)
    config = load_manifest(root)
    reference, reference_report = check_reference(config, require_reference)
    check_sources(root, config, reference)
    audit = check_proofs(root, config)
    require(digest(root / "formal/lake-manifest.json") == config["lake_manifest_sha256"],
            "Lake dependency manifest changed during proof build")
    check_sources(root, config, reference)
    require(digest(local_path(root, config["auxiliary_inventory"]["path"])) ==
            config["auxiliary_inventory"]["sha256"], "auxiliary inventory changed during build")
    summary = {
        "schema_version": 1, "status": "passed", "toolchain": config["toolchain"],
        "proofs_by_binding": dict(Counter(p["binding"] for p in config["proofs"])),
        "families_by_status": dict(Counter(f["status"] for f in config["families"])),
        "bootstrap_proofs": sum(p["id"] == "BOOTSTRAP-01" for p in config["proofs"]),
        "allowed_axioms": sorted(ALLOWED_AXIOMS), "reference": reference_report, "audit": audit,
        "conformance": {"status": "not_run_by_proof_gate", "executed_cases": 0,
                        "runner": "scripts/check_formal_conformance.py"},
    }
    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(json.dumps(summary, indent=2) + "\n")
    return summary


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-reference", action="store_true")
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    try:
        report = check(root, args.require_reference)
    except (GateError, OSError, ValueError, KeyError, TypeError) as error:
        print(f"formal gate FAILED: {error}", file=sys.stderr)
        return 1
    print(f"formal gate passed: {report['bootstrap_proofs']} bootstrap proof; "
          f"{report['families_by_status'].get('planned', 0)} theorem families planned; "
          f"{report['families_by_status'].get('proved', 0)} families proved in the model; "
          f"bindings={report['proofs_by_binding']}; conformance=separate gate")
    print(f"audit evidence: {root / 'formal/.lake/formal-report.json'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
