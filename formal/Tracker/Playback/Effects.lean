import Tracker.Model.Core
import Tracker.Playback.Channel

/-!
# PLAY-04 and PLAY-05: Effects Semantics, Memory, Ordering, and Bounds

Formal models and verification of tracker effects:
- PLAY-04: Zero-operand memory reuse, row/tick ordering (arpeggio cycle, note cut).
- PLAY-05: Strict output and state value bounds (volume, period, panning, fadeout, offsets).

Corresponds to `crates/rustytracker-play/src/effects.rs`.
-/

namespace Tracker.Playback.Effects

open Tracker.Model

/-- Zero-operand memory reuse logic for tracker effects. -/
def stepMemory (op mem : Nat) : Nat :=
  if op = 0 then mem else op

-- PLAY-04: Operand Memory

theorem step_memory_zero (mem : Nat) : stepMemory 0 mem = mem := rfl

theorem step_memory_nonzero (op mem : Nat) (h : op ≠ 0) : stepMemory op mem = op := by
  simp [stepMemory, h]

theorem step_memory_idempotent (op mem : Nat) :
    stepMemory 0 (stepMemory op mem) = stepMemory op mem := rfl

-- PLAY-04 & PLAY-05: Portamento Up & Down

/-- Portamento up decreases period (increases frequency) down to `shortest`. A period
that is shorter already stays. -/
def applyPortaUp (period op shortest : Nat) : Nat :=
  max (period - op * 4) (min shortest period)

theorem porta_up_decreases (period op shortest : Nat) :
    applyPortaUp period op shortest ≤ period := by
  unfold applyPortaUp
  omega

/-- Portamento down increases period (decreases frequency) up to `longest`. A period
that is longer already stays. -/
def applyPortaDown (period op longest : Nat) : Nat :=
  min (period + op * 4) (max longest period)

theorem porta_down_increases (period op longest : Nat) :
    period ≤ applyPortaDown period op longest := by
  unfold applyPortaDown
  omega

-- PLAY-04 & PLAY-05: Tone Portamento (Portamento to Note)

/-- Tone portamento slides current period toward target period by step, clamping at target. -/
def applyTonePorta (period target op : Nat) : Nat :=
  if period < target then
    min target (period + op * 4)
  else if target < period then
    period - min (period - target) (op * 4)
  else
    target

theorem tone_porta_at_target (target op : Nat) :
    applyTonePorta target target op = target := by
  unfold applyTonePorta
  simp

theorem tone_porta_bounds (period target op : Nat) :
    min period target ≤ applyTonePorta period target op ∧
    applyTonePorta period target op ≤ max period target := by
  unfold applyTonePorta
  split
  · rename_i h_lt
    have h1 : period ≤ min target (period + op * 4) := by
      apply Nat.le_min.mpr
      exact ⟨Nat.le_of_lt h_lt, Nat.le_add_right period _⟩
    have h2 : min target (period + op * 4) ≤ target := Nat.min_le_left target _
    have hmin : min period target = period := Nat.min_eq_left (Nat.le_of_lt h_lt)
    have hmax : max period target = target := Nat.max_eq_right (Nat.le_of_lt h_lt)
    rw [hmin, hmax]
    exact ⟨h1, h2⟩
  · split
    · rename_i h_not_lt h_gt
      have h1 : target ≤ period - min (period - target) (op * 4) := by
        have : min (period - target) (op * 4) ≤ period - target := Nat.min_le_left _ _
        omega
      have h2 : period - min (period - target) (op * 4) ≤ period := Nat.sub_le period _
      have hmin : min period target = target := Nat.min_eq_right (Nat.le_of_lt h_gt)
      have hmax : max period target = period := Nat.max_eq_left (Nat.le_of_lt h_gt)
      rw [hmin, hmax]
      exact ⟨h1, h2⟩
    · rename_i h_not_lt h_not_gt
      have h_eq : period = target := by omega
      subst h_eq
      simp

-- PLAY-05: Volume & Panning Slides

/-- Volume slide up with 8-bit saturation to 255. -/
def applyVolSlideUp (vol x : Nat) : Nat :=
  min 255 (vol + x * 4)

