# RustyTracker handover

Updated: 2026-12-25, after a repository review returned `CODEC-07`, `MILKY-02` and `MILKY-04` to planned (56 of 59 theorem families have proved model leaves).

## Workspace and user intent

- Workspace: `/Users/dmytro/.superset/worktrees/rustytracker/merciful-cherry-bfe11bf6`.
- Branch: `merciful-cherry-bfe11bf6`.
- HEAD: `b220eb0c880cc2422963c35c23e4585ae113480e`.
- User selected a **whole-system Lean 4 verification roadmap** for RustyTracker
  and the pinned MilkyTracker reference, and authorized sequential implementation.
- Record completed work and verification results in [cdx-review.md](cdx-review.md).
- There is substantial intentional uncommitted work, including the entire
  untracked proof package, scripts and evidence. Preserve tracked and untracked
  changes. No commits were made during the proof slices.
- Prefer codebase-memory MCP graph tools for code discovery. The indexed project
  is `rustytracker`. Rust snippet line ranges have been stale and Lean symbols
  are not indexed; use direct known-file reads when graph results are insufficient.
- No sub-agents are active. Do not delegate without an explicit request or an
  applicable instruction requiring delegation.

## Current state

Original review remediation **F01–F14 is complete at HEAD**. Its acceptance
evidence and separate empirical follow-ups are in the
[docs/superpowers/plans/2026-10-10-review-remediation.md](docs/superpowers/plans/2026-10-10-review-remediation.md) and
[docs/superpowers/plans/2026-10-10-review-follow-ups.md](docs/superpowers/plans/2026-10-10-review-follow-ups.md).
H01–H04 remain planned; proof work does not complete those measurements.

Formal verification: **56 of 59 families have proved model leaves (`CORE-01`–`CORE-06`, `EDIT-01`–`EDIT-10`, `CODEC-01`–`CODEC-06`, `CODEC-08`–`CODEC-11`, `PLAY-01`–`PLAY-09`, `DSP-01`–`DSP-07`, `API-01`–`API-04`, `RT-01`–`RT-05`, `UI-01`–`UI-03`, `MILKY-01`, `MILKY-03`); 3 families planned**. `CODEC-07` is planned too: its headline theorem compares a definition with itself, and its model keeps patterns, tempo and panning that the production MOD exporter changes or drops. `MILKY-02` and `MILKY-04` are planned: their Lean theorems hold, but compare a model with itself. `compatStep` stands for both engines, and `correctModLoop` and `rustSaturatingModLoop` are two handwritten copies of one formula. Neither is bound to the C++ or Rust source. The authoritative scope is
[docs/superpowers/plans/2026-10-10-lean4-verification.md](docs/superpowers/plans/2026-10-10-lean4-verification.md),
[docs/specs/015-lean4-verification.md](docs/specs/015-lean4-verification.md) and
[docs/formal/theorem-catalog.md](docs/formal/theorem-catalog.md).

| Package/evidence | Current result |
| --- | --- |
| Dependency-free `formal/` root | 714 published `model_only` + 1282 support = 1996 audited declarations |
| Root breakdown | 54 bootstrap/core + 245 editor + 135 codec + 91 playback + 75 DSP + 89 integration + 25 compatibility declarations |
| Coverage manifest | 56 families with scoped proved model leaves; 3 planned (`CODEC-07`, `MILKY-02`, `MILKY-04`) |
| Separate M2 package | 2 published `rust_extracted` + 23 support = 25 audited declarations |
| Across both packages | 716 published + 1305 support = 2021 audited declarations |
| Editor native comparisons | 375 scenarios, 2360 complete observations |
| Actual semantic mutations | 37 rejected: 21 Rust observation mismatches, 16 Lean compilation failures |

Counts do not measure a percentage of the application proved. A family marked
proved has a declared model leaf; wider obligations can remain pending.
Allowed transitive axioms are exactly `propext`, `Quot.sound`, `Classical.choice`.

## Completed proof leaves

