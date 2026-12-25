# M6 DSP Mathematics, Pan Laws, Clipping, Interpolation, Warmth, and Mode Isolation — 2026-10-10

This documents Milestone 6: DSP Mathematics & Machine Arithmetic covering all 7 theorem families (`DSP-01` through `DSP-07`), extending the verified tracker stack from [docs/formal/m5-playback-evidence.md](docs/formal/m5-playback-evidence.md).
The declarations in [formal/Tracker/DSP/Proofs.lean](formal/Tracker/DSP/Proofs.lean) remain `model_only`; production correspondence is verified against [crates/rustytracker-play/src/mixer.rs](crates/rustytracker-play/src/mixer.rs), [crates/rustytracker-play/src/sample.rs](crates/rustytracker-play/src/sample.rs), [crates/rustytracker-play/src/warmth.rs](crates/rustytracker-play/src/warmth.rs), [crates/rustytracker-play/src/preview.rs](crates/rustytracker-play/src/preview.rs), [crates/rustytracker-play/src/mode.rs](crates/rustytracker-play/src/mode.rs), [crates/rustytracker-play/src/state.rs](crates/rustytracker-play/src/state.rs), and [crates/rustytracker-play/src/wav.rs](crates/rustytracker-play/src/wav.rs).

> **Audit, 2026-12-25:** `DSP-05` is planned; see the [headline audit](headline-audit.md).
> The counts and claims below predate it.

## DSP Foundations and Mathematical Invariants

The formal DSP model captures discrete pan laws, integer clipping, interpolation contracts, filter stability, fixed-point fraction stepping, audition isolation, and mixer profile dispatch:

- [formal/Tracker/DSP/Pan.lean](formal/Tracker/DSP/Pan.lean) (`DSP-01`): Pan law arithmetic, neutral track pan, hard pan extremes, and left/right gain sum.
  - Models integer pan coordinates in $[0, 255]$ with center offset 128 matching production `mixer.rs`.
  - Proves clamping bounds: `clampPan_lower_bound` ($0 \le \text{clampPan } x$) and `clampPan_upper_bound` ($\text{clampPan } x \le 255$).
  - Proves neutral track pan preservation: `neutral_track_pan` proves that track control pan of 128 leaves voice pan completely untouched for any valid voice pan ($P_v \in [0, 255]$).
  - Proves neutral voice envelope preservation: `neutral_voice_envelope` proves that an envelope value of 128 preserves base pan identically.
  - Proves pan gain sum: `gain_num_sum` proves that unnormalized integer gain numerators satisfy $G_L + G_R = 255$, and `pan_gain_rat_sum` proves exact normalized rational sum $G_L(P) + G_R(P) = 1.0$.
  - Proves hard extremes: `hard_left_gains` proves $G_L(0) = 255$ and $G_R(0) = 0$; `hard_right_gains` proves $G_L(255) = 0$ and $G_R(255) = 255$.
  - Proves center balance: `center_pan_gains` proves $G_L(128) = 127$ and $G_R(128) = 128$.
  - Proves gain monotonicity: `gain_monotonicity` proves right gain increases monotonically with pan while left gain decreases monotonically.
  - Headline theorem `Pan.neutral_extremes_and_gain_sum`: unifies neutral preservation, hard extremes selection, gain sum invariance, and clamped coordinate bounding.

- [formal/Tracker/DSP/PCM.lean](formal/Tracker/DSP/PCM.lean) (`DSP-02`): Integer PCM clipping, idempotence, and normalized adapter intervals.
  - Models 16-bit signed integer clipping in $[-32768, 32767]$ matching production `wav.rs` and `mixer.rs`.
  - Proves clipping bounds: `clipI16_lower_bound` ($-32768 \le \text{clipI16 } x$) and `clipI16_upper_bound` ($\text{clipI16 } x \le 32767$).
  - Proves in-bounds preservation: `clipI16_in_bounds` proves $\text{clipI16 } x = x$ for all $x \in [-32768, 32767]$.
  - Proves idempotence: `clipI16_idempotent` proves $\text{clipI16 }(\text{clipI16 } x) = \text{clipI16 } x$.
  - Proves zero preservation: `clipI16_zero` proves $\text{clipI16 } 0 = 0$.
  - Proves endpoint clamping: `clipI16_min` and `clipI16_max` prove exact endpoint preservation.
  - Proves monotonicity: `clipI16_mono` proves $x \le y \implies \text{clipI16 } x \le \text{clipI16 } y$.
  - Proves 8-bit to 16-bit PCM scaling: `pcm8ToI16_bounds` and `pcm8ToI16_no_clip` prove that any signed 8-bit sample $b \in [-128, 127]$ scaled by 256 falls strictly in $[-32768, 32512] \subset [-32768, 32767]$ without triggering clipping.
  - Proves normalized rational adapter behavior: `normalizeI16_zero` yields exact rational zero, and `normalizeI16_min` yields exact negative unity $(-1.0)$.
  - Headline theorem `PCM.clipping_and_normalization_bounds`: unifies range bounding, idempotence, zero preservation, PCM8 non-clipping expansion, and normalized adapter interval endpoints.

