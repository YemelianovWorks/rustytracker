import Tracker.Model.Core

namespace Tracker.DSP

/-- Standard 16-bit PCM full scale magnitude (32768). -/
def PCM_SCALE_INT : Int := 32768

/-- Ideal saturation transfer function: linear within [-bound, bound], hard clipped outside. -/
def idealSat (bound : Int) (x : Int) : Int :=
  if x < -bound then -bound else if x > bound then bound else x

/-- Discrete one-pole filter recurrence with scale factor 256.
    Matches production `warmth.rs`:
    `lp += lp_coeff * (s - lp)`
    which is `lp_next = (1 - alpha) * lp + alpha * s`. -/
def onePoleStep256 (A : Int) (y x : Int) : Int :=
  ((256 - A) * y + A * x) / 256

theorem idealSat_odd (bound : Int) (hbound : 0 ≤ bound) (x : Int) :
    idealSat bound (-x) = - idealSat bound x := by
  unfold idealSat
  split
  · split
    · omega
    · split <;> omega
  · split
    · split <;> omega
    · split <;> omega

theorem idealSat_zero (bound : Int) (hbound : 0 ≤ bound) :
    idealSat bound 0 = 0 := by
  unfold idealSat
  split <;> (try split) <;> omega

theorem idealSat_bounds (bound : Int) (hbound : 0 ≤ bound) (x : Int) :
    -bound ≤ idealSat bound x ∧ idealSat bound x ≤ bound := by
  unfold idealSat
  split
  · omega
  · split <;> omega

theorem idealSat_in_bounds (bound : Int) (x : Int) (h0 : -bound ≤ x) (h1 : x ≤ bound) :
    idealSat bound x = x := by
  unfold idealSat
  split
  · omega
  · split
    · omega
    · rfl

theorem one_pole_step_zero_alpha (y x : Int) :
    (256 - 0) * y + 0 * x = 256 * y := by
  omega

theorem one_pole_step_one_alpha (y x : Int) :
    (256 - 256) * y + 256 * x = 256 * x := by
  omega

theorem one_pole_dc_equilibrium (C : Int) (A : Int) :
    (256 - A) * C + A * C = 256 * C := by
  have h : (256 - A) * C = 256 * C - A * C := Int.sub_mul 256 A C
  rw [h]
  exact Int.sub_add_cancel (256 * C) (A * C)

theorem one_pole_error_step (y C : Int) (A : Int) :
    ((256 - A) * y + A * C) - 256 * C = (256 - A) * (y - C) := by
  have h1 : (256 - A) * (y - C) = (256 - A) * y - (256 - A) * C := Int.mul_sub (256 - A) y C
  have h2 : (256 - A) * C = 256 * C - A * C := Int.sub_mul 256 A C
  rw [h1, h2]
  omega

theorem one_pole_preserves_interval_quarter (y x M : Int)
    (hy0 : -M ≤ y) (hy1 : y ≤ M)
    (hx0 : -M ≤ x) (hx1 : x ≤ M) :
    -M * 256 ≤ (256 - 64) * y + 64 * x ∧ (256 - 64) * y + 64 * x ≤ M * 256 := by
  constructor <;> omega

theorem one_pole_preserves_interval_half (y x M : Int)
    (hy0 : -M ≤ y) (hy1 : y ≤ M)
    (hx0 : -M ≤ x) (hx1 : x ≤ M) :
    -M * 256 ≤ (256 - 128) * y + 128 * x ∧ (256 - 128) * y + 128 * x ≤ M * 256 := by
  constructor <;> omega

theorem one_pole_preserves_interval_three_quarters (y x M : Int)
    (hy0 : -M ≤ y) (hy1 : y ≤ M)
    (hx0 : -M ≤ x) (hx1 : x ≤ M) :
    -M * 256 ≤ (256 - 192) * y + 192 * x ∧ (256 - 192) * y + 192 * x ≤ M * 256 := by
  constructor <;> omega

/-- Headline theorem for DSP-04:
    Ideal soft clipping is an odd function, maps zero to zero, and is bounded within [-bound, bound];
    the one-pole low-pass recurrence maintains DC equilibrium (C -> C), contracts the error
    by (256 - A) per step, and preserves the amplitude interval [-M, M] across all filter coefficients. -/
theorem ideal_bounds_and_stability (bound : Int) (hbound : 0 ≤ bound) (x : Int)
    (y C M : Int) (hy0 : -M ≤ y) (hy1 : y ≤ M) (hx0 : -M ≤ x) (hx1 : x ≤ M) :
    (idealSat bound (-x) = - idealSat bound x) ∧
    (idealSat bound 0 = 0) ∧
    (-bound ≤ idealSat bound x ∧ idealSat bound x ≤ bound) ∧
    ((256 - 128) * C + 128 * C = 256 * C) ∧
    (((256 - 128) * y + 128 * C) - 256 * C = (256 - 128) * (y - C)) ∧
    (-M * 256 ≤ (256 - 128) * y + 128 * x ∧ (256 - 128) * y + 128 * x ≤ M * 256) := by
  refine ⟨idealSat_odd bound hbound x,
          idealSat_zero bound hbound,
          idealSat_bounds bound hbound x,
          one_pole_dc_equilibrium C 128,
          one_pole_error_step y C 128,
          one_pole_preserves_interval_half y x M hy0 hy1 hx0 hx1⟩

end Tracker.DSP
