#!/usr/bin/env python3
"""Bounded M1 comparisons of Lean, production Rust APIs, and pinned MilkyTracker.

This is test evidence. No theorem is promoted to a production binding level.
Known full-observation differences remain counterexamples in the report.
"""
from __future__ import annotations

import argparse
from collections import Counter
import copy
import json
import os
from pathlib import Path
import platform
import random
import re
import shutil
import sys
import tempfile
import time
import tomllib

from check_formal_bindings import GateError, check_reference, digest, require, run

ROOT = Path(__file__).resolve().parents[1]
SEED = 0x52544D31
BUDGET = {"cases": 512, "input_bytes": 1048576, "pcm_frames_per_sample": 4096,
          "rows": 64, "channels": 32, "instruments": 2, "playback_frames": 0,
          "runner_seconds": 60, "build_seconds": 240, "total_seconds": 600}
GAPS = [
    "MOD fadeout: Rust/model retain 65535; MilkyTracker loader stores 0. Full metadata equivalence fails.",
    "MOD two-frame sample: MilkyTracker drops PCM and its owned slot; Rust/model retain them.",
    "XModule.createEmptySong has no pattern/editor note maps; only shared header/pool shape is compared with C++.",
    "C++ scalar arithmetic/UTF-8/core indexing are not exposed by this adapter.",
    "Effects, nonempty envelopes, vibrato, loops, multi-slot assets, malformed codec inputs, stereo, playback and C++ writers are pending.",
    "RustySynth has a proved model-domain witness; no synthesizer runner is executed in M1.",
]


def dataset() -> list[dict]:
    rng = random.Random(SEED)
    cases = [{"op": "empty", "channels": c} for c in [0, 1, 8, 32, 33]]
    for rows, channels in [(0, 0), (1, 1), (64, 8), (64, 32)]:
        for row, column in [(0, 0), (max(0, rows - 1), max(0, channels - 1)),
                            (rows, 0), (0, channels), (rows, channels)]:
            cases.append(dict(op="index", rows=rows, channels=channels, row=row, column=column))
    for _ in range(48):
        cases.append(dict(op="index", rows=rng.randrange(65), channels=rng.randrange(33),
                          row=rng.randrange(66), column=rng.randrange(34)))
    cases += [dict(op="note", octave=o, semitone=s) for o in [*range(10), 255] for s in range(12)]
    for text in ["", "abcde", "яїabc", "a😀b", "é" * 12, "a" * 23, "😀a😀b"]:
        for capacity in [0, 1, 4, 20, 22]:
            cases.append(dict(op="text", text=text, capacity=capacity))
    for bits in [8, 16, 32, 64]:
        max_value = (1 << bits) - 1
        for kind in ["add", "mul"]:
            for a, b in [(0, 0), (max_value, 0), (max_value, 1), (max_value, 2),
                         (1 << (bits - 1), 2), (rng.randrange(max_value + 1), rng.randrange(max_value + 1))]:
                cases.append(dict(op="word", bits=bits, kind=kind, a=a, b=b))
    for format_name in ["xm", "mod"]:
        for n in range(8):
            channels = [1, 4, 8, 32][n % 4] if format_name == "xm" else 4
            rows = [1, 2, 16, 64][n % 4] if format_name == "xm" else 64
            count = 0 if n == 0 else 1 if n < 4 else 2
            instruments = []
            for i in range(count):
                bits = 16 if format_name == "xm" and n % 2 else 8
                limit = 1 << (bits - 1)
                pcm = [-limit, limit - 1, 0, 1] + [rng.randrange(-limit, limit) for _ in range(n * 2)]
                if format_name == "xm" and n == 2:
                    pcm = []  # Named empty asset must remain observable.
                instruments.append(dict(name=f"Voice-{i}", sample=dict(name=f"Wave-{i}", bits=bits, pcm=pcm)))
            cells = [] if not count else [[49, 1], [50, 0]]
            if count == 2:
                cells += [[51, 2], [52, 0]]
            cells = cells[:rows * channels]
            if format_name == "xm" and rows * channels > len(cells) and count:
                cells.append([121, 0])
            cases.append(dict(op="module", id=f"{format_name}-{n}", format=format_name,
                              channels=channels, rows=rows, title=f"M1-{format_name}-{n}",
                              cells=cells, instruments=instruments))
    cases.append(dict(op="module", id="mod-short-sample", format="mod", channels=4, rows=64,
                      title="", cells=[], instruments=[dict(name="", sample=dict(name="", bits=8, pcm=[0, 0]))],
                      expected_gap="MOD-SHORT-SAMPLE-01"))
    for i, case in enumerate(cases):
        case.setdefault("id", f"scalar-{i}")
    return cases


