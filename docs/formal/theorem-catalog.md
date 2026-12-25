# Tracker Theorem Catalog

Date: 2026-10-10

Current status: 48 families have proved model leaves and 11 are planned; see the
[headline audit](headline-audit.md). The status paragraphs below are historical.

Status: CORE-01–06 are proved for declared Lean model domains. M0/M1 publish
54 `model_only` declarations; M3 adds 166 editor declarations across
EDIT-01–10. The inventory therefore has 16 families with proved model leaves
and 43 planned families. Wider editor invariants, waveform transforms and other
command inverses remain pending; see [current M3 scope](m3-rows-evidence.md).

M2 separately publishes two `rust_extracted` theorems for the `wav_byte_len`
leaf of CODEC-11, conditional on its native regeneration gate. The full
stream/memory equivalence family below remains planned.

M0's separate bootstrap and M1's core model/adapters are implemented. See the
[audited package](../../formal/README.md) and [finite comparison evidence](m1-evidence.md),
including known MOD differences and uncovered backend behavior.

Design: [Lean 4 verification](../specs/015-lean4-verification.md).
Execution order: [implementation roadmap](../superpowers/plans/2026-10-10-lean4-verification.md).

Each ID names a theorem family. Split it into smaller declarations during
implementation, retaining the ID in the coverage manifest. Namespace names below
are proposed Lean declarations. Milestones M0–M8 refer to the roadmap.

## Common preconditions and observations

- `SV`, `PV`, and `EV` mean the design's storage-valid, playable-profile, and
  exportable-format predicates. Define them independently of the conclusions.
- `Obs` observes meaningful cells, logical instrument/sample identity, complete
  PCM payloads, and supported metadata through a declared format/profile.
- History properties concern retained successful commands with no intervening
  edit; eviction and redo-branch truncation are explicit exceptions.
- Error behavior follows each operation's contract. An editor rollback theorem
  is not automatically an API-local-editor or filesystem rollback theorem.
- A binding record includes dependency hashes, not only the target function's
  name. Model proofs and tested/extracted source bindings have separate statuses.

Names and PCM hashes alone cannot prove asset identity. Use ghost identities for
structural edit proofs and compare complete payloads in executable conformance
cases. Hashes can summarize evidence but are not the equality relation.

## Core model — M1

Targets: [core types](../../crates/rustytracker-core/src/lib.rs) and
[validation policies](../../crates/rustytracker-core/src/validation.rs).

Implemented names live in `Tracker.Model` in
[Core.lean](../../formal/Tracker/Proofs/Core.lean) and
[Profiles.lean](../../formal/Tracker/Proofs/Profiles.lean). The exact 53 declarations,
profiles, source hashes and hypotheses are in
[coverage.toml](../../formal/coverage.toml) and the compiled audit report.
The table retains the original family names; these are not additional compiled
declarations. `Exportable` currently states structural admission, and the
discrete playable domain excludes effects. Neither is a codec/playback proof.

| ID | Proposed declaration | Quantified property and domain |
| --- | --- | --- |
| CORE-01 | `Pattern.index_bijection` | For positive rows/channels and coordinates within bounds, linearization is injective, lies within cell storage, and has the expected inverse |
| CORE-02 | `Bounds.checked_arithmetic_refines` | Checked word arithmetic equals mathematical arithmetic when representable and reports overflow otherwise; instantiate widths and native/WASM `usize` profiles |
| CORE-03 | `Note.encode_decode` | Empty, keys 1–96, and note-off 121 roundtrip without collisions; invalid encodings have an explicit normalization/error policy |
| CORE-04 | `FixedText.valid_prefix` | Truncation preserves UTF-8 validity, produces a prefix, respects byte capacity, and is idempotent; cross-C++ claims use the separate byte-text profile |
| CORE-05 | `Module.empty_valid` | Each accepted initial active-channel count constructs the specified pools, dimensions, order, timing, and valid default references; include the 8/32 and 128×16 defaults |
| CORE-06 | `References.resolve_identity` | Valid pattern/instrument/slot/note-map resolution selects the declared logical sample; zero sentinel and absent mappings are separate cases |

## Editor and undo — M3

