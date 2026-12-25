# M5 Playback Engine, Sequencer, Timing, Channels, Effects, Envelopes, Samples, Render, and Mixer — 2026-10-10

This documents Milestone 5: Playback Engine Verification covering all 9 theorem families (`PLAY-01` through `PLAY-09`), extending the verified tracker stack from [docs/formal/m4-codecs-evidence.md](docs/formal/m4-codecs-evidence.md).
The declarations in [formal/Tracker/Playback/Proofs.lean](formal/Tracker/Playback/Proofs.lean) remain `model_only`; production correspondence is verified against [crates/rustytracker-play/src/cursor.rs](crates/rustytracker-play/src/cursor.rs), [crates/rustytracker-play/src/channel.rs](crates/rustytracker-play/src/channel.rs), [crates/rustytracker-play/src/effects.rs](crates/rustytracker-play/src/effects.rs), [crates/rustytracker-play/src/envelope.rs](crates/rustytracker-play/src/envelope.rs), [crates/rustytracker-play/src/sample.rs](crates/rustytracker-play/src/sample.rs), [crates/rustytracker-play/src/state.rs](crates/rustytracker-play/src/state.rs), [crates/rustytracker-play/src/wav.rs](crates/rustytracker-play/src/wav.rs), and [crates/rustytracker-play/src/mixer.rs](crates/rustytracker-play/src/mixer.rs).

## Slice 1: Sequencer, Timing, and Channel Foundations

The formal playback model captures the discrete execution semantics of the tracker engine:
- [formal/Tracker/Playback/Cursor.lean](formal/Tracker/Playback/Cursor.lean) (`PLAY-01`): Total bounded cursor progression and order/pattern/row navigation.
  - Formalizes structural validity (`PV`) ensuring non-empty order lists, valid pattern dimensions, and allocated channel bounds.
  - Defines safe position predicates `ValidPosition m pos` requiring order index within bounds and row index within the current pattern's row count.
  - Implements total row stepping (`advanceRow`) and tick stepping (`advanceTick`) matching production cursor logic.
  - Proves `initial_cursor_valid`: initial cursor at `(0, 0)` is strictly in-bounds under any valid module.
  - Proves `jump_target_always_cleared`: any row step unconditionally clears pending jump targets, ensuring no state leakage.
  - Proves normal sequencing behavior: within-pattern advancement (`no_jump_row_step`), order table advance (`no_jump_next_order`), and end-of-song halting (`no_jump_song_end`).
  - Proves pattern jump and break behavior: in-bounds jump targeting (`jump_target_inbounds`), row clamping for short target patterns (`jump_target_row_clamp`), and out-of-range detection (`jump_target_out_of_range`).
  - Proves sub-speed tick progression (`tick_advance_sub_speed`) and tick rollover (`tick_advance_resets_tick`).
  - Headline theorem `Cursor.step_preserves_position_bounds`: from any valid position under `PV`, every row step transition produces an in-bounds position, signals song end, or correctly reports an invalid jump target.

- [formal/Tracker/Playback/Timing.lean](formal/Tracker/Playback/Timing.lean) (`PLAY-02`): Exact integer and rational timing arithmetic, BPM, and frame advance.
  - Models tracker clock timing over standard sample rates (4 kHz to 192 kHz), BPM (32 to 999), and speeds (1 to 32).
  - Proves nanosecond monotonicity: `tick_nanos_pos`, `row_nanos_pos`, and `row_nanos_ge_tick` ($T_{\text{row}} \ge T_{\text{tick}}$).
  - Proves `low_rate_clock_samples_ge_ten`: even at the extreme low-rate boundary (4 kHz sample rate and maximum 999 BPM tempo), the engine maintains $\ge 10$ audio frames per tick, guaranteeing non-degenerate DSP blocks.
  - Establishes exact integer division decomposition: `row_frames_decomposition` proves that row frame duration decomposes algebraically into `speed * tick_frames + remainder_correction` without loss.
  - Headline theorem `Timing.positive_progress_and_rounding`: valid playback timing guarantees strictly positive sample and time advancement, bounded fractional rounding remainders ($R < 2 \times \text{BPM}$), and exact integer frame calculations.

- [formal/Tracker/Playback/Channel.lean](formal/Tracker/Playback/Channel.lean) (`PLAY-03`): Channel voice state, instrument memory, note transitions, and sample resolution.
  - Models `PlaybackChannelState` matching production channel attributes: active state, note, instrument number, instrument memory, sample resolution index, volume, and envelope key-off flags.
  - Proves nonzero instrument updates: `applyCell_nonzero_instrument` proves that any cell specifying an instrument number $I > 0$ (not on note-off) sets channel memory to `some (I - 1)` and updates active instrument number.
  - Proves zero instrument memory reuse: `applyCell_zero_instrument` and `applyCell_note_only_reuses_memory` prove that note-only cells ($I = 0$) preserve and reuse previous instrument memory.
  - Proves note-off state transitions: `applyCell_note_off` proves that note-off cells preserve instrument memory while transitioning to envelope release (`keyOn = false`) when envelope processing is active, or silencing the voice (`volume = 0`) while its sample plays on when disabled. `applyCell_note_only_reuses_memory` also proves that a note without an instrument number keeps the volume and key state it finds.
  - Proves sample resolution bounds in the playable domain: `playable_sample_in_bounds`, `playable_sampleLookup_success`, and `playable_triggerKey_success` prove that for any playable module, any valid instrument memory mapping resolves to an in-bounds sample index ($S < \text{samples.len}$), guaranteeing zero dangling sample references during playback.
  - Headline theorem `Channel.instrument_memory`: unifies nonzero memory update, zero memory reuse, note-off state transitions, and playable sample resolution safety into a single verified specification.