def differences(a, b, path="$", limit=None) -> list[dict]:
    if type(a) is not type(b):
        return [{"path": path, "expected": a, "actual": b}]
    result = []
    if isinstance(a, dict):
        if set(a) != set(b):
            return [{"path": path + ".keys", "expected": sorted(a), "actual": sorted(b)}]
        for key in sorted(a):
            result += differences(a[key], b[key], f"{path}.{key}", limit)
            if limit is not None and len(result) >= limit:
                break
    elif isinstance(a, list):
        if len(a) != len(b):
            return [{"path": path + ".length", "expected": len(a), "actual": len(b)}]
        for i, (x, y) in enumerate(zip(a, b, strict=True)):
            result += differences(x, y, f"{path}[{i}]", limit)
            if limit is not None and len(result) >= limit:
                break
    elif a != b:
        result.append({"path": path, "expected": a, "actual": b})
    return result if limit is None else result[:limit]


def padding_sample(s: dict) -> bool:
    zero = ["length", "loop_start", "loop_length", "loop_kind", "finetune", "relative_note", "sample_type"]
    return (s["name"] == "" and s["pcm"] == [] and s["bits"] == 8 and
            all(s[k] == 0 for k in zero) and s["volume"] in [0, 255] and
            s["pan"] in [0, 128] and s["flags"] in [0, 1, 3] and s["fadeout"] in [0, 65535])


def canonical(raw: dict, instrument_count: int) -> dict:
    """One common file observation relation, with explicit padding admission.

    Preserves sample metadata/complete PCM, slot positions and all 96 mappings.
    Only admitted empty allocation padding is removed. Meaningful hidden cells,
    orphan assets, tail instruments and unknown fields fail instead of disappearing.
    """
    require(set(raw) == {"header", "orders", "patterns", "instruments", "samples"}, "module observation keys")
    raw = copy.deepcopy(raw)
    active = raw["header"]["active"]
    used = set()
    for pattern in raw["patterns"]:
        allocated = pattern["allocated"]
        require(allocated >= active, "allocated/active shape")
        require(len(pattern["cells"]) == pattern["rows"] * allocated, "cell storage shape")
        cells = []
        for row in range(pattern["rows"]):
            for column in range(allocated):
                c = pattern["cells"][row * allocated + column]
                require(len(c) == 2 + pattern["effect_slots"] * 2 and not any(c[2:]), "unsupported effect observation")
                if column >= active:
                    require(not any(c), "meaningful hidden cell cannot normalize")
                else:
                    require(c[1] <= instrument_count, "cell references padded instrument")
                    cells.append(c[:2] + [0, 0, 0, 0])
        pattern.update(allocated=active, effect_slots=2, cells=cells)
    instruments = []
    require(len(raw["instruments"]) >= instrument_count, "missing instrument")
    for index, inst in enumerate(raw["instruments"]):
        for key in ["volume_envelope", "pan_envelope"]:
            e = inst[key]
            require(e["point_count"] == 0 and not any(e[k] for k in ["sustain", "loop_start", "loop_end", "flags"])
                    and all(p == [0, 0] for p in e["points"]), "unsupported envelope observation")
            e["points"] = []  # Only unused zero records in a disabled envelope.
        require(inst["vibrato"] == [0, 0, 0, 0], "unsupported vibrato observation")
        if index >= instrument_count:
            require(inst["name"] == "" and inst["fadeout"] in [0, 65535], "meaningful tail instrument")
            # Upstream inactive trailing instruments have no owned slots but
            # zero-filled snum arrays. Zero is not resolved as an owned asset.
            # Active cells have already been checked not to name these entries.
            if inst["slots"] == [] and all(n in [None, 0] for n in inst["note_map"]):
                continue
            for n in [*inst["slots"], *inst["note_map"]]:
                require(n is None or (0 <= n < len(raw["samples"]) and padding_sample(raw["samples"][n])),
                        "tail instrument has meaningful asset")
            continue
        require(len(inst["slots"]) <= 16 and len(inst["note_map"]) == 96, "slot/note map shape")
        slots = inst.pop("slots")
        assets = []
        for n in slots:
            if n is not None:
                require(0 <= n < len(raw["samples"]), "dangling sample slot")
                used.add(n)
            assets.append(None if n is None else raw["samples"][n])
        inst["assets"] = assets + [None] * (16 - len(assets))
        mapped = []
        for n in inst["note_map"]:
            mapped.append(None if n is None else slots.index(n) if n in slots else {"unowned": n})
        inst["note_map"] = mapped
        instruments.append(inst)
    require(all(n in used or padding_sample(s) for n, s in enumerate(raw["samples"])),
            "meaningful orphan sample cannot normalize")
    return {"header": raw["header"], "orders": raw["orders"],
            "patterns": raw["patterns"], "instruments": instruments}