| Slice | Published proofs | Evidence |
| --- | --- | --- |
| Instrument insert/delete, attachment/defaults, snapshot history | 35 | [docs/formal/m3-evidence.md](docs/formal/m3-evidence.md) |
| Sample-pool insert/delete and allocated track columns | 48 | [docs/formal/m3-structure-evidence.md](docs/formal/m3-structure-evidence.md) |
| Cells/selections, transpose/clipping, orders/patterns | 59 | [docs/formal/m3-cells-structure-evidence.md](docs/formal/m3-cells-structure-evidence.md) |
| Row shifts, loss and saved-row undo | 24 | [docs/formal/m3-rows-evidence.md](docs/formal/m3-rows-evidence.md) |
| Sample waveform transforms, loop relocation & involution | 36 | [docs/formal/m3-samples-evidence.md](docs/formal/m3-samples-evidence.md) |
| Command enums, undo/redo stacks, and global storage invariants | 43 | [docs/formal/m3-commands-evidence.md](docs/formal/m3-commands-evidence.md) |
| Binary primitives, 8/16-bit delta, & XM packed cell codecs | 38 | [docs/formal/m4-codecs-evidence.md](docs/formal/m4-codecs-evidence.md) |
| Effect & volume-column format mapping inverses | 22 | [docs/formal/m4-codecs-evidence.md](docs/formal/m4-codecs-evidence.md) |
| XM module normalization & Amiga ProTracker MOD projection | 39 | [docs/formal/m4-codecs-evidence.md](docs/formal/m4-codecs-evidence.md) |
| XM total parser, differential conversion, & WAV audio export | 59 | [docs/formal/m4-codecs-evidence.md](docs/formal/m4-codecs-evidence.md) |
| Sequencer cursor bounds, clock timing arithmetic, & channel memory | 28 | [docs/formal/m5-playback-evidence.md](docs/formal/m5-playback-evidence.md) |
| Effects operand memory/order, value bounds, & envelope step validity | 32 | [docs/formal/m5-playback-evidence.md](docs/formal/m5-playback-evidence.md) |
| Sample loop bounds/ping-pong, finite prefix render, & mixer mute/solo projection | 31 | [docs/formal/m5-playback-evidence.md](docs/formal/m5-playback-evidence.md) |
| Pan law, PCM clipping/normalization, Catmull-Rom interpolation, Warmth saturation & DC stability, period conversion, preview isolation, mode dispatch | 75 | [docs/formal/m6-dsp-evidence.md](docs/formal/m6-dsp-evidence.md) |
| CLI persistence roundtrip & sample ownership, protocol schema & aliases, render admission & limits, child process descriptor isolation, audio device routing & trailing silence, lock-free callback module ownership, retirement FIFO queue preservation, background reclaimer eventual release, shutdown stream-stop barrier, UI controller selection bounds, transport generation state machine, frontend shared engine observation equivalence | 89 | [docs/formal/m7-integration-evidence.md](docs/formal/m7-integration-evidence.md) |
| Shared 0/1-based observation relation, printable text normalization idempotence, discrete prefix simulation, exhaustive divergence cataloging, XM/MOD codec projection agreement, delta step inversion, and LoaderMOD pure C++ loop correction refinement | 41 | [docs/formal/m8-compatibility-evidence.md](docs/formal/m8-compatibility-evidence.md) |



Latest sample proofs establish exact reverse involution (`reverse(reverse(s)) = s`),
symmetric loop relocation on crop (`loop_start - crop_start` if contained within the
crop interval `[start, finish]`), loop disabling when clipped by boundaries or outside,
zeroing of disabled loop parameters (`None`), and destructive loss without saved payload.
Every sample transformation preserves unrelated module structures: instruments, pattern
cells, track rows, orders, and headers. Out-of-bounds sample indices are rejected atomically
with `"sample"`, invalid ranges with `"range"`, and invalid loop configurations with `"loop"`.

