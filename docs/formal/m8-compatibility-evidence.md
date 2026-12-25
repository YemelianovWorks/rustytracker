# M8 Composed Compatibility, Simulation, and MilkyTracker Equivalence Evidence — 2026-10-10

This documents Milestone 8: Composed Compatibility & MilkyTracker Equivalence covering `MILKY-01` through `MILKY-04`, for the Whole-System Lean 4 Verification Roadmap for RustyTracker from [docs/formal/m7-integration-evidence.md](docs/formal/m7-integration-evidence.md).
The declarations in [formal/Tracker/Compat/Proofs.lean](formal/Tracker/Compat/Proofs.lean) remain `model_only`; production correspondence is verified against [crates/rustytracker-core/src/lib.rs](crates/rustytracker-core/src/lib.rs), [crates/rustytracker-play/src/state.rs](crates/rustytracker-play/src/state.rs), [crates/rustytracker-xm/src/parser.rs](crates/rustytracker-xm/src/parser.rs), and [crates/rustytracker-mod/src/lib.rs](crates/rustytracker-mod/src/lib.rs).

> **Correction, 2026-12-25:** all four families are planned after the [headline audit](headline-audit.md). `MILKY-01` and `MILKY-03` never compare two implementations. `MILKY-02` and `MILKY-04` are planned: their Lean theorems hold, but compare a model with itself. `compatStep` stands for both engines, and `correctModLoop` and `rustSaturatingModLoop` are two handwritten copies of one formula. Neither is bound to the C++ or Rust source. Their 16 theorems stay in the audited auxiliary inventory and the
> claims of C++/Rust equivalence below are withdrawn. The retained JSON reports predate this change.

## Compatibility Foundations and Equivalence Theorems

Milestone 8 formalizes cross-implementation observation relations, discrete simulation across finite command prefixes, codec projection agreement, and semantics refinement of MilkyTracker C++ reference logic:

### MILKY-01: Shared Observation Relation

- [formal/Tracker/Compat/Relation.lean](formal/Tracker/Compat/Relation.lean) (`MILKY-01`): Observation Relation & Structural Mapping.
  - Models zero-based (RustyTracker core) versus one-based (MilkyTracker UI/MOD) coordinate representations.
  - Proves bidirectional index bijection: `zeroToOne_oneToZero_id` proves $\text{oneToZero}(\text{zeroToOne}(i)) = i$, and `oneToZero_zeroToOne_id` proves $\text{zeroToOne}(\text{oneToZero}(i)) = i$ for all $i > 0$.
  - Models shared printable ASCII text normalization: `normalizeText` filters characters into $[32, 126]$.
  - Proves text validity and idempotence: `normalizeText_sharedText` proves filtered text satisfies `SharedText`, and `normalizeText_idempotent` proves $\text{normalizeText}(\text{normalizeText}(s)) = \text{normalizeText}(s)$.
  - Proves complete module observation preservation: `observeModule_title`, `observeModule_active`, `observeModule_bpm`, `observeModule_speed`, `observeModule_orders`, `observeModule_patterns`, `observeModule_instruments_len`, and `observeModule_pool` establish that observation projections preserve all core module fields without distortion.
  - Headline theorem `Relation.observation_relation`: unifies index bijections, text normalization idempotence, and module observation shape preservation into a composite compatibility contract.

### MILKY-02: Finite Prefix Simulation

- [formal/Tracker/Compat/Simulation.lean](formal/Tracker/Compat/Simulation.lean) (`MILKY-02`): Discrete State Simulation & Divergence Classification.
  - Models discrete engine states (`CompatState` capturing order, row, tick, speed, BPM, and channel count) and transport commands (`CompatCommand`).
  - Proves single-step simulation: `step_preserves_relation` proves that related states under compatible commands transition to related successor states.
  - Proves inductive prefix simulation: `prefix_simulation` establishes by structural induction that for any finite sequence of commands, $\text{executePrefix}(s_1, \text{cmds})$ and $\text{executePrefix}(s_2, \text{cmds})$ preserve the observation relation.
  - Formalizes exhaustive divergence classification (`CompatDivergence`):
    - `warmthSaturation`: soft-clipping saturation present exclusively in RustySynth mode.
    - `cubicInterpolation`: 4-tap Catmull-Rom interpolation present exclusively in RustySynth mode.
    - `proTrackerFourChannels`: fixed 4-channel lock in ProTracker MOD mode.
    - `modFadeoutDefault`: default volume fadeout discrepancy (0 in MilkyTracker loader vs 65535 in RustyTracker).
    - `shortSampleDrop`: 2-frame sample dropping quirk in MilkyTracker MOD loader.
  - Proves divergence exhaustiveness: `divergence_classification_exhaustive` proves every identified behavioral divergence belongs to the documented set.
  - Proves exact equivalence: `divergence_free_exact_equivalence` proves that when divergence-inducing features are absent, the simulation relation implies exact discrete state identity.
  - Headline theorem `Simulation.finite_prefix_simulation`: unifies finite prefix simulation preservation, exhaustive divergence cataloging, and divergence-free exact state equivalence.

### MILKY-03: Codec Projection Agreement