def classify(case: dict, diff: list[dict]) -> str:
    if case.get("expected_gap") == "MOD-SHORT-SAMPLE-01" and diff and all(
        (d["path"] == "$.instruments[0].assets[0]" and isinstance(d["expected"], dict)
         and d["expected"]["pcm"] == [0, 0] and d["actual"] is None) or
        (re.fullmatch(r"\$\.instruments\[0\]\.note_map\[\d+\]", d["path"])
         and d["expected"] == 0 and d["actual"] == {"unowned": 0}) or
        (d["path"] == "$.instruments[0].fadeout" and d["expected"] == 65535 and d["actual"] == 0)
        for d in diff):
        return "MOD-SHORT-SAMPLE-01"
    if case.get("format") == "mod" and diff and all(
        re.fullmatch(r"\$\.instruments\[\d+\](?:\.assets\[0\])?\.fadeout", d["path"])
        and d["expected"] == 65535 and d["actual"] == 0 for d in diff):
        return "MOD-FADEOUT-01"
    return "unexpected"


def write_json(path: Path, value) -> None:
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")


def observe_batch(cases: list[dict], directory: Path, cpp: Path | None) -> tuple[list, list, dict]:
    directory.mkdir(parents=True, exist_ok=True)
    input_path = directory / "cases.json"
    write_json(input_path, cases)
    require(len(cases) <= BUDGET["cases"] and input_path.stat().st_size <= BUDGET["input_bytes"], "dataset budget")
    rust = json.loads(run(["cargo", "run", "--quiet", "--locked", "-p", "rustytracker-cli", "--example",
                          "formal_observer", "--", str(input_path), str(directory)], ROOT, BUDGET["runner_seconds"]))
    write_json(directory / "rust.json", rust)
    lean = json.loads(run(["lake", "env", "lean", "--run", "tools/LeanObserver.lean", str(input_path)],
                         ROOT / "formal", BUDGET["runner_seconds"]))
    write_json(directory / "lean.json", lean)
    require(len(lean) == len(rust) == len(cases), "runner result count")
    reference = {}
    if cpp:
        for case in cases:
            if case["op"] == "module":
                output = json.loads(run([str(cpp), str(directory / f"{case['id']}.{case['format']}")],
                                        ROOT, BUDGET["runner_seconds"]))
            elif case["op"] == "empty" and 1 <= case["channels"] <= 32:
                output = json.loads(run([str(cpp), "--empty", str(case["channels"])], ROOT, BUDGET["runner_seconds"]))
            else:
                continue
            reference[case["id"]] = output
        write_json(directory / "cpp.json", reference)
    return lean, rust, reference


