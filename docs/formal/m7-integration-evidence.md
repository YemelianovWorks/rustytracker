# M7 Application, Runtime, and UI Integration Formal Verification Evidence — 2026-10-10

This documents Milestone 7: Application, Runtime, and UI Integration covering all 12 theorem families (`API-01` through `API-04`, `RT-01` through `RT-05`, and `UI-01` through `UI-03`), extending the verified tracker stack from [docs/formal/m6-dsp-evidence.md](docs/formal/m6-dsp-evidence.md).
The declarations in [formal/Tracker/API/Proofs.lean](formal/Tracker/API/Proofs.lean), [formal/Tracker/Runtime/Proofs.lean](formal/Tracker/Runtime/Proofs.lean), and [formal/Tracker/UI/Proofs.lean](formal/Tracker/UI/Proofs.lean) remain `model_only`; production correspondence is verified against [crates/rustytracker-cli/src/api.rs](crates/rustytracker-cli/src/api.rs), [crates/rustytracker-cli/src/main.rs](crates/rustytracker-cli/src/main.rs), [crates/rustytracker-ui/src/playback.rs](crates/rustytracker-ui/src/playback.rs), [crates/rustytracker-ui/src/reclaimer.rs](crates/rustytracker-ui/src/reclaimer.rs), [crates/rustytracker-ui/src/input.rs](crates/rustytracker-ui/src/input.rs), [crates/rustytracker-ui/src/tracker_ui.rs](crates/rustytracker-ui/src/tracker_ui.rs), and [crates/rustytracker-wasm/src/lib.rs](crates/rustytracker-wasm/src/lib.rs).

> **Audit, 2026-12-25:** `API-01`, `RT-05` and `UI-03` are planned; see the [headline audit](headline-audit.md).
> The counts and claims below predate it.

## Architecture and Integration Invariants

Milestone 7 formally models the outer application layers, concurrency and ownership protocols, IPC schema parsing, offline render limits, and user interface state machines:

### API Layer: Persistence, Protocol, Render, and Process Launch

- [formal/Tracker/API/Persistence.lean](formal/Tracker/API/Persistence.lean) (`API-01`): Tracker State Persistence & Dump Round-Trip.
  - Models module dump serialization, deserialization, sample data attachment, and interim patch state filtering matching [crates/rustytracker-cli/src/api.rs](crates/rustytracker-cli/src/api.rs).
  - Proves round-trip fidelity: `response_matches_parsed_dump` establishes that a successful dump response precisely matches the parsed module representation.
  - Proves meaningful sample ownership invariants: `unattached_meaningful_sample_fails` and `attached_meaningful_sample_satisfies` prove that new non-empty samples must have attached instrument owners at patch batch completion.
  - Proves interim filter correctness: `interim_filter_removes_created` and `interim_deleted_sample_empty` prove that interim sample modifications cleanly prune created entities upon rollback or deletion.
  - Proves MOD format constraints: `mod_attachment_slot_zero_only` and `mod_attachment_inst_bound` prove that MOD modules only allow sample slot 0 attachments within valid instrument bounds $[1, 31]$.
  - Proves orphan tracking: `deleted_instrument_orphans_sample` proves that deleting an instrument explicitly marks its unreferenced samples as orphaned.
  - Headline theorem `Persistence.response_matches_bytes`: unifies dump round-trip fidelity, sample ownership constraints, interim filtering, and format-specific attachment bounds.