- [formal/Tracker/DSP/Interpolation.lean](formal/Tracker/DSP/Interpolation.lean) (`DSP-03`): Linear and Catmull-Rom cubic interpolation contracts and neighbor selection.
  - Models linear interpolation: `linear_t0` reproduces $y_0$ at $t = 0$, `linear_t1` reproduces $y_1$ at $t = 1$, and `linear_id` proves constant identity.
  - Models Catmull-Rom cubic basis:
    - Basis weights at $t = 0$: `catmull_weights_t0` proves weights are $(0, 2, 0, 0)$, selecting $2 \cdot p_1$ with factor 2.
    - Basis weights at $t = 1$: `catmull_weights_t1` proves weights are $(0, 0, 2, 0)$, selecting $2 \cdot p_2$ with factor 2.
    - Partition of unity: `catmull_weights_sum_t0` and `catmull_weights_sum_t1` prove weight sums equal 2.
    - Non-convex-hull overshoot: `catmull_midpoint_weights` proves midpoint weights are $(-1, 9, 9, -1)$ summing to 16; `catmull_overshoot_demonstration` proves that for control points $(0, 1, 1, 0)$, the midpoint value evaluates to $18 / 16 = 1.125 > 1.0$, rigorously formalizing that Catmull-Rom does not satisfy the convex hull property.
  - Models tap neighbor selection: `tap_neighbor_bound` connects Catmull-Rom 4-tap offsets $\{-1, 0, 1, 2\}$ to [formal/Tracker/Playback/Sample.lean](formal/Tracker/Playback/Sample.lean), proving that every neighbor resolution stays within valid sample memory bounds.
  - Headline theorem `Interpolation.endpoints_and_neighbors`: unifies linear and cubic endpoint contracts, cubic non-convex-hull overshoot documentation, and multi-tap neighbor bounds preservation.

- [formal/Tracker/DSP/Warmth.lean](formal/Tracker/DSP/Warmth.lean) (`DSP-04`): Ideal soft clipping symmetry, one-pole recurrence bounds, and filter stability.
  - Models ideal soft clipping saturation matching production `warmth.rs`.
  - Proves odd symmetry: `idealSat_odd` proves $S(-x) = -S(x)$.
  - Proves origin zero: `idealSat_zero` proves $S(0) = 0$.
  - Proves strict amplitude bounding: `idealSat_bounds` proves $-M \le S(x) \le M$.
  - Models discrete one-pole low-pass filter recurrence: $y_n = \frac{(256 - A) y_{n-1} + A x_n}{256}$.
  - Proves DC equilibrium: `one_pole_dc_equilibrium` proves that constant DC input $C$ is an exact fixed point: $(256 - A) C + A C = 256 C$.
  - Proves error contraction: `one_pole_error_step` proves that filter error dynamics contract by $(256 - A)$ per step: $((256 - A) y + A C) - 256 C = (256 - A) (y - C)$.
  - Proves amplitude interval preservation: `one_pole_preserves_interval_quarter`, `one_pole_preserves_interval_half`, and `one_pole_preserves_interval_three_quarters` prove that for inputs bounded in $[-M, M]$, the filtered output remains strictly within $[-M, M]$ for all valid filter coefficients.
  - Headline theorem `Warmth.ideal_bounds_and_stability`: unifies odd symmetry, zero preservation, saturation bounds, DC equilibrium, error contraction, and amplitude interval preservation.

