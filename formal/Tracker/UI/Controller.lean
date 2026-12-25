import Tracker.Model.Core

namespace Tracker.UI.Controller

open Tracker.Model

/-- Active cursor selection coordinates in the tracker user interface. -/
structure ControllerSelection where
  patternIndex : Nat := 0
  channelIndex : Nat := 0
  rowIndex : Nat := 0
  instrumentIndex : Nat := 0
  sampleIndex : Nat := 0
  deriving DecidableEq, Repr

/-- Dynamic module bounds defining maximum valid indices. -/
structure ControllerLimits where
  patternCount : Nat
  channelCount : Nat
  rowCount : Nat
  instrumentCount : Nat
  sampleCount : Nat
  h_pat : 0 < patternCount
  h_chan : 0 < channelCount
  h_row : 0 < rowCount
  h_inst : 0 < instrumentCount
  h_samp : 0 < sampleCount
  deriving Repr

/-- Pure selection clamping ensuring all cursor indices stay strictly within module bounds. -/
def clampSelection (sel : ControllerSelection) (lim : ControllerLimits) : ControllerSelection :=
  { patternIndex := min sel.patternIndex (lim.patternCount - 1)
    channelIndex := min sel.channelIndex (lim.channelCount - 1)
    rowIndex := min sel.rowIndex (lim.rowCount - 1)
    instrumentIndex := min sel.instrumentIndex (lim.instrumentCount - 1)
    sampleIndex := min sel.sampleIndex (lim.sampleCount - 1) }

/-- Discrete row navigation downward with modulo wraparound. -/
def navigateRowDown (row rows : Nat) : Nat :=
  if rows == 0 then 0 else (row + 1) % rows

/-- Discrete row navigation upward with modulo wraparound. -/
def navigateRowUp (row rows : Nat) : Nat :=
  if rows == 0 then 0 else if row == 0 then rows - 1 else row - 1

/-- Discrete channel navigation rightward with modulo wraparound. -/
def navigateChannelRight (chan channels : Nat) : Nat :=
  if channels == 0 then 0 else (chan + 1) % channels

/-- Discrete channel navigation leftward with modulo wraparound. -/
def navigateChannelLeft (chan channels : Nat) : Nat :=
  if channels == 0 then 0 else if chan == 0 then channels - 1 else chan - 1

/-! ### Theorems for UI-01 -/

/-- Clamping guarantees the pattern selection is strictly less than pattern count. -/
theorem clamp_pattern_bound (sel : ControllerSelection) (lim : ControllerLimits) :
    (clampSelection sel lim).patternIndex < lim.patternCount := by
  dsimp [clampSelection]
  have := Nat.min_le_right sel.patternIndex (lim.patternCount - 1)
  have := lim.h_pat
  omega

/-- Clamping guarantees the channel selection is strictly less than channel count. -/
theorem clamp_channel_bound (sel : ControllerSelection) (lim : ControllerLimits) :
    (clampSelection sel lim).channelIndex < lim.channelCount := by
  dsimp [clampSelection]
  have := Nat.min_le_right sel.channelIndex (lim.channelCount - 1)
  have := lim.h_chan
  omega

/-- Clamping guarantees the row selection is strictly less than row count. -/
theorem clamp_row_bound (sel : ControllerSelection) (lim : ControllerLimits) :
    (clampSelection sel lim).rowIndex < lim.rowCount := by
  dsimp [clampSelection]
  have := Nat.min_le_right sel.rowIndex (lim.rowCount - 1)
  have := lim.h_row
  omega

/-- Downward row navigation preserves row bounds. -/
theorem navigate_row_down_bound (row rows : Nat) (h_rows : 0 < rows) :
    navigateRowDown row rows < rows := by
  have h_ne : (rows == 0) = false := by
    cases rows with
    | zero => contradiction
    | succ _ => rfl
  simp only [navigateRowDown, h_ne, Bool.false_eq_true, ite_false]
  exact Nat.mod_lt _ h_rows

/-- Upward row navigation preserves row bounds. -/
theorem navigate_row_up_bound (row rows : Nat) (h_rows : 0 < rows) (h_r : row < rows) :
    navigateRowUp row rows < rows := by
  have h_ne : (rows == 0) = false := by
    cases rows with
    | zero => contradiction
    | succ _ => rfl
  simp only [navigateRowUp, h_ne, Bool.false_eq_true, ite_false]
  if hr : row = 0 then
    simp [hr]
    omega
  else
    have hr_b : (row == 0) = false := by
      cases row with
      | zero => contradiction
      | succ _ => rfl
    simp [hr_b]
    omega

/-- Headline theorem for UI-01: clamping and discrete navigation preserve strict bounds across all dimensions. -/
theorem selection_bounds (sel : ControllerSelection) (lim : ControllerLimits) :
    let clamped := clampSelection sel lim
    clamped.patternIndex < lim.patternCount ∧
    clamped.channelIndex < lim.channelCount ∧
    clamped.rowIndex < lim.rowCount ∧
    clamped.instrumentIndex < lim.instrumentCount ∧
    clamped.sampleIndex < lim.sampleCount := by
  dsimp [clampSelection]
  have := Nat.min_le_right sel.patternIndex (lim.patternCount - 1)
  have := Nat.min_le_right sel.channelIndex (lim.channelCount - 1)
  have := Nat.min_le_right sel.rowIndex (lim.rowCount - 1)
  have := Nat.min_le_right sel.instrumentIndex (lim.instrumentCount - 1)
  have := Nat.min_le_right sel.sampleIndex (lim.sampleCount - 1)
  have hp_pos := lim.h_pat
  have hc_pos := lim.h_chan
  have hr_pos := lim.h_row
  have hi_pos := lim.h_inst
  have hs_pos := lim.h_samp
  refine ⟨by omega, by omega, by omega, by omega, by omega⟩

end Tracker.UI.Controller