The structural leaves use actual [instrument/history](../../formal/Tracker/Edit/Proofs.lean),
[sample-pool](../../formal/Tracker/Edit/PoolProofs.lean) and
[track](../../formal/Tracker/Edit/TrackProofs.lean) declarations under `Tracker.Edit`.
EDIT-01–10 now have restricted model leaves, with 357 separate Rust comparison
scenarios. [Cell/range](../../formal/Tracker/Edit/CellProofs.lean) and
[order/pattern](../../formal/Tracker/Edit/StructureProofs.lean) declarations add
frame, clipping, minimum-count and surviving-target guarantees.
[Row declarations](../../formal/Tracker/Edit/RowProofs.lean) add whole-pattern
roundtrip guarantees using only the discarded/deleted row, with explicit loss
contracts and hidden-column preservation. Waveform/loop
sub-obligations of EDIT-03/09, full storage invariants and production
command representation/inverse proofs remain pending. These are `model_only`;
catalog rows name intended full families, not completion claims.

Targets: [editor operations](../../crates/rustytracker-edit/src/lib.rs),
[asset regressions](../../crates/rustytracker-edit/tests/assets.rs), and
[track regressions](../../crates/rustytracker-edit/tests/tracks.rs).

| ID | Proposed declaration | Quantified property and domain |
| --- | --- | --- |
| EDIT-01 | `Instrument.insert_preserves_resolution` | Under representable insertion, every nonzero surviving reference resolves to its former instrument across all allocated cells; zero remains zero |
| EDIT-02 | `Instrument.delete_preserves_survivors` | Deleted references clear to zero without changing notes; all other references preserve identity after remapping |
| EDIT-03 | `Sample.pool_edit_preserves_references` | Insertion/deletion remaps global slots and note maps consistently; surviving samples retain identity and removed references follow the declared clearing policy |
| EDIT-04 | `Editor.error_atomic` | For cataloged atomic commands, any validation/remapping/capacity error preserves the module and history; successful edits preserve the appropriate invariant |
| EDIT-05 | `Track.edit_preserves_columns` | Spare-capacity and exact-capacity insertion/deletion preserve surviving active columns and later hidden data; occupied spare capacity fails atomically; insertion returns the requested index |
| EDIT-06 | `Sample.attach_maps_notes` | Valid attachment replaces only the requested slot and affected note mappings, including empty slot zero initialization; unsupported indexes leave editor state unchanged |
| EDIT-07 | `Instrument.default_has_one_slot` | New instruments with a default sample have exactly slot zero occupied and 96 notes mapped to it; initial empty-core pool construction is a different case |
| EDIT-08 | `History.undo_redo_inverse` | Undo and redo restore the exact retained module state for a successful command, including reference remapping; PCM contents are preserved independently of shared ownership |
| EDIT-09 | `Pattern.patch_frame_property` | Cell/range edits and transforms affect only their declared region; transpose/remapping results obey note/effect bounds and documented clipping rules |
| EDIT-10 | `Structure.orders_patterns_and_history` | Order/pattern insert/delete preserve surviving targets and minimum-order/pattern constraints; retained history stays within 64 and branch truncation/eviction is explicit |

Sample waveform operations need sub-obligations under EDIT-03/09: output length,
loop relocation after crop/cut, sample-value range after amplitude transforms,
and the exact inverse only for transformations that are actually reversible.
Do not label destructive clipping or resampling lossless.

## Codecs, file boundaries, and WAV — M4

Targets: [XM parser](../../crates/rustytracker-xm/src/parser.rs),
[XM writer](../../crates/rustytracker-xm/src/writer.rs),
[MOD codec](../../crates/rustytracker-mod/src/lib.rs), and
[WAV writer](../../crates/rustytracker-play/src/wav.rs).

