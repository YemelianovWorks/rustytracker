#!/usr/bin/env python3
"""M3 structural-editor leaf: finite production comparisons, never proof promotion."""
from __future__ import annotations
from collections import Counter
import gzip
import json
from pathlib import Path
import platform
import random
import sys
import time

from check_formal_bindings import GateError, digest, require, run
from check_formal_conformance import differences

ROOT = Path(__file__).resolve().parents[1]
SEED = 0x52544D33
BUDGET = {"cases": 512, "operations_per_case": 210, "instruments": 255,
          "samples": 2, "rows": 64, "allocated": 32, "patterns": 256, "orders": 255, "range_visits": 131072, "initial_cells": 8192, "effect_slots": 4, "input_bytes": 1048576,
          "output_bytes": 33554432, "runner_seconds": 60, "build_seconds": 240}


def dataset():
    cases = []
    def add(label, operations, *, instruments=3, samples=2, refs=None, allocated=None, active=2,
            blank_spare=False, asset_refs=None, occupied_row=None, orders=None, initial_rows=2, effect_slots=2):
        case = dict(id=label, active=active, instruments=instruments, samples=samples,
                    refs=refs or [0, 1, 2, 3], allocated=allocated or [2, 32], operations=operations)
        if blank_spare: case["blank_spare"] = True
        if asset_refs is not None: case["asset_refs"] = asset_refs
        if occupied_row is not None: case["occupied_row"] = occupied_row
        if orders is not None: case["orders"] = orders
        if initial_rows != 2: case["initial_rows"] = initial_rows
        if effect_slots != 2: case["effect_slots"] = effect_slots
        cases.append(case)
    def create(index=None, sample=None):
        return dict(op="create", index=index, sample=sample)
    undo, redo = dict(op="undo"), dict(op="redo")
    # Successful boundaries, omitted defaults, dangling references, hidden cells.
    for count in [0, 1, 3, 254, 255]:
        for index in sorted({0, count // 2, count, count + 1}):
            add(f"insert-{count}-{index}", [create(index), undo, redo], instruments=count,
                refs=[0, 1, min(count, 254)])
    for count in [0, 1, 3]:
        for index in range(count + 1):
            add(f"delete-{count}-{index}", [dict(op="delete", index=index), undo, redo], instruments=count)
    for samples in [0, 2]:
        for sample in [None, 0, 1, 2]:
            add(f"default-{samples}-{sample}", [create(None, sample), undo, redo], samples=samples)
    add("overflow-hidden", [create(0), undo, redo], refs=[0, 1, 2, 255])
    add("overflow-after-valid-remaps", [create(1), undo, redo], refs=[2, 3, 1, 255])
    add("invalid-sample-before-overflow", [create(0, 2), undo], refs=[255])
    for owner in [0, 1, 3]:
        for slot in [0, 1, 15, 16]:
            for sample in [0, 1, 2]:
                add(f"attach-{owner}-{slot}-{sample}",
                    [dict(op="attach", owner=owner, slot=slot, sample=sample), undo, redo])
    add("empty-pool-attachment", [dict(op="attach", owner=0, slot=0, sample=0)], samples=0)
    add("rejected-preserves-redo", [create(1), undo, create(999), redo, undo, redo])
    add("success-truncates-redo", [create(1), undo, create(0, 1), redo, undo, redo])
    add("insert-delete-roundtrip", [create(1), dict(op="delete", index=1), undo, undo, redo, redo])
    add("history-eviction-64", [dict(op="attach", owner=0, slot=0, sample=i % 2) for i in range(70)]
        + [undo] * 65 + [redo] * 65, instruments=1, allocated=[2])
    rng = random.Random(SEED)
    for n in range(12):
        operations = []
        for _ in range(12):
            kind = rng.choice(["create", "delete", "attach", "undo", "redo"])
            if kind == "create": operations.append(create(rng.randrange(6), rng.choice([None, 0, 1, 2])))
            elif kind == "delete": operations.append(dict(op=kind, index=rng.randrange(6)))
            elif kind == "attach": operations.append(dict(op=kind, owner=rng.randrange(5), slot=rng.choice([0, 1, 15, 16]), sample=rng.randrange(3)))
            else: operations.append(dict(op=kind))
        add(f"sequence-{n}", operations)
    for count in [0, 2]:
        for index in [None, 0, 1, 2, 3]:
            for empty in [False, True]:
                add(f"pool-insert-{count}-{index}-{empty}",
                    [dict(op="sample_create", index=index, empty=empty, length=0), undo, redo],
                    samples=count, asset_refs=[None, 0, 1, 2, 65535])
        for index in [0, 1, 2]:
            add(f"pool-delete-{count}-{index}", [dict(op="sample_delete", index=index), undo, redo],
                samples=count, asset_refs=[None, 0, 1, 2, 65535])
    add("pool-explicit-length", [dict(op="sample_create", index=1, empty=False, length=5), undo, redo],
        asset_refs=[None, 0, 1])
    add("pool-roundtrip", [dict(op="sample_create", index=0, empty=True, length=0),
        dict(op="sample_delete", index=0), undo, undo, redo, redo], asset_refs=[None, 0, 1, 65535])
    add("pool-failure-preserves-redo", [dict(op="sample_create", index=0, empty=False, length=0), undo,
        dict(op="sample_delete", index=999), redo], asset_refs=[None, 0, 1])
    for active in [1, 2, 8, 31, 32]:
        for kind, allocated in [("exact", [active]), ("spare", [32]), ("mixed", [active, 32])]:
            for index in sorted({0, active // 2, active, active + 1}):
                add(f"track-{kind}-{active}-{index}",
                    [dict(op="track_insert", index=index), undo, redo,
                     dict(op="track_delete", index=index), undo, redo],
                    active=active, allocated=allocated, blank_spare=True, instruments=1)
    add("track-occupied-late-pattern", [dict(op="track_insert", index=0), undo, redo],
        allocated=[2, 32], instruments=1)
    add("track-occupied-late-row", [dict(op="track_insert", index=0), undo, redo],
        allocated=[2, 32], blank_spare=True, occupied_row=1, instruments=1)
    add("track-underallocated-late-pattern", [dict(op="track_insert", index=0),
        dict(op="track_delete", index=0), undo, redo], active=2, allocated=[2, 1], instruments=1)
    add("track-failure-preserves-redo", [dict(op="track_delete", index=0), undo,
        dict(op="track_insert", index=0), redo], allocated=[2, 32], instruments=1)
    def local(kind, **fields):
        return dict(op=kind, pattern=1, row=1, channel=31, **fields)
    for kind, fields in [("set_note", {"note": 0}), ("set_note", {"note": 121}),
                         ("set_note", {"note": 96}), ("set_instrument", {"instrument": 255}),
                         ("set_effect", {"slot": 0, "effect": 255, "operand": 255}),
                         ("set_effect", {"slot": 1, "effect": 7, "operand": 9}), ("clear_cell", {})]:
        for label, coordinates in [("hidden", {}), ("invalid-pattern", {"pattern": 2}),
                                   ("invalid-channel", {"channel": 32, "row": 2}),
                                   ("invalid-row", {"row": 2})]:
            operation = local(kind, **fields)
            operation.update(coordinates)
            add(f"cell-{kind}-{fields}-{label}", [operation, undo, redo])
    add("cell-invalid-effect-slot", [local("set_effect", slot=2, effect=7, operand=9), undo, redo])
    add("cell-invalid-slot-after-row", [dict(local("set_effect", slot=255, effect=7, operand=9), row=2)])
    def region(kind, **fields):
        return dict(op=kind, pattern=1, start_channel=0, end_channel=31, start_row=0, end_row=1, **fields)
    for note in [0, 1, 49, 96, 121]:
        for semitones in [-128, -96, -1, 0, 1, 96, 127]:
            add(f"range-transpose-{note}-{semitones}",
                [local("set_note", note=note), region("transpose", semitones=semitones),
                 undo, undo, redo, redo])
    for label, bounds in [("partial", dict(start_channel=1, end_channel=3, start_row=1, end_row=1)),
                          ("clipped", dict(start_channel=31, end_channel=65535, start_row=1, end_row=2)),
                          ("outside", dict(start_channel=32, end_channel=33)),
                          ("inverted-channel", dict(start_channel=2, end_channel=1)),
                          ("inverted-row", dict(start_row=1, end_row=0)),
                          ("invalid-pattern", dict(pattern=2))]:
        for kind, fields in [("transpose", dict(semitones=12)), ("remap", {"from": 0, "to": 255}),
                             ("clear_selection", dict(notes=True, instruments=True, effects=True))]:
            operation = region(kind, **fields)
            operation.update(bounds)
            add(f"range-{kind}-{label}", [operation, undo, redo])
    for flags in range(8):
        operation = region("clear_selection", notes=bool(flags & 1), instruments=bool(flags & 2), effects=bool(flags & 4))
        add(f"range-clear-flags-{flags}", [operation, operation, undo, undo, redo, redo])
    add("range-remap-memory-zero", [region("remap", **{"from": 0, "to": 255}), undo, redo,
        region("remap", **{"from": 255, "to": 0}), undo, redo])
    add("cell-failure-preserves-redo", [local("set_note", note=1), undo,
        local("set_effect", slot=2, effect=0, operand=0), redo])
    add("cell-range-structural-history", [local("set_note", note=1), region("transpose", semitones=-128),
        dict(op="sample_create", index=0, empty=True, length=0), local("set_instrument", instrument=255),
        region("clear_selection", notes=False, instruments=False, effects=True),
        undo, undo, undo, undo, undo, redo, redo, redo, redo, redo])
    for orders in [[1], [0, 1, 0, 1], [0] * 255]:
        for index in sorted({0, len(orders) - 1, len(orders)}):
            add(f"order-{len(orders)}-{index}", [dict(op="order_duplicate", index=index), undo, redo,
                dict(op="order_delete", index=index), undo, redo,
                dict(op="order_set", index=index, target=255), undo, redo], orders=orders, allocated=[1, 2], active=1)
    add("order-singleton-delete", [dict(op="order_delete", index=0), undo, redo], orders=[1])
    for source, target in [(0, 3), (3, 0), (1, 1), (4, 0), (0, 4)]:
        add(f"order-move-{source}-{target}", [dict(op="order_move", index=source, target=target), undo, redo], orders=[1, 0, 1, 0])
    for rows in [None, 0, 1, 4, 257]:
        add(f"pattern-create-{rows}", [dict(op="pattern_create", rows=rows), undo, redo], active=1, allocated=[1])
    add("pattern-create-at-capacity", [dict(op="pattern_create", rows=0), undo, redo], active=1, allocated=[1] * 256)
    for count in [1, 2, 3]:
        for index in range(count + 1):
            add(f"pattern-delete-{count}-{index}", [dict(op="pattern_delete", index=index), undo, redo],
                active=1, allocated=[1] * count, orders=list(range(count)) + [255])
    add("structure-mixed-history", [dict(op="order_set", index=0, target=1),
        dict(op="pattern_create", rows=1), dict(op="order_duplicate", index=0),
        dict(op="pattern_delete", index=0), dict(op="order_move", index=0, target=1),
        undo, undo, undo, undo, undo, redo, redo, redo, redo, redo])
    for rows in [1, 2, 4, 64]:
        for channels in [1, 2, 32]:
            for row in sorted({0, rows // 2, rows - 1, rows}):
                add(f"row-{rows}-{channels}-{row}",
                    [dict(op="row_insert", pattern=0, row=row), undo, redo,
                     dict(op="row_delete", pattern=0, row=row), undo, redo],
                    active=1, allocated=[channels], initial_rows=rows)
    for slots in [1, 4]:
        for row in [0, 2, 3, 4]:
            add(f"row-slots-{slots}-{row}", [dict(op="row_insert", pattern=0, row=row), undo, redo,
                dict(op="row_delete", pattern=0, row=row), undo, redo],
                active=1, allocated=[2], initial_rows=4, effect_slots=slots)
    for kind in ["row_insert", "row_delete"]:
        add(f"row-{kind}-invalid-pattern", [dict(op=kind, pattern=2, row=65535), undo, redo])
        add(f"row-{kind}-invalid-max-row", [dict(op=kind, pattern=0, row=65535), undo, redo])
    add("row-failure-preserves-redo", [dict(op="row_insert", pattern=0, row=0), undo,
        dict(op="row_delete", pattern=0, row=4), redo], initial_rows=4)
    add("row-new-branch-truncates-redo", [dict(op="row_insert", pattern=0, row=0), undo,
        dict(op="row_delete", pattern=0, row=1), redo, undo, redo], initial_rows=4)
    add("row-mixed-history", [dict(op="set_note", pattern=1, row=3, channel=31, note=96),
        dict(op="row_insert", pattern=1, row=1), dict(op="pattern_create", rows=4),
        dict(op="row_delete", pattern=1, row=0), dict(op="order_duplicate", index=0),
        undo, undo, undo, undo, undo, redo, redo, redo, redo, redo], initial_rows=4)
    # Undo retains the discarded row; a plain opposite operation cannot recover it.
    add("row-delete-payload-columns", [dict(op="row_delete", pattern=0, row=0), undo, redo],
        initial_rows=4, allocated=[32], active=1)
    add("row-loss-versus-undo", [dict(op="row_insert", pattern=0, row=0),
        dict(op="row_delete", pattern=0, row=0), undo, undo, redo, redo],
        initial_rows=4, allocated=[2], active=1)

    # Sample waveform transforms and loop relocation
    # Loop settings:
    add("sample-loop-forward", [dict(op="sample_loop", index=1, kind=1, loop_start=0, loop_length=2), undo, redo])
    add("sample-loop-pingpong", [dict(op="sample_loop", index=1, kind=2, loop_start=1, loop_length=1), undo, redo])
    add("sample-loop-disable", [dict(op="sample_loop", index=1, kind=0, loop_start=0, loop_length=0), undo, redo])
    add("sample-loop-invalid-index", [dict(op="sample_loop", index=2, kind=1, loop_start=0, loop_length=1), undo, redo])
    add("sample-loop-invalid-empty", [dict(op="sample_loop", index=0, kind=1, loop_start=0, loop_length=1), undo, redo])
    add("sample-loop-invalid-zero-len", [dict(op="sample_loop", index=1, kind=1, loop_start=0, loop_length=0), undo, redo])
    add("sample-loop-invalid-overflow", [dict(op="sample_loop", index=1, kind=1, loop_start=2, loop_length=2), undo, redo])

    # Crop transforms:
    add("sample-crop-exact", [dict(op="sample_crop", index=1, start=1, finish=3), undo, redo])
    add("sample-crop-clipped", [dict(op="sample_crop", index=1, start=0, finish=2), undo, redo])
    add("sample-crop-identity", [dict(op="sample_crop", index=1, start=0, finish=3), undo, redo])
    add("sample-crop-zero", [dict(op="sample_crop", index=1, start=1, finish=1), undo, redo])
    add("sample-crop-invalid-index", [dict(op="sample_crop", index=99, start=0, finish=1), undo, redo])
    add("sample-crop-invalid-order", [dict(op="sample_crop", index=1, start=2, finish=1), undo, redo])
    add("sample-crop-invalid-bounds", [dict(op="sample_crop", index=1, start=0, finish=4), undo, redo])

    # Reverse transforms:
    add("sample-reverse-involution", [dict(op="sample_reverse", index=1), dict(op="sample_reverse", index=1), undo, undo, redo, redo])
    add("sample-reverse-empty", [dict(op="sample_reverse", index=0), undo, redo])
    add("sample-reverse-invalid-index", [dict(op="sample_reverse", index=99), undo, redo])

    # Mixed history:
    add("sample-mixed-history", [dict(op="sample_crop", index=1, start=1, finish=3),
        dict(op="sample_reverse", index=1),
        dict(op="sample_loop", index=1, kind=2, loop_start=0, loop_length=1),
        undo, undo, undo, redo, redo, redo])
    return cases


def validate(cases):
    require(isinstance(cases, list) and 0 < len(cases) <= BUDGET["cases"], "case budget")
    ids = set()
    for c in cases:
        required = {"id", "active", "instruments", "samples", "refs", "allocated", "operations"}
        require(required <= set(c) <= required | {"blank_spare", "asset_refs", "occupied_row", "orders", "initial_rows", "effect_slots"}, "case fields")
        require(isinstance(c["id"], str) and c["id"] not in ids, "case id")
        ids.add(c["id"])
        def integer(n, max_value): return type(n) is int and 0 <= n <= max_value
        require(integer(c["active"], 32) and c["active"] > 0, "active domain")
        require(integer(c["instruments"], 255) and integer(c["samples"], 2), "pool budget")
        require(isinstance(c["allocated"], list) and 1 <= len(c["allocated"]) <= 256 and
                all(integer(n, 32) and n > 0 for n in c["allocated"]), "pattern shape budget")
        rows, slots = c.get("initial_rows", 2), c.get("effect_slots", 2)
        require(integer(rows, 64) and rows > 0, "initial row domain")
        require(integer(slots, 4) and slots > 0, "effect-slot fixture domain")
        require(rows * sum(c["allocated"]) <= BUDGET["initial_cells"], "initial cell budget")
        require(isinstance(c["operations"], list) and len(c["operations"]) <= BUDGET["operations_per_case"], "operation budget")
        if slots != 2:
            require(not c.get("blank_spare", False) and all(op.get("op") in
                    ["row_insert", "row_delete", "undo", "redo"] for op in c["operations"]), "variable-slot row profile")
        if "orders" in c:
            require(isinstance(c["orders"], list) and 1 <= len(c["orders"]) <= 255 and
                    all(integer(n, 255) for n in c["orders"]), "orders domain")
        if "blank_spare" in c: require(type(c["blank_spare"]) is bool, "spare flag domain")
        if "occupied_row" in c: require(integer(c["occupied_row"], 1), "occupied row domain")
        if "asset_refs" in c:
            require(isinstance(c["asset_refs"], list) and 0 < len(c["asset_refs"]) <= 16 and
                    all(n is None or integer(n, 65535) for n in c["asset_refs"]), "asset reference domain")
        require(isinstance(c["refs"], list) and 0 < len(c["refs"]) <= 64 and all(integer(n, 255) for n in c["refs"]), "reference domain")
        require(isinstance(c["operations"], list) and len(c["operations"]) <= BUDGET["operations_per_case"], "operation budget")
        for op in c["operations"]:
            kind = op.get("op")
            keys = {"create": {"op", "index", "sample"}, "delete": {"op", "index"},
                    "attach": {"op", "owner", "slot", "sample"}, "undo": {"op"}, "redo": {"op"},
                    "sample_create": {"op", "index", "empty", "length"}, "sample_delete": {"op", "index"},
                    "order_duplicate": {"op", "index"}, "order_delete": {"op", "index"},
                    "order_set": {"op", "index", "target"}, "order_move": {"op", "index", "target"},
                    "pattern_create": {"op", "rows"}, "pattern_delete": {"op", "index"},
                    "row_insert": {"op", "pattern", "row"}, "row_delete": {"op", "pattern", "row"},
                    "track_insert": {"op", "index"}, "track_delete": {"op", "index"},
                    "sample_loop": {"op", "index", "kind", "loop_start", "loop_length"},
                    "sample_crop": {"op", "index", "start", "finish"},
                    "sample_reverse": {"op", "index"},
                    "set_note": {"op", "pattern", "row", "channel", "note"},
                    "set_instrument": {"op", "pattern", "row", "channel", "instrument"},
                    "set_effect": {"op", "pattern", "row", "channel", "slot", "effect", "operand"},
                    "clear_cell": {"op", "pattern", "row", "channel"},
                    "transpose": {"op", "pattern", "start_channel", "end_channel", "start_row", "end_row", "semitones"},
                    "remap": {"op", "pattern", "start_channel", "end_channel", "start_row", "end_row", "from", "to"},
                    "clear_selection": {"op", "pattern", "start_channel", "end_channel", "start_row", "end_row", "notes", "instruments", "effects"}}
            require(kind in keys and set(op) == keys[kind], "operation fields")
            if kind in ["transpose", "remap", "clear_selection"]:
                coordinates = [op[k] for k in ["start_channel", "end_channel", "start_row", "end_row"]]
                require(all(integer(v, 65535) for v in coordinates), "selection coordinate domain")
                visits = max(0, coordinates[1] - coordinates[0] + 1) * max(0, coordinates[3] - coordinates[2] + 1)
                require(visits <= BUDGET["range_visits"], "range visit budget")
            for k, v in op.items():
                if k == "op": continue
                if k in ["empty", "notes", "instruments", "effects"]:
                    require(type(v) is bool, "edit flag domain"); continue
                if k == "kind": require(integer(v, 2), "loop kind domain"); continue
                if k in ["loop_start", "loop_length", "start", "finish"]:
                    require(integer(v, 65535), "sample position domain"); continue
                if k == "semitones":
                    require(type(v) is int and -128 <= v <= 127, "semitone domain"); continue
                if kind == "pattern_create" and k == "rows":
                    require(v is None or integer(v, 64) or type(v) is int and v == 257, "pattern rows domain"); continue
                if kind == "order_set" and k == "target": require(integer(v, 255), "order target domain")
                if k == "note": require(v in [0, 121] or integer(v, 96) and v >= 1, "canonical note domain")
                if k in ["instrument", "slot", "effect", "operand", "from", "to"]:
                    require(integer(v, 255), "edit byte domain")
                require((kind in ["create", "sample_create"] and k in ["index", "sample"] and v is None)
                        or integer(v, 65535), "operation numeric domain")
                if k == "length": require(v <= 5, "new sample length domain")
    require(len(json.dumps(cases).encode()) <= BUDGET["input_bytes"], "input byte budget")


def source_inputs(root):
    paths = {"Cargo.toml", "Cargo.lock", "formal/Tracker.lean", "formal/lean-toolchain", "formal/lake-manifest.json",
             "formal/tools/EditObserver.lean", "crates/rustytracker-cli/examples/formal_edit_observer.rs",
             "scripts/check_edit_conformance.py", "scripts/check_formal_bindings.py", "scripts/check_formal_conformance.py",
             "scripts/tests/test_edit_conformance.py", "scripts/tests/test_edit_semantics.py"}
    for crate in ["core", "edit", "cli"]:
        paths.add(f"crates/rustytracker-{crate}/Cargo.toml")
    for directory in ["formal/Tracker", "crates/rustytracker-core/src", "crates/rustytracker-edit/src"]:
        paths.update(str(p.relative_to(root)) for p in (root / directory).rglob("*") if p.is_file())
    return {p: digest(root / p) for p in sorted(paths)}


def observe(root, cases, directory):
    validate(cases)
    directory.mkdir(parents=True, exist_ok=True)
    path = directory / "cases.json"
    path.write_text(json.dumps(cases, ensure_ascii=False, indent=2) + "\n")
    rust = run(["cargo", "run", "--quiet", "--locked", "-p", "rustytracker-cli", "--example", "formal_edit_observer", "--", str(path)], root, BUDGET["runner_seconds"])
    lean = run(["lake", "env", "lean", "--run", "tools/EditObserver.lean", str(path)], root / "formal", BUDGET["runner_seconds"])
    require(len(rust.encode()) <= BUDGET["output_bytes"] and len(lean.encode()) <= BUDGET["output_bytes"], "output byte budget")
    return json.loads(lean), json.loads(rust)


def compare(cases, lean, rust):
    require(len(cases) == len(lean) == len(rust), "result count")
    statuses, operations = Counter(), Counter()
    for case, l, r in zip(cases, lean, rust, strict=True):
        require(l.get("id") == r.get("id") == case["id"], "result id")
        require(len(l["trace"]) == len(r["trace"]) == len(case["operations"]) + 1, "trace length")
        for output in [l, r]:
            expected_active = case["active"]
            expected_shapes = [(case.get("initial_rows", 2), width, case.get("effect_slots", 2)) for width in case["allocated"]]
            past_shapes, future_shapes = [], []
            for position, observation in enumerate(output["trace"]):
                require(set(observation) == ({"module", "undo", "redo"} | ({"result"} if position else set())), "trace observation fields")
                require(type(observation["undo"]) is bool and type(observation["redo"]) is bool, "history flag domain")
                validate_observation(observation["module"])
                if position:
                    value = observation["result"]
                    require(set(value) in [{"ok"}, {"error"}], "result fields")
                    if "error" in value: require(value["error"] in ["instrument", "sample", "slot", "overflow", "channel_count", "channel", "occupied", "pattern", "row", "effect_slot", "order", "order_count", "loop", "range"], "result error domain")
                    elif case["operations"][position - 1]["op"] in ["undo", "redo"]:
                        require(type(value["ok"]) is bool, "history result domain")
                    else: require(type(value["ok"]) is int and value["ok"] >= 0, "edit result domain")
                if position:
                    operation = case["operations"][position - 1]
                    kind = operation["op"]
                    if kind in ["undo", "redo"]:
                        if value.get("ok") is True:
                            branch = past_shapes if kind == "undo" else future_shapes
                            require(branch, "shape history witness")
                            before, after = branch.pop(0)
                            expected_active, expected_shapes = before if kind == "undo" else after
                            expected_shapes = expected_shapes.copy()
                            destination = future_shapes if kind == "undo" else past_shapes
                            destination.insert(0, (before, after)); del destination[64:]
                    elif "ok" in value:
                        before = (expected_active, expected_shapes.copy())
                        if kind == "pattern_create":
                            expected_shapes.append((operation["rows"] or 64, expected_active, 2))
                        elif kind == "pattern_delete": expected_shapes.pop(operation["index"])
                        elif kind == "track_insert":
                            expected_shapes = [(rows, width + 1 if width == expected_active else width, slots)
                                               for rows, width, slots in expected_shapes]
                            expected_active += 1
                        elif kind == "track_delete":
                            expected_shapes = [(rows, width - 1 if width == expected_active else width, slots)
                                               for rows, width, slots in expected_shapes]
                            expected_active -= 1
                        past_shapes.insert(0, (before, (expected_active, expected_shapes.copy())))
                        del past_shapes[64:]; future_shapes.clear()
                require(observation["module"]["header"]["active"] == expected_active and
                        [(p["rows"], p["allocated"], p["effect_slots"]) for p in observation["module"]["patterns"]] == expected_shapes,
                        "independent pattern shape contract")
        mismatch = differences(l, r, limit=4)
        require(not mismatch, f"{case['id']}: Lean/Rust mismatch: {mismatch}")
        for op, result in zip(case["operations"], r["trace"][1:], strict=True):
            operations[op["op"]] += 1
            value = result["result"]
            statuses["error:" + value["error"] if "error" in value else "ok:" + op["op"] + (":" + str(value["ok"]).lower() if type(value["ok"]) is bool else "")] += 1
    require({"error:instrument", "error:sample", "error:slot", "error:overflow", "error:channel_count",
             "error:channel", "error:occupied", "error:pattern", "error:row", "error:effect_slot", "error:order", "error:order_count",
             "error:loop", "error:range"} <= set(statuses), "missing declared failure witness")
    return {"cases_equal": len(cases), "observations_equal": sum(len(c["operations"]) + 1 for c in cases),
            "operations": dict(operations), "results": dict(statuses)}


def validate_observation(m):
    """Fixed independent field inventory: two lossy adapters cannot agree silently."""
    require(set(m) == {"header", "orders", "patterns", "instruments", "samples"}, "module field inventory")
    require(set(m["header"]) == {"title", "active", "linear", "is_mod", "bpm", "speed", "main_volume", "restart"}, "header field inventory")
    require(len(m["patterns"]) <= 256 and len(m["instruments"]) <= 255 and len(m["samples"]) <= 4, "observation pool budget")
    require(1 <= len(m["orders"]) <= 255, "orders observation shape")
    for p in m["patterns"]:
        require(set(p) == {"rows", "allocated", "effect_slots", "cells"}, "pattern field inventory")
        require(type(p["rows"]) is int and 1 <= p["rows"] <= 64 and type(p["allocated"]) is int and 1 <= p["allocated"] <= 32 and type(p["effect_slots"]) is int and 1 <= p["effect_slots"] <= 4, "pattern observation shape")
        require(len(p["cells"]) == p["rows"] * p["allocated"] and all(len(c) == 2 + 2 * p["effect_slots"] for c in p["cells"]), "complete cell storage")
    for i in m["instruments"]:
        require(set(i) == {"name", "slots", "note_map", "volume_envelope", "pan_envelope", "vibrato", "fadeout"}, "instrument field inventory")
        require(len(i["slots"]) == 16 and len(i["note_map"]) == 96 and len(i["vibrato"]) == 4, "instrument observation shape")
        for e in [i["volume_envelope"], i["pan_envelope"]]:
            require(set(e) == {"points", "point_count", "sustain", "loop_start", "loop_end", "flags"}, "envelope field inventory")
    for s in m["samples"]:
        require(set(s) == {"name", "bits", "length", "frame_count", "loop_start", "loop_length", "loop_kind", "volume", "pan", "finetune", "relative_note", "flags", "fadeout", "sample_type", "pcm"}, "sample field inventory")
        require(len(s["pcm"]) == s["frame_count"] <= 4 and s["length"] <= 5 and s["bits"] in [8, 16], "complete PCM inventory")


def write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")


def check(root=ROOT):
    report_path = root / "formal/.lake/edit-conformance-report.json"
    report_path.unlink(missing_ok=True)
    started = time.monotonic()
    sources = source_inputs(root)
    cases = dataset()
    validate(cases)
    run(["lake", "build", "Tracker"], root / "formal", BUDGET["build_seconds"])
    run(["cargo", "build", "--locked", "-p", "rustytracker-cli", "--example", "formal_edit_observer"], root, BUDGET["build_seconds"])
    directory = root / "formal/.lake/edit-conformance-evidence"
    directory.mkdir(parents=True, exist_ok=True)
    lean, rust = observe(root, cases, directory)
    results = compare(cases, lean, rust)
    for name, output in [("lean", lean), ("rust", rust)]:
        (directory / f"{name}-traces.json.gz").write_bytes(gzip.compress(json.dumps(output, ensure_ascii=False, separators=(",", ":")).encode(), mtime=0))
    require(source_inputs(root) == sources, "source changed during editor comparisons")
    report = {"schema_version": 1, "status": "passed", "binding": "finite_conformance_only",
              "scope": ["create_instrument", "delete_instrument", "attach_sample", "create_sample", "delete_sample",
                        "set_sample_loop", "crop_sample", "reverse_sample",
                        "insert_track", "delete_track", "set_note", "set_instrument", "set_effect", "clear_cell",
                        "transpose_selection", "remap_instrument_selection", "clear_selection", "duplicate_order", "delete_order", "set_order_pattern", "move_order",
                        "create_pattern", "delete_pattern", "insert_row", "delete_row", "observable snapshot history abstraction"],
              "seed": SEED, "budgets": BUDGET, "source_inputs": sources,
              "compiler": {"rust": run(["rustc", "--version", "--verbose"], root).strip(),
                           "lean": run(["lake", "env", "lean", "--version"], root / "formal").strip(),
                           "machine": platform.machine()},
              "results": results, "elapsed_seconds": round(time.monotonic() - started, 3),
              "evidence": {p.name: digest(p) for p in directory.iterdir() if p.is_file()},
              "limitations": ["Finite cases do not refine all Rust executions; published Lean editor proofs are model_only.",
                              "Rectangular Pattern::new fixtures, 16-slot/96-note instruments, valid u8 cells; dangling references included.",
                              "Observed history is undo/redo availability plus full action traces, not private stack inspection.",
                              "Sample index arithmetic uses Nat; native fixtures avoid usize overflow, not a proof of panic/allocation atomicity.",
                              "Two effect slots, rectangular pattern storage; underallocated headers have explicit error witnesses.",
                              "Local/range/order/pattern/waveform edits, other EditCommand undo paths and C++ are pending."]}
    write_json(report_path, report)
    return report


if __name__ == "__main__":
    try:
        r = check()
        print(f"M3 editor leaf passed: {r['results']['cases_equal']} cases; {r['results']['observations_equal']} complete observations")
        print(f"Evidence: {ROOT / 'formal/.lake/edit-conformance-report.json'}")
    except (GateError, KeyError, ValueError, TypeError) as error:
        print(f"editor conformance failed: {error}", file=sys.stderr)
        sys.exit(1)
