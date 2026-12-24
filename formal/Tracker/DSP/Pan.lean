import Tracker.Model.Core

namespace Tracker.DSP

/-- Standard tracker panning center / neutral value (128). -/
def PAN_CENTER : Int := 128

/-- Standard tracker maximum panning value (255). -/
def PAN_MAX : Int := 255

/-- Standard tracker minimum panning value (0). -/
def PAN_MIN : Int := 0

/-- Clamp an arbitrary integer pan coordinate into the standard [0, 255] interval. -/
def clampPan (x : Int) : Int :=
  if x < PAN_MIN then PAN_MIN else if x > PAN_MAX then PAN_MAX else x

/-- Combine voice panning with a panning envelope value relative to center 128. -/
def applyPanEnvelope (voicePan envVal : Int) : Int :=
  clampPan (voicePan + envVal - PAN_CENTER)

/-- Combine effective voice panning with track-level panning control relative to center 128.
    Matches production `mixer.rs`:
    `effective_pan = (pan + control.pan - 128).clamp(0, 255)`. -/
def combinePan (voicePan trackPan : Int) : Int :=
  clampPan (voicePan + trackPan - PAN_CENTER)

/-- Unnormalized left pan gain numerator (out of 255). -/
def leftGainNum (pan : Int) : Int :=
  PAN_MAX - pan

/-- Unnormalized right pan gain numerator (out of 255). -/
def rightGainNum (pan : Int) : Int :=
  pan

/-- Normalized rational right pan gain. -/
def rightGainRat (pan : Int) : Rat :=
  (pan : Rat) / 255

/-- Normalized rational left pan gain: 1.0 - rightGain. -/
def leftGainRat (pan : Int) : Rat :=
  1 - rightGainRat pan

theorem clampPan_lower_bound (x : Int) : PAN_MIN ≤ clampPan x := by
  unfold clampPan PAN_MIN PAN_MAX
  split
  · omega
  · split <;> omega

theorem clampPan_upper_bound (x : Int) : clampPan x ≤ PAN_MAX := by
  unfold clampPan PAN_MIN PAN_MAX
  split
  · omega
  · split <;> omega

theorem clampPan_in_bounds {x : Int} (h0 : PAN_MIN ≤ x) (h1 : x ≤ PAN_MAX) :
    clampPan x = x := by
  unfold clampPan PAN_MIN PAN_MAX at *
  split
  · omega
  · split
    · omega
    · rfl

theorem clampPan_idempotent (x : Int) :
    clampPan (clampPan x) = clampPan x := by
  have h0 := clampPan_lower_bound x
  have h1 := clampPan_upper_bound x
  exact clampPan_in_bounds h0 h1

theorem neutral_track_pan (voicePan : Int) (h0 : PAN_MIN ≤ voicePan) (h1 : voicePan ≤ PAN_MAX) :
    combinePan voicePan PAN_CENTER = voicePan := by
  unfold combinePan PAN_CENTER
  have heq : voicePan + 128 - 128 = voicePan := by omega
  rw [heq]
  exact clampPan_in_bounds h0 h1

theorem neutral_voice_envelope (basePan : Int) (h0 : PAN_MIN ≤ basePan) (h1 : basePan ≤ PAN_MAX) :
    applyPanEnvelope basePan PAN_CENTER = basePan := by
  unfold applyPanEnvelope PAN_CENTER
  have heq : basePan + 128 - 128 = basePan := by omega
  rw [heq]
  exact clampPan_in_bounds h0 h1

theorem gain_num_sum (pan : Int) :
    leftGainNum pan + rightGainNum pan = PAN_MAX := by
  unfold leftGainNum rightGainNum PAN_MAX
  omega

theorem hard_left_gains :
    leftGainNum 0 = PAN_MAX ∧ rightGainNum 0 = 0 := by
  unfold leftGainNum rightGainNum PAN_MAX
  decide

theorem hard_right_gains :
    leftGainNum PAN_MAX = 0 ∧ rightGainNum PAN_MAX = PAN_MAX := by
  unfold leftGainNum rightGainNum PAN_MAX
  decide

theorem center_pan_gains :
    leftGainNum PAN_CENTER = 127 ∧ rightGainNum PAN_CENTER = 128 := by
  unfold leftGainNum rightGainNum PAN_CENTER PAN_MAX
  decide

theorem gain_monotonicity {p1 p2 : Int} (hle : p1 ≤ p2) :
    rightGainNum p1 ≤ rightGainNum p2 ∧ leftGainNum p2 ≤ leftGainNum p1 := by
  unfold leftGainNum rightGainNum
  constructor <;> omega

theorem pan_extremes_clamped :
    combinePan 0 0 = 0 ∧ combinePan PAN_MAX PAN_MAX = PAN_MAX := by
  unfold combinePan clampPan PAN_CENTER PAN_MIN PAN_MAX
  decide

theorem pan_gain_rat_sum (pan : Int) :
    leftGainRat pan + rightGainRat pan = 1 := by
  unfold leftGainRat
  exact Rat.sub_add_cancel

/-- Headline theorem for DSP-01:
    Over the declared arithmetic model, neutral track pan preserves voice pan,
    hard pans select exclusively one side, left/right gain numerators sum to PAN_MAX (255),
    rational gains sum to 1, and clamped pan coordinates remain bounded in [0, 255]. -/
theorem neutral_extremes_and_gain_sum (voicePan trackPan : Int)
    (hvoice : PAN_MIN ≤ voicePan ∧ voicePan ≤ PAN_MAX) :
    (combinePan voicePan PAN_CENTER = voicePan) ∧
    (leftGainNum 0 = PAN_MAX ∧ rightGainNum 0 = 0) ∧
    (leftGainNum PAN_MAX = 0 ∧ rightGainNum PAN_MAX = PAN_MAX) ∧
    (leftGainNum (combinePan voicePan trackPan) + rightGainNum (combinePan voicePan trackPan) = PAN_MAX) ∧
    (leftGainRat (combinePan voicePan trackPan) + rightGainRat (combinePan voicePan trackPan) = 1) ∧
    (PAN_MIN ≤ combinePan voicePan trackPan ∧ combinePan voicePan trackPan ≤ PAN_MAX) := by
  refine ⟨neutral_track_pan voicePan hvoice.1 hvoice.2,
          hard_left_gains,
          hard_right_gains,
          gain_num_sum (combinePan voicePan trackPan),
          pan_gain_rat_sum (combinePan voicePan trackPan),
          clampPan_lower_bound _,
          clampPan_upper_bound _⟩

end Tracker.DSP