| ID | Proposed declaration | Quantified property and domain |
| --- | --- | --- |
| CODEC-01 | `ByteReader.read_bounds` | Successful reads consume exactly their width within the input; checked offsets cannot wrap; each failure reports the declared context |
| CODEC-02 | `XM.packed_cell_roundtrip` | Supported cell fields roundtrip through packed/unpacked forms with correct flag and consumed-length accounting; malformed/truncated masks have explicit behavior |
| CODEC-03 | `XM.delta8_inverse` | For every finite 8-bit PCM sequence, wrapping delta encoding followed by accumulation restores all values and length |
| CODEC-04 | `XM.delta16_inverse` | The corresponding 16-bit theorem includes little-endian words and two-byte alignment; incomplete trailing input follows its declared policy |
| CODEC-05 | `Effects.format_mapping_inverse` | Inverse effect/volume-column mappings preserve the declared supported subset, including operand-zero cases; unsupported mappings are classified separately |
| CODEC-06 | `XM.module_roundtrip_normalized` | For the supported export profile, parsing written bytes yields independently defined XM normalization while preserving meaningful `Obs` |
| CODEC-07 | `MOD.module_roundtrip_projected` | For MOD's supported projection, writing/parsing preserves representable notes/assets and applies declared channel/sample/frequency/metadata conversions |
| CODEC-08 | `Parser.termination_and_result_shape` | Finite reads/recursion terminate within a justified input-derived budget; accepted profiles produce `SV`, malformed inputs yield defined errors/normalization; memory admission is separate |
| CODEC-09 | `Conversion.report_covers_changes` | Every meaningful changed field in the observable inventory is explained by the conversion report; pool padding/reindexing has its own normalization classification |
| CODEC-10 | `WAV.checked_sizes` | Rates 1–192000, positive bounded frames, RIFF/data sizes, byte rate, and duration conversions satisfy representability checks; out-of-domain inputs return errors |
| CODEC-11 | `WAV.stream_memory_equivalent` | With the same initial playback/rate/bound and successful sink operations, both paths emit identical headers/PCM with sizes from actual frames; memory limits and sink errors remain explicit |

Roundtrip proofs require a nonempty supported profile with meaningful sample,
note, and effect witnesses. Input-derived budgets must accept those witnesses;
an always-failing parser is not a successful safety/compatibility implementation.

## Sequencer, effects, and loops — M5

Targets: [cursor](../../crates/rustytracker-play/src/cursor.rs),
[timing](../../crates/rustytracker-play/src/timing.rs),
[channel state](../../crates/rustytracker-play/src/channel.rs),
[sequencer](../../crates/rustytracker-play/src/sequencer.rs),
[effects](../../crates/rustytracker-play/src/effects.rs),
[envelopes](../../crates/rustytracker-play/src/envelope.rs), and
[mixer voices](../../crates/rustytracker-play/src/mixer.rs).

| ID | Proposed declaration | Quantified property and domain |
| --- | --- | --- |
| PLAY-01 | `Cursor.step_preserves_position_bounds` | From `PV`, each successful tick/row/jump has valid order/pattern/row/tick; invalid-target behavior preserves defined visible position and models pending-target consumption |
| PLAY-02 | `Timing.positive_progress_and_rounding` | Positive supported BPM/speed/rate yields advancing integer/rational clock state with production rounding, including the low-rate clock profile |
| PLAY-03 | `Channel.instrument_memory` | Nonzero references update memory, note-only/zero cells reuse it, and note-off follows the declared state transition; resolution remains valid in the playable domain |
| PLAY-04 | `Effects.operand_memory_and_order` | Each supported effect family implements its specified zero-operand reuse and row/tick ordering; compose only after proving interactions such as jump/break and note-delay/cut |
| PLAY-05 | `Effects.value_bounds` | Volume, panning, period, offsets, fadeout, and effect state remain within their declared ranges under validated input/effect profiles |
| PLAY-06 | `Envelope.step_valid` | Validated point/sustain/loop profiles preserve envelope-index/tick validity and specified gain/pan bounds through key-on/off and fadeout |
| PLAY-07 | `Sample.loop_position_valid` | For valid data/loop metadata and finite nonnegative stepping, none/forward/ping-pong transitions avoid invalid dereferences, including zero/one-frame and boundary cases |
| PLAY-08 | `Render.finite_prefix_bounded` | An explicit frame budget bounds engine steps and output; termination/error/song-end conventions are defined without requiring looping songs eventually end |
| PLAY-09 | `Mixer.mute_solo_state_projection` | Changing only mute/solo gates preserves future voice/sequencer evolution over matched inputs; restoring audibility matches the continuously updated voice; stopped/disarmed cases are distinct |

PLAY-04 is expanded effect family by effect family, not discharged by assuming a
generic `effectsCorrect` premise. Each family has a MilkyTracker reference trace
and a normalized-observation definition.

## DSP and numeric refinement — M6