/-- Volume slide down with saturation at zero. -/
def applyVolSlideDown (vol y : Nat) : Nat :=
  vol - min vol (y * 4)

theorem vol_slide_up_bounds (vol x : Nat) : applyVolSlideUp vol x ≤ 255 := by
  unfold applyVolSlideUp
  exact Nat.min_le_left 255 _

theorem vol_slide_down_bounds (vol y : Nat) : applyVolSlideDown vol y ≤ vol := by
  unfold applyVolSlideDown
  omega

/-- Panning slide up with 8-bit saturation to 255. -/
def applyPanSlideUp (pan x : Nat) : Nat :=
  min 255 (pan + x)

/-- Panning slide down with saturation at zero. -/
def applyPanSlideDown (pan y : Nat) : Nat :=
  pan - min pan y

theorem pan_slide_up_bounds (pan x : Nat) : applyPanSlideUp pan x ≤ 255 := by
  unfold applyPanSlideUp
  exact Nat.min_le_left 255 _

theorem pan_slide_down_bounds (pan y : Nat) (h : pan ≤ 255) : applyPanSlideDown pan y ≤ 255 := by
  unfold applyPanSlideDown
  omega

-- PLAY-04 & PLAY-05: Arpeggio Cycle and Bounds

/-- Arpeggio semitone offset selection across the 3-tick cyclic sequence. In a MOD
`tick` counts the ticks of the row; in an XM it is the step of `ft2ArpeggioStep`. -/
def arpeggioOffset (op : Nat) (tick : Nat) : Nat :=
  match tick % 3 with
  | 0 => 0
  | 1 => op / 16
  | _ => op % 16

theorem arpeggio_tick_0 (op tick : Nat) (h : tick % 3 = 0) :
    arpeggioOffset op tick = 0 := by
  unfold arpeggioOffset
  simp [h]

theorem arpeggio_tick_1 (op tick : Nat) (h : tick % 3 = 1) :
    arpeggioOffset op tick = op / 16 := by
  unfold arpeggioOffset
  simp [h]

theorem arpeggio_tick_2 (op tick : Nat) (h : tick % 3 = 2) :
    arpeggioOffset op tick = op % 16 := by
  unfold arpeggioOffset
  split <;> omega

theorem arpeggio_cycle (op tick : Nat) :
    arpeggioOffset op (tick + 3) = arpeggioOffset op tick := by
  unfold arpeggioOffset
  have : (tick + 3) % 3 = tick % 3 := Nat.add_mod_right tick 3
  rw [this]

/-- FT2 counts the ticks of a row down and reads the step from a table of 16. -/
def ft2ArpeggioStep (speed tick : Nat) : Nat :=
  if tick % speed = 0 then 0
  else if speed - tick % speed = 16 then 0
  else if speed - tick % speed > 16 then 2
  else (speed - tick % speed) % 3

/-- Every row begins with the note itself. -/
theorem ft2_arpeggio_row_start (op speed : Nat) :
    arpeggioOffset op (ft2ArpeggioStep speed 0) = 0 := by
  simp [arpeggioOffset, ft2ArpeggioStep]

theorem arpeggio_offset_bound (op tick : Nat) (h_op : op ≤ 255) :
    arpeggioOffset op tick ≤ 15 := by
  unfold arpeggioOffset
  split
  · omega
  · have : op / 16 ≤ 15 := by omega
    exact this
  · have : op % 16 < 16 := Nat.mod_lt op (by decide)
    omega

-- PLAY-04 & PLAY-05: Note Cut

/-- Note cut zeroes channel volume on or after the specified cut tick. -/
def applyNoteCut (vol cutTick tick : Nat) : Nat :=
  if tick ≥ cutTick then 0 else vol

theorem note_cut_before (vol cutTick tick : Nat) (h : tick < cutTick) :
    applyNoteCut vol cutTick tick = vol := by
  unfold applyNoteCut
  have : ¬tick ≥ cutTick := by omega
  simp [this]

theorem note_cut_at_or_after (vol cutTick tick : Nat) (h : tick ≥ cutTick) :
    applyNoteCut vol cutTick tick = 0 := by
  unfold applyNoteCut
  simp [h]

theorem note_cut_bounds (vol cutTick tick : Nat) :
    applyNoteCut vol cutTick tick ≤ vol := by
  unfold applyNoteCut
  split <;> omega

