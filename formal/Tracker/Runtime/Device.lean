import Tracker.Model.Core

namespace Tracker.Runtime.Device

open Tracker.Model

/-- Physical frame count rendered from a buffer of length L with C channels. -/
def physicalFrameCount (bufferLen channels : Nat) : Nat :=
  if channels == 0 then 0 else bufferLen / channels

/-- Trailing unaligned sample count in an output buffer. -/
def trailingSampleCount (bufferLen channels : Nat) : Nat :=
  if channels == 0 then 0 else bufferLen % channels

/-- Channel routing logic: mono averages left/right; stereo/surround maps to channels 0 and 1 with extra channels silent. -/
def routeSample (left right : Int) (channelIndex channels : Nat) : Int :=
  if channels == 1 then
    (left + right) / 2
  else if channelIndex == 0 then
    left
  else if channelIndex == 1 then
    right
  else
    0

/-- WASM separate-buffer output rule: left renders Ll frames, right renders min(Ll, Lr) frames. -/
def wasmFrameCounts (leftLen rightLen : Nat) : Nat × Nat :=
  (leftLen, min leftLen rightLen)

/-! ### Theorems for RT-01 -/

/-- Total buffer decomposition into physical frames and trailing samples. -/
theorem physical_frame_decomposition (bufferLen channels : Nat) (h_ch : 0 < channels) :
    physicalFrameCount bufferLen channels * channels + trailingSampleCount bufferLen channels = bufferLen := by
  have h_ne : (channels == 0) = false := by
    cases channels with
    | zero => contradiction
    | succ c => rfl
  simp only [physicalFrameCount, trailingSampleCount, h_ne, Bool.false_eq_true, ite_false]
  rw [Nat.mul_comm]
  exact Nat.div_add_mod bufferLen channels

/-- Trailing samples count is strictly less than the channel stride. -/
theorem trailing_samples_bound (bufferLen channels : Nat) (h_ch : 0 < channels) :
    trailingSampleCount bufferLen channels < channels := by
  have h_ne : (channels == 0) = false := by
    cases channels with
    | zero => contradiction
    | succ c => rfl
  simp only [trailingSampleCount, h_ne, Bool.false_eq_true, ite_false]
  exact Nat.mod_lt bufferLen h_ch

/-- Mono audio device (channels = 1) routes the exact average of left and right. -/
theorem mono_routes_average (left right : Int) :
    routeSample left right 0 1 = (left + right) / 2 := rfl

/-- Stereo and surround audio devices route left signal to channel 0. -/
theorem stereo_channel_zero_left (left right : Int) (channels : Nat) (h_ch : 1 < channels) :
    routeSample left right 0 channels = left := by
  have h_ne1 : (channels == 1) = false := by
    cases channels with
    | zero => contradiction
    | succ c =>
      cases c with
      | zero => contradiction
      | succ _ => rfl
  simp [routeSample, h_ne1]

/-- Stereo and surround audio devices route right signal to channel 1. -/
theorem stereo_channel_one_right (left right : Int) (channels : Nat) (h_ch : 1 < channels) :
    routeSample left right 1 channels = right := by
  have h_ne1 : (channels == 1) = false := by
    cases channels with
    | zero => contradiction
    | succ c =>
      cases c with
      | zero => contradiction
      | succ _ => rfl
  simp [routeSample, h_ne1]

/-- Surround channels beyond stereo (index ≥ 2) are strictly silent (0). -/
theorem surround_extra_channels_silent (left right : Int) (c channels : Nat)
    (h_ch : 1 < channels) (h_c : 2 ≤ c) :
    routeSample left right c channels = 0 := by
  have h_ne1 : (channels == 1) = false := by
    cases channels with
    | zero => contradiction
    | succ ch =>
      cases ch with
      | zero => contradiction
      | succ _ => rfl
  have h_c0 : (c == 0) = false := by
    cases c with
    | zero => contradiction
    | succ _ => rfl
  have h_c1 : (c == 1) = false := by
    cases c with
    | zero => contradiction
    | succ c' =>
      cases c' with
      | zero => omega
      | succ _ => rfl
  simp [routeSample, h_ne1, h_c0, h_c1]

/-- WASM left buffer renders its entire length, and right buffer renders min(Ll, Lr). -/
theorem wasm_frame_counts_exact (leftLen rightLen : Nat) :
    (wasmFrameCounts leftLen rightLen).1 = leftLen ∧
    (wasmFrameCounts leftLen rightLen).2 = min leftLen rightLen := by
  simp [wasmFrameCounts]

/-- Headline theorem for RT-01: physical frame decomposition, mono averaging, stereo routing, surround silence, and WASM count rule. -/
theorem frame_count_and_routing (bufferLen : Nat) (left right : Int) (channels : Nat) (h_ch : 1 < channels) :
    (physicalFrameCount bufferLen channels * channels + trailingSampleCount bufferLen channels = bufferLen) ∧
    (routeSample left right 0 1 = (left + right) / 2) ∧
    (routeSample left right 0 channels = left) ∧
    (routeSample left right 1 channels = right) ∧
    (routeSample left right 2 channels = 0) ∧
    ((wasmFrameCounts 100 80).1 = 100 ∧ (wasmFrameCounts 100 80).2 = 80) := by
  have h_pos : 0 < channels := by omega
  refine ⟨physical_frame_decomposition bufferLen channels h_pos,
          mono_routes_average left right,
          stereo_channel_zero_left left right channels h_ch,
          stereo_channel_one_right left right channels h_ch,
          surround_extra_channels_silent left right 2 channels h_ch (by omega),
          by decide⟩

end Tracker.Runtime.Device