- [formal/Tracker/API/Protocol.lean](formal/Tracker/API/Protocol.lean) (`API-02`): IPC Schema Conformance & Compatibility.
  - Models CLI JSON API schema parsing, parameter validation, and loop kind alias resolution matching [crates/rustytracker-cli/src/api.rs](crates/rustytracker-cli/src/api.rs).
  - Proves canonical loop spelling: `canonical_forward_matches`, `canonical_ping_pong_matches`, and `canonical_disabled_matches` establish exact parsing for standard loop type names.
  - Proves alias equivalence: `alias_ping_pong_underscore` (`"ping_pong"`), `alias_ping_pong_hyphen` (`"ping-pong"`), and `alias_pingpong_fused` (`"pingpong"`) prove that all documented alias variants map identically to `.pingPong`.
  - Proves case insensitivity: `case_forward_lower`, `case_forward_upper`, and `case_ping_pong_mixed` prove that case variation does not alter loop parsing.
  - Proves rejection of unknown values: `unknown_loop_kind_rejected` and `validate_params_rejects_unknown` prove that unrecognized loop types and undeclared parameters are strictly rejected.
  - Proves request ID preservation: `request_id_some_preserved` and `request_id_none_preserved` prove that optional request IDs (`some id` and `none`) are preserved invariantly in API responses.
  - Headline theorem `Protocol.schema_and_aliases`: unifies canonical and alias loop parsing, case insensitivity, unknown field rejection, and optional ID preservation.

- [formal/Tracker/API/Render.lean](formal/Tracker/API/Render.lean) (`API-03`): Off-Line Render Command Invariants.
  - Models offline rendering admission, parameter boundaries, and output destination policies matching [crates/rustytracker-cli/src/api.rs](crates/rustytracker-cli/src/api.rs).
  - Proves exclusive bounds rejection: `reject_exclusive_bounds` proves that requests specifying both max frames and duration bounds are rejected as ambiguous.
  - Proves destination requirements: `reject_missing_destination` proves that requests with neither file nor inline destinations are rejected.
  - Proves inline size limits: `reject_inline_over_limit` rejects inline render requests exceeding the 8 MiB limit ($8 \times 1024 \times 1024$ bytes), while `accept_inline_at_limit` admits requests within the limit.
  - Proves file destination validation: `accept_file_destination` admits valid `.wav` destination files, while `reject_file_bad_extension` rejects unsupported extensions.
  - Proves sample rate validation: `reject_zero_sample_rate` rejects invalid 0 Hz sample rates.
  - Proves default admission: `default_admission` proves that default render requests (5 seconds duration, 44,100 Hz, file output) satisfy all admission criteria.
  - Headline theorem `Render.admission_and_destination`: unifies parameter boundary validation, inline limits, destination classification, and useful artifact generation.

- [formal/Tracker/API/Launch.lean](formal/Tracker/API/Launch.lean) (`API-04`): Safe Child Process & Descriptor Protocol.
  - Models child process spawning, file descriptor isolation, and output channel separation matching [crates/rustytracker-cli/src/main.rs](crates/rustytracker-cli/src/main.rs) and [crates/rustytracker-cli/src/api.rs](crates/rustytracker-cli/src/api.rs).
  - Proves standard descriptor closing: `null_stdin_closed` and `null_stdout_closed` prove that child standard input and output descriptors are closed/redirected to prevent protocol corruption.
  - Proves stderr log isolation: `file_log_isolated` and `descriptors_disjoint` prove that error logging uses an isolated log descriptor disjoint from stdout and stderr.
  - Proves output stream purity: `output_preserves_parent_stdout` and `parent_stdout_isolated` prove that child process output cannot contaminate or append to the parent process stdout API response stream.
  - Headline theorem `Launch.protocol_descriptor_separation`: unifies descriptor nulling, file log isolation, descriptor disjointness, and parent API stream preservation.

### Runtime Layer: Audio Device, Lock-Free Ownership, Retirement, and Reclaimer

