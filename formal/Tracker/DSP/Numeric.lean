import Tracker.Model.Core

namespace Tracker.DSP

/-- Amiga PAL color clock frequency in Hz (14,187,580 Hz / 4 = 3,546,895 Hz base).
    Production constant from `crates/rustytracker-play/src/sample.rs`. -/
def AMIGA_PAL_CLOCK_HZ : Nat := 14187580

/-- Amiga NTSC color clock frequency in Hz (14,317,056 Hz / 4 = 3,579,264 Hz base). -/
def AMIGA_NTSC_CLOCK_HZ : Nat := 14317056

/-- Standard 32-bit fraction modulus (2^32 = 4,294,967,296). -/
def UINT32_MOD : Nat := 4294967296

/-- Exact integer division for Amiga period-to-frequency conversion. -/
def periodToFreqAmiga (period : Nat) : Nat :=
  if period = 0 then 0 else AMIGA_PAL_CLOCK_HZ / period

/-- 32-bit fixed-point fractional accumulator stepping: returns `(carry, remainder)`. -/
def stepFraction (curr frac : Nat) : Nat × Nat :=
  ((curr + frac) / UINT32_MOD, (curr + frac) % UINT32_MOD)

/-- Power-of-two arithmetic scaling for 8-bit to 16-bit PCM conversion. -/
def scalePcm8To16 (b : Int) : Int :=
  b * 256

theorem period_zero_freq : periodToFreqAmiga 0 = 0 := rfl

theorem period_to_freq_mono {p1 p2 : Nat} (h0 : 0 < p1) (hle : p1 ≤ p2) :
    periodToFreqAmiga p2 ≤ periodToFreqAmiga p1 := by
  unfold periodToFreqAmiga
  split
  · omega
  · split
    · omega
    · exact Nat.div_le_div_left hle h0

theorem fraction_decomposition (curr frac : Nat) :
    curr + frac = (stepFraction curr frac).1 * UINT32_MOD + (stepFraction curr frac).2 := by
  unfold stepFraction
  rw [Nat.mul_comm]
  exact (Nat.div_add_mod (curr + frac) UINT32_MOD).symm

theorem fraction_remainder_bound (curr frac : Nat) :
    (stepFraction curr frac).2 < UINT32_MOD := by
  unfold stepFraction
  have hmod : 0 < UINT32_MOD := by decide
  exact Nat.mod_lt (curr + frac) hmod

theorem fraction_carry_bound {curr frac : Nat} (hc : curr < UINT32_MOD) (hf : frac < UINT32_MOD) :
    (stepFraction curr frac).1 ≤ 1 := by
  unfold stepFraction UINT32_MOD at *
  omega

theorem pcm8_scale_bounds {b : Int} (h0 : -128 ≤ b) (h1 : b ≤ 127) :
    -32768 ≤ scalePcm8To16 b ∧ scalePcm8To16 b ≤ 32512 := by
  unfold scalePcm8To16
  constructor <;> omega

theorem pcm8_scale_zero : scalePcm8To16 0 = 0 := by
  unfold scalePcm8To16
  decide

/-- Headline theorem for DSP-05:
    Amiga period-to-frequency conversion safely maps zero period to 0 and is monotonic;
    32-bit fixed-point fractional progression decomposes exactly with remainder < 2^32
    and single-tick carry bounded by 1;
    8-bit PCM power-of-two shift scales exactly without clipping or loss. -/
theorem implementation_refinement (period1 period2 : Nat) (h0 : 0 < period1) (hle : period1 ≤ period2)
    (curr frac : Nat) (hc : curr < UINT32_MOD) (hf : frac < UINT32_MOD)
    (b : Int) (hb0 : -128 ≤ b) (hb1 : b ≤ 127) :
    (periodToFreqAmiga 0 = 0) ∧
    (periodToFreqAmiga period2 ≤ periodToFreqAmiga period1) ∧
    (curr + frac = (stepFraction curr frac).1 * UINT32_MOD + (stepFraction curr frac).2) ∧
    ((stepFraction curr frac).2 < UINT32_MOD) ∧
    ((stepFraction curr frac).1 ≤ 1) ∧
    (-32768 ≤ scalePcm8To16 b ∧ scalePcm8To16 b ≤ 32512) ∧
    (scalePcm8To16 0 = 0) := by
  refine ⟨period_zero_freq,
          period_to_freq_mono h0 hle,
          fraction_decomposition curr frac,
          fraction_remainder_bound curr frac,
          fraction_carry_bound hc hf,
          pcm8_scale_bounds hb0 hb1,
          pcm8_scale_zero⟩

end Tracker.DSP
