# RustyTracker Review (Claude)

**Date:** 2026-10-10
**Branch:** `merciful-cherry-bfe11bf6` @ `c33a0dc` (merge of PR #80, LLM API)
**Reviewer:** Claude Code (Opus 5.5)

## Scope

- **Workspace health:** I ran `cargo fmt --check`, `cargo clippy --workspace --all-targets` and `cargo test --workspace --no-fail-fast` across all 9 crates.
- **Correctness review:** This went line by line through the recent LLM-API work (`6b39844..HEAD`): `crates/rustytracker-cli/src/api.rs`, the new `ModuleEditor` structural operations and the new `Pattern` channel operations. It also covered the mixer change in `6b39844`, because `module.render_wav` produces its output through that code. Findings 2, 3, 7, 11 and 14 were reproduced by running the `api` command.
- **Cross-check:** Each claim in `agy-review.md` was checked against the code (see the last section).
- **Not covered:** Older, stable parser and player code (XM/MOD loaders, effect processing) only went through the test suite. It was not audited line by line.

## Health

| Check | Result |
|---|---|
| `cargo fmt --check` | ✅ clean |
| `cargo clippy` | ⚠️ ~50 warnings (no errors). 37 are `uninlined_format_args`, mostly in `rustytracker-xm` test `writer_fixtures`. 4 are dead code in `rustytracker-ui`: `get_position`, `is_success`, `waveform_loop_rect`, `waveform_sample_index`. The rest: derivable `impl Default` (3), `expect_fun_call` (2), `field_reassign_with_default` (2) and single lints in cli and ui. |
| `cargo test` | ❌ **269 passed, 1 failed**: `rustytracker-cli --test regression` gives `PCM output mismatch for synthetic_mod in mode hifi` (`88e5efec581056c2` ≠ `747d6598ae73e1b4`). |

**Root cause of the failure, verified:** this is finding 4 below. I temporarily restored the voice pan in the mixer and the regression test passed. I then reverted the change; the working tree has no code changes from this review.

## Findings

Ranked by severity. Line numbers refer to `c33a0dc`.

### P0: Security

**1. `module.launch_ui` runs any program, and API output paths are not validated.** `crates/rustytracker-cli/src/api.rs:652`
`ui_binary` comes straight from the request and is passed to `spawn()`. `output_path` in both `launch_ui` and `render_wav` skips the `validate_export_path` check that the CLI `export-wav` command applies.
*Scenario:* An LLM driven by injected text sends `{"method":"module.launch_ui","params":{"ui_binary":"/bin/sh",...}}`, or `render_wav` with `output_path` set to `~/.bashrc`. That runs an arbitrary program or overwrites any file the user can write.
*Fix:* Remove `ui_binary` from the request; resolve the UI binary next to the current executable or through config. Run every `output_path` through `validate_export_path` and refuse to overwrite existing files unless the request explicitly allows it.

### P0: Data loss and corruption

**2. `create_instrument` puts its default sample in all 16 slots, so the XM writer saves it 16 times.** `crates/rustytracker-edit/src/lib.rs:928`
*Reproduced:* `module.new` with `create_sample` (pcm8 "Sine") and `create_instrument` with `default_sample_index=2048`. Re-parsing the output gives 2064 samples, with "Sine" duplicated at 2048..2063.

**3. `create_sample` without an index is silently dropped from XM output.** `crates/rustytracker-edit/src/lib.rs:986`
The new sample goes after the 2048 placeholder samples (or after `instruments*16` in a loaded XM). No instrument points at that slot, so the writer skips it.
*Reproduced:* The response says `ok:true` and `result.module` lists the sample, but `module_bytes` contains no named samples.

**4. The mixer ignores each voice's pan, so all output is centered.** `crates/rustytracker-play/src/mixer.rs:475`. Introduced in `6b39844`.
The voice's computed pan is bound as `_pan` and replaced by `control.pan`, which defaults to the center value `0x80`. Amiga L/R/R/L panning, XM instrument panning, pan envelopes and `8xx`/`Pxx` all stop working in `export-wav`, `module.render_wav` and the UI.
*Fix, verified to make the golden test pass again:*
```rust
if let Some((channel_mono_pcm, pan)) = voice.render_sample(...)? {
    ...
    let effective_pan = (pan as i32 + control.pan as i32 - 128).clamp(0, 255);
    let right_gain = effective_pan as f64 / 255.0;
```
With the default control pan (128), this formula gives exactly the old output.

**5. `create_instrument(Some(i))` and `delete_instrument` don't update instrument numbers in pattern cells.** `crates/rustytracker-edit/src/lib.rs:937`
Pattern cells store 1-based instrument numbers. Inserting at index 0 makes every note play the previous instrument (or the new empty one); deleting shifts them the other way. The whole song plays the wrong instruments.
*Fix:* Renumber `cell.instrument` in every pattern, the same way `delete_pattern` renumbers `orders`.

### P1: Wrong behavior

**6. `launch_ui` doesn't detach the child's stdio.** `crates/rustytracker-cli/src/api.rs:654`
The GUI keeps the caller's stdout pipe open. A harness that reads until EOF, such as `subprocess.run(capture_output=True)`, hangs until the UI window closes, and anything the UI logs gets mixed into the JSON response.
*Fix:* Set `Stdio::null()` for stdin, stdout and stderr.

**7. An unbounded `sample_rate` causes integer overflow.** `crates/rustytracker-cli/src/api.rs:931`
`sample_rate * 4`, `total_frames_written * 4` and the copied `sample_rate * 3600` are unchecked `u32` multiplications.
*Reproduced:* `sample_rate: 2000000000` panics with "attempt to multiply with overflow" and returns no JSON. A release build would instead write a corrupt WAV header.
*Fix:* Restrict `sample_rate` to a sane range (for example 8000 to 192000) and use checked or `u64` arithmetic.

**8. `result.module` describes the module in memory, not the bytes actually written.** `crates/rustytracker-cli/src/api.rs:705` (also `:488`)
Data lost in findings 2 and 3, or by `output_format=mod` (the dump lists 128 instruments but the MOD file holds 31), still shows up in the dump. LLM callers trust the dump and never notice the loss.
*Fix:* Build the dump by re-parsing the bytes that were just written.

**9. `insert_track` fails on `Module::empty()`, and a failure leaves the module half-changed.** `crates/rustytracker-edit/src/lib.rs:798`
`Module::empty()` always creates 32-channel patterns, so `insert_track(0)` returns `InvalidChannelCount(33)` even when the module has 8 channels. If a later pattern fails, earlier patterns have already gained a channel but `channel_count` hasn't changed. The API avoids this only by resizing patterns in `normalize_new_module_patterns`.
*Fix:* Check every pattern before changing any of them, and make `Module::empty_with_channels` or `Pattern::insert_channel` respect the real channel count.

**10. `create_instrument` with no `default_sample_index` uses global sample 0.** `crates/rustytracker-edit/src/lib.rs:925`
In a loaded XM, sample 0 belongs to instrument 1, so the new "Bass" plays instrument 1's sample, and finding 2 writes it 16 times.

**11. The API rejects the loop-kind spelling its own dump uses.** `crates/rustytracker-cli/src/api.rs:1229`
The dump writes `ping_pong`; the parser only accepts `ping-pong` and `pingpong`. Sending dump output back to the API fails.

**12. `insert_track` returns the wrong index.** `crates/rustytracker-edit/src/lib.rs:808`
It returns `channel_count - 1` instead of `index`, so `insert_track(0)` on an 8-channel module returns 8. The other `create_*` operations return the index where the item was inserted.

### P2: Robustness, API design and performance

**13. `render_wav` defaults are dangerous.** `crates/rustytracker-cli/src/api.rs:600`
With no `duration_ms`, a looping song renders up to the 1-hour cap, and `include_wav=true` puts it inline as base64. That is about 635 MB of PCM plus about 850 MB of base64, roughly 1 GB on stdout. A typo such as `"duration"` is silently ignored, which suggests the request structs need `#[serde(deny_unknown_fields)]`. With `include_wav=false` and no `output_path`, the whole render runs and nothing is returned.

**14. A numeric `id` rejects the whole request.** `crates/rustytracker-cli/src/api.rs:99`
`ApiRequest.id` is `Option<String>`. `{"id":1,"method":"ping"}` gets a parse error with `id:null`, so the caller can't match the error to its request. Accept `serde_json::Value`.

**15. Each structural edit makes two deep copies of the module.** `crates/rustytracker-edit/src/lib.rs:795`
Each new structural operation clones the whole `Module` twice (before and after) for undo, on top of `replace_module_with_undo`. The API editor never uses undo but still keeps up to 128 of these snapshots. Code that should be shared is also copied: `render_to_wav_with_frame_limit` duplicates `PlaybackState::render_to_wav`, and `load_module_from_params` duplicates `load_module_from_file`.

**16. Audio thread: the old module is freed in the real-time callback.** `crates/rustytracker-ui/src/playback.rs:395`
`AudioCommand::UpdateModule(Module)` replaces `local_state.module` inside `write_audio`, so the previous `Module` (all pattern cells and sample data) is freed on the audio thread. That can cause dropouts.
*Fix:* Send the module as `Arc<Module>` and drop the old one on a non-real-time thread, or send it back through a return ring buffer.

**17. The audio callback assumes stereo output.** `crates/rustytracker-ui/src/playback.rs:450`
The stream uses the device's `default_output_config()` with whatever channel count it reports, but `write_audio` always splits the buffer with `chunks_mut(2)`. A `frame.len() >= 2` guard prevents a panic. On a mono device, though, playback runs at 2× speed with L and R interleaved, and on a 6-channel device it runs at ⅓ speed with channels in the wrong places.
*Fix:* Use `config.channels()` as the frame stride and write zeros to channels 3 and up.

### P3: Tests and housekeeping

**18. The API tests mostly skip without saying so.** `crates/rustytracker-cli/tests/api.rs`
9 of 13 tests return early, and pass, when the MilkyTracker fixtures are missing. `api_module_new_creates_structure` checks sample 0 instead of the sample it created, so it missed finding 3. `api_module_new_supports_empty_sample_kind` only checks the dump (see finding 8).
*Fix:* Mark fixture-dependent tests `#[ignore]` or have them report the skip. Add tests that re-parse `module_bytes`.

**19. The regression test writes into the source tree and leaves the file behind when it fails.** `crates/rustytracker-cli/tests/regression.rs:157`
`temp_synthetic_regression.mod` is written into `crates/rustytracker-cli/tests/`, and cleanup at `:222` only runs if every assertion passes. That is why the untracked file was in `git status`. Use `tempfile`, or `std::env::temp_dir()` with a drop guard.

**20. Clippy and dead code:** see Health above. Running `cargo clippy --fix` handles most of it; the 4 dead `rustytracker-ui` functions need a decision: delete them or wire them up.

**21. README drift.** `README.md:119-127`
The "Planned crates" list still includes `rustytracker-mod`, `-play`, `-edit`, `-cli` and `-ui`, but all five are implemented workspace members.

## Checking `agy-review.md`

| agy claim | Verdict |
|---|---|
| P0: mixer pan regression from `6b39844` breaks the golden test | ✅ **Confirmed.** The suggested fix was tested and makes the regression test pass. |
| P1: `insert_track` returns the wrong index | ✅ Confirmed (finding 12). |
| P1: `delete_instrument` doesn't renumber pattern cells | ✅ Confirmed. `create_instrument(Some(i))` has the same bug (finding 5). |
| P2: `Module` freed on the audio thread | ✅ Confirmed (finding 16). |
| P2: `chunks_mut(2)` can "misalign samples or panic" | ⚠️ **Partly right.** It misaligns, but the `frame.len() >= 2` guard prevents a panic (finding 17). |
| Dead code and clippy items | ✅ Confirmed. The total is ~50 warnings, not 11; most are `uninlined_format_args` in xm tests. |
| README "Planned crates" drift | ✅ Confirmed. It also lists `rustytracker-cli`, which agy left out. |
| "260+ tests pass, 1 failure" | ✅ Exact count: 269 passed, 1 failed. |

**Missing from agy-review:** the arbitrary-program and arbitrary-file-write risk in the API (finding 1), the XM sample duplication and dropped samples (2, 3), the overflow panic (7), the dump not matching the written bytes (8), the stdio hang in `launch_ui` (6), the `insert_track` atomicity bug (9), and the fact that most API tests skip without saying so (18). All of these are in the new LLM API from PR #80, which agy summarized as having "strict validation" and "safe temporary file handling".

## Suggested order of work

1. **Finding 4:** restore voice pan (a 3-line change). This makes the test suite pass again.
2. **Finding 1:** remove `ui_binary` from the request and validate every `output_path`. Do this before anyone wires the API to an LLM.
3. **Findings 2, 3, 5, 8 and 10:** fix the data-loss bugs in the editor and API, and build the dump from the written bytes so these bugs are caught in future.
4. **Findings 6, 7, 9, 11, 12 and 14:** fix the remaining wrong behavior.
5. **Findings 16 and 17:** fix the audio-thread problems before the UI gets more real-time features.
6. **Findings 18 to 21:** tests, clippy and docs.