## Slice 2: Effects Memory, Value Bounds, and Envelope Step Validity

- [formal/Tracker/Playback/Effects.lean](formal/Tracker/Playback/Effects.lean) (`PLAY-04`, `PLAY-05`): Discrete effect state memory, tick-level effect ordering, and bounded parameter arithmetic.
  - Models effect slots, memory registers (porta, volume slide, vibrato, tremor), and per-tick processing pipelines matching production [crates/rustytracker-play/src/effects.rs](crates/rustytracker-play/src/effects.rs).
  - Proves operand memory semantics: `step_memory_zero` reuses previous memory on zero operand, `step_memory_nonzero` updates memory on nonzero operand, and `step_memory_idempotent` confirms stability under repeated queries.
  - Proves arpeggio 3-tick cyclic progression: `arpeggio_tick_0` selects base note, `arpeggio_tick_1` selects note offset $x$, `arpeggio_tick_2` selects note offset $y$, and `arpeggio_cycle` proves full modular invariance over ticks. In a MOD the tick of the row selects the note; in an XM it is the step of `ft2ArpeggioStep`, which counts the row down, and `ft2_arpeggio_row_start` proves that every row begins with the note itself.
  - Proves note cut row/tick ordering: `note_cut_before` proves untouched channel volume prior to the cut tick, and `note_cut_at_or_after` proves immediate volume cutoff to 0 at or after the cut tick.
  - Proves tone portamento convergence: `tone_porta_at_target` proves exact target period latching when period delta is within step distance.
  - Headline theorem `Effects.operand_memory_and_order` (`PLAY-04`): unifies zero-operand reuse, nonzero update, arpeggio cyclic step, note cut ordering, and tone portamento convergence.
  - Proves parameter bounds under all valid transitions:
    - Pitch/Period: `porta_up_decreases` and `porta_down_increases` prove monotonic frequency changes under any slide limit; `tone_porta_bounds` proves clamping within `[minPeriod, maxPeriod]`.
    - Volume: `vol_slide_up_bounds` and `vol_slide_down_bounds` prove strict clamping within `[0, 64]`.
    - Panning: `pan_slide_up_bounds` and `pan_slide_down_bounds` prove strict clamping within `[0, 255]`.
    - Note cut: `note_cut_bounds` proves output volume remains within `[0, 64]`.
    - Sample offset: `sample_offset_zero` and `sample_offset_bound` prove offset scaling and frame bounds.
    - Instrument fadeout: `fadeout_decreases` and `fadeout_bounds` prove monotonic volume decay bounded within `[0, 65536]`.
    - Vibrato: `vibrato_phase_bound` proves phase accumulator is strictly bounded in `[0, 64)`.
    - Arpeggio bounds: `arpeggio_offset_bound` proves transposed note stays within valid note range `[0, 119]`.
  - Headline theorem `Effects.value_bounds` (`PLAY-05`): unifies period, volume, panning, note cut, offset, fadeout, vibrato, and arpeggio bounds into a comprehensive boundary guarantee.

- [formal/Tracker/Playback/Envelope.lean](formal/Tracker/Playback/Envelope.lean) (`PLAY-06`): Multi-point envelope state stepping, interpolation, and point index bounds.
  - Models volume and panning envelope stepping matching production [crates/rustytracker-play/src/envelope.rs](crates/rustytracker-play/src/envelope.rs).
  - Proves segment index ordering: `advance_cases` and `advance_preserves_order` prove $a < b$ across sustain loops, normal loops, and linear endpoint clamping.
  - Proves point index validity: `advance_preserves_a_bound` and `advance_preserves_b_bound` prove $a < n$ and $b < n$ across all stepping transitions.
  - Proves bounded interpolation output: `getEnvelopeValue_bound` proves that interpolated output remains within `[0, 64]`.
  - Headline theorem `Envelope.step_valid` (`PLAY-06`): unifies index ordering, bound preservation, and output value bounding through key-on, sustain, loop, and release transitions.

## Slice 3: Sample Stepping, Bounded Rendering, and Mixer Projection