def compare(cases, lean, rust, reference) -> dict:
    compared, equal, known = [], [], []
    for case, l, r in zip(cases, lean, rust, strict=True):
        if case["op"] != "module":
            diff = differences(l, r)
            require(not diff, f"{case['id']}: Lean/Rust: {diff}")
        else:
            diff = differences(l["before"], r["before"])
            require(not diff, f"{case['id']}: core construction: {diff}")
            count = len(case["instruments"])
            expected = canonical(l["projected"], count)
            diff = differences(expected, canonical(r["persisted"], count))
            require(not diff, f"{case['id']}: Rust serialization: {diff}")
            if case["id"] in reference:
                diff = differences(expected, canonical(reference[case["id"]], count))
                compared.append(case["id"])
                if diff:
                    kind = classify(case, diff)
                    require(kind != "unexpected", f"{case['id']}: C++: {diff}")
                    known.append({"case": case["id"], "classification": kind, "differences": diff})
                else:
                    equal.append(case["id"])
        if case["op"] == "empty" and case["id"] in reference:
            c = reference[case["id"]]
            require(c["header"] == l["ok"]["header"] and c["orders"] == [0], "C++ empty shared header")
            require(len(c["instruments"]) == 128 and len(c["samples"]) == 2048 and c["patterns"] == [],
                    "C++ empty constructor shape changed; reassess editor gap")
    return {"lean_rust_cases_equal": len(cases), "three_way_file_cases": len(compared),
            "three_way_file_cases_equal": len(equal), "equal_case_ids": equal, "known_mismatches": known,
            "cpp_empty_shape_cases": sum(c["op"] == "empty" and c["id"] in reference for c in cases)}


def build_cpp(reference: Path) -> tuple[Path, dict]:
    build = ROOT / "formal/.lake/milky-build"
    run(["cmake", "-S", str(ROOT / "formal/tools/milky"), "-B", str(build),
         f"-DMILKYTRACKER_ROOT={reference}", "-DCMAKE_BUILD_TYPE=Release",
         "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON"], ROOT, BUDGET["build_seconds"])
    run(["cmake", "--build", str(build), "--clean-first", "--parallel", "2"], ROOT, BUDGET["build_seconds"])
    cache = (build / "CMakeCache.txt").read_text()
    compiler = re.search(r"^CMAKE_CXX_COMPILER:FILEPATH=(.+)$", cache, re.M)
    require(compiler is not None, "C++ compiler inventory missing")
    files = run(["git", "ls-files", "src/milkyplay"], reference).splitlines()
    hashes = {p: digest(reference / p) for p in files if (reference / p).is_file()}
    return build / "milky_observer", {"compiler": run([compiler[1], "--version"], ROOT).strip(),
        "cmake": run(["cmake", "--version"], ROOT).strip(),
        "settings": {"cmake_build_type": "Release", "standard": "C++17", "defines": ["MILKYTRACKER"]},
        "flags": {key: value for key, value in re.findall(
            r"^(CMAKE_(?:CXX_FLAGS(?:_RELEASE)?|OSX_SYSROOT|OSX_ARCHITECTURES)):[^=]+=(.*)$", cache, re.M)},
        "source_sha256": hashes, "cache_sha256": digest(build / "CMakeCache.txt"),
        "compile_commands_sha256": digest(build / "compile_commands.json")}