Earlier editor native profiles use two effect slots and canonical notes.
Mathematical row proofs do not assume two slots; finite row/history fixtures
exercise 1/2/4 slots, 1/2/4/64 rows and 1/2/32 allocated columns. Variable-slot
fixtures are restricted to row operations/history. Shape evolution is checked
independently, so two adapters cannot agree after dropping effect slots or
changing allocated storage. Sample observations distinguish advertised length
from physical PCM frame count; explicit nonzero mismatches are retained.

These editor proofs are **models plus finite production agreement**. The
saved-row model follows command data dependencies but is not an extracted Rust
EditCommand implementation. Full production command representations/inverses,
external `module_mut` interference, malformed private storage, allocation/panics,
and broader storage invariants remain pending. No C++ semantics binding is established.

Retained current reports are under [docs/formal/m3-commands/](docs/formal/m3-commands/)
(`native-conformance-report.json`, `semantic-mutations.json`, `cases.json` and complete
gzip-compressed Lean/Rust traces), under [docs/formal/m4-codecs/](docs/formal/m4-codecs/)
(`model-proof-report.json`, `kernel-audit.json`), under [docs/formal/m5-playback/](docs/formal/m5-playback/)
(`model-proof-report.json`, `kernel-audit.json`), under [docs/formal/m6-dsp/](docs/formal/m6-dsp/)
(`model-proof-report.json`, `kernel-audit.json`), under [docs/formal/m7-integration/](docs/formal/m7-integration/)
(`model-proof-report.json`, `kernel-audit.json`), and under [docs/formal/m8-compatibility/](docs/formal/m8-compatibility/)
(`model-proof-report.json`, `kernel-audit.json`). Earlier slice reports are historical,
not current source fingerprints.

## Validation completed

The root proof package (56 families proved, 714 published, 1282 auxiliary = 1996 audited declarations, 0 sorry, 0 native_decide) passed the fresh proof audit,
the baseline 28 proof-gate / 15 extraction-inventory / 19 WAV-audit tests, 19 comparison/admission tests, 37 actual semantic mutations,
all workspace cargo tests (`cargo test --locked`), Rustfmt, adapter
Clippy with warnings denied, Python compilation and whitespace checks passed.
Retained trace digests, complete comparisons, source fingerprints and the
unchanged M2 binding were independently rechecked.

Local profile: macOS arm64, application Rust 1.88.0, Lean 4.34.1. Remote Linux CI
is configured but was not executed locally. Production application sources,
Cargo dependencies/locks and M2 inputs were updated and validated.
The earlier M1 evidence records 305 Lean/Rust cases and 17 C++ file comparisons:
9 fully agree, 8 retain classified MOD differences (7 fadeout, 1 short sample).
Those comparisons were not rerun for the latest slice.

From the repository root:

```sh
./scripts/check_formal.sh
python3 scripts/check_edit_conformance.py
python3 scripts/tests/test_edit_conformance.py
python3 scripts/tests/test_edit_semantics.py
cargo test --locked
cargo clippy --all-targets --all-features -- -D warnings
cargo fmt --all -- --check
git diff --check
```

Run native conformance before its comparison tests: they require a fresh report
whose source fingerprints match. Ignored live reports are in `formal/.lake/`;
publish reviewed evidence under `docs/formal/`. Avoid simultaneous Lake builds
against the same package/cache. No verification subprocess remains running.

## Verification roadmap status

56 of 59 theorem families are proved in the model without custom axioms:
- Core Stack: `CORE-01` through `CORE-06` (6 families)
- Structural Editor Stack: `EDIT-01` through `EDIT-10` (10 families)
- Codecs & Formats Stack: `CODEC-01` through `CODEC-11` except `CODEC-07` (10 families)
- Playback & Effects Stack: `PLAY-01` through `PLAY-09` (9 families)
- DSP Mathematics & Machine Arithmetic: `DSP-01` through `DSP-07` (7 families)
- Application & Integration Layer: `API-01`..`04`, `RT-01`..`05`, `UI-01`..`03` (12 families)
- Compatibility models: `MILKY-01`, `MILKY-03` (2 families)

`MILKY-02` and `MILKY-04` are planned: their Lean theorems hold, but compare a model with itself. `compatStep` stands for both engines, and `correctModLoop` and `rustSaturatingModLoop` are two handwritten copies of one formula. Neither is bound to the C++ or Rust source.