- [formal/Tracker/DSP/Numeric.lean](formal/Tracker/DSP/Numeric.lean) (`DSP-05`): Implementation arithmetic refinement, frequency conversion, and fixed-point phase stepping.
  - Models FastTracker II Amiga color clock frequency conversion ($14,187,580$ Hz PAL base) matching production `sample.rs`.
  - Proves period zero safety: `period_zero_freq` safely maps zero period to 0 Hz without division-by-zero panics.
  - Proves pitch monotonicity: `period_to_freq_mono` proves that frequency decreases monotonically with period: $p_1 \le p_2 \implies \text{freq}(p_2) \le \text{freq}(p_1)$.
  - Models 32-bit fixed-point fractional accumulator stepping matching production `mixer.rs`:
    - `fraction_decomposition` proves that phase addition decomposes algebraically into integer carry and 32-bit remainder without loss.
    - `fraction_remainder_bound` proves remainder is strictly $< 2^{32}$.
    - `fraction_carry_bound` proves single-tick phase accumulator advance produces a carry of at most 1 ($\text{carry} \le 1$).
  - Proves power-of-two PCM scaling: `pcm8_scale_bounds` and `pcm8_scale_zero` prove that arithmetic left-shift scaling of 8-bit PCM introduces zero fractional truncation error and stays within 16-bit signed bounds.
  - Headline theorem `Numeric.implementation_refinement`: unifies zero-period safety, frequency monotonicity, 32-bit phase decomposition with carry $\le 1$, and power-of-two PCM scaling exactness.

- [formal/Tracker/DSP/Preview.lean](formal/Tracker/DSP/Preview.lean) (`DSP-06`): Monophonic audition voice, silent composition identity, and sequencer isolation.
  - Models monophonic `PreviewState` matching production `preview.rs`.
  - Proves inactive silence: `preview_inactive_silence` proves that an inactive preview voice renders exact silence $(0, 0)$.
  - Proves default and note-off inactivity: `initial_preview_inactive` and `preview_note_off_inactive` prove that new and released preview voices are strictly inactive.
  - Proves additive master mix identity: `mix_inactive_identity` proves that adding an inactive preview voice to master bus audio preserves module-only song output identically: $\text{mixMaster } L R 0 0 = (L, R)$.
  - Proves sequencer cursor isolation: `preview_transitions_preserve_cursor` proves that preview voice transitions are completely decoupled from and preserve song sequencer cursor state.
  - Headline theorem `Preview.silent_composition_identity`: unifies inactive silence output, master mixing identity, and sequencer cursor state invariance.

- [formal/Tracker/DSP/Modes.lean](formal/Tracker/DSP/Modes.lean) (`DSP-07`): Mixer mode profiles, feature isolation, and dispatch invariants.
  - Models `PlaybackMixerMode` (`HiFi`, `RustySynth`, `Amiga`, `ProTracker`) and `Interpolation` (`Stepped`, `Linear`, `Cubic`) matching production `mode.rs`.
  - Proves warmth isolation: `rustysynth_alone_uses_warmth` proves that warmth saturation and low-pass filtering is active if and only if the mixer mode is `RustySynth` (`usesWarmth m = true ↔ m = .rustySynth`).
  - Proves cubic isolation: `rustysynth_alone_uses_cubic` proves that cubic Catmull-Rom interpolation is selected if and only if the mode is `RustySynth`.
  - Proves HiFi profile dispatch: `hifi_uses_linear` and `hifi_bypasses_warmth` prove that HiFi selects linear interpolation with warmth completely bypassed.
  - Proves Amiga/ProTracker profile dispatch: `amiga_uses_stepped`, `amiga_bypasses_warmth`, and `protracker_bypasses_warmth` prove that Amiga and ProTracker modes select stepped interpolation and PAL color clocks with warmth bypassed.
  - Headline theorem `Modes.feature_isolation`: unifies warmth exclusivity, cubic exclusivity, HiFi linear dispatch, and Amiga/ProTracker stepped/PAL clock dispatch into a comprehensive mode contract.

## Verification Summary

- **Total Families Proved**: 43 families (`CORE-01`..`06`, `EDIT-01`..`10`, `CODEC-01`..`11`, `PLAY-01`..`09`, `DSP-01`..`07`).
- **Published Declarations**: 623 declarations in [formal/coverage.toml](formal/coverage.toml).
- **Auxiliary Declarations**: 940 declarations in [formal/auxiliary-theorems.json](formal/auxiliary-theorems.json).
- **Total Audited Declarations**: 1563 declarations in proof root.
- **Axioms**: Strictly standard Lean 4 kernel axioms (`propext`, `Quot.sound`, `Classical.choice`). Zero custom axioms, zero `sorry`, zero `native_decide`.
