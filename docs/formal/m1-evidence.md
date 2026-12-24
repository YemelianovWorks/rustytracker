# M1 core model and executable conformance

M1 is implemented and locally validated on 2026-10-10. It models the editor
storage domain; model theorems do not prove production Rust or C++ semantics.
Extracted bindings remain M2 work.

| Evidence | Result |
| --- | --- |
| Published proofs | 54 `model_only`: 53 CORE declarations and one bootstrap |
| Family coverage | CORE-01–06 proved; other 53 families planned |
| Generated support inventory | 176 separately audited theorems; 230 total audited |
| Axioms present | Only `propext`, `Quot.sound`, `Classical.choice` |
| Trust-gate tests | 28 pass, with stale success removed on deliberate failures |
| Lean/Rust cases | 305 agree, seed `1381256497` |
| Cases by operation | 5 empty, 68 indexing, 132 notes, 35 text, 48 arithmetic, 17 modules |
| Three-runner files | 9/17 fully agree: eight XM cases and empty MOD |
| Classified mismatches | 7 MOD fadeout cases and 1 short-sample case |
| C++ empty-constructor cases | 3 shared-header/pool shape checks |
| Comparison mutations | 11 detected, including a later error alongside a known gap |

The positive audited gate and the negative suite passed separately. Formatting,
strict workspace clippy, and tests of core/XM/MOD/CLI with required reference
fixtures also passed. Workflow validation, Python compilation, shellcheck and
diff checks passed locally. Remote CI and physical audio are not part of this run.

The local comparison used Rust 1.88.0 (`6b00bc3880198600130e1cf62b8f8a93494488cc`),
Lean 4.34.1 (`5045d0056413266e57c625dcd7c365b10e377c52`), Apple clang
21.0.0 (`clang-2100.3.34.2`), CMake 4.3.3, C++17, `MILKYTRACKER`, and
Release flags `-O3 -DNDEBUG` on macOS arm64. The report fingerprints 36 repository
inputs and 107 upstream milkyplay files, plus exact compile commands/cache.
These fingerprints record this run; automated extraction dependency closure is
still M2 work.

The clean external reference is `e3ceb05105e8c5bdc907d6451245bf5a1926b1f9`.
Initialized submodules were checked at:

- lhasa: `c6d6ca6df218a54c94443f8d15afe2869461506f`
- rtaudio: `d27f257b4bc827e4152cdc4d69a2e22084204afd`
- zlib: `cacf7f1d4e3d44d871b605da3b647f07d718623f`
- zziplib: `3921fc43bca7283f126bfb2e47ec7e7e24b5a5ea`

The model keeps active and allocated channels separate, global sample pools,
16 local slots, 96 note-map entries, ghost sample identity, complete signed PCM,
names, timing, cells/effects, envelopes, vibrato and sample metadata. Storage
validity is a declared editor policy, not a theorem that every accepted file
satisfies it. Playability is initially a discrete domain with valid notes and
references, positive timing and no effects. Exportability is structural admission;
serialization preservation remains a separate M4 obligation.

Core proof counts are CORE-01: 4, CORE-02: 8, CORE-03: 3, CORE-04: 7,
CORE-05: 24 and CORE-06: 7. The model has explicit unsigned-width profiles
8/16/32/64, WASM32 and native64; native64 is an assumption about the selected
platform, not a statement about every Rust `usize` target. The runtime indexing
adapter observes the actual returned cell's storage position relative to the
origin cell and checks actual error variants, rather than returning a duplicate
indexing formula. This still does not bind Rust memory semantics universally.

The initial XM/FT2, MOD/ProTracker and RustySynth model domains have populated
witnesses. Invalid channel counts, zero tempo, dangling pools and the malformed
profile have explicit negative witnesses. RustySynth playback is not executed.

Executable comparisons call actual core constructors, note/text APIs, Rust word
arithmetic and XM/MOD writers/parsers. The C++ observer builds pinned upstream
milkyplay loaders and XModule without SDL or the GUI. It uses MILKYTRACKER's XM
16-slot pool layout and MOD's loader allocation. No original checkout is edited.

Shared file cases use printable ASCII, up to two instruments with one sample
each, no effects/envelopes/vibrato/loops, PCM8 or XM PCM16, and small patterns.
MOD uses four channels, 64 rows, even PCM8 frame counts and representable notes.
The MOD model witness uses Amiga frequency mode and the MOD playback flag;
those header fields are observed in every executable file comparison.
Unicode byte truncation and 8/16/32/64-bit checked operations are Lean/Rust cases;
C++ scalar coverage is absent. Playback frames are zero. The runner records seed,
size/time budgets, full inputs/outputs, serialized bytes, hashes, build settings,
compiler/platform and reference/submodule state.

The common file observation relation preserves header fields, cells, ordered
instruments, every occupied slot's full sample payload/metadata, names, and all
96 note mappings expressed as local slot positions. It checks hidden cells and
orphan/tail assets before allowing empty allocation padding to disappear. A
disabled envelope may lose only unused zero records; a missing no-op effect slot
may be padded. Nonempty unsupported effects/envelopes fail admission.
Unused trailing C++ instruments with no owned slots and zero-filled note maps
are allocation padding only after checking that no active cell references them.
Unowned note-map entries on retained instruments remain explicit observations;
they are not silently resolved to sample zero. Named empty XM samples stay in
the comparison, and two populated instruments exercise different pool layouts.

XM's independent expected projection rounds fadeout through its stored half
value and derives PCM width bits. MOD's expected projection uses its single
instrument/sample name and volume-only sample flag. Actual persisted sample
names and metadata remain checked; they are not rewritten to force agreement.

Known gaps remain full-observation counterexamples:

- MOD's MilkyTracker loader stores fadeout 0 where Rust/model retain 65535.
  The runner accepts only this exact classified difference and preserves a
  reduced, re-executed four-frame counterexample. It does not claim full MOD
  metadata equivalence or infer playback equivalence from disabled envelopes.
- A two-frame MOD sample is dropped by MilkyTracker, including its owned slot,
  while Rust retains both frames. This separately executed small counterexample
  retains the raw unowned zero note map; no PCM loss is normalized away.
- C++ `XModule.createEmptySong` initializes header/pools but no pattern or editor
  note maps. Empty C++ cases compare shared header and constructor shape only;
  full editor construction must be bound through ModuleEditor in M3.
- Effects, active envelopes, loops, multi-slot assets, malformed codec inputs,
  stereo, playback, C++ writers and synthesizer behavior remain uncovered.

Run `scripts/check_formal.sh` for the proof/negative gates and
`MILKYTRACKER_ROOT=/path/to/pinned/reference python3 scripts/check_formal_conformance.py --require-reference`
for the three-runner comparison. The two evidence files are separate:
`formal/.lake/formal-report.json` and `formal/.lake/conformance-report.json`.
Failed comparisons remove old success evidence and preserve the full failing
artifacts. Unexpected mismatches fail; known gaps are counted explicitly.
