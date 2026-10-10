# RustyTracker Codebase Review

**Date:** 2026-10-10

**Repository:** [Cargo.toml](Cargo.toml) (RustyTracker Workspace)

**Branch:** `merciful-cherry-bfe11bf6`

**Reviewer:** Antigravity AI Code Reviewer


---

## Executive Summary

| Category | Status | Details |
| :--- | :--- | :--- |
| **Workspace Compilation** | ✅ Pass | All 9 crates in the workspace compile cleanly on Rust 2021 edition. |
| **Test Suite Health** | ⚠️ 1 Failure | **260+ tests pass**; 1 regression fixture fails ([crates/rustytracker-cli/tests/regression.rs](crates/rustytracker-cli/tests/regression.rs)). |
| **Code Formatting** | ✅ Pass | `cargo fmt --check` succeeds with 0 formatting issues. |
| **Clippy & Warnings** | ⚠️ Warnings | 4 dead code warnings in `ui`; 11 clippy suggestions across `cli` and `ui`. |
| **Documentation Sync** | ⚠️ Minor Drift | [README.md](README.md) lists `mod`, `play`, `edit`, and `ui` as "Planned crates" despite full implementation. |

RustyTracker is a well-engineered, test-first Rust reimplementation of MilkyTracker's core audio tracker engine. It demonstrates clean architectural boundaries, strong type invariants in the domain core, high-fidelity format parsers/writers for XM and MOD, multiple resampling and warmth mixer profiles, a custom bitmap-font pattern editor UI, and a recently added JSON-RPC LLM API for automated composition and headless WAV rendering.

However, a recent commit (`6b39844`) introduced a **critical audio DSP regression** that forces all playback channels into centered mono, breaking stereo imaging and failing regression golden fixture tests.

---

## 1. Critical Findings & Regressions

### P0: Stereo Panning Flattening Regression (Audio Output & Golden Hash)