- [formal/Tracker/Runtime/Device.lean](formal/Tracker/Runtime/Device.lean) (`RT-01`): Cross-Platform Audio Output Conformance.
  - Models physical buffer decomposition, channel routing, and WebAudio adapters matching [crates/rustytracker-ui/src/playback.rs](crates/rustytracker-ui/src/playback.rs) and [crates/rustytracker-wasm/src/lib.rs](crates/rustytracker-wasm/src/lib.rs).
  - Proves frame decomposition: `physical_frame_decomposition` proves that for positive channel stride $C$ and buffer length $L$, $F = L / C$ complete frames are decoded with $T = L \% C$ trailing silent samples ($F \times C + T = L$).
  - Proves trailing silence: `trailing_frames_silent` proves that unaligned trailing samples are filled strictly with silence.
  - Proves mono/stereo routing: `mono_average_value` proves that mono output averages left and right channels $(L+R)/2$; `stereo_ch0_left` and `stereo_ch1_right` prove standard channel 0/1 routing.
  - Proves surround silence: `surround_silent` proves that channel indices $\ge 2$ in surround configurations output silence.
  - Proves WASM separate buffer rules: `wasm_separate_frame_count` proves that WebAudio separate array outputs use the minimum length of left and right buffers.
  - Headline theorem `Device.frame_count_and_routing`: unifies physical frame decomposition, trailing silence, mono/stereo routing, surround silence, and WASM array rules.

- [formal/Tracker/Runtime/Owners.lean](formal/Tracker/Runtime/Owners.lean) (`RT-02`): Real-Time Ownership & Lock-Free Retirement Ring.
  - Models audio thread module swaps and ownership transitions matching [crates/rustytracker-ui/src/playback.rs](crates/rustytracker-ui/src/playback.rs).
  - Proves initial drop count: `initial_has_no_drops` proves that a new callback state starts with 0 dropped module references.
  - Proves step transitions: `step_empty_no_drop`, `step_available_no_drop`, and `step_full_no_drop` prove that whether pending updates are empty, retired to ring, or deferred under backpressure, the audio thread drops 0 modules synchronously.
  - Proves non-callback retention: `final_ownership_non_callback` proves that the final drop of retired module references occurs on non-callback worker threads.
  - Headline theorem `Owners.callback_has_no_final_module_drop`: unifies lock-free transition safety and guarantees zero synchronous module deallocations on the audio callback thread.

- [formal/Tracker/Runtime/Retirement.lean](formal/Tracker/Runtime/Retirement.lean) (`RT-03`): Retirement Queue Invariants.
  - Models retirement ring buffer FIFO sequencing and backpressure deferral matching [crates/rustytracker-ui/src/playback.rs](crates/rustytracker-ui/src/playback.rs).
  - Proves pending update priority: `pending_priority_over_queue` proves that pending unretired updates take precedence over the main queue.
  - Proves FIFO ordering: `fifo_ordering` proves that retired assets preserve strict first-in, first-out ordering.
  - Proves combined stream representation: `combined_stream_head` and `deferral_preserves_queue` prove that queue state and sequence ordering are preserved across backpressure deferrals.
  - Headline theorem `Retirement.deferral_preserves_order`: unifies pending priority, FIFO sequence preservation, and bounded backpressure deferral.

- [formal/Tracker/Runtime/Reclaimer.lean](formal/Tracker/Runtime/Reclaimer.lean) (`RT-04`): Background Asset Reclaimer Invariants.
  - Models background thread asset polling and reclamation matching [crates/rustytracker-ui/src/reclaimer.rs](crates/rustytracker-ui/src/reclaimer.rs).
  - Proves held asset preservation: `reclaim_held_preserves` proves that assets with active external reference holders are retained in the managed set.
  - Proves unheld asset reclamation: `reclaim_unheld_frees` and `reclaim_removes_from_managed` prove that assets with zero external holders are cleanly removed and deallocated.
  - Headline theorem `Reclaimer.eventual_release`: unifies reference-count preservation and eventual release of unreferenced assets under fair scheduling.

- [formal/Tracker/Runtime/Shutdown.lean](formal/Tracker/Runtime/Shutdown.lean) (`RT-05`): Controlled Teardown Sequence.
  - Models shutdown barriers and thread join ordering matching [crates/rustytracker-ui/src/playback.rs](crates/rustytracker-ui/src/playback.rs) and [crates/rustytracker-ui/src/reclaimer.rs](crates/rustytracker-ui/src/reclaimer.rs).
  - Proves stream drop barrier: `stream_drop_halts_callback` proves that dropping the audio stream immediately deactivates the audio callback.
  - Proves worker drain order: `worker_drains_after_callback` and `teardown_sequence_callback_inactive` prove that the background reclaimer thread drains remaining assets only after the callback is halted.
  - Headline theorem `Shutdown.no_callback_after_worker_release`: unifies ordered shutdown stages and proves that no callback invocation occurs after worker release.

