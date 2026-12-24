import Tracker.Model.Core

namespace Tracker.DSP

/-- Signed 16-bit minimum integer value (-32768). -/
def I16_MIN : Int := -32768

/-- Signed 16-bit maximum integer value (32767). -/
def I16_MAX : Int := 32767

/-- Signed 8-bit minimum integer value (-128). -/
def PCM8_MIN : Int := -128

/-- Signed 8-bit maximum integer value (127). -/
def PCM8_MAX : Int := 127

/-- Scale factor for full-scale 16-bit PCM normalization (32768). -/
def PCM_SCALE : Int := 32768

/-- Standard integer signed-16 clamping function matching production `wav.rs` and `mixer.rs`. -/
def clipI16 (x : Int) : Int :=
  if x < I16_MIN then I16_MIN else if x > I16_MAX then I16_MAX else x

/-- Convert an 8-bit PCM sample to 16-bit range via arithmetic left-shift by 8 (`b * 256`). -/
def pcm8ToI16 (b : Int) : Int :=
  b * 256

/-- Normalized rational adapter outputting in `[-1.0, 1.0)`. -/
def normalizeI16 (x : Int) : Rat :=
  (clipI16 x : Rat) / 32768

theorem clipI16_lower_bound (x : Int) : I16_MIN ≤ clipI16 x := by
  unfold clipI16 I16_MIN I16_MAX
  split
  · omega
  · split <;> omega

theorem clipI16_upper_bound (x : Int) : clipI16 x ≤ I16_MAX := by
  unfold clipI16 I16_MIN I16_MAX
  split
  · omega
  · split <;> omega

theorem clipI16_in_bounds {x : Int} (h0 : I16_MIN ≤ x) (h1 : x ≤ I16_MAX) :
    clipI16 x = x := by
  unfold clipI16 I16_MIN I16_MAX at *
  split
  · omega
  · split
    · omega
    · rfl

theorem clipI16_idempotent (x : Int) :
    clipI16 (clipI16 x) = clipI16 x := by
  have h0 := clipI16_lower_bound x
  have h1 := clipI16_upper_bound x
  exact clipI16_in_bounds h0 h1

theorem clipI16_zero : clipI16 0 = 0 := by
  unfold clipI16 I16_MIN I16_MAX
  decide

theorem clipI16_min : clipI16 I16_MIN = I16_MIN := by
  unfold clipI16 I16_MIN I16_MAX
  decide

theorem clipI16_max : clipI16 I16_MAX = I16_MAX := by
  unfold clipI16 I16_MIN I16_MAX
  decide

theorem clipI16_mono {x y : Int} (h : x ≤ y) :
    clipI16 x ≤ clipI16 y := by
  unfold clipI16 I16_MIN I16_MAX at *
  split
  · split
    · omega
    · split <;> omega
  · split
    · split
      · omega
      · split <;> omega
    · split
      · omega
      · split <;> omega

theorem pcm8ToI16_bounds {b : Int} (h0 : PCM8_MIN ≤ b) (h1 : b ≤ PCM8_MAX) :
    I16_MIN ≤ pcm8ToI16 b ∧ pcm8ToI16 b ≤ I16_MAX := by
  unfold pcm8ToI16 PCM8_MIN PCM8_MAX I16_MIN I16_MAX at *
  constructor <;> omega

theorem pcm8ToI16_no_clip {b : Int} (h0 : PCM8_MIN ≤ b) (h1 : b ≤ PCM8_MAX) :
    clipI16 (pcm8ToI16 b) = pcm8ToI16 b := by
  have hb := pcm8ToI16_bounds h0 h1
  exact clipI16_in_bounds hb.1 hb.2

theorem normalizeI16_zero : normalizeI16 0 = 0 := by
  unfold normalizeI16
  have hclip : clipI16 0 = 0 := clipI16_zero
  rw [hclip]
  have hz : ((0 : Int) : Rat) = 0 := by rfl
  rw [hz, Rat.div_def, Rat.zero_mul]

theorem normalizeI16_min : normalizeI16 I16_MIN = -1 := by
  unfold normalizeI16 I16_MIN
  have hclip : clipI16 (-32768) = -32768 := by decide
  rw [hclip]
  have hnz : (32768 : Rat) ≠ 0 := by decide
  rw [Rat.div_def]
  have hneg : ((-32768 : Int) : Rat) = -(32768 : Rat) := by rfl
  rw [hneg, Rat.neg_mul, Rat.mul_inv_cancel _ hnz]

/-- Headline theorem for DSP-02:
    Integer clipping stays in signed-16 range [I16_MIN, I16_MAX],
    clipping is idempotent, preserves zero and endpoints,
    valid 8-bit PCM scales into 16-bit range without clipping,
    and normalized output yields exact zero and negative unity endpoint. -/
theorem clipping_and_normalization_bounds (x : Int) (b : Int)
    (hb : PCM8_MIN ≤ b ∧ b ≤ PCM8_MAX) :
    (I16_MIN ≤ clipI16 x ∧ clipI16 x ≤ I16_MAX) ∧
    (clipI16 (clipI16 x) = clipI16 x) ∧
    (clipI16 0 = 0) ∧
    (clipI16 I16_MIN = I16_MIN ∧ clipI16 I16_MAX = I16_MAX) ∧
    (clipI16 (pcm8ToI16 b) = pcm8ToI16 b) ∧
    (normalizeI16 0 = 0) ∧
    (normalizeI16 I16_MIN = -1) := by
  refine ⟨⟨clipI16_lower_bound x, clipI16_upper_bound x⟩,
          clipI16_idempotent x,
          clipI16_zero,
          ⟨clipI16_min, clipI16_max⟩,
          pcm8ToI16_no_clip hb.1 hb.2,
          normalizeI16_zero,
          normalizeI16_min⟩

end Tracker.DSP