Targets: [mixer](../../crates/rustytracker-play/src/mixer.rs),
[sample interpolation](../../crates/rustytracker-play/src/sample.rs),
[warmth](../../crates/rustytracker-play/src/warmth.rs),
[mode selection](../../crates/rustytracker-play/src/mode.rs), and
[preview](../../crates/rustytracker-play/src/preview.rs).

| ID | Proposed declaration | Quantified property and domain |
| --- | --- | --- |
| DSP-01 | `Pan.neutral_extremes_and_gain_sum` | Over the declared arithmetic model, neutral track pan preserves voice pan, hard pans select one side, and left/right gains sum to one after clamping |
| DSP-02 | `PCM.clipping_and_normalization_bounds` | Integer clipping stays in signed-16 range and normalized adapters stay in their defined output interval, including exact zero and endpoints |
| DSP-03 | `Interpolation.endpoints_and_neighbors` | Linear/cubic endpoint values and nonloop/forward/ping-pong neighbor selection obey the interpolation contract; no cubic convex-hull claim |
| DSP-04 | `Warmth.ideal_bounds_and_stability` | Ideal soft clipping is odd/bounded; the one-pole recurrence with coefficient in [0,1] preserves the amplitude interval; convergence claims state their stricter coefficient hypotheses |
| DSP-05 | `Numeric.implementation_refinement` | Selected fixed-point/IEEE calculations match the mathematical specification with explicit rounding/error bounds and finite-state assumptions justified by prior steps; libm contracts remain visible |
| DSP-06 | `Preview.silent_composition_identity` | Inactive preview adds no contribution and preserves module-only output under the adapter's clamp/numeric policy; active preview does not mutate song sequencer state |
| DSP-07 | `Modes.feature_isolation` | RustySynth alone selects cubic/warmth; other modes take their declared interpolation/clock path without entering that stage |

Exact PCM equivalence and bounded-error equivalence are separate targets. A
tolerance needs a derived numeric explanation and a profile-specific metric,
not a threshold chosen after observing a failing reference test.

## API and external effects — M7

Targets: [CLI API](../../crates/rustytracker-cli/src/api.rs),
[persistence tests](../../crates/rustytracker-cli/tests/persistence.rs), and
[API launch tests](../../crates/rustytracker-cli/tests/api_launch.rs).

| ID | Proposed declaration | Quantified property and domain |
| --- | --- | --- |
| API-01 | `Persistence.response_matches_bytes` | Successful new/patch responses describe parsed returned bytes; surviving meaningful new samples have supported ownership at batch completion; interim orphans and deleted samples are explicit |
| API-02 | `Protocol.schema_and_aliases` | The accepted v1 schema has optional string IDs, rejects unknown fields, and gives canonical loop spelling/aliases the same semantics; this is not a JSON-RPC theorem |
| API-03 | `Render.admission_and_destination` | Default/explicit bounds, inline byte limits, rate checks, and file-only destination requirements classify requests before rendering/output effects; successful requests select a useful artifact |
| API-04 | `Launch.protocol_descriptor_separation` | Under the process/descriptor environment contract, child input/output cannot append to or retain the API response stream; stderr uses the independent declared log |

Represent file/process actions as requested effects with success/failure results.
This lets Lean prove policy and protocol properties without pretending it has
proved POSIX/macOS filesystem or process-launch implementations.

## Audio runtime and ownership — M7

Targets: [callback and engine](../../crates/rustytracker-ui/src/playback.rs),
[reclaimer](../../crates/rustytracker-ui/src/reclaimer.rs), and
[WASM adapter](../../crates/rustytracker-wasm/src/lib.rs).

| ID | Proposed declaration | Quantified property and domain |
| --- | --- | --- |
| RT-01 | `Device.frame_count_and_routing` | For positive stride and matched commands, each complete physical frame advances once; mono averages, first two channels receive stereo, and extra/trailing data is silent; WASM's unequal buffers use its separate count rule |
| RT-02 | `Owners.callback_has_no_final_module_drop` | From a registered-owner invariant, every callback module transition retains a non-callback final owner, including failed submission/retirement pressure cases under queue contracts |
| RT-03 | `Retirement.deferral_preserves_order` | Full retirement retains the pending update and accepted-command FIFO order without overrunning capacity; command-admission failures are modeled separately |
| RT-04 | `Reclaimer.eventual_release` | Given fair worker steps and eventual release of other owners, retired modules/PCM are eventually reclaimed; no unconditional wall-clock bound |
| RT-05 | `Shutdown.no_callback_after_worker_release` | Given the stream-stop barrier, worker draining/teardown cannot leave a live callback without its lifetime invariant; final releases during UI teardown remain off callback |

