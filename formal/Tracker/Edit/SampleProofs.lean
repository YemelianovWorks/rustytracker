import Tracker.Edit.Samples
import Tracker.Proofs.Core

namespace Tracker.Edit
open Tracker.Model

/-- Setting loop to `.none` always succeeds and zeroes the loop points. -/
theorem sample_set_loop_disabled (s : Sample) (loopStart loopLength : Nat) :
    setSampleLoop s .none loopStart loopLength = .ok { s with loopKind := .none, loopStart := 0, loopLength := 0 } := by
  simp [setSampleLoop]

/-- Setting loop to `.none` preserves PCM payload. -/
theorem sample_set_loop_disabled_preserves_pcm (s : Sample) (loopStart loopLength : Nat) :
    ((setSampleLoop s .none loopStart loopLength).map (fun s' => s'.pcm)) = .ok s.pcm := by
  simp [setSampleLoop]
  rfl

/-- Setting loop to `.none` preserves advertised length. -/
theorem sample_set_loop_disabled_preserves_length (s : Sample) (loopStart loopLength : Nat) :
    ((setSampleLoop s .none loopStart loopLength).map (fun s' => s'.length)) = .ok s.length := by
  simp [setSampleLoop]
  rfl

/-- Setting an active loop within frame bounds succeeds. -/
theorem sample_set_loop_success (s : Sample) (kind : LoopKind) (loopStart loopLength : Nat)
    (hk : kind ≠ .none) (hp : 0 < s.pcm.length) (hl : 0 < loopLength)
    (hb : loopStart + loopLength ≤ s.pcm.length) :
    setSampleLoop s kind loopStart loopLength = .ok { s with loopKind := kind, loopStart := loopStart, loopLength := loopLength } := by
  unfold setSampleLoop
  simp [hk, show s.pcm.length ≠ 0 by omega, show loopLength ≠ 0 by omega, Nat.not_lt.mpr hb]

/-- Setting an active loop on an empty sample is rejected. -/
theorem sample_set_loop_invalid_empty (s : Sample) (kind : LoopKind) (loopStart loopLength : Nat)
    (hk : kind ≠ .none) (hp : s.pcm.length = 0) :
    setSampleLoop s kind loopStart loopLength = .error "loop" := by
  unfold setSampleLoop
  simp [hk, hp]

/-- Setting an active loop with zero length is rejected. -/
theorem sample_set_loop_invalid_zero_len (s : Sample) (kind : LoopKind) (loopStart : Nat)
    (hk : kind ≠ .none) :
    setSampleLoop s kind loopStart 0 = .error "loop" := by
  unfold setSampleLoop
  simp [hk]

/-- Setting an active loop exceeding frame count is rejected. -/
theorem sample_set_loop_invalid_overflow (s : Sample) (kind : LoopKind) (loopStart loopLength : Nat)
    (hk : kind ≠ .none) (hb : s.pcm.length < loopStart + loopLength) :
    setSampleLoop s kind loopStart loopLength = .error "loop" := by
  unfold setSampleLoop
  simp [hk, hb]

/-- A loop fully contained within `start..finish` is relocated by `-start`. -/
theorem crop_loop_relocated (kind : LoopKind) (start finish loopStart loopLength : Nat)
    (hk : kind ≠ .none) (hl : 0 < loopLength) (hs : start ≤ loopStart)
    (he : loopStart + loopLength ≤ finish) :
    cropLoop kind start finish loopStart loopLength = (kind, loopStart - start, loopLength) := by
  unfold cropLoop
  simp [hk, hl, hs, he]

/-- Relocated loop endpoints stay within the cropped boundary `finish - start`. -/
theorem crop_loop_relocated_bounds (kind : LoopKind) (start finish loopStart loopLength : Nat)
    (hs : start ≤ loopStart) (he : loopStart + loopLength ≤ finish) :
    (cropLoop kind start finish loopStart loopLength).2.1 +
      (cropLoop kind start finish loopStart loopLength).2.2 ≤ finish - start := by
  unfold cropLoop
  split
  · split
    · dsimp
      omega
    · dsimp
      omega
  · dsimp
    omega