* **Location:** [crates/rustytracker-play/src/mixer.rs](crates/rustytracker-play/src/mixer.rs#L465-L485)
* **Introduced in Commit:** `6b39844` (*"Add RT UI multi-track track controls and status sync"*)
* **Impact:** Mutes stereo separation across all modules; breaks bit-exact MilkyTracker reference output; causes `cargo test -p rustytracker-cli --test regression` to fail.

#### Root Cause Analysis
In [crates/rustytracker-play/src/mixer.rs](crates/rustytracker-play/src/mixer.rs):
```rust
for voice in &mut self.voices {
    if let Some((channel_mono_pcm, _pan)) =
        voice.render_sample(module, sample_rate, mixer_mode, channels)?
    {
        if Self::channel_is_muted_by_controls(track_controls, has_any_solo, voice.channel) {
            continue;
        }

        let control = Self::track_control_or_default(track_controls, voice.channel);
        let right_gain = (control.pan as f64 / 255.0).clamp(0.0, 1.0);
        let left_gain = 1.0 - right_gain;
        let volume = Self::apply_sample_gain(control, channel_mono_pcm);
        mixed_l += volume * left_gain;
        mixed_r += volume * right_gain;
    }
}
```

1. `voice.render_sample()` computes the channel's dynamic stereo panning (`pan`), incorporating Amiga hard-panning (channels 0 & 3 hard-left, 1 & 2 hard-right), XM instrument panning, pan envelopes, and `8xx` effect slides.
2. Commit `6b39844` shadowed this value as `_pan` and replaced the gain calculation with `control.pan`.
3. `MixerTrackControl::default()` initializes `pan` to `SAMPLE_DEFAULT_PANNING` (`128`, center).
4. As a result, **every channel is forced into center-panned mono**, ignoring the module's stereo configuration.
5. In [crates/rustytracker-cli/tests/regression.rs](crates/rustytracker-cli/tests/regression.rs#L209), the synthetic MOD fixture fails on `HiFi` mixer mode:
   ```text
   assertion `left == right` failed: PCM output mismatch for synthetic_mod in mode hifi
     left: "88e5efec581056c2"
    right: "747d6598ae73e1b4"
   ```

#### Remediation
Combine voice `pan` with the track control's pan offset relative to center (`128`):
```rust
let effective_pan = (pan as i32 + control.pan as i32 - 128).clamp(0, 255) as u8;
let right_gain = effective_pan as f64 / 255.0;
let left_gain = 1.0 - right_gain;
```
When `control.pan` is default (`128`), `effective_pan == pan`, preserving 100% bit-exact parity with MilkyTracker reference outputs and existing golden hashes.

---

### P1: `insert_track` Returns Incorrect Track Index

* **Location:** [crates/rustytracker-edit/src/lib.rs](crates/rustytracker-edit/src/lib.rs#L782-L809)
* **Problem:** In `ModuleEditor::insert_track(index)`:
  ```rust
  for pattern in &mut self.module.patterns {
      pattern.insert_channel(index)?;
  }
  self.module.header.channel_count += 1;
  // ...
  Ok((self.module.header.channel_count - 1) as usize)
  ```
  If inserting at track `index = 0`, the new channel is placed at `0`, but the method returns `channel_count - 1` (the last channel index). It should return `Ok(index as usize)`.

---

### P1: `delete_instrument` Does Not Re-index Pattern Cells

* **Location:** [crates/rustytracker-edit/src/lib.rs](crates/rustytracker-edit/src/lib.rs#L947-L964)
* **Problem:** While `delete_sample()` cleans up `sample_slots` and `note_sample_map` across all instruments, and `delete_pattern()` re-indexes `orders`, `delete_instrument()` simply removes the instrument from `module.instruments`. Pattern cells containing 1-based instrument numbers (`cell.instrument`) are left untouched, leaving dangling or shifted instrument references in patterns.

---

## 2. Architecture & Crate Evaluation

```
                      ┌──────────────────────┐
                      │  rustytracker-core   │
                      └──────────┬───────────┘
                                 │
         ┌───────────────────────┼────────────────────────┐
         │                       │                        │
         ▼                       ▼                        ▼
┌─────────────────┐     ┌─────────────────┐      ┌─────────────────┐
│ rustytracker-xm │     │ rustytracker-mod│      │rustytracker-edit│
└────────┬────────┘     └────────┬────────┘      └────────┬────────┘
         │                       │                        │
         └───────────┬───────────┘                        │
                     ▼                                    │
           ┌──────────────────┐                           │
           │rustytracker-play │◄──────────────────────────┘
           └─────────┬────────┘
                     │
         ┌───────────┴───────────┬────────────────────────┐
         ▼                       ▼                        ▼
┌─────────────────┐     ┌─────────────────┐      ┌─────────────────┐
│rustytracker-cli │     │ rustytracker-ui │      │rustytracker-wasm│
└─────────────────┘     └─────────────────┘      └─────────────────┘
```

### [crates/rustytracker-core](crates/rustytracker-core/src/lib.rs)
* **Responsibilities:** Domain primitives, pattern representation, instrument and sample models, and validation logic.
* **Evaluation:** Exceptional adherence to domain boundaries. Avoids raw primitive obsession by providing bounded types like `FixedText<CAPACITY>`, typed `Note`, and explicit effect limits (`DEFAULT_EFFECT_SLOTS = 2`, `EDITOR_PATTERN_CHANNELS = 32`).

### [crates/rustytracker-xm](crates/rustytracker-xm/src/lib.rs)
* **Responsibilities:** XM format loader and exporter.
* **Evaluation:** High-fidelity parser/writer with comprehensive tests (55 tests). Correctly handles packed pattern cell expansion, delta-encoded sample payloads, ModPlug stereo sample mixdown, and envelope points.

### [crates/rustytracker-mod](crates/rustytracker-mod/src/lib.rs)
* **Responsibilities:** ProTracker MOD loader and exporter.
* **Evaluation:** Robust support for 15-instrument and 31-instrument variants, 4- and 8-channel modules, Amiga pitch periods, PAL clocks, and signed 8-bit PCM loading.

### [crates/rustytracker-play](crates/rustytracker-play/src/lib.rs)
* **Responsibilities:** Audio synthesis engine, mixing, envelopes, pitch clocks, and effect processing.
* **Evaluation:**
  * **Mixer Profiles:**
    * `HiFi`: Fast linear interpolation.
    * `RustySynth`: Catmull-Rom cubic interpolation with master warmth (soft-clipping + low-pass filter).
    * `Amiga` / `ProTracker`: Stepped nearest-neighbor interpolation with authentic PAL Amiga clock rates.
  * **Sequencer:** Complete implementation of volume slides, portamento, vibrato tables, arpeggio memory, tremolo, tremor, and pattern jump commands.

### [crates/rustytracker-edit](crates/rustytracker-edit/src/lib.rs)
* **Responsibilities:** Transactional pattern/instrument/module modifications and undo/redo history.
* **Evaluation:** Combines fine-grained reversible delta commands (`SetNote`, `SetInstrument`, `SetEffect`, `TransposeSelection`) with coarse snapshot commands (`ReplaceModule`, `EditInstrumentAndSample`) managed by `UndoHistory` (`limit = 64`).

### [crates/rustytracker-cli](crates/rustytracker-cli/src/lib.rs)
* **Responsibilities:** CLI driver (`dump`, `play-state`, `export-wav`) and LLM JSON-RPC API (`api`).
* **Evaluation:**
  * Added in PR #80, the `api` subcommand provides structured JSON request/response execution (`module.new`, `module.apply_patch`, `module.render_wav`, `module.dump`, `module.launch_ui`).
  * Strict validation with duration bounds (`API_MAX_WAV_RENDER_SECONDS = 3600`) and safe temporary file handling.

### [crates/rustytracker-ui](crates/rustytracker-ui/src/main.rs)
* **Responsibilities:** Desktop GUI tracker shell built on `eframe` and `egui`.
* **Evaluation:**
  * **Custom Renderer ([crates/rustytracker-ui/src/tracker_ui.rs](crates/rustytracker-ui/src/tracker_ui.rs)):** Bypasses generic egui grids in favor of custom-painted rows, visible-range clipping, CP437 bitmap font glyph atlases, and pixel-precise hit-testing.
  * **Audio Thread Synchronization ([crates/rustytracker-ui/src/playback.rs](crates/rustytracker-ui/src/playback.rs)):** Real-time thread decoupled via `rtrb` lock-free ring buffers and atomics for metering and cursor sync.

### [crates/rustytracker-wasm](crates/rustytracker-wasm/src/lib.rs) & [web](web/app.js)
* **Responsibilities:** WebAssembly audio driver and browser test harness.
* **Evaluation:** Compiles `rustytracker-play` to `wasm32-unknown-unknown` with `wasm-bindgen`, exposing clean `render_stereo` buffers for Web Audio integration.

---

## 3. Audio & Real-Time Performance Observations

### Heap Allocations & Deallocations on the Audio Callback
* **Location:** [crates/rustytracker-ui/src/playback.rs](crates/rustytracker-ui/src/playback.rs#L24-L33) & [crates/rustytracker-ui/src/playback.rs](crates/rustytracker-ui/src/playback.rs#L400-L408)
* `AudioCommand::UpdateModule(Module)` sends an owned, heap-allocated `Module` through the `rtrb` SPSC queue.
* When `local_state.module = Some(new_module)` executes inside `write_audio()`, the previous `Module` is deallocated **on the real-time audio thread**, freeing large vectors of pattern cells and sample data.
* **Recommendation:** Transfer module ownership via `Arc<Module>` or route old instances back to a background deallocation queue to prevent audio dropouts.

### Hardcoded Stereo Interleaving Assumption
* **Location:** [crates/rustytracker-ui/src/playback.rs](crates/rustytracker-ui/src/playback.rs#L450)
* `output.chunks_mut(2)` assumes CPAL always configures a 2-channel stereo buffer. If an output device initializes with mono, quad, or 5.1 surround sound, this chunking will misalign samples or panic.

---

## 4. Compiler Warnings & Clippy Audit

### Dead Code Warnings
1. `AudioPlaybackEngine::get_position` in [crates/rustytracker-ui/src/playback.rs](crates/rustytracker-ui/src/playback.rs#L364).
2. `FileOperationStatus::is_success` in [crates/rustytracker-ui/src/io.rs](crates/rustytracker-ui/src/io.rs#L66).
3. `waveform_loop_rect` and `waveform_sample_index` in [crates/rustytracker-ui/src/tracker_ui.rs](crates/rustytracker-ui/src/tracker_ui.rs#L1157-L1177).

### Clippy Findings
* `ApiSampleDataPatch` in [crates/rustytracker-cli/src/api.rs](crates/rustytracker-cli/src/api.rs#L305) can derive `Default`.
* Unnecessary closure in `Result::or_else` in [crates/rustytracker-cli/src/api.rs](crates/rustytracker-cli/src/api.rs#L982).
* Needless `?` operator in [crates/rustytracker-cli/src/lib.rs](crates/rustytracker-cli/src/lib.rs#L307).
* `map_or` can be simplified to `is_some_and` in [crates/rustytracker-ui/src/panels.rs](crates/rustytracker-ui/src/panels.rs#L457).

---

## 5. Documentation & Policy Compliance

1. **Coding Standards ([docs/specs/006-coding-standards.md](docs/specs/006-coding-standards.md)):**
   * Excellent adherence to constant encapsulation across `core`, `xm`, `mod`, and `play`—magic numbers are consistently kept behind named constants.
2. **AI Review Policy ([docs/specs/013-ai-review-policy.md](docs/specs/013-ai-review-policy.md)):**
   * Tests gate merges. The current golden test mismatch in `regression.rs` must be resolved before cutting release branches.
3. **Outdated Section in [README.md](README.md#L119-L128):**
   * The "Planned crates" block lists `rustytracker-mod`, `rustytracker-play`, `rustytracker-edit`, and `rustytracker-ui` as planned, but all four are now active workspace members.

---

## 6. Prioritized Action Plan

| Priority | Task | Target File |
| :--- | :--- | :--- |
| **P0** | Restore voice panning in `Mixer::render_raw_stereo_frame` with track pan offset. | [crates/rustytracker-play/src/mixer.rs](crates/rustytracker-play/src/mixer.rs) |
| **P1** | Fix `insert_track` return index to return `Ok(index as usize)`. | [crates/rustytracker-edit/src/lib.rs](crates/rustytracker-edit/src/lib.rs) |
| **P1** | Fix pattern cell reference invalidation in `delete_instrument`. | [crates/rustytracker-edit/src/lib.rs](crates/rustytracker-edit/src/lib.rs) |
| **P2** | Wrap `Module` in `Arc` or avoid heap deallocation in `write_audio`. | [crates/rustytracker-ui/src/playback.rs](crates/rustytracker-ui/src/playback.rs) |
| **P2** | Remove dead code functions in `rustytracker-ui` to clear compiler warnings. | [crates/rustytracker-ui/src/playback.rs](crates/rustytracker-ui/src/playback.rs) |
| **P3** | Address 11 clippy lints across `rustytracker-cli` and `rustytracker-ui`. | [crates/rustytracker-cli/src/api.rs](crates/rustytracker-cli/src/api.rs) |
| **P3** | Update [README.md](README.md) to move implemented crates from "Planned" to active. | [README.md](README.md) |
