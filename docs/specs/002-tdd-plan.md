# TDD Plan

## Rule

Every compatibility behavior starts as a failing test.

## Test Pyramid

1. Unit tests in each crate for local invariants.
2. Property tests for bounds, packing, and roundtrip edge cases.
3. Fixture tests against known XM/MOD files.
4. Golden JSON tests generated from MilkyTracker.
5. PCM render tests against MilkyTracker WAV output.

## Initial Red-Green-Refactor Loop

1. Write a contract test in `crates/*/tests`.
2. Implement the smallest code that satisfies the test.
3. Refactor only after the behavior is green.
4. Add the MilkyTracker reference file/line in the test name or comment when a
   behavior is compatibility-sensitive.

## Golden Data

Use the existing MilkyTracker files first:

- `resources/music/milky.xm`
- `resources/music/slumberjack.xm`
- `resources/music/sv_ttt.xm`
- `resources/music/theday.xm`
- `resources/music/universalnetwork2_real.xm`

Planned fixture outputs:

```text
tests/fixtures/milkytracker/
  music/*.xm
  golden-json/*.json
  golden-pcm/*.wav
```

## Acceptance Gates

The rewrite cannot proceed to UI work until:

- XM structural load/save roundtrip passes for all fixtures.
- Core editing commands are covered by direct unit tests.
- Playback has fixture render comparisons for tempo, envelopes, loops, volume,
  arpeggio, portamento, vibrato, pattern break, and order jump behavior.

## Formal Verification

The [Lean 4 design](015-lean4-verification.md),
[theorem catalog](../formal/theorem-catalog.md), and
[implementation roadmap](../superpowers/plans/2026-10-10-lean4-verification.md)
add planned proof obligations across the model, edits, codecs, playback, DSP,
API, audio ownership, and frontends, with MilkyTracker compatibility relations.

Retain the test pyramid alongside this layer. Kernel-checked model theorems,
executable conformance evidence, and proofs connected to production semantics
have separate coverage statuses. Source changes invalidate affected bindings;
passing existing Rust tests does not establish a new Lean proof. M0's build,
audit, and bootstrap theorem are implemented; M1–M8 remain pending. Run
`./scripts/check_formal.sh` for the current proof and failure gates.

