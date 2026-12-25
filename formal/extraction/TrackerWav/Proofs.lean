import RustytrackerPlay.Funs
import TrackerWav.Spec

open Aeneas Aeneas.Std Result
set_option backward.isDefEq.respectTransparency false

namespace TrackerWav

def observe : core.result.Result U64 rustytracker_play.error.PlaybackError → Option Nat
  | .Ok n => some n.val
  | .Err _ => none

/-- Exact Rust error and successful byte count, against the independent Nat spec. -/
def agrees (frames : Nat)
    (result : core.result.Result U64 rustytracker_play.error.PlaybackError) : Prop :=
  match wavBytes frames, result with
  | some n, .Ok value => value.val = n
  | none, .Err .WavSizeOverflow => True
  | _, _ => False

open rustytracker_play

@[simp] theorem frameBytes_val : wav.WAV_FRAME_BYTES.val = 4 := by
  unfold wav.WAV_FRAME_BYTES
  rfl

@[simp] theorem riffOverhead_val : wav.RIFF_OVERHEAD.val = 36 := by
  unfold wav.RIFF_OVERHEAD
  rfl

@[simp] theorem headerSize_val : wav.WAV_HEADER_SIZE.val = 44 := by
  unfold wav.WAV_HEADER_SIZE
  rfl

@[simp] theorem u64Max_eq : U64.max = 18446744073709551615 := by
  exact U64.max_eq

@[simp] theorem riffLimit_val :
    (core.convert.num.FromU64U32.from core.num.U32.MAX).val = 4294967295 := by
  rfl

/-- Total refinement of the generated production function, for every U64 input. -/
theorem wav_byte_len_refines (frames : U64) :
    ∃ result, wav.wav_byte_len frames = ok result ∧ agrees frames.val result := by
  have hmul := U64.checked_mul_bv_spec frames wav.WAV_FRAME_BYTES
  cases hm : U64.checked_mul frames wav.WAV_FRAME_BYTES with
  | none =>
    simp only [hm, frameBytes_val, u64Max_eq] at hmul
    refine ⟨.Err .WavSizeOverflow, ?_, ?_⟩
    · simp [wav.wav_byte_len, hm, lift, core.result.Result.Insts.CoreOpsTry.branch,
        core.result.Result.Insts.CoreOpsTry_traitFromResidualResult.from_residual,
        core.convert.FromSame]
    · have h : ¬ 4 * frames.val + 36 ≤ 2^32 - 1 := by omega
      simp only [agrees, wavBytes, if_neg h]
  | some data =>
    simp only [hm, frameBytes_val, u64Max_eq] at hmul
    have hadd := U64.checked_add_bv_spec data wav.RIFF_OVERHEAD
    cases ha : U64.checked_add data wav.RIFF_OVERHEAD with
    | none =>
      simp only [ha, riffOverhead_val, u64Max_eq] at hadd
      refine ⟨.Err .WavSizeOverflow, ?_, ?_⟩
      · simp [wav.wav_byte_len, hm, ha, lift, core.result.Result.Insts.CoreOpsTry.branch,
          core.result.Result.Insts.CoreOpsTry_traitFromResidualResult.from_residual,
          core.convert.FromSame]
      · have h : ¬ 4 * frames.val + 36 ≤ 2^32 - 1 := by omega
        simp only [agrees, wavBytes, if_neg h]
    | some riff =>
      simp only [ha, riffOverhead_val, u64Max_eq] at hadd
      by_cases hr : riff > core.convert.num.FromU64U32.from core.num.U32.MAX
      · have hrval : 4294967295 < riff.val := by simpa [U32.rMax] using hr
        refine ⟨.Err .WavSizeOverflow, ?_, ?_⟩
        · simp [wav.wav_byte_len, hm, ha, lift, hrval, U32.rMax,
            core.result.Result.Insts.CoreOpsTry.branch]
        · have h : ¬ 4 * frames.val + 36 ≤ 2^32 - 1 := by omega
          simp only [agrees, wavBytes, if_neg h]
      · have hrval : riff.val ≤ 4294967295 := by simpa [U32.rMax] using hr
        have hvalid : 4 * frames.val + 36 ≤ 2^32 - 1 := by omega
        have hheader := U64.checked_add_bv_spec data wav.WAV_HEADER_SIZE
        cases hh : U64.checked_add data wav.WAV_HEADER_SIZE with
        | none =>
          simp only [hh, headerSize_val, u64Max_eq] at hheader
          omega
        | some bytes =>
          simp only [hh, headerSize_val, u64Max_eq] at hheader
          refine ⟨.Ok bytes, ?_, ?_⟩
          · simp [wav.wav_byte_len, hm, ha, hh, lift, hrval, U32.rMax,
              core.result.Result.Insts.CoreOpsTry.branch]
          · simp only [agrees, wavBytes, if_pos hvalid]
            omega

/-- Observational consequence of the stronger, exact-error refinement. -/
theorem wav_byte_len_observation (frames : U64) :
    ∃ result, wav.wav_byte_len frames = ok result ∧ observe result = wavBytes frames.val := by
  obtain ⟨result, hexec, hagrees⟩ := wav_byte_len_refines frames
  refine ⟨result, hexec, ?_⟩
  cases hspec : wavBytes frames.val with
  | none =>
    cases result <;> simp_all [agrees, observe]
  | some bytes =>
    cases result <;> simp_all [agrees, observe]

theorem wavBytes_accepts_zero : wavBytes 0 = some 44 := by decide

theorem wavBytes_maximum : wavBytes 1073741814 = some 4294967300 := by decide

theorem wavBytes_first_rejected : wavBytes 1073741815 = none := by decide

end TrackerWav