RT proofs specify which queue/atomic/stream assumptions are used. They do not
certify the external SPSC implementation, weak-memory model, allocator, or
absence of unrelated `PlaybackState`/control/preview allocations.

## Desktop and browser controller — M7

Targets: [desktop app](../../crates/rustytracker-ui/src/app.rs),
[input](../../crates/rustytracker-ui/src/input.rs),
[WASM API](../../crates/rustytracker-wasm/src/lib.rs), and
[browser controller](../../web/app.js).

| ID | Proposed declaration | Quantified property and domain |
| --- | --- | --- |
| UI-01 | `Controller.selection_bounds` | Load, structural edits, undo/redo, and navigation preserve or deliberately clamp pattern/channel/row/instrument/sample selections according to the controller contract |
| UI-02 | `Transport.generation_and_reset` | Completed play/pause/stop/load/reload transitions follow the defined state machine; obsolete generation output is excluded after completion, with pending-command/acknowledgment semantics made explicit |
| UI-03 | `Frontend.shared_engine_observations` | Offline/native/WASM adapters given identical engine state, settings, controls, rates, and steps have identical discrete progression and the output relation established by DSP-05 |

Native/browser implementations are initially conformance-tested bindings.
Rendering appearance, user perception, OS focus/dialog behavior, and actual
speaker latency remain manual/environmental checks.

## MilkyTracker relations — staged from M1, completed by M8

Reference source paths at the pinned checkout: `src/milkyplay/XModule.*`,
`LoaderXM.cpp`, `ExporterXM.cpp`, `LoaderMOD.cpp`, `PlayerSTD.cpp`,
`PlayerIT.cpp`, `ChannelMixer.cpp`, `src/tracker/ModuleEditor.cpp`,
`PatternEditor*.cpp`, and `SampleEditor.cpp`.

| ID | Proposed declaration | Quantified property and domain |
| --- | --- | --- |
| MILKY-01 | `Compat.observation_relation` | Declared Rust/Milky model representations map to a shared observation with explicit zero/one-based IDs, pools, effects, channels, names, and format normalization |
| MILKY-02 | `Compat.finite_prefix_simulation` | Related initial states and compatible matched inputs preserve the relation after each finite edit/tick/render prefix in a named supported profile; weaker relations/intentional divergences are listed |
| MILKY-03 | `Compat.codec_projection_agreement` | Rust and Milky codec models agree on supported byte/semantic projections and classify documented malformed-input differences; executable adapters supply separate conformance evidence |
| MILKY-04 | `Cpp.selected_function_refinement` | A selected C++ function refines its Lean model only through the M8 semantics-binding gate, with defined-behavior, compiler, integer-width, and external assumptions recorded |

MilkyTracker's C++ executable is a behavioral reference, not an axiom asserting
all its results are correct. Each disagreement becomes a minimized case and a
decision: Rust defect, original defect, documented compatibility behavior,
intentional extension, or unresolved observation mismatch.

## Relation to the consolidated review

| Review findings | Primary theorem families |
| --- | --- |
| F01 | DSP-01, DSP-05 |
| F02 | EDIT-01, EDIT-02, EDIT-08 |
| F03 | EDIT-03, EDIT-06, API-01 |
| F04 | EDIT-07, CODEC-06 |
| F05 | CODEC-09, API-01 |
| F06 | PLAY-09 |
| F07 | EDIT-04, EDIT-05 |
| F08 | EDIT-05 |
| F09 | API-04 |
| F10 | CORE-02, CODEC-10 |
| F11 | API-02 |
| F12 | RT-01, UI-03 |
| F13 | RT-02, RT-03, RT-04, RT-05 |
| F14 | CODEC-10, API-03 |

For each historical regression, retain a meaningful witness and a deliberately
incorrect model/adapter mutation that fails its proof or conformance gate. This
checks that the formal layer would detect the reviewed defect rather than
merely proving an unrelated fact.