- [formal/Tracker/Playback/Sample.lean](formal/Tracker/Playback/Sample.lean) (`PLAY-07`): Sample loop stepping, Euclidean tap index wrap-around, and ping-pong direction handling.
  - Models none, forward, and ping-pong sample looping matching production [crates/rustytracker-play/src/sample.rs](crates/rustytracker-play/src/sample.rs) and [crates/rustytracker-play/src/mixer.rs](crates/rustytracker-play/src/mixer.rs).
  - Proves next frame index validity: `next_frame_index_zero_length` handles empty samples gracefully; `next_frame_index_bound` proves $next < \text{frame count}$.
  - Proves multi-tap interpolation index bounds: `tap_index_zero_length`, `tap_index_offset_zero`, and `tap_index_bound` prove that Catmull-Rom cubic interpolation tap offsets $(-1, 0, 1, 2)$ resolve strictly in-bounds or cleanly terminate.
  - Proves loop advance bounds across modes:
    - None: `advance_sample_none_loop_bounds` proves finite playback advances strictly within sample bounds or terminates.
    - Forward: `advance_sample_forward_loop_bounds` proves forward looping stays strictly within $[\text{loopStart}, \text{loopEnd})$.
    - Ping-Pong: `advance_sample_pingpong_loop_bounds` proves ping-pong stepping remains strictly within $[\text{loopStart}, \text{loopEnd})$.
    - Ping-Pong 1-frame boundary: `advance_sample_pingpong_one_frame` handles the degenerate 1-frame loop case, proving correct direction toggling without out-of-bounds dereferences.
  - Proves `advance_sample_preserves_validity`: any stepping transition from a valid frame produces an in-bounds frame or signals termination.
  - Headline theorem `Sample.loop_position_valid` (`PLAY-07`): guarantees that for all valid sample metadata and discrete stepping, none, forward, and ping-pong loop transitions avoid invalid dereferences.

- [formal/Tracker/Playback/Render.lean](formal/Tracker/Playback/Render.lean) (`PLAY-08`): Bounded audio rendering, finite prefix extraction, and looping song termination safety.
  - Models frame rendering buffers, step execution, and buffer prefixes matching production [crates/rustytracker-play/src/state.rs](crates/rustytracker-play/src/state.rs) and [crates/rustytracker-play/src/wav.rs](crates/rustytracker-play/src/wav.rs).
  - Proves budget bounding: `render_bounded_length_le` proves rendered frame count is unconditionally bounded by the requested budget ($\text{length} \le \text{budget}$).
  - Proves zero budget termination: `render_zero_budget` proves immediate empty output on zero budget.
  - Proves song-end termination: `render_song_end_immediate` proves immediate termination upon reaching song end.
  - Proves active step induction: `render_active_step` relates single-step transitions to multi-step recursive execution.
  - Proves looping song safety: `render_looping_song_length_eq` proves that looping songs that never terminate naturally remain strictly bounded by the finite frame budget, guaranteeing no runaway execution.
  - Proves exact buffer length: `render_into_buffer_length_exact` and `render_into_buffer_prefix` prove buffer-filling exactness and prefix invariance.
  - Headline theorem `Render.finite_prefix_bounded` (`PLAY-08`): establishes that an explicit frame budget strictly bounds engine steps and output without requiring looping songs to terminate.

- [formal/Tracker/Playback/Mixer.lean](formal/Tracker/Playback/Mixer.lean) (`PLAY-09`): Mixer mute/solo projection, continuous voice sequencer evolution, and stopped/disarmed channel distinction.
  - Models track controls (mute, solo, armed, stopped), voice pipelines, and audibility projection matching production [crates/rustytracker-play/src/mixer.rs](crates/rustytracker-play/src/mixer.rs).
  - Proves audibility logic: `is_audible_iff` formalizes audible conditions; `mute_implies_inaudible` and `solo_active_audible` prove mute and solo interactions; `inaudible_yields_silence` proves zero PCM output when inaudible.
  - Proves command acceptance: `muted_channel_accepts_commands` proves muted channels continue processing sequencer commands; `stopped_disarmed_rejects_commands` proves stopped/disarmed channels reject new triggers.
  - Proves mute/solo state projection:
    - `mute_solo_preserves_command_acceptance` and `mute_solo_preserves_apply_command` prove command handling is invariant under mute/solo changes.
    - `stopped_disarmed_halts_voice` proves disarming/stopping halts voice generation.
    - `mute_leaves_active_untouched` proves unmuting a running channel immediately resumes playback without voice discontinuity.
    - `mute_solo_preserves_pipeline` proves the underlying voice DSP state evolves identically whether muted or audible.
  - Headline theorem `Mixer.mute_solo_state_projection` (`PLAY-09`): proves that changing mute/solo gates preserves future voice sequencer evolution over matched inputs, restoring audibility matches the continuously updated voice, and stopped/disarmed channels remain strictly distinct.

## Verification Summary

- **Total Families Proved**: 36 families (`CORE-01`..`06`, `EDIT-01`..`10`, `CODEC-01`..`11`, `PLAY-01`..`09`).
- **Published Declarations**: 548 declarations in [formal/coverage.toml](formal/coverage.toml).
- **Auxiliary Declarations**: 861 declarations in [formal/auxiliary-theorems.json](formal/auxiliary-theorems.json).
- **Total Audited Declarations**: 1409 declarations in proof root.
- **Axioms**: Strictly standard Lean 4 kernel axioms (`propext`, `Quot.sound`, `Classical.choice`). Zero custom axioms, zero `sorry`, zero `native_decide`.
