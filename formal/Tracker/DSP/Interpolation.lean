import Tracker.Model.Core
import Tracker.Playback.Sample

namespace Tracker.DSP

open Tracker.Playback.Sample

/-- Linear interpolation between `y0` and `y1` at normalized fraction `t`. -/
def linearInterp (y0 y1 t : Rat) : Rat :=
  y0 + t * (y1 - y0)

/-- Unscaled Catmull-Rom cubic basis weight for point `p0`. -/
def catmullW0 (t : Int) : Int := -t + 2 * t^2 - t^3

/-- Unscaled Catmull-Rom cubic basis weight for point `p1`. -/
def catmullW1 (t : Int) : Int := 2 - 5 * t^2 + 3 * t^3

/-- Unscaled Catmull-Rom cubic basis weight for point `p2`. -/
def catmullW2 (t : Int) : Int := t + 4 * t^2 - 3 * t^3

/-- Unscaled Catmull-Rom cubic basis weight for point `p3`. -/
def catmullW3 (t : Int) : Int := -t^2 + t^3

/-- Scaled-by-8 Catmull-Rom weight for point `p0` at midpoint `t = 1/2`. -/
def catmullW0_scaled8 : Int := -1

/-- Scaled-by-8 Catmull-Rom weight for point `p1` at midpoint `t = 1/2`. -/
def catmullW1_scaled8 : Int := 9

/-- Scaled-by-8 Catmull-Rom weight for point `p2` at midpoint `t = 1/2`. -/
def catmullW2_scaled8 : Int := 9

/-- Scaled-by-8 Catmull-Rom weight for point `p3` at midpoint `t = 1/2`. -/
def catmullW3_scaled8 : Int := -1

/-- Scaled-by-16 Catmull-Rom interpolated value at midpoint `t = 1/2`. -/
def catmullScaledMidpoint (p0 p1 p2 p3 : Int) : Int :=
  catmullW0_scaled8 * p0 + catmullW1_scaled8 * p1 + catmullW2_scaled8 * p2 + catmullW3_scaled8 * p3

theorem linear_t0 (y0 y1 : Rat) : linearInterp y0 y1 0 = y0 := by
  unfold linearInterp
  rw [Rat.zero_mul, Rat.add_zero]

theorem linear_t1 (y0 y1 : Rat) : linearInterp y0 y1 1 = y1 := by
  unfold linearInterp
  rw [Rat.one_mul, Rat.add_comm, Rat.sub_add_cancel]

theorem linear_id (y t : Rat) : linearInterp y y t = y := by
  unfold linearInterp
  rw [Rat.sub_self, Rat.mul_zero, Rat.add_zero]

theorem catmull_weights_t0 :
    catmullW0 0 = 0 ∧ catmullW1 0 = 2 ∧ catmullW2 0 = 0 ∧ catmullW3 0 = 0 := by
  unfold catmullW0 catmullW1 catmullW2 catmullW3
  decide

theorem catmull_weights_t1 :
    catmullW0 1 = 0 ∧ catmullW1 1 = 0 ∧ catmullW2 1 = 2 ∧ catmullW3 1 = 0 := by
  unfold catmullW0 catmullW1 catmullW2 catmullW3
  decide

theorem catmull_weights_sum_t0 :
    catmullW0 0 + catmullW1 0 + catmullW2 0 + catmullW3 0 = 2 := by
  unfold catmullW0 catmullW1 catmullW2 catmullW3
  decide

theorem catmull_weights_sum_t1 :
    catmullW0 1 + catmullW1 1 + catmullW2 1 + catmullW3 1 = 2 := by
  unfold catmullW0 catmullW1 catmullW2 catmullW3
  decide

theorem catmull_midpoint_weights :
    catmullW0_scaled8 = -1 ∧ catmullW1_scaled8 = 9 ∧
    catmullW2_scaled8 = 9 ∧ catmullW3_scaled8 = -1 := by
  unfold catmullW0_scaled8 catmullW1_scaled8 catmullW2_scaled8 catmullW3_scaled8
  decide

theorem catmull_midpoint_weights_sum :
    catmullW0_scaled8 + catmullW1_scaled8 + catmullW2_scaled8 + catmullW3_scaled8 = 16 := by
  unfold catmullW0_scaled8 catmullW1_scaled8 catmullW2_scaled8 catmullW3_scaled8
  decide

theorem catmull_overshoot_demonstration :
    catmullScaledMidpoint 0 1 1 0 = 18 ∧ 18 > 16 := by
  unfold catmullScaledMidpoint catmullW0_scaled8 catmullW1_scaled8 catmullW2_scaled8 catmullW3_scaled8
  decide

theorem tap_neighbor_bound (frame : Nat) (offset : Int) (s : Tracker.Model.Sample)
    (hval : isValidSample s) (idx : Nat)
    (hidx : tapIndex frame offset s = some idx) :
    idx < s.length := by
  exact tap_index_bound frame offset s hval idx hidx

/-- Headline theorem for DSP-03:
    Linear interpolation exactly reproduces endpoints y0 at t=0 and y1 at t=1,
    Catmull-Rom cubic basis weights select 2*p1 at t=0 and 2*p2 at t=1,
    midpoint weights exhibit non-convex-hull overshoot (18 > 16),
    tap index at offset 0 reproduces the current in-bounds frame,
    and all neighbor offsets {-1, 0, 1, 2} preserve sample bounds. -/
theorem endpoints_and_neighbors (y0 y1 : Rat) (frame : Nat) (s : Tracker.Model.Sample)
    (hval : isValidSample s) (hlt : frame < s.length)
    (hin : s.loopLength > 0 ∧ s.loopKind ≠ Tracker.Model.LoopKind.none → frame < s.loopStart + s.loopLength) :
    (linearInterp y0 y1 0 = y0) ∧
    (linearInterp y0 y1 1 = y1) ∧
    (catmullW0 0 = 0 ∧ catmullW1 0 = 2 ∧ catmullW2 0 = 0 ∧ catmullW3 0 = 0) ∧
    (catmullW0 1 = 0 ∧ catmullW1 1 = 0 ∧ catmullW2 1 = 2 ∧ catmullW3 1 = 0) ∧
    (catmullScaledMidpoint 0 1 1 0 = 18 ∧ 18 > 16) ∧
    (tapIndex frame 0 s = some frame) ∧
    (∀ (offset : Int) (idx : Nat), tapIndex frame offset s = some idx → idx < s.length) := by
  refine ⟨linear_t0 y0 y1,
          linear_t1 y0 y1,
          catmull_weights_t0,
          catmull_weights_t1,
          catmull_overshoot_demonstration,
          tap_index_offset_zero frame s hval hlt hin,
          fun offset idx hidx => tap_neighbor_bound frame offset s hval idx hidx⟩

end Tracker.DSP