-- PLAY-05: Sample Offset & Fadeout Bounds

/-- Sample offset frames scaling by 256. -/
def applySampleOffset (op : Nat) : Nat :=
  op * 256

theorem sample_offset_zero : applySampleOffset 0 = 0 := rfl

theorem sample_offset_bound (op : Nat) (h : op ≤ 255) :
    applySampleOffset op ≤ 65280 := by
  unfold applySampleOffset
  omega

/-- Fadeout volume attenuation with saturation at zero. -/
def applyFadeout (fadeout fadeoutSpeed : Nat) : Nat :=
  fadeout - min fadeout fadeoutSpeed

theorem fadeout_decreases (fadeout fadeoutSpeed : Nat) :
    applyFadeout fadeout fadeoutSpeed ≤ fadeout := by
  unfold applyFadeout
  omega

theorem fadeout_bounds (fadeout fadeoutSpeed : Nat) (h : fadeout ≤ 65535) :
    applyFadeout fadeout fadeoutSpeed ≤ 65535 := by
  have := fadeout_decreases fadeout fadeoutSpeed
  omega

/-- Vibrato 64-phase circular step. -/
def vibratoPhaseStep (pos speed : Nat) : Nat :=
  (pos + speed) % 64

theorem vibrato_phase_bound (pos speed : Nat) :
    vibratoPhaseStep pos speed < 64 := by
  unfold vibratoPhaseStep
  exact Nat.mod_lt _ (by decide)

-- Headline Theorem: PLAY-04 Effects Operand Memory and Order

theorem operand_memory_and_order (op mem : Nat) :
    (op = 0 → stepMemory op mem = mem) ∧
    (op > 0 → stepMemory op mem = op) ∧
    (stepMemory 0 (stepMemory op mem) = stepMemory op mem) ∧
    (∀ (tick : Nat), arpeggioOffset op (tick + 3) = arpeggioOffset op tick) ∧
    (∀ (vol cutTick tick : Nat), tick < cutTick → applyNoteCut vol cutTick tick = vol) ∧
    (∀ (vol cutTick tick : Nat), tick ≥ cutTick → applyNoteCut vol cutTick tick = 0) := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro h; subst h; rfl
  · intro h; exact step_memory_nonzero op mem (by omega)
  · exact step_memory_idempotent op mem
  · intro tick; exact arpeggio_cycle op tick
  · intro vol cutTick tick h; exact note_cut_before vol cutTick tick h
  · intro vol cutTick tick h; exact note_cut_at_or_after vol cutTick tick h

-- Headline Theorem: PLAY-05 Effects Value Bounds

theorem value_bounds (vol pan period fadeout op : Nat)
    (h_vol : vol ≤ 255) (h_pan : pan ≤ 255) (h_fadeout : fadeout ≤ 65535) (h_op : op ≤ 255) :
    (∀ x, applyVolSlideUp vol x ≤ 255) ∧
    (∀ y, applyVolSlideDown vol y ≤ 255) ∧
    (∀ x, applyPanSlideUp pan x ≤ 255) ∧
    (∀ y, applyPanSlideDown pan y ≤ 255) ∧
    (∀ p shortest, applyPortaUp period p shortest ≤ period) ∧
    (∀ target p, min period target ≤ applyTonePorta period target p ∧ applyTonePorta period target p ≤ max period target) ∧
    (∀ tick, arpeggioOffset op tick ≤ 15) ∧
    (applySampleOffset op ≤ 65280) ∧
    (∀ speed, applyFadeout fadeout speed ≤ 65535) := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro x; exact vol_slide_up_bounds vol x
  · intro y; have := vol_slide_down_bounds vol y; omega
  · intro x; exact pan_slide_up_bounds pan x
  · intro y; exact pan_slide_down_bounds pan y h_pan
  · intro p shortest; exact porta_up_decreases period p shortest
  · intro target p; exact tone_porta_bounds period target p
  · intro tick; exact arpeggio_offset_bound op tick h_op
  · exact sample_offset_bound op h_op
  · intro speed; exact fadeout_bounds fadeout speed h_fadeout

end Tracker.Playback.Effects