def mutation_checks(cases, lean) -> list[str]:
    case = next(c for c in cases if c["op"] == "module" and c["format"] == "xm" and len(c["instruments"]) == 2)
    raw = lean[cases.index(case)]["projected"]
    expected = canonical(raw, 2)
    mutations = {
        "pcm": lambda m: m["samples"][0]["pcm"].__setitem__(0, 0),
        "note-map": lambda m: m["instruments"][0]["note_map"].__setitem__(48, None),
        "cell-index": lambda m: m["patterns"][0]["cells"].__setitem__(0, [0, 0, 0, 0, 0, 0]),
        "sample-name": lambda m: m["samples"][0].__setitem__("name", "changed"),
        "metadata": lambda m: m["samples"][0].__setitem__("pan", 42),
        "ghost-orphan": lambda m: m["samples"].append({**m["samples"][0], "name": "orphan"}),
        "hidden-cell": lambda m: m["patterns"][0]["cells"].append([49, 1, 0, 0, 0, 0]),
    }
    detected = []
    for name, mutate in mutations.items():
        changed = copy.deepcopy(raw)
        mutate(changed)
        try:
            diff = differences(expected, canonical(changed, 2))
        except GateError:
            diff = [{"path": "admission"}]
        require(bool(diff), f"undetected comparison mutation: {name}")
        detected.append(name)
    for scalar, key, value in [("text", "text", "broken"), ("word", "value", 42), ("index", "ok", 42)]:
        i = next(i for i, c in enumerate(cases) if c["op"] == scalar)
        changed = {**lean[i], key: value}
        require(bool(differences(lean[i], changed)), f"undetected scalar mutation: {scalar}")
        detected.append(scalar)
    # A known mismatch must never mask a later unexpected difference.
    short = next(c for c in cases if c.get("expected_gap") == "MOD-SHORT-SAMPLE-01")
    a = {"instruments": [{"note_map": [0] * 96}], "patterns": [0]}
    b = {"instruments": [{"note_map": [{"unowned": 0}] * 96}], "patterns": [1]}
    require(classify(short, differences(a, b)) == "unexpected", "known gap hid later mismatch")
    detected.append("known-gap-plus-late-mismatch")
    return detected


