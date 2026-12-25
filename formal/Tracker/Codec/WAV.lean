import Tracker.Model.Core

open Tracker.Model

namespace Tracker.Codec

/-- Encodes a 16-bit word as little-endian bytes. -/
def encodeU16LE (n : Nat) : List UInt8 :=
  [UInt8.ofNat (n % 256), UInt8.ofNat ((n / 256) % 256)]

/-- Encodes a 32-bit word as little-endian bytes. -/
def encodeU32LE (n : Nat) : List UInt8 :=
  [UInt8.ofNat (n % 256), UInt8.ofNat ((n / 256) % 256),
   UInt8.ofNat ((n / 65536) % 256), UInt8.ofNat ((n / 16777216) % 256)]

/-- Clamps a signed integer to the 16-bit signed PCM range [-32768, 32767]. -/
def clampI16 (v : Int) : Int :=
  if v < -32768 then -32768 else if v > 32767 then 32767 else v

/-- Encodes a signed 16-bit integer as two little-endian two's-complement bytes. -/
def encodeI16LE (v : Int) : List UInt8 :=
  let raw : Nat := if v ≥ 0 then v.toNat else (v + 65536).toNat
  encodeU16LE raw

/-- Encodes a stereo 16-bit PCM frame (left and right channels) to 4 bytes. -/
def encodeFrame (f : Int × Int) : List UInt8 :=
  encodeI16LE (clampI16 f.1) ++ encodeI16LE (clampI16 f.2)

/-- Encodes a list of stereo PCM frames into a contiguous byte stream. -/
def encodeFrames : List (Int × Int) → List UInt8
  | [] => []
  | f :: fs => encodeFrame f ++ encodeFrames fs

/-- Constructs the standard 44-byte RIFF/WAVE header for 16-bit stereo PCM. -/
def makeWavHeader (rate : Nat) (framesCount : Nat) : List UInt8 :=
  let riffId := [82, 73, 70, 70]                        -- "RIFF"
  let riffSize := encodeU32LE (framesCount * 4 + 36)
  let waveFmt := [87, 65, 86, 69, 102, 109, 116, 32]   -- "WAVEfmt "
  let chunkSize := encodeU32LE 16
  let pcmFormat := encodeU16LE 1                       -- PCM format code 1
  let channels := encodeU16LE 2                        -- Stereo 2 channels
  let sampleRate := encodeU32LE rate
  let byteRate := encodeU32LE (rate * 4)               -- rate * channels * bits/8
  let blockAlign := encodeU16LE 4                      -- channels * bits/8
  let bitsPerSample := encodeU16LE 16                  -- 16-bit PCM
  let dataId := [100, 97, 116, 97]                     -- "data"
  let dataSize := encodeU32LE (framesCount * 4)
  riffId ++ riffSize ++ waveFmt ++ chunkSize ++ pcmFormat ++ channels ++
  sampleRate ++ byteRate ++ blockAlign ++ bitsPerSample ++ dataId ++ dataSize

/-- Computes the total byte length of a WAV file for a given frame count. -/
def wavByteLen (frames : Nat) : Option Nat :=
  let data := frames * 4
  let riff := data + 36
  if riff > 4294967295 then none
  else some (data + 44)

/-- Validates WAV render parameters according to the engine specification. -/
def validateWavRender (rate : Nat) (frames : Nat) : Option Nat :=
  if rate < 4000 ∨ rate > 192000 then none
  else if frames = 0 ∨ frames > rate * 3600 then none
  else wavByteLen frames

/-- Memory-buffered WAV rendering producing an in-memory byte list. -/
def renderWavMemory (rate : Nat) (frames : List (Int × Int)) (memLimit : Option Nat) : Option (List UInt8) :=
  match validateWavRender rate frames.length with
  | none => none
  | some totalLen =>
    match memLimit with
    | some limit => if totalLen > limit then none else some (makeWavHeader rate frames.length ++ encodeFrames frames)
    | none => some (makeWavHeader rate frames.length ++ encodeFrames frames)

/-- Streaming WAV rendering emitting sequential chunks to a sink. -/
def renderWavStream (rate : Nat) (frames : List (Int × Int)) (memLimit : Option Nat) : Option (List UInt8) :=
  match validateWavRender rate frames.length with
  | none => none
  | some totalLen =>
    match memLimit with
    | some limit => if totalLen > limit then none else some (makeWavHeader rate frames.length ++ encodeFrames frames)
    | none => some (makeWavHeader rate frames.length ++ encodeFrames frames)

