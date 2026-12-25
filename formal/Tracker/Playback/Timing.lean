import Tracker.Model.Core

namespace Tracker.Playback

open Tracker.Model

/-- Minimum allowed tick speed. -/
def MIN_TICK_SPEED : Nat := 1

/-- Minimum allowed BPM. -/
def MIN_BPM : Nat := 1

/-- Maximum practical tracker BPM for audio bounds checking. -/
def MAX_BPM : Nat := 999

/-- Minimum supported audio sampling rate in Hz. -/
def MIN_SAMPLE_RATE : Nat := 4000

/-- Maximum supported audio sampling rate in Hz. -/
def MAX_SAMPLE_RATE : Nat := 192000

/-- FastTracker II base nanoseconds per tick at 1 BPM (2.5 seconds = 2,500,000,000 ns). -/
def XM_TICK_NANOS_AT_ONE_BPM : Nat := 2500000000

/-- Integer nanoseconds per tick given BPM. -/
def tickDurationNanos (bpm : Nat) : Nat :=
  if bpm = 0 then 0 else XM_TICK_NANOS_AT_ONE_BPM / bpm

/-- Integer nanoseconds per row given BPM and speed (ticks per row). -/
def rowDurationNanos (bpm speed : Nat) : Nat :=
  tickDurationNanos bpm * speed

/-- Integer audio sample frames per tick given rate and BPM: (rate * 5) / (2 * bpm). -/
def samplesPerTickInt (rate bpm : Nat) : Nat :=
  if bpm = 0 then 0 else (rate * 5) / (2 * bpm)

/-- Sub-frame remainder of samples per tick: (rate * 5) % (2 * bpm). -/
def samplesPerTickRem (rate bpm : Nat) : Nat :=
  if bpm = 0 then 0 else (rate * 5) % (2 * bpm)

/-- Total integer sample frames across a row of `speed` ticks including accumulated fraction. -/
def rowSampleFrames (rate bpm speed : Nat) : Nat :=
  if bpm = 0 then 0
  else speed * samplesPerTickInt rate bpm + (speed * samplesPerTickRem rate bpm) / (2 * bpm)

/-- Fractional sample remainder at row boundary. -/
def rowSampleFraction (rate bpm speed : Nat) : Nat :=
  if bpm = 0 then 0
  else (speed * samplesPerTickRem rate bpm) % (2 * bpm)

/-- Valid timing configuration parameters. -/
structure ValidTiming (rate bpm speed : Nat) : Prop where
  rate_bounds : MIN_SAMPLE_RATE ≤ rate ∧ rate ≤ MAX_SAMPLE_RATE
  bpm_bounds : MIN_BPM ≤ bpm ∧ bpm ≤ MAX_BPM
  speed_bounds : MIN_TICK_SPEED ≤ speed ∧ speed ≤ 255

/-! ### Theorems for PLAY-02 -/

theorem tick_nanos_pos (bpm : Nat) (h1 : 1 ≤ bpm) (h2 : bpm ≤ XM_TICK_NANOS_AT_ONE_BPM) :
    0 < tickDurationNanos bpm := by
  dsimp [tickDurationNanos]
  split
  · rename_i h; omega
  · rename_i h
    exact Nat.div_pos h2 (by omega)

theorem row_nanos_pos (bpm speed : Nat) (h_bpm1 : 1 ≤ bpm) (h_bpm2 : bpm ≤ XM_TICK_NANOS_AT_ONE_BPM)
    (h_speed : 1 ≤ speed) :
    0 < rowDurationNanos bpm speed := by
  dsimp [rowDurationNanos]
  have h_tick := tick_nanos_pos bpm h_bpm1 h_bpm2
  exact Nat.mul_pos h_tick h_speed

theorem row_nanos_ge_tick (bpm speed : Nat) (h_speed : 1 ≤ speed) :
    tickDurationNanos bpm ≤ rowDurationNanos bpm speed := by
  dsimp [rowDurationNanos]
  calc
    tickDurationNanos bpm = tickDurationNanos bpm * 1 := (Nat.mul_one _).symm
    _ ≤ tickDurationNanos bpm * speed := Nat.mul_le_mul_left _ h_speed

theorem low_rate_clock_samples_ge_ten (rate bpm : Nat)
    (h_rate : 4000 ≤ rate) (h_bpm : 1 ≤ bpm ∧ bpm ≤ 999) :
    10 ≤ samplesPerTickInt rate bpm := by
  dsimp [samplesPerTickInt]
  split
  · rename_i h; omega
  · rename_i h
    have h_num : 20000 ≤ rate * 5 := by omega
    have h_div_ge : 20000 / (2 * bpm) ≤ (rate * 5) / (2 * bpm) :=
      Nat.div_le_div_right h_num
    have h_ten : 10 ≤ 20000 / (2 * bpm) := by
      have h_pos : 0 < 2 * bpm := by omega
      apply (Nat.le_div_iff_mul_le h_pos).mpr
      omega
    omega

theorem samples_per_tick_pos (rate bpm : Nat) (h_rate : 4000 ≤ rate) (h_bpm : 1 ≤ bpm ∧ bpm ≤ 999) :
    0 < samplesPerTickInt rate bpm := by
  have h := low_rate_clock_samples_ge_ten rate bpm h_rate h_bpm
  omega

theorem samples_per_tick_remainder_bound (rate bpm : Nat) (h_bpm : 1 ≤ bpm) :
    samplesPerTickRem rate bpm < 2 * bpm := by
  dsimp [samplesPerTickRem]
  split
  · rename_i h; omega
  · rename_i h
    have h_pos : 0 < 2 * bpm := by omega
    exact Nat.mod_lt _ h_pos