def check(force_reference: bool) -> dict:
    started = time.monotonic()
    report_path = ROOT / "formal/.lake/conformance-report.json"
    report_path.unlink(missing_ok=True)
    config = tomllib.loads((ROOT / "formal/coverage.toml").read_text())
    sources = ["Cargo.lock", "Cargo.toml", "formal/Tracker.lean", "formal/lean-toolchain",
               "formal/lake-manifest.json", "formal/coverage.toml", "formal/auxiliary-theorems.json",
               "scripts/check_formal_bindings.py", "scripts/check_formal_conformance.py",
               "crates/rustytracker-cli/examples/formal_observer.rs"]
    for crate in ["core", "xm", "mod", "cli"]:
        sources.append(f"crates/rustytracker-{crate}/Cargo.toml")
    sources += [str(p.relative_to(ROOT)) for base in ["formal/Tracker", "formal/tools",
                "crates/rustytracker-core/src", "crates/rustytracker-xm/src", "crates/rustytracker-mod/src",
                "crates/rustytracker-cli/src"] for p in sorted((ROOT / base).rglob("*")) if p.is_file()]
    source_hashes = {p: digest(ROOT / p) for p in sources}
    reference, ref_report = check_reference(config, force_reference)
    if reference:
        require(all(s.startswith(" ") for s in ref_report["submodules"]), "M1 needs initialized pinned submodules")
    run(["lake", "build", "Tracker"], ROOT / "formal", BUDGET["build_seconds"])
    run(["cargo", "build", "--locked", "-p", "rustytracker-cli", "--example", "formal_observer"], ROOT, BUDGET["build_seconds"])
    cpp, cpp_build = build_cpp(reference) if reference else (None, {"status": "not_requested"})
    cases = dataset()
    artifacts = ROOT / "formal/.lake/conformance-artifacts"
    require(not artifacts.is_symlink(), "artifact directory must not be a symlink")
    with tempfile.TemporaryDirectory(prefix="conformance-", dir=ROOT / "formal/.lake") as temporary:
        work = Path(temporary)
        try:
            lean, rust, outputs = observe_batch(cases, work / "cases", cpp)
            results = compare(cases, lean, rust, outputs)
            results["comparison_mutations_detected"] = mutation_checks(cases, lean)
            minimized = []
            if results["known_mismatches"]:
                # Re-execute a reduced witness, preserving the full mismatch.
                # This is a small verified counterexample, not a global minimality claim.
                source = next(c for c in cases if c["id"] == results["known_mismatches"][0]["case"])
                small = {**source, "id": "reduced-mod-fadeout", "title": "", "cells": [],
                         "instruments": [{"name": "", "sample": {"name": "", "bits": 8, "pcm": [0, 0, 0, 0]}}]}
                l, r, c = observe_batch([small], work / "reduced", cpp)
                reduced = compare([small], l, r, c)
                require(bool(reduced["known_mismatches"]), "reduced mismatch did not reproduce")
                minimized = reduced["known_mismatches"]
            results["reduced_counterexamples"] = minimized
            require(time.monotonic() - started < BUDGET["total_seconds"], "overall time budget")
            report = {"schema_version": 1, "status": "passed_with_known_gaps" if results["known_mismatches"] else "passed",
                "binding": "finite_conformance_only", "seed": SEED, "budgets": BUDGET,
                "counts_by_operation": dict(Counter(c["op"] for c in cases)), "results": results,
                "coverage_gaps": GAPS, "reference": ref_report, "cpp_build": cpp_build,
                "platform": platform.platform(), "machine": platform.machine(),
                "rustc": run(["rustc", "--version", "--verbose"], ROOT).strip(),
                "lean": run(["lake", "env", "lean", "--version"], ROOT / "formal").strip(),
                "python": sys.version, "elapsed_seconds": round(time.monotonic() - started, 3),
                "rust_build_settings": {"profile": "debug", "locked": True,
                    "environment": {k: os.environ.get(k) for k in ["RUSTUP_TOOLCHAIN", "CARGO_BUILD_TARGET", "RUSTFLAGS", "CARGO_ENCODED_RUSTFLAGS"]}},
                "artifact_directory": str(artifacts.relative_to(ROOT)),
                "module_bytes_sha256": {p.name: digest(p) for p in (work / "cases").iterdir() if p.suffix in [".xm", ".mod"]}}
            if not reference:
                report["status"] = "passed_without_reference"
                report["coverage_gaps"].append("C++ runner absent in this run; required CI forbids this mode.")
            require(all(digest(ROOT / p) == h for p, h in source_hashes.items()), "source changed during comparison")
            report["source_sha256"] = source_hashes
            if reference:
                check_reference(config, True)  # Build/observation must not dirty the oracle.
                require(all(digest(reference / p) == h for p, h in cpp_build["source_sha256"].items()), "reference changed during comparison")
            write_json(work / "report.json", report)
            if cpp:
                shutil.copy2(ROOT / "formal/.lake/milky-build/compile_commands.json", work / "compile_commands.json")
        except Exception as error:
            write_json(work / "failure.json", {"status": "failed", "error": str(error)})
            raise
        finally:
            if artifacts.exists():
                shutil.rmtree(artifacts)
            shutil.copytree(work, artifacts)
    write_json(report_path, report)
    return report


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-reference", action="store_true")
    args = parser.parse_args()
    try:
        report = check(args.require_reference)
    except (GateError, OSError, ValueError, KeyError, TypeError) as error:
        print(f"conformance FAILED: {error}", file=sys.stderr)
        return 1
    r = report["results"]
    print(f"M1 conformance {report['status']}: {r['lean_rust_cases_equal']} Lean/Rust cases; "
          f"{r['three_way_file_cases_equal']}/{r['three_way_file_cases']} file cases fully agree; "
          f"{len(r['known_mismatches'])} classified mismatches; "
          f"{len(r['comparison_mutations_detected'])} comparison mutations detected")
    print(f"Evidence: {ROOT / 'formal/.lake/conformance-report.json'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
