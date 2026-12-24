import Tracker.Model.Core

namespace Tracker.API.Render

open Tracker.Model

def DEFAULT_SAMPLE_RATE : Nat := 44100
def DEFAULT_RENDER_SECONDS : Nat := 5
def INLINE_WAV_LIMIT : Nat := 8 * 1024 * 1024
def MAX_SAMPLE_RATE : Nat := 192000
def MAX_RENDER_SECONDS : Nat := 3600

/-- Standard 16-bit stereo WAV byte length formula: 4 bytes per frame + 44 bytes RIFF header. -/
def wavByteLength (frames : Nat) : Nat := 4 * frames + 44

/-- Calculates render frame limit from explicit or duration bounds, enforcing mutual exclusivity. -/
def calculateFrames (maxFrames durationMs : Option Nat) (sampleRate : Nat) : Option Nat :=
  if maxFrames.isSome && durationMs.isSome then none
  else match maxFrames with
    | some f => some f
    | none => match durationMs with
      | some ms => some ((ms * sampleRate) / 1000)
      | none => some (sampleRate * DEFAULT_RENDER_SECONDS)

/-- Validates render constraints: sample rate, duration bound, and 32-bit RIFF size headroom. -/
def validateWavBounds (sampleRate frames : Nat) : Bool :=
  0 < sampleRate && sampleRate ≤ MAX_SAMPLE_RATE &&
  frames ≤ sampleRate * MAX_RENDER_SECONDS &&
  wavByteLength frames < 2 ^ 32

/-- Checks whether destination path ends with .wav extension. -/
def hasWavExtension (path : String) : Bool :=
  path.endsWith ".wav" || path.endsWith ".WAV"

/-- Full admission filter for WAV rendering requests. -/
def admitRenderRequest (sampleRate : Nat) (maxFrames durationMs : Option Nat)
    (includeWav : Bool) (outputPath : Option String) : Option Nat :=
  if sampleRate == 0 || sampleRate > MAX_SAMPLE_RATE then none
  else match calculateFrames maxFrames durationMs sampleRate with
    | none => none
    | some frames =>
      if !validateWavBounds sampleRate frames then none
      else if !includeWav && outputPath.isNone then none
      else if includeWav && wavByteLength frames > INLINE_WAV_LIMIT then none
      else match outputPath with
        | some path => if !hasWavExtension path then none else some frames
        | none => some frames

/-- Artifact selection: successful requests classify into inline, file, or both. -/
inductive RenderArtifact where
  | inlineOnly (frames : Nat)
  | fileOnly (frames : Nat) (path : String)
  | inlineAndFile (frames : Nat) (path : String)
  deriving DecidableEq, Repr

/-- Classifies destination and artifact output for an admitted request. -/
def selectArtifact (frames : Nat) (includeWav : Bool) (outputPath : Option String) : Option RenderArtifact :=
  match includeWav, outputPath with
  | true, none => some (.inlineOnly frames)
  | false, some p => some (.fileOnly frames p)
  | true, some p => some (.inlineAndFile frames p)
  | false, none => none

/-! ### Theorems for API-03 -/

/-- Providing both explicit max frames and duration milliseconds fails admission. -/
theorem both_bounds_rejected (f ms : Nat) (r : Nat) :
    calculateFrames (some f) (some ms) r = none := by
  simp [calculateFrames]

/-- Setting include_wav = false without specifying an output path fails admission. -/
theorem missing_destination_rejected (r : Nat) (mf ms : Option Nat) :
    admitRenderRequest r mf ms false none = none := by
  unfold admitRenderRequest
  split
  · rfl
  · split
    · rfl
    · split
      · rfl
      · simp

/-- Inline WAV exceeding 8 MiB limit is rejected. -/
theorem inline_limit_checked (r : Nat) (mf ms : Option Nat) (out : Option String) (frames : Nat)
    (h_calc : calculateFrames mf ms r = some frames)
    (h_over : wavByteLength frames > INLINE_WAV_LIMIT) :
    admitRenderRequest r mf ms true out = none := by
  unfold admitRenderRequest
  by_cases hr : (r == 0 || r > MAX_SAMPLE_RATE)
  · simp [hr]
  · simp only [hr, Bool.false_eq_true, ite_false, h_calc]
    by_cases hb : (!validateWavBounds r frames)
    · simp [hb]
    · simp only [hb]
      have h_cond : (true && decide (wavByteLength frames > INLINE_WAV_LIMIT)) = true := by
        simp [h_over]
      simp [h_cond]

/-- Non-.wav file destinations are rejected. -/
theorem invalid_extension_rejected (r : Nat) (mf ms : Option Nat) (path : String)
    (h_ext : hasWavExtension path = false) :
    admitRenderRequest r mf ms false (some path) = none := by
  unfold admitRenderRequest
  split
  · rfl
  · split
    · rfl
    · split
      · rfl
      · split
        · contradiction
        · split
          · contradiction
          · simp [h_ext]

/-- Zero sample rate is rejected. -/
theorem zero_rate_rejected (mf ms : Option Nat) (inc : Bool) (out : Option String) :
    admitRenderRequest 0 mf ms inc out = none := rfl

/-- Default request frame calculation produces exactly 5 seconds at 44.1 kHz. -/
theorem default_render_frames :
    calculateFrames none none DEFAULT_SAMPLE_RATE = some 220500 := rfl

/-- Default request byte calculation produces exactly 882,044 bytes. -/
theorem default_render_bytes :
    wavByteLength 220500 = 882044 := rfl

/-- Default request byte length is strictly within the 8 MiB inline limit. -/
theorem default_render_within_inline_limit :
    882044 ≤ INLINE_WAV_LIMIT := by decide

/-- Standard default request is admitted with exactly 220,500 frames. -/
theorem default_render_admitted :
    admitRenderRequest DEFAULT_SAMPLE_RATE none none true none = some 220500 := rfl

/-- Every admitted render request selects a useful destination artifact. -/
theorem admitted_request_produces_artifact (r : Nat) (mf ms : Option Nat)
    (inc : Bool) (out : Option String) (frames : Nat)
    (h_admit : admitRenderRequest r mf ms inc out = some frames) :
    (selectArtifact frames inc out).isSome := by
  unfold admitRenderRequest at h_admit
  split at h_admit
  · contradiction
  · split at h_admit
    · contradiction
    · rename_i f _
      split at h_admit
      · contradiction
      · split at h_admit
        · contradiction
        · split at h_admit
          · contradiction
          · split at h_admit
            · split at h_admit
              · contradiction
              · cases inc <;> simp [selectArtifact]
            · cases inc <;> simp_all [selectArtifact]

/-- Headline theorem for API-03: default parameters admit cleanly and every admitted request selects a useful artifact. -/
theorem admission_and_destination (r : Nat) (mf ms : Option Nat) (inc : Bool) (out : Option String)
    (frames : Nat) (h_admit : admitRenderRequest r mf ms inc out = some frames) :
    admitRenderRequest DEFAULT_SAMPLE_RATE none none true none = some 220500 ∧
    (selectArtifact frames inc out).isSome ∧
    (882044 ≤ INLINE_WAV_LIMIT) := by
  exact ⟨default_render_admitted, admitted_request_produces_artifact r mf ms inc out frames h_admit, default_render_within_inline_limit⟩

end Tracker.API.Render