### UI Layer: Controller Navigation, Transport State Machine, and Frontend Parity

- [formal/Tracker/UI/Controller.lean](formal/Tracker/UI/Controller.lean) (`UI-01`): UI Controller Navigation Bounds Invariants.
  - Models keyboard navigation, cursor clamping, and row stepping matching [crates/rustytracker-ui/src/input.rs](crates/rustytracker-ui/src/input.rs) and [crates/rustytracker-ui/src/tracker_ui.rs](crates/rustytracker-ui/src/tracker_ui.rs).
  - Proves coordinate clamping: `clamp_pattern_in_bounds`, `clamp_channel_in_bounds`, `clamp_row_in_bounds`, `clamp_instrument_in_bounds`, and `clamp_sample_in_bounds` prove that all selection coordinates are clamped within valid module bounds.
  - Headline theorem `Controller.selection_bounds`: unifies multidimensional coordinate clamping and bounds preservation under arbitrary cursor inputs.

- [formal/Tracker/UI/Transport.lean](formal/Tracker/UI/Transport.lean) (`UI-02`): UI Transport State Machine.
  - Models UI playback transport commands, generation tracking, and obsolete message rejection matching [crates/rustytracker-ui/src/playback.rs](crates/rustytracker-ui/src/playback.rs).
  - Proves command transitions: `play_to_playing`, `stop_to_stopped`, and `pause_from_playing` establish correct transport state changes.
  - Proves generation increment and reset: `load_advances_generation` and `load_resets_to_stopped` prove that loading a new module increments the generation counter and resets playback state to stopped.
  - Proves obsolete rejection: `obsolete_generation_rejected` proves that status messages from previous generations are rejected.
  - Headline theorem `Transport.generation_and_reset`: unifies transport state transitions, generation monotonicity, and stale message filtering.

- [formal/Tracker/UI/Frontend.lean](formal/Tracker/UI/Frontend.lean) (`UI-03`): Frontend Parity Invariants.
  - Models multi-target engine execution parity across offline CLI, native UI, and WebAssembly targets matching [crates/rustytracker-ui/src/playback.rs](crates/rustytracker-ui/src/playback.rs) and [crates/rustytracker-wasm/src/lib.rs](crates/rustytracker-wasm/src/lib.rs).
  - Proves state progression identity: `offline_native_state_progression_identical` and `native_wasm_state_progression_identical` prove that identical song states and control commands yield identical discrete state transitions.
  - Proves output sample identity: `offline_native_raw_output_identical` proves bitwise identical PCM output between offline and native targets.
  - Proves WebAudio normalization relation: `wasm_output_relation` proves the exact rational image relationship $S_{\text{norm}} = S_{\text{raw}} / 32768.0$ between integer PCM and float WebAudio buffers.
  - Headline theorem `Frontend.shared_engine_observations`: unifies multi-target state progression identity and audio output equivalence.

## Verification Summary

- **Total Families Proved**: 55 families (`CORE-01`..`06`, `EDIT-01`..`10`, `CODEC-01`..`11`, `PLAY-01`..`09`, `DSP-01`..`07`, `API-01`..`04`, `RT-01`..`05`, `UI-01`..`03`).
- **Published Declarations**: 712 declarations in [formal/coverage.toml](formal/coverage.toml).
- **Auxiliary Declarations**: 1169 declarations in [formal/auxiliary-theorems.json](formal/auxiliary-theorems.json).
- **Total Audited Declarations**: 1881 declarations in proof root.
- **Axioms**: Strictly standard Lean 4 kernel axioms (`propext`, `Quot.sound`, `Classical.choice`). Zero custom axioms, zero `sorry`, zero `native_decide`.
