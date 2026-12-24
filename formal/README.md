# Lean proof infrastructure

M0–M2 and restricted M3 instrument/sample-pool/track/cell/range/order/pattern/row
leaves are implemented. The dependency-free root publishes 220 audited
`model_only` declarations: 54 bootstrap/core and 166 editor declarations,
with 345 audited generated support theorems (565 total).
[Current M3 evidence](../docs/formal/m3-rows-evidence.md) adds 24 row-shift,
loss and saved-row undo proofs to the prior editor leaves. The finite comparison
gate exercises 357 production scenarios / 2279 full observations, including row
fixtures with 1/2/4 effect slots and independently checked storage shapes.
Coverage marks 16 model families with declared proved leaves and 43 planned
families; broader obligations within those families remain explicit.

M2's separate [extraction package](extraction/README.md) adds two production WAV
refinement theorems and 23 audited support declarations on the recorded native
extraction profile. CODEC-11 has only its `wav_byte_len` leaf covered. Across both
packages, 222 published and 368 support declarations are audited (590 total).
No C++ semantics binding is proved. The [M2 evidence](../docs/formal/m2-evidence.md)
retains the Lean 4.34.1 backend port, kernel audit, real re-extraction mutations
and iterator limitation. M2 uses a separate external-library policy.

The [M1 evidence](../docs/formal/m1-evidence.md) records 305 Lean/Rust cases,
17 three-runner file cases, and two classified MOD differences. Nine file cases
fully agree; eight retain explicit counterexamples. Eleven comparison mutations
are detected. This is finite test evidence, not a universal implementation proof.

## Run the gates

Prerequisites: Python 3.11+, Git, Rust/Cargo, CMake/C++17, and an installed Elan launcher. The project
pins Lean 4.34.1 (including Std/Lake) through `lean-toolchain`; the M0/M1 package
has no external Lean dependencies. M2 separately pins Aeneas/Mathlib and their
dependencies. Installation does not require changing a global default:

```sh
elan toolchain install leanprover/lean4:v4.34.1
./scripts/check_formal.sh
MILKYTRACKER_ROOT=/path/to/pinned/MilkyTracker \
  python3 scripts/check_formal_bindings.py --require-reference
MILKYTRACKER_ROOT=/path/to/pinned/MilkyTracker \
  python3 scripts/check_formal_conformance.py --require-reference
python3 scripts/check_edit_conformance.py
python3 scripts/tests/test_edit_conformance.py
python3 scripts/tests/test_edit_semantics.py
```

Run these commands from the repository root. `check_formal.sh` runs the proof
gate, isolated negative cases, M2 extraction fingerprints/15 inventory tests,
and 19 WAV binding/audit tests (Cargo 1.88+ required, no extractor required).
The full WAV proof and native regeneration commands are documented in
[extraction/README.md](extraction/README.md). Linux CI performs the M2 kernel
check; native production binding additionally requires actual re-extraction.
`check_formal_bindings.py` alone performs a
fresh build, axiom audit, coverage/source validation, and optional/required
reference check. A failure returns nonzero and removes old success evidence.
Subprocesses have time limits. No global Lean configuration is changed.

Successful runs write the ignored `.lake/formal-report.json`, containing
the actual compiler, imported modules, proved declarations/types, transitive
axioms, counts by binding/status, and reference state. The report explicitly
records zero executions because the proof gate does not run conformance.
The separate runner writes `.lake/conformance-report.json` and complete inputs,
outputs, module bytes and build commands under `.lake/conformance-artifacts/`.
It uses deterministic seed `1381256497`, bounded dimensions/PCM/input sizes and
time limits, and reports known mismatches without hiding them. Unexpected
differences fail. A failed run removes old success evidence and retains its
artifacts. CI requires the clean pinned reference with initialized submodules.

## Trust and coverage

`Tracker.lean` imports every published proof module. The compiled
`Tracker.Audit` command inspects that imported environment using Lean's
`collectAxioms`, including dependencies hidden behind private helpers. The
gate rejects missing/non-theorem declarations, unlisted public `Tracker`
theorems, unimported local modules, and every axiom except `propext`,
`Quot.sound`, and `Classical.choice`. The bootstrap currently depends on `propext`.
The complete current model inventory uses only those three permitted foundational axioms.
It rejects `sorryAx`, custom axioms, and compiler-trusting native proof axioms.
[Lean's axiom audit](https://lean-lang.org/doc/reference/latest/Axioms/).

Trusted components are the pinned Lean kernel/compiler and Std/Lake distribution,
Lean's axiom-collection metadata, the checked-in Lean audit and Python gate,
Python/Git/OS behavior, and the build/install supply chain. CI pins its added
checkout action by commit and Elan 4.2.4 by release/archive checksum. This is
not an independent verification of those tools or of arbitrary elaborator
plugins. The M0/M1 package uses no third-party plugins or dependencies; M2's
separate package uses the pinned external policy described above.

`coverage.toml` records all catalog families and the separate bootstrap proof.
`auxiliary-theorems.json` fingerprints the exact generated support inventory;
there is no name-pattern exemption from the audit. Every support theorem also
passes the transitive-axiom check and needs a fingerprinted source module.
Support declarations are not counted as tracker milestone proofs.
Each published declaration needs a profile, preconditions, assumptions,
dependencies, source hashes, toolchain/build/extraction settings, and evidence
references. Editing a recorded source invalidates its binding until the change
and proof have been reviewed and the hash deliberately updated. M0 checks the
recorded files. M2 adds a conservative Cargo path-dependency inventory, native
regeneration and a separate compiled production-binding/external-library gate.
An evidence path is a traceable record, not by itself a proof of its contents.
Published `Tracker` records remain `model_only`. M1 conformance is a separate
report. M2's two WAV declarations acquire `rust_extracted` only after native
regeneration and the independent compiled gate pass. Adding metadata alone
cannot promote a model theorem into a production proof. M8 C++ semantics binding
still requires its own mechanical checks.

The reference gate checks the expected commit, clean tree, and any initialized
submodule revisions. The proof-only gate reports uninitialized submodules;
the conformance gate requires all of them initialized at their pinned revisions
and fingerprints the headless C++ source/build. Reference availability is optional for the proof-only job and
mandatory for the separate reference job. A wrong or dirty supplied checkout
fails even when availability was optional.

Tests deliberately inject transitive unfinished proofs, custom/native axioms,
missing imports/declarations, invalid coverage, stale fingerprints, missing or
wrong references, build/auditor failures, malformed/missing audit output and stale
support inventories. The 28 gate tests use a small bootstrap fixture; the actual
M1 package is separately rebuilt and audited by the driver before those tests.
They operate in temporary copies, leaving the real proof sources unchanged.

See the [design](../docs/specs/015-lean4-verification.md),
[catalog](../docs/formal/theorem-catalog.md), and
[roadmap](../docs/superpowers/plans/2026-10-10-lean4-verification.md).