theorem row_sample_frames_pos (rate bpm speed : Nat)
    (h_rate : 4000 ≤ rate) (h_bpm : 1 ≤ bpm ∧ bpm ≤ 999) (h_speed : 1 ≤ speed) :
    0 < rowSampleFrames rate bpm speed := by
  dsimp [rowSampleFrames]
  split
  · rename_i h; omega
  · rename_i h
    have h_tick := samples_per_tick_pos rate bpm h_rate h_bpm
    have h_mul_pos : 0 < speed * samplesPerTickInt rate bpm := Nat.mul_pos h_speed h_tick
    have h_ge : speed * samplesPerTickInt rate bpm ≤ speed * samplesPerTickInt rate bpm + (speed * samplesPerTickRem rate bpm) / (2 * bpm) :=
      Nat.le_add_right _ _
    exact Nat.lt_of_lt_of_le h_mul_pos h_ge

theorem row_frames_decomposition (rate bpm speed : Nat) (h_bpm : 1 ≤ bpm) :
    (speed * (rate * 5)) / (2 * bpm) = rowSampleFrames rate bpm speed := by
  dsimp [rowSampleFrames, samplesPerTickInt, samplesPerTickRem]
  split
  · rename_i h; omega
  · rename_i h
    have h_pos : 0 < 2 * bpm := by omega
    have h_div_mod : rate * 5 = (rate * 5) % (2 * bpm) + (2 * bpm) * ((rate * 5) / (2 * bpm)) := by
      rw [Nat.add_comm]
      exact (Nat.div_add_mod (rate * 5) (2 * bpm)).symm
    have h_mul : speed * (rate * 5) = speed * ((rate * 5) % (2 * bpm)) + (speed * ((rate * 5) / (2 * bpm))) * (2 * bpm) := by
      calc
        speed * (rate * 5) = speed * ((rate * 5) % (2 * bpm) + (2 * bpm) * ((rate * 5) / (2 * bpm))) := congrArg (fun x => speed * x) h_div_mod
        _ = speed * ((rate * 5) % (2 * bpm)) + speed * ((2 * bpm) * ((rate * 5) / (2 * bpm))) := by rw [Nat.mul_add]
        _ = speed * ((rate * 5) % (2 * bpm)) + (speed * ((rate * 5) / (2 * bpm))) * (2 * bpm) := by
          congr 1
          calc
            speed * ((2 * bpm) * ((rate * 5) / (2 * bpm))) = speed * (((rate * 5) / (2 * bpm)) * (2 * bpm)) := by rw [Nat.mul_comm (2 * bpm)]
            _ = (speed * ((rate * 5) / (2 * bpm))) * (2 * bpm) := by rw [Nat.mul_assoc]
    rw [h_mul]
    rw [Nat.add_mul_div_right (speed * ((rate * 5) % (2 * bpm))) (speed * ((rate * 5) / (2 * bpm))) h_pos]
    rw [Nat.add_comm]

/-- PLAY-02 Core Theorem: Valid playback timing guarantees positive sample and time advancement with bounded rounding. -/
theorem Timing.positive_progress_and_rounding (rate bpm speed : Nat) (h : ValidTiming rate bpm speed) :
    0 < samplesPerTickInt rate bpm ∧
    0 < rowSampleFrames rate bpm speed ∧
    samplesPerTickRem rate bpm < 2 * bpm ∧
    0 < tickDurationNanos bpm ∧
    0 < rowDurationNanos bpm speed ∧
    (speed * (rate * 5)) / (2 * bpm) = rowSampleFrames rate bpm speed := by
  have h_rate_min : 4000 ≤ rate := by
    have h_r := h.rate_bounds.1
    dsimp [MIN_SAMPLE_RATE] at h_r
    exact h_r
  have h_bpm_bounds : 1 ≤ bpm ∧ bpm ≤ 999 := by
    have h_b1 := h.bpm_bounds.1
    have h_b2 := h.bpm_bounds.2
    dsimp [MIN_BPM] at h_b1
    dsimp [MAX_BPM] at h_b2
    exact ⟨h_b1, h_b2⟩
  have h_speed_min : 1 ≤ speed := by
    have h_s := h.speed_bounds.1
    dsimp [MIN_TICK_SPEED] at h_s
    exact h_s
  have h_tick_samples := samples_per_tick_pos rate bpm h_rate_min h_bpm_bounds
  have h_row_samples := row_sample_frames_pos rate bpm speed h_rate_min h_bpm_bounds h_speed_min
  have h_rem := samples_per_tick_remainder_bound rate bpm h_bpm_bounds.1
  have h_tick_nanos : 0 < tickDurationNanos bpm := by
    apply tick_nanos_pos bpm h_bpm_bounds.1
    have h_max : bpm ≤ 999 := h_bpm_bounds.2
    dsimp [XM_TICK_NANOS_AT_ONE_BPM]
    omega
  have h_row_nanos := row_nanos_pos bpm speed h_bpm_bounds.1 (by dsimp [XM_TICK_NANOS_AT_ONE_BPM]; omega) h_speed_min
  have h_decomp := row_frames_decomposition rate bpm speed h_bpm_bounds.1
  exact ⟨h_tick_samples, h_row_samples, h_rem, h_tick_nanos, h_row_nanos, h_decomp⟩

end Tracker.Playback