/-- Loops starting before the crop window are disabled. -/
theorem crop_loop_clipped_start (kind : LoopKind) (start finish loopStart loopLength : Nat)
    (h : loopStart < start) :
    cropLoop kind start finish loopStart loopLength = (.none, 0, 0) := by
  unfold cropLoop
  split
  · split
    · omega
    · rfl
  · rfl

/-- Loops extending beyond the crop window are disabled. -/
theorem crop_loop_clipped_end (kind : LoopKind) (start finish loopStart loopLength : Nat)
    (h : finish < loopStart + loopLength) :
    cropLoop kind start finish loopStart loopLength = (.none, 0, 0) := by
  unfold cropLoop
  split
  · split
    · omega
    · rfl
  · rfl

/-- Disabled loops remain disabled after cropping. -/
theorem crop_loop_none (start finish loopStart loopLength : Nat) :
    cropLoop .none start finish loopStart loopLength = (.none, 0, 0) := by
  simp [cropLoop]

/-- Zero-length loops remain disabled after cropping. -/
theorem crop_loop_zero_len (kind : LoopKind) (start finish loopStart : Nat) :
    cropLoop kind start finish loopStart 0 = (.none, 0, 0) := by
  simp [cropLoop]

/-- Cropping within bounds produces exact sliced frames and relocated loop. -/
theorem crop_sample_success (s : Sample) (start finish : Nat)
    (ho : start ≤ finish) (hb : finish ≤ s.pcm.length) :
    cropSample s start finish = .ok { s with
      pcm := (s.pcm.drop start).take (finish - start)
      length := finish - start
      loopKind := (cropLoop s.loopKind start finish s.loopStart s.loopLength).1
      loopStart := (cropLoop s.loopKind start finish s.loopStart s.loopLength).2.1
      loopLength := (cropLoop s.loopKind start finish s.loopStart s.loopLength).2.2 } := by
  unfold cropSample
  have h_not_order : ¬ finish < start := by omega
  have h_not_bound : ¬ s.pcm.length < finish := by omega
  simp [h_not_order, h_not_bound]

/-- Cropping produces physical PCM length equal to `finish - start`. -/
theorem crop_sample_pcm_length (s : Sample) (start finish : Nat)
    (ho : start ≤ finish) (hb : finish ≤ s.pcm.length) :
    ((cropSample s start finish).map (fun s' => s'.pcm.length)) = .ok (finish - start) := by
  rw [crop_sample_success s start finish ho hb]
  change Except.ok ((s.pcm.drop start).take (finish - start)).length = Except.ok (finish - start)
  congr 1
  rw [List.length_take, List.length_drop]
  omega

/-- Advertised length matches physical crop span. -/
theorem crop_sample_advertised_length (s : Sample) (start finish : Nat)
    (ho : start ≤ finish) (hb : finish ≤ s.pcm.length) :
    ((cropSample s start finish).map (fun s' => s'.length)) = .ok (finish - start) := by
  rw [crop_sample_success s start finish ho hb]
  rfl

/-- Cropping with inverted range order `start > finish` is rejected. -/
theorem crop_sample_invalid_order (s : Sample) (start finish : Nat) (h : finish < start) :
    cropSample s start finish = .error "range" := by
  unfold cropSample
  simp [h]

/-- Cropping beyond sample frame bounds is rejected. -/
theorem crop_sample_invalid_bounds (s : Sample) (start finish : Nat) (h : s.pcm.length < finish) :
    cropSample s start finish = .error "range" := by
  unfold cropSample
  simp [h]

