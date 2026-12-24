import Tracker.Model.Core

namespace Tracker.DSP

/-- Playback mixer mode profile selection matching `crates/rustytracker-play/src/mode.rs`. -/
inductive PlaybackMixerMode where
  | hifi
  | rustySynth
  | amiga
  | proTracker
deriving Repr, DecidableEq

/-- Sample interpolation algorithms matching `crates/rustytracker-play/src/mode.rs`. -/
inductive Interpolation where
  | stepped
  | linear
  | cubic
deriving Repr, DecidableEq

/-- Warmth stage activation: active strictly for RustySynth. -/
def usesWarmth (mode : PlaybackMixerMode) : Bool :=
  match mode with
  | .rustySynth => true
  | _ => false

/-- Interpolation mode per mixer profile:
    RustySynth selects cubic; HiFi selects linear; Amiga/ProTracker select stepped. -/
def interpolation (mode : PlaybackMixerMode) : Interpolation :=
  match mode with
  | .hifi => .linear
  | .rustySynth => .cubic
  | .amiga | .proTracker => .stepped

/-- PAL color clock selection: active for Amiga and ProTracker modes. -/
def usesPalClock (mode : PlaybackMixerMode) : Bool :=
  match mode with
  | .amiga | .proTracker => true
  | _ => false

theorem rustysynth_alone_uses_warmth (m : PlaybackMixerMode) :
    usesWarmth m = true ↔ m = .rustySynth := by
  cases m <;> decide

theorem rustysynth_alone_uses_cubic (m : PlaybackMixerMode) :
    interpolation m = .cubic ↔ m = .rustySynth := by
  cases m <;> decide

theorem hifi_uses_linear :
    interpolation .hifi = .linear := rfl

theorem amiga_uses_stepped :
    interpolation .amiga = .stepped ∧ interpolation .proTracker = .stepped := by
  decide

theorem pal_clock_modes (m : PlaybackMixerMode) :
    usesPalClock m = true ↔ (m = .amiga ∨ m = .proTracker) := by
  cases m <;> decide

theorem non_rustysynth_bypasses_warmth (m : PlaybackMixerMode) (h : m ≠ .rustySynth) :
    usesWarmth m = false := by
  cases m
  · rfl
  · contradiction
  · rfl
  · rfl

theorem hifi_bypasses_warmth :
    usesWarmth .hifi = false := rfl

theorem amiga_bypasses_warmth :
    usesWarmth .amiga = false := rfl

theorem protracker_bypasses_warmth :
    usesWarmth .proTracker = false := rfl

/-- Headline theorem for DSP-07:
    RustySynth alone enables warmth saturation/filtering and selects cubic interpolation;
    HiFi selects linear interpolation with warmth bypassed;
    Amiga and ProTracker select stepped interpolation and PAL color clock with warmth bypassed. -/
theorem feature_isolation (m : PlaybackMixerMode) :
    (usesWarmth m = true ↔ m = .rustySynth) ∧
    (interpolation m = .cubic ↔ m = .rustySynth) ∧
    (interpolation .hifi = .linear ∧ usesWarmth .hifi = false) ∧
    (interpolation .amiga = .stepped ∧ usesWarmth .amiga = false ∧ usesPalClock .amiga = true) ∧
    (interpolation .proTracker = .stepped ∧ usesWarmth .proTracker = false ∧ usesPalClock .proTracker = true) := by
  refine ⟨rustysynth_alone_uses_warmth m,
          rustysynth_alone_uses_cubic m,
          ⟨hifi_uses_linear, hifi_bypasses_warmth⟩,
          ⟨rfl, amiga_bypasses_warmth, rfl⟩,
          ⟨rfl, protracker_bypasses_warmth, rfl⟩⟩

end Tracker.DSP