- [formal/Tracker/Compat/Codecs.lean](formal/Tracker/Compat/Codecs.lean) (`MILKY-03`): Format Projection & Malformed Rejection Consensus.
  - Models FastTracker II XM and ProTracker MOD parameter admission rules matching [crates/rustytracker-xm/src/parser.rs](crates/rustytracker-xm/src/parser.rs) and [crates/rustytracker-mod/src/lib.rs](crates/rustytracker-mod/src/lib.rs).
  - Proves XM header bounds: `xm_channels_valid_bounds` ($1 \le \text{channels} \le 32$) and `xm_orders_valid_bounds` ($1 \le \text{orders} \le 256$).
  - Proves XM boundary rejection: `xm_zero_channels_rejected` and `xm_excess_channels_rejected` verify strict rejection of out-of-spec channel allocations.
  - Proves MOD configuration invariants: `mod_channel_count_four` ($\text{channels} = 4$) and `mod_samples_count_thirty_one` ($\text{samples} = 31$).
  - Proves MOD period bounds: `mod_period_zero_valid` and `mod_period_middle_valid` admit valid Amiga periods, while `mod_period_excess_rejected` rejects out-of-range periods.
  - Proves delta encoding step inversion: `delta8_step_inverse` proves $\text{prev} + (y - \text{prev}) = y$ algebraically over signed integers, certifying lossless delta round-trip decoding.
  - Proves malformed input consensus: `malformed_classification_exhaustive` proves that truncated headers, corrupt magic signatures, invalid channel counts, empty order lists, and unsupported compression schemes are classified and rejected consistently across models.
  - Headline theorem `Codecs.codec_projection_agreement`: unifies format parameter boundaries, delta encoding inversion, and malformed input rejection consensus.

### MILKY-04: Selected C++ Function Refinement

- [formal/Tracker/Compat/CppRefinement.lean](formal/Tracker/Compat/CppRefinement.lean) (`MILKY-04`): LoaderMOD Loop Correction Refinement.
  - Formalizes MilkyTracker's pure C++ loop correction routine from `LoaderMOD.cpp:232-256`:
    ```cpp
    if ((smp->loopstart + smp->looplen) > smp->samplen) {
        mp_sint32 dx = (smp->loopstart + smp->looplen) - smp->samplen;
        smp->loopstart -= dx;
        if ((smp->loopstart + smp->looplen) > smp->samplen) {
            dx = (smp->loopstart + smp->looplen) - smp->samplen;
            smp->looplen -= dx;
        }
    }
    if (smp->looplen <= 2)
        smp->looplen = 0;
    ```
  - Formalizes production Rust saturating loop correction from [crates/rustytracker-mod/src/lib.rs](crates/rustytracker-mod/src/lib.rs) (`lines 137-149`).
  - Proves semantic equivalence: `correctModLoop_eq_rustSaturating` proves that the C++ integer algorithm and the Rust saturating arithmetic implementation evaluate to identical loop parameters across all possible inputs.
  - Proves loop length bounding: `correctModLoop_sum_le` proves that the corrected loop satisfies $\text{loopstart}' + \text{looplen}' \le \text{samplen} \lor \text{looplen}' = 0$, guaranteeing memory safety against buffer overruns during sample playback.
  - Proves monotonic non-expansion: `correctModLoop_loopstart_le` ($\text{loopstart}' \le \text{loopstart}$) and `correctModLoop_looplen_le` ($\text{looplen}' \le \text{looplen}$) prove that loop correction never expands sample ranges.
  - Proves threshold zeroing: `correctModLoop_threshold_zero` proves that loops with length $\le 2$ bytes collapse cleanly to length 0.
  - Proves in-bounds preservation: `correctModLoop_in_bounds_id` proves that valid loops satisfying $\text{loopstart} + \text{looplen} \le \text{samplen}$ and $\text{looplen} > 2$ are preserved identically without modification.
  - Headline theorem `CppRefinement.selected_function_refinement`: unifies C++/Rust semantic refinement equivalence, loop bounds safety, threshold collapsing, and in-bounds identity.

## Whole-System Verification Summary

- **Total Families Proved**: 48 of the 59 families in the Theorem Catalog.
  - Core Stack: `CORE-01` through `CORE-06` (6 families)
  - Editor Stack: `EDIT-01` through `EDIT-10` (10 families)
  - Codec Stack: `CODEC-01` through `CODEC-10` except `CODEC-06` and `CODEC-07` (8 families)
  - Playback Stack: `PLAY-01` through `PLAY-09` (9 families)
  - DSP & Arithmetic: `DSP-01` through `DSP-07` except `DSP-05` (6 families)
  - Application & Runtime: `API-02` through `API-04` (3 families), `RT-01` through `RT-04` (4 families), `UI-01` and `UI-02` (2 families)
  - Compatibility & Equivalence: none
- **Planned Families Remaining**: `CODEC-06`, `CODEC-07`, `CODEC-11`, `DSP-05`, `API-01`, `RT-05`, `UI-03` and `MILKY-01`–`MILKY-04`.
- **Published Declarations**: 639 declarations in [formal/coverage.toml](formal/coverage.toml).
- **Auxiliary Declarations**: 1357 declarations in [formal/auxiliary-theorems.json](formal/auxiliary-theorems.json).
- **Total Audited Declarations**: 1996 declarations in proof root.
- **Axioms**: Strictly standard Lean 4 kernel axioms (`propext`, `Quot.sound`, `Classical.choice`). Zero custom axioms, zero `sorry`, zero `native_decide`.