Total published proofs: 714. Total auxiliary theorems: 1282. Total audited declarations: 1996.
0 sorry, 0 native_decide. Allowed transitive axioms strictly `propext`, `Quot.sound`, `Classical.choice`.

## M2 extraction precautions

M2 proves only production `wav_byte_len`, on the recorded native extraction
profile: success iff `4 * frames + 36 <= 2^32 - 1`, returning `4 * frames + 44`;
otherwise exact `WavSizeOverflow`. Zero frames succeed. The maximum accepted
input is 1,073,741,814 frames, returning 4,294,967,300 bytes. Full WAV I/O and
stream/memory equivalence remain pending.

Follow [formal/extraction/README.md](formal/extraction/README.md). Generated
`RustytrackerPlay/{Types,Funs}.lean` artifacts are unedited translations.
`--kernel-only` reports `generated_artifact_only`; `rust_extracted` additionally
requires actual native regeneration. Extraction inventory checks alone prove
no theorem.

Local clean extractor: `/Users/dmytro/github/downloader/.toolchains/aeneas`.
The separate patched Lean backend/cache is ignored `formal/.lake/aeneas`.
Aeneas pin: `d119a474f852781f8ae88a85424f2f8ba8407b82`;
Charon pin: `798016509139eb51f0d764645f76d068d34ba5f6`;
extraction Rust: `nightly-2026-09-17`.
Use the retained `docs/formal/m2/lean434-final.patch` and locked dependencies.
Do not edit the generated files, alter global Elan defaults, duplicate the
multi-GB cache or run concurrent M2 builds. Changes to pinned sources, gates,
ports or dependencies can invalidate the binding. Delta8 extraction previously
hit an unsupported iterator operation; it remains a separate unresolved target.

MilkyTracker reference pin: `e3ceb05105e8c5bdc907d6451245bf5a1926b1f9`.
Use a clean checkout with the required submodules for reference gates; retain
classified counterexamples rather than changing PCM goldens to hide them.

## Next steps for resuming session

`CODEC-07` needs a model of the MOD writer and parser; `MILKY-02` and `MILKY-04` need real bindings. The next scheduled work is executing the empirical review follow-ups in [docs/superpowers/plans/2026-10-10-review-follow-ups.md](docs/superpowers/plans/2026-10-10-review-follow-ups.md):

1. **Phase 1: Callback Allocation and Lifetime Audit (`H01`)**:
   - Files: [crates/rustytracker-ui/src/playback.rs](crates/rustytracker-ui/src/playback.rs), [crates/rustytracker-ui/src/reclaimer.rs](crates/rustytracker-ui/src/reclaimer.rs), callback-reachable paths in [crates/rustytracker-play/src/](crates/rustytracker-play/src/).
   - Add opt-in release allocation measurement harness counting allocations/deallocations on the audio thread.
   - Benchmark steady playback, tick/row transitions, note/effect patterns, preview, transport controls, and module swaps.
   - Trace callback allocations to owners and remediate hot paths with regression tests.
2. **Phase 2: Measure Structural Undo Costs (`H02`)**:
   - Files: [crates/rustytracker-edit/src/lib.rs](crates/rustytracker-edit/src/lib.rs), [crates/rustytracker-cli/src/api.rs](crates/rustytracker-cli/src/api.rs).
   - Profile instrument/sample/track insertion/deletion across 1, 16, 64 commands and command 65 eviction.
   - Document data-backed architectural decision (retain structure vs batch path).
3. **Phase 3: Broader Desktop and Device Validation (`H03`)**:
   - Interactive save/reload flows, mute/solo during live playback, physical device smoke (`physical_output_device_smoke`), and browser baseline.
4. **Phase 4: Browser Audio Transport Modernization (`H04`)**:
   - Modernize Web Audio transport from `createScriptProcessor` to `AudioWorkletNode` in [web/app.js](web/app.js) and [crates/rustytracker-wasm/src/](crates/rustytracker-wasm/src/).