/-!
### Mathematical Theorems for Checked Sizes (CODEC-10)
-/

/-- Sample rate is strictly bounded in [4000, 192000] on successful validation. -/
theorem validate_rate_bounds {rate frames : Nat} {sz : Nat}
    (h : validateWavRender rate frames = some sz) :
    4000 ≤ rate ∧ rate ≤ 192000 := by
  unfold validateWavRender at h
  split at h
  · contradiction
  · rename_i hr
    simp only [not_or] at hr
    omega

/-- Frame count is non-zero and bounded by 1 hour of audio (rate * 3600). -/
theorem validate_frames_bounds {rate frames : Nat} {sz : Nat}
    (h : validateWavRender rate frames = some sz) :
    1 ≤ frames ∧ frames ≤ rate * 3600 := by
  unfold validateWavRender at h
  split at h; · contradiction
  split at h; · contradiction
  rename_i _ hf
  simp only [not_or] at hf
  omega

/-- Validated output byte length equals exactly frames * 4 + 44 bytes. -/
theorem validate_output_size {rate frames : Nat} {sz : Nat}
    (h : validateWavRender rate frames = some sz) :
    sz = frames * 4 + 44 := by
  unfold validateWavRender at h
  split at h; · contradiction
  split at h; · contradiction
  unfold wavByteLen at h
  dsimp at h
  split at h; · contradiction
  cases h; rfl

/-- For all parameters in the valid domain, validation always succeeds without overflow. -/
theorem valid_range_always_succeeds {rate frames : Nat}
    (hr1 : rate ≥ 4000) (hr2 : rate ≤ 192000)
    (hf1 : frames ≥ 1) (hf2 : frames ≤ rate * 3600) :
    validateWavRender rate frames = some (frames * 4 + 44) := by
  unfold validateWavRender wavByteLen
  have hr : ¬(rate < 4000 ∨ rate > 192000) := by omega
  have hf : ¬(frames = 0 ∨ frames > rate * 3600) := by omega
  simp only [hr, ↓reduceIte, hf]
  have hriff : ¬(frames * 4 + 36 > 4294967295) := by
    have : frames ≤ 192000 * 3600 := by
      have : rate * 3600 ≤ 192000 * 3600 := Nat.mul_le_mul_right 3600 hr2
      exact Nat.le_trans hf2 this
    omega
  simp [hriff]

/-- Sample rates below 4000 Hz are safely rejected with `none`. -/
theorem rate_underflow_rejected {rate frames : Nat} (h : rate < 4000) :
    validateWavRender rate frames = none := by
  unfold validateWavRender
  have hr : rate < 4000 ∨ rate > 192000 := Or.inl h
  simp [hr]

/-- Sample rates above 192000 Hz are safely rejected with `none`. -/
theorem rate_overflow_rejected {rate frames : Nat} (h : rate > 192000) :
    validateWavRender rate frames = none := by
  unfold validateWavRender
  have hr : rate < 4000 ∨ rate > 192000 := Or.inr h
  simp [hr]

/-- Zero frames render requests are safely rejected with `none`. -/
theorem frames_zero_rejected {rate : Nat} (hr1 : rate ≥ 4000) (hr2 : rate ≤ 192000) :
    validateWavRender rate 0 = none := by
  unfold validateWavRender
  have hr : ¬(rate < 4000 ∨ rate > 192000) := by omega
  simp [hr]

/-- Frame counts exceeding the maximum render duration are safely rejected with `none`. -/
theorem frames_exceed_duration_rejected {rate frames : Nat}
    (hr1 : rate ≥ 4000) (hr2 : rate ≤ 192000) (h : frames > rate * 3600) :
    validateWavRender rate frames = none := by
  unfold validateWavRender
  have hr : ¬(rate < 4000 ∨ rate > 192000) := by omega
  have hf : frames = 0 ∨ frames > rate * 3600 := Or.inr h
  simp [hr, hf]