/-- Cropping the entire range preserves the sample identity for normalized loop points. -/
theorem crop_sample_identity (s : Sample) (hl : s.length = s.pcm.length)
    (hk : s.loopKind = .none ∨ (s.loopStart + s.loopLength ≤ s.pcm.length ∧ s.loopLength > 0))
    (hnone : s.loopKind = .none → s.loopStart = 0 ∧ s.loopLength = 0) :
    cropSample s 0 s.pcm.length = .ok s := by
  rw [crop_sample_success s 0 s.pcm.length (Nat.zero_le _) (Nat.le_refl _)]
  simp only [Nat.sub_zero, List.drop_zero, List.take_length]
  have hloop : cropLoop s.loopKind 0 s.pcm.length s.loopStart s.loopLength =
      (s.loopKind, s.loopStart, s.loopLength) := by
    cases hlk : s.loopKind with
    | none =>
      have ⟨hstart0, hlen0⟩ := hnone hlk
      rw [hstart0, hlen0]
      rfl
    | _ =>
      unfold cropLoop
      rcases hk with hnone_kind | hactive
      · rw [hlk] at hnone_kind; contradiction
      · have hcond : 0 ≤ s.loopStart ∧ s.loopStart + s.loopLength ≤ s.pcm.length := ⟨Nat.zero_le _, hactive.1⟩
        simp [hactive.2, hcond]
  rw [hloop]
  cases s
  dsimp at hl ⊢
  subst hl
  rfl

/-- Discarding prefix or suffix frames strictly reduces frame count. -/
theorem crop_loss_discarded_frames (s : Sample) (start finish : Nat)
    (ho : start ≤ finish) (hb : finish ≤ s.pcm.length) (hloss : start > 0 ∨ finish < s.pcm.length) :
    finish - start < s.pcm.length := by
  rcases hloss with h1 | h2 <;> omega

/-- Symmetrical loop relocation inverts upon a second reverse. -/
theorem reverse_loop_involution (kind : LoopKind) (frameCount loopStart loopLength : Nat) :
    reverseLoop kind frameCount (reverseLoop kind frameCount loopStart loopLength) loopLength = loopStart := by
  unfold reverseLoop
  split
  · rename_i h1
    have hcond : kind ≠ .none ∧ (frameCount - (loopStart + loopLength)) + loopLength ≤ frameCount := by
      refine ⟨h1.1, ?_⟩
      omega
    split
    · omega
    · rename_i h2
      exact False.elim (h2 hcond)
  · rfl

/-- Reverse flips PCM frames. -/
theorem reverse_sample_pcm (s : Sample) :
    (reverseSample s).pcm = s.pcm.reverse := rfl

/-- Reverse preserves physical PCM length. -/
theorem reverse_sample_pcm_length (s : Sample) :
    (reverseSample s).pcm.length = s.pcm.length := by
  simp [reverseSample]

/-- Reverse preserves advertised length. -/
theorem reverse_sample_length (s : Sample) :
    (reverseSample s).length = s.length := rfl

/-- Reverse preserves loop kind. -/
theorem reverse_sample_loop_kind (s : Sample) :
    (reverseSample s).loopKind = s.loopKind := rfl

/-- Reverse preserves loop length. -/
theorem reverse_sample_loop_length (s : Sample) :
    (reverseSample s).loopLength = s.loopLength := rfl

/-- Reverse sample is an exact involution: `reverseSample (reverseSample s) = s`. -/
theorem reverse_sample_involution (s : Sample) :
    reverseSample (reverseSample s) = s := by
  unfold reverseSample
  simp only [List.reverse_reverse, List.length_reverse]
  have hloop := reverse_loop_involution s.loopKind s.pcm.length s.loopStart s.loopLength
  cases s
  dsimp at hloop ⊢
  rw [hloop]

/-- Loop editing preserves module instrument definitions and references. -/
theorem edit_sample_loop_preserves_instruments (m : Module) (index : Nat) (kind : LoopKind)
    (loopStart loopLength : Nat) (m' : Module) (idx : Nat)
    (h : editSampleLoop m index kind loopStart loopLength = .ok (m', idx)) :
    m'.instruments = m.instruments := by
  unfold editSampleLoop at h
  cases heq : m.samples[index]? with
  | none => simp [heq] at h
  | some s =>
    simp only [heq] at h
    revert h
    cases setSampleLoop s kind loopStart loopLength with
    | error _ => intro h; contradiction
    | ok updated => intro h; cases h; rfl

/-- Loop editing preserves pattern cells and track data. -/
theorem edit_sample_loop_preserves_patterns (m : Module) (index : Nat) (kind : LoopKind)
    (loopStart loopLength : Nat) (m' : Module) (idx : Nat)
    (h : editSampleLoop m index kind loopStart loopLength = .ok (m', idx)) :
    m'.patterns = m.patterns := by
  unfold editSampleLoop at h
  cases heq : m.samples[index]? with
  | none => simp [heq] at h
  | some s =>
    simp only [heq] at h
    revert h
    cases setSampleLoop s kind loopStart loopLength with
    | error _ => intro h; contradiction
    | ok updated => intro h; cases h; rfl

/-- Cropping preserves module instrument definitions and references. -/
theorem edit_sample_crop_preserves_instruments (m : Module) (index : Nat) (start finish : Nat)
    (m' : Module) (idx : Nat)
    (h : editSampleCrop m index start finish = .ok (m', idx)) :
    m'.instruments = m.instruments := by
  unfold editSampleCrop at h
  cases heq : m.samples[index]? with
  | none => simp [heq] at h
  | some s =>
    simp only [heq] at h
    revert h
    cases cropSample s start finish with
    | error _ => intro h; contradiction
    | ok updated => intro h; cases h; rfl

/-- Cropping preserves pattern cells and track data. -/
theorem edit_sample_crop_preserves_patterns (m : Module) (index : Nat) (start finish : Nat)
    (m' : Module) (idx : Nat)
    (h : editSampleCrop m index start finish = .ok (m', idx)) :
    m'.patterns = m.patterns := by
  unfold editSampleCrop at h
  cases heq : m.samples[index]? with
  | none => simp [heq] at h
  | some s =>
    simp only [heq] at h
    revert h
    cases cropSample s start finish with
    | error _ => intro h; contradiction
    | ok updated => intro h; cases h; rfl

/-- Reversing preserves module instrument definitions and references. -/
theorem edit_sample_reverse_preserves_instruments (m : Module) (index : Nat)
    (m' : Module) (idx : Nat)
    (h : editSampleReverse m index = .ok (m', idx)) :
    m'.instruments = m.instruments := by
  unfold editSampleReverse at h
  cases heq : m.samples[index]? with
  | none => simp [heq] at h
  | some s =>
    simp only [heq] at h
    cases h
    rfl

/-- Reversing preserves pattern cells and track data. -/
theorem edit_sample_reverse_preserves_patterns (m : Module) (index : Nat)
    (m' : Module) (idx : Nat)
    (h : editSampleReverse m index = .ok (m', idx)) :
    m'.patterns = m.patterns := by
  unfold editSampleReverse at h
  cases heq : m.samples[index]? with
  | none => simp [heq] at h
  | some s =>
    simp only [heq] at h
    cases h
    rfl

/-- Out of bounds sample index is rejected for loop editing. -/
theorem edit_sample_loop_invalid_index (m : Module) (index : Nat) (kind : LoopKind)
    (loopStart loopLength : Nat) (h : m.samples[index]? = none) :
    editSampleLoop m index kind loopStart loopLength = .error "sample" := by
  simp [editSampleLoop, h]
  rfl

/-- Out of bounds sample index is rejected for crop editing. -/
theorem edit_sample_crop_invalid_index (m : Module) (index : Nat) (start finish : Nat)
    (h : m.samples[index]? = none) :
    editSampleCrop m index start finish = .error "sample" := by
  simp [editSampleCrop, h]
  rfl

/-- Out of bounds sample index is rejected for reverse editing. -/
theorem edit_sample_reverse_invalid_index (m : Module) (index : Nat) (h : m.samples[index]? = none) :
    editSampleReverse m index = .error "sample" := by
  simp [editSampleReverse, h]
  rfl

end Tracker.Edit