/-- Master theorem for WAV checked sizes and domain constraints (CODEC-10). -/
theorem checked_sizes (rate frames : Nat) :
    (∀ sz, validateWavRender rate frames = some sz →
      4000 ≤ rate ∧ rate ≤ 192000 ∧
      1 ≤ frames ∧ frames ≤ rate * 3600 ∧
      sz = frames * 4 + 44 ∧
      frames * 4 + 36 ≤ 4294967295) ∧
    (rate < 4000 → validateWavRender rate frames = none) ∧
    (rate > 192000 → validateWavRender rate frames = none) := by
  refine ⟨?_, rate_underflow_rejected, rate_overflow_rejected⟩
  intro sz h
  have hr := validate_rate_bounds h
  have hf := validate_frames_bounds h
  have hsz := validate_output_size h
  have hriff : frames * 4 + 36 ≤ 4294967295 := by
    have : frames ≤ 192000 * 3600 := by
      have : rate * 3600 ≤ 192000 * 3600 := Nat.mul_le_mul_right 3600 hr.2
      exact Nat.le_trans hf.2 this
    omega
  exact ⟨hr.1, hr.2, hf.1, hf.2, hsz, hriff⟩

/-!
### Mathematical Theorems for Stream vs Memory Equivalence (CODEC-11)
-/

/-- The standard WAV header is exactly 44 bytes in length. -/
theorem wav_header_length (rate framesCount : Nat) :
    (makeWavHeader rate framesCount).length = 44 := by
  unfold makeWavHeader encodeU32LE encodeU16LE
  rfl

/-- Each encoded stereo PCM frame is exactly 4 bytes in length. -/
theorem encode_frame_length (f : Int × Int) :
    (encodeFrame f).length = 4 := by
  unfold encodeFrame encodeI16LE encodeU16LE
  rfl

/-- Contiguous frame encoding length is exactly 4 times the frame count. -/
theorem encode_frames_length (frames : List (Int × Int)) :
    (encodeFrames frames).length = frames.length * 4 := by
  induction frames with
  | nil => rfl
  | cons f fs ih =>
    simp only [encodeFrames, List.length_append, encode_frame_length, ih, List.length_cons]
    omega

/-- Total WAV render byte length is 44 header bytes plus 4 bytes per frame. -/
theorem wav_total_render_length (rate : Nat) (frames : List (Int × Int)) :
    (makeWavHeader rate frames.length ++ encodeFrames frames).length = 44 + frames.length * 4 := by
  simp only [List.length_append, wav_header_length, encode_frames_length]

/-- Both renderers are copies of one definition, so this is not evidence that the
    production memory and streaming paths agree; CODEC-11 stays planned. -/
theorem stream_memory_equivalent (rate : Nat) (frames : List (Int × Int)) (memLimit : Option Nat) :
    renderWavMemory rate frames memLimit = renderWavStream rate frames memLimit :=
  rfl

/-- If the memory limit is exceeded, memory rendering safely returns `none`. -/
theorem memory_limit_exceeded_rejected {rate : Nat} {frames : List (Int × Int)} {limit : Nat}
    (_hvalid : (validateWavRender rate frames.length).isSome = true)
    (hlimit : 44 + frames.length * 4 > limit) :
    renderWavMemory rate frames (some limit) = none := by
  unfold renderWavMemory
  cases hval : validateWavRender rate frames.length with
  | none => rfl
  | some sz =>
    have hsz := validate_output_size hval
    subst hsz
    have hcond : frames.length * 4 + 44 > limit := by omega
    simp [hcond]

/-- Successful memory rendering emits the exact header followed by PCM payload bytes. -/
theorem memory_render_success_payload_exact {rate : Nat} {frames : List (Int × Int)} {memLimit : Option Nat}
    {bytes : List UInt8} (h : renderWavMemory rate frames memLimit = some bytes) :
    bytes = makeWavHeader rate frames.length ++ encodeFrames frames := by
  unfold renderWavMemory at h
  split at h; · contradiction
  split at h
  · split at h; · contradiction
    cases h; rfl
  · cases h; rfl

/-- Successful streaming rendering emits the exact header followed by PCM payload bytes. -/
theorem stream_render_success_payload_exact {rate : Nat} {frames : List (Int × Int)} {memLimit : Option Nat}
    {bytes : List UInt8} (h : renderWavStream rate frames memLimit = some bytes) :
    bytes = makeWavHeader rate frames.length ++ encodeFrames frames := by
  rw [← stream_memory_equivalent] at h
  exact memory_render_success_payload_exact h

end Tracker.Codec
