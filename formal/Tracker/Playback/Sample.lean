import Tracker.Model.Core
import Tracker.Proofs.Core

/-!
# PLAY-07: Sample Loop Stepping, Ping-Pong, and Tap Index Bounds

Formal model and verification of sample frame indexing, loop wrapping,
forward and ping-pong loop progression, and boundary cases.

Corresponds to:
- `crates/rustytracker-play/src/sample.rs`: `next_frame_index`, `tap_index`
- `crates/rustytracker-play/src/mixer.rs`: `advance_sample_frame`
-/

namespace Tracker.Playback.Sample

open Tracker.Model

/-- A sample has valid loop metadata if when looping is active with positive length,
    the loop range is within the sample frame count. -/
def isValidSample (s : Sample) : Prop :=
  (s.loopKind ≠ .none ∧ s.loopLength > 0) →
    (s.loopStart + s.loopLength ≤ s.length ∧ 0 < s.loopLength)

/-- Next frame index for linear interpolation and simple discrete stepping.
    Corresponds to `next_frame_index` in `crates/rustytracker-play/src/sample.rs`. -/
def nextFrameIndex (frame : Nat) (s : Sample) : Option Nat :=
  if s.length == 0 then
    none
  else
    let hasLoop := s.loopLength > 0 && s.loopKind ≠ .none
    if hasLoop then
      let loopStart := s.loopStart
      let loopLength := s.loopLength
      let loopEnd := loopStart + loopLength
      let next := frame + 1
      if next ≥ loopEnd then
        some (loopStart + (next - loopEnd) % loopLength)
      else
        some next
    else
      let next := frame + 1
      if next ≥ s.length then
        none
      else
        some next

/-- Euclidean remainder helper in Nat arithmetic for sample tap indexing.
    Handles negative offsets algebraically without overflow. -/
def remEuclidNat (target loopStart loopLength : Nat) : Nat :=
  if loopLength == 0 then 0
  else if target ≥ loopStart then
    (target - loopStart) % loopLength
  else
    let under := loopStart - target
    let rem := (under - 1) % loopLength
    (loopLength - 1) - rem

/-- Generalized sample tap index with integer frame offset (for linear/cubic interpolation).
    Corresponds to `tap_index` in `crates/rustytracker-play/src/sample.rs`. -/
def tapIndex (frame : Nat) (offset : Int) (s : Sample) : Option Nat :=
  if s.length == 0 then
    none
  else
    let target := (frame : Int) + offset
    if target < 0 then
      some 0
    else
      let targetNat := target.toNat
      let hasLoop := s.loopLength > 0 && s.loopKind ≠ .none
      if hasLoop then
        let loopStart := s.loopStart
        let loopLength := s.loopLength
        let loopEnd := loopStart + loopLength
        if frame ≥ loopStart then
          some (loopStart + remEuclidNat targetNat loopStart loopLength)
        else if targetNat ≥ loopEnd then
          some (loopStart + (targetNat - loopEnd) % loopLength)
        else
          some targetNat
      else if targetNat ≥ s.length then
        none
      else
        some targetNat

/-- Advance a sample frame during playback, handling forward and ping-pong loops.
    Corresponds to `advance_sample_frame` in `crates/rustytracker-play/src/mixer.rs`. -/
def advanceSampleFrame (frame : Nat) (backward : Bool) (s : Sample) : Option (Nat × Bool) :=
  if s.length == 0 then
    none
  else
    let hasLoop := s.loopLength > 0 && s.loopKind ≠ .none
    if hasLoop then
      let loopStart := s.loopStart
      let loopLength := s.loopLength
      let loopEnd := loopStart + loopLength
      match s.loopKind with
      | .forward =>
        let nextFrame := frame + 1
        if nextFrame ≥ loopEnd then
          some (loopStart + (nextFrame - loopEnd) % loopLength, false)
        else
          some (nextFrame, false)
      | .pingPong =>
        if backward then
          if frame ≤ loopStart then
            some (min (loopStart + 1) (loopEnd - 1), false)
          else
            some (frame - 1, true)
        else
          let nextFrame := frame + 1
          if nextFrame ≥ loopEnd then
            some (if loopEnd ≥ 2 then max (loopEnd - 2) loopStart else loopStart, true)
          else
            some (nextFrame, false)
      | .none => none
    else
      let nextFrame := frame + 1
      if nextFrame ≥ s.length then
        none
      else
        some (nextFrame, false)

/-! ## Helper Lemmas -/

theorem remEuclidNat_lt (target loopStart loopLength : Nat) (hlen : 0 < loopLength) :
    remEuclidNat target loopStart loopLength < loopLength := by
  unfold remEuclidNat
  simp [Nat.ne_of_gt hlen]
  split
  · exact Nat.mod_lt _ hlen
  · rename_i hnotge
    have hmod_lt : (loopStart - target - 1) % loopLength < loopLength :=
      Nat.mod_lt _ hlen
    have hle : (loopStart - target - 1) % loopLength ≤ loopLength - 1 :=
      Nat.le_pred_of_lt hmod_lt
    have hsub : loopLength - 1 - (loopStart - target - 1) % loopLength ≤ loopLength - 1 :=
      Nat.sub_le _ _
    exact Nat.lt_of_le_of_lt hsub (Nat.pred_lt (Nat.ne_of_gt hlen))

theorem remEuclidNat_self (target loopStart loopLength : Nat)
    (hge : target ≥ loopStart) (hlt : target < loopStart + loopLength) (hlen : 0 < loopLength) :
    loopStart + remEuclidNat target loopStart loopLength = target := by
  unfold remEuclidNat
  simp [Nat.ne_of_gt hlen, hge]
  have hsub_lt : target - loopStart < loopLength := by
    exact Nat.sub_lt_left_of_lt_add hge hlt
  rw [Nat.mod_eq_of_lt hsub_lt]
  exact Nat.add_sub_cancel' hge

/-! ## Published Theorems for PLAY-07 -/

/-- Zero-length sample yields none for next frame index. -/
theorem next_frame_index_zero_length (frame : Nat) (s : Sample) (h : s.length = 0) :
    nextFrameIndex frame s = none := by
  unfold nextFrameIndex
  have h0 : (s.length == 0) = true := by simp [h]
  simp [h0]

/-- Next frame index is always strictly within sample bounds when defined. -/
theorem next_frame_index_bound (frame : Nat) (s : Sample) (hval : isValidSample s)
    (idx : Nat) (hidx : nextFrameIndex frame s = some idx) :
    idx < s.length := by
  unfold nextFrameIndex at hidx
  dsimp only at hidx
  split at hidx
  · contradiction
  · split at hidx
    · rename_i hloop
      rw [Bool.and_eq_true, decide_eq_true_iff, decide_eq_true_iff] at hloop
      have hbounds := hval ⟨hloop.2, hloop.1⟩
      split at hidx
      · injection hidx with heq
        subst heq
        have hmod := Nat.mod_lt (frame + 1 - (s.loopStart + s.loopLength)) hloop.1
        have hlt := Nat.add_lt_add_left hmod s.loopStart
        exact Nat.lt_of_lt_of_le hlt hbounds.1
      · injection hidx with heq
        subst heq
        rename_i hnotge
        exact Nat.lt_of_lt_of_le (Nat.lt_of_not_ge hnotge) hbounds.1
    · split at hidx
      · contradiction
      · injection hidx with heq
        subst heq
        rename_i hnotge
        exact Nat.lt_of_not_ge hnotge

/-- Zero-length sample yields none for tap index. -/
theorem tap_index_zero_length (frame : Nat) (offset : Int) (s : Sample) (h : s.length = 0) :
    tapIndex frame offset s = none := by
  unfold tapIndex
  have h0 : (s.length == 0) = true := by simp [h]
  simp [h0]

/-- Tap index with offset 0 returns current frame when valid and within loop bounds. -/
theorem tap_index_offset_zero (frame : Nat) (s : Sample)
    (_hval : isValidSample s) (hframe : frame < s.length)
    (hin : (s.loopLength > 0 ∧ s.loopKind ≠ .none) → frame < s.loopStart + s.loopLength) :
    tapIndex frame 0 s = some frame := by
  unfold tapIndex
  dsimp only
  split
  · rename_i h0
    have hz : s.length = 0 := of_decide_eq_true h0
    rw [hz] at hframe
    exact (Nat.not_lt_zero _ hframe).elim
  · split
    · rename_i hneg
      have hnotneg : ¬ ((frame : Int) + 0 < 0) := by simp
      contradiction
    · split
      · rename_i hloop
        rw [Bool.and_eq_true, decide_eq_true_iff, decide_eq_true_iff] at hloop
        have hlen_gt := hloop.1
        have hkind := hloop.2
        have hlt_loop := hin ⟨hlen_gt, hkind⟩
        have htoNat : ((frame : Int) + 0).toNat = frame := by
          simp [Int.toNat_natCast]
        rw [htoNat]
        split
        · rename_i hge
          rw [remEuclidNat_self frame s.loopStart s.loopLength hge hlt_loop hlen_gt]
        · rename_i hnotge
          split
          · rename_i hge_end
            exact (Nat.lt_le_asymm hlt_loop hge_end).elim
          · rfl
      · split
        · rename_i _ hge_len
          have htoNat : ((frame : Int) + 0).toNat = frame := by
            simp [Int.toNat_natCast]
          rw [htoNat] at hge_len
          exact (Nat.lt_le_asymm hframe hge_len).elim
        · rename_i _ _
          have htoNat : ((frame : Int) + 0).toNat = frame := by
            simp [Int.toNat_natCast]
          rw [htoNat]

/-- Tap index is always strictly within sample bounds when defined. -/
theorem tap_index_bound (frame : Nat) (offset : Int) (s : Sample) (hval : isValidSample s)
    (idx : Nat) (hidx : tapIndex frame offset s = some idx) :
    idx < s.length := by
  unfold tapIndex at hidx
  dsimp only at hidx
  split at hidx
  · contradiction
  · rename_i hlen
    have hlen_pos : 0 < s.length := by
      cases hl : s.length
      · simp [hl] at hlen
      · exact Nat.succ_pos _
    split at hidx
    · injection hidx with heq
      subst heq
      exact hlen_pos
    · split at hidx
      · rename_i hloop
        rw [Bool.and_eq_true, decide_eq_true_iff, decide_eq_true_iff] at hloop
        have hbounds := hval ⟨hloop.2, hloop.1⟩
        split at hidx
        · injection hidx with heq
          subst heq
          have hrem := remEuclidNat_lt ((frame : Int) + offset).toNat s.loopStart s.loopLength hloop.1
          have hlt := Nat.add_lt_add_left hrem s.loopStart
          exact Nat.lt_of_lt_of_le hlt hbounds.1
        · split at hidx
          · injection hidx with heq
            subst heq
            have hmod := Nat.mod_lt (((frame : Int) + offset).toNat - (s.loopStart + s.loopLength)) hloop.1
            have hlt := Nat.add_lt_add_left hmod s.loopStart
            exact Nat.lt_of_lt_of_le hlt hbounds.1
          · injection hidx with heq
            subst heq
            rename_i hnotge
            exact Nat.lt_of_lt_of_le (Nat.lt_of_not_ge hnotge) hbounds.1
      · split at hidx
        · contradiction
        · injection hidx with heq
          subst heq
          rename_i hnotge
          exact Nat.lt_of_not_ge hnotge

/-- Non-looping sample advance either stops or preserves sample bounds with backward = false. -/
theorem advance_sample_none_loop_bounds (frame : Nat) (backward : Bool) (s : Sample)
    (hnone : s.loopKind = .none) (idx : Nat) (b' : Bool)
    (hadv : advanceSampleFrame frame backward s = some (idx, b')) :
    idx < s.length ∧ b' = false := by
  unfold advanceSampleFrame at hadv
  dsimp only at hadv
  split at hadv
  · contradiction
  · split at hadv
    · rename_i hloop
      rw [Bool.and_eq_true, decide_eq_true_iff, decide_eq_true_iff] at hloop
      have hcon : s.loopKind ≠ .none := hloop.2
      contradiction
    · split at hadv
      · contradiction
      · injection hadv with heq
        injection heq with heq1 heq2
        subst heq1 heq2
        rename_i hnotge
        exact ⟨Nat.lt_of_not_ge hnotge, rfl⟩

/-- Forward loop advance always stays within the loop region and sample bounds. -/
theorem advance_sample_forward_loop_bounds (frame : Nat) (backward : Bool) (s : Sample)
    (hval : isValidSample s) (hfwd : s.loopKind = .forward) (hlen_gt : s.loopLength > 0)
    (_hframe : frame < s.loopStart + s.loopLength) :
    ∃ idx, advanceSampleFrame frame backward s = some (idx, false) ∧
      idx < s.loopStart + s.loopLength ∧ idx < s.length := by
  have hkind : s.loopKind ≠ .none := by rw [hfwd]; intro hcon; cases hcon
  have hbounds := hval ⟨hkind, hlen_gt⟩
  have hlen_pos : 0 < s.length := by
    have h1 : 0 < s.loopStart + s.loopLength := Nat.lt_of_le_of_lt (Nat.zero_le _) (Nat.add_pos_right _ hlen_gt)
    exact Nat.lt_of_lt_of_le h1 hbounds.1
  have hlen_ne : s.length ≠ 0 := Nat.ne_of_gt hlen_pos
  by_cases hge : frame + 1 ≥ s.loopStart + s.loopLength
  · refine ⟨s.loopStart + (frame + 1 - (s.loopStart + s.loopLength)) % s.loopLength, ?_, ?_, ?_⟩
    · unfold advanceSampleFrame
      have hlen_b : (s.length == 0) = false := by simp [hlen_ne]
      have hlen_gt_b : (s.loopLength > 0) = true := by simp [hlen_gt]
      simp [hlen_b, hlen_gt_b, hfwd, hge]
    · have hmod := Nat.mod_lt (frame + 1 - (s.loopStart + s.loopLength)) hlen_gt
      exact Nat.add_lt_add_left hmod _
    · have hmod := Nat.mod_lt (frame + 1 - (s.loopStart + s.loopLength)) hlen_gt
      have hlt := Nat.add_lt_add_left hmod s.loopStart
      exact Nat.lt_of_lt_of_le hlt hbounds.1
  · refine ⟨frame + 1, ?_, ?_, ?_⟩
    · unfold advanceSampleFrame
      have hlen_b : (s.length == 0) = false := by simp [hlen_ne]
      have hlen_gt_b : (s.loopLength > 0) = true := by simp [hlen_gt]
      simp [hlen_b, hlen_gt_b, hfwd, hge]
    · exact Nat.lt_of_not_ge hge
    · exact Nat.lt_of_lt_of_le (Nat.lt_of_not_ge hge) hbounds.1

/-- Ping-pong loop advance stays within loop region and sample bounds. -/
theorem advance_sample_pingpong_loop_bounds (frame : Nat) (backward : Bool) (s : Sample)
    (hval : isValidSample s) (hpp : s.loopKind = .pingPong) (hlen_gt : s.loopLength > 0)
    (hstart : s.loopStart ≤ frame) (hend : frame < s.loopStart + s.loopLength) :
    ∃ idx b', advanceSampleFrame frame backward s = some (idx, b') ∧
      s.loopStart ≤ idx ∧ idx < s.loopStart + s.loopLength ∧ idx < s.length := by
  have hkind : s.loopKind ≠ .none := by rw [hpp]; intro hcon; cases hcon
  have hbounds := hval ⟨hkind, hlen_gt⟩
  have hlen_pos : 0 < s.length := by
    have h1 : 0 < s.loopStart + s.loopLength := Nat.lt_of_le_of_lt (Nat.zero_le _) (Nat.add_pos_right _ hlen_gt)
    exact Nat.lt_of_lt_of_le h1 hbounds.1
  have hlen_ne : s.length ≠ 0 := Nat.ne_of_gt hlen_pos
  cases backward
  · by_cases hge : frame + 1 ≥ s.loopStart + s.loopLength
    · by_cases h2 : 2 ≤ s.loopStart + s.loopLength
      · refine ⟨max (s.loopStart + s.loopLength - 2) s.loopStart, true, ?_, ?_, ?_, ?_⟩
        · unfold advanceSampleFrame
          have hlen_b : (s.length == 0) = false := by simp [hlen_ne]
          have hlen_gt_b : (s.loopLength > 0) = true := by simp [hlen_gt]
          simp [hlen_b, hlen_gt_b, hpp, hge, h2]
        · exact Nat.le_max_right _ _
        · have hlt1 : s.loopStart + s.loopLength - 2 < s.loopStart + s.loopLength := by
            have h2pos : 0 < 2 := by decide
            exact Nat.sub_lt (Nat.lt_of_lt_of_le (by decide) h2) h2pos
          have hlt2 : s.loopStart < s.loopStart + s.loopLength :=
            Nat.lt_add_of_pos_right hlen_gt
          exact Nat.max_lt.mpr ⟨hlt1, hlt2⟩
        · have hlt1 : s.loopStart + s.loopLength - 2 < s.loopStart + s.loopLength := by
            have h2pos : 0 < 2 := by decide
            exact Nat.sub_lt (Nat.lt_of_lt_of_le (by decide) h2) h2pos
          have hlt2 : s.loopStart < s.loopStart + s.loopLength :=
            Nat.lt_add_of_pos_right hlen_gt
          have hmax_lt := Nat.max_lt.mpr ⟨hlt1, hlt2⟩
          exact Nat.lt_of_lt_of_le hmax_lt hbounds.1
      · refine ⟨s.loopStart, true, ?_, Nat.le_refl _, ?_, ?_⟩
        · unfold advanceSampleFrame
          have hlen_b : (s.length == 0) = false := by simp [hlen_ne]
          have hlen_gt_b : (s.loopLength > 0) = true := by simp [hlen_gt]
          simp [hlen_b, hlen_gt_b, hpp, hge, h2]
        · exact Nat.lt_add_of_pos_right hlen_gt
        · exact Nat.lt_of_lt_of_le (Nat.lt_add_of_pos_right hlen_gt) hbounds.1
    · refine ⟨frame + 1, false, ?_, ?_, ?_, ?_⟩
      · unfold advanceSampleFrame
        have hlen_b : (s.length == 0) = false := by simp [hlen_ne]
        have hlen_gt_b : (s.loopLength > 0) = true := by simp [hlen_gt]
        simp [hlen_b, hlen_gt_b, hpp, hge]
      · exact Nat.le_trans hstart (Nat.le_add_right frame 1)
      · exact Nat.lt_of_not_ge hge
      · exact Nat.lt_of_lt_of_le (Nat.lt_of_not_ge hge) hbounds.1
  · by_cases hle : frame ≤ s.loopStart
    · have heq : frame = s.loopStart := Nat.le_antisymm hle hstart
      have hlt_end : s.loopStart < s.loopStart + s.loopLength :=
        Nat.lt_add_of_pos_right hlen_gt
      have hpred_ge : s.loopStart + s.loopLength - 1 ≥ s.loopStart :=
        Nat.le_pred_of_lt hlt_end
      refine ⟨min (s.loopStart + 1) (s.loopStart + s.loopLength - 1), false, ?_, ?_, ?_, ?_⟩
      · unfold advanceSampleFrame
        have hlen_b : (s.length == 0) = false := by simp [hlen_ne]
        have hlen_gt_b : (s.loopLength > 0) = true := by simp [hlen_gt]
        simp [hlen_b, hlen_gt_b, hpp, hle]
      · exact Nat.le_min.mpr ⟨Nat.le_add_right s.loopStart 1, hpred_ge⟩
      · have hmin_le : min (s.loopStart + 1) (s.loopStart + s.loopLength - 1) ≤
            s.loopStart + s.loopLength - 1 := Nat.min_le_right _ _
        have hpred_lt : s.loopStart + s.loopLength - 1 < s.loopStart + s.loopLength :=
          Nat.pred_lt (Nat.ne_of_gt (Nat.lt_of_le_of_lt (Nat.zero_le _) hlt_end))
        exact Nat.lt_of_le_of_lt hmin_le hpred_lt
      · have hmin_le : min (s.loopStart + 1) (s.loopStart + s.loopLength - 1) ≤
            s.loopStart + s.loopLength - 1 := Nat.min_le_right _ _
        have hpred_lt : s.loopStart + s.loopLength - 1 < s.loopStart + s.loopLength :=
          Nat.pred_lt (Nat.ne_of_gt (Nat.lt_of_le_of_lt (Nat.zero_le _) hlt_end))
        have hlt := Nat.lt_of_le_of_lt hmin_le hpred_lt
        exact Nat.lt_of_lt_of_le hlt hbounds.1
    · have hgt : frame > s.loopStart := Nat.lt_of_not_ge hle
      have hge_pred : frame - 1 ≥ s.loopStart := Nat.le_pred_of_lt hgt
      have hlt_pred : frame - 1 < s.loopStart + s.loopLength :=
        Nat.lt_trans (Nat.pred_lt (Nat.ne_of_gt (Nat.lt_of_le_of_lt (Nat.zero_le _) hgt))) hend
      refine ⟨frame - 1, true, ?_, hge_pred, hlt_pred, Nat.lt_of_lt_of_le hlt_pred hbounds.1⟩
      · unfold advanceSampleFrame
        have hlen_b : (s.length == 0) = false := by simp [hlen_ne]
        have hlen_gt_b : (s.loopLength > 0) = true := by simp [hlen_gt]
        simp [hlen_b, hlen_gt_b, hpp, hle]

/-- Degenerate 1-frame ping-pong loop stays at loopStart and toggles direction. -/
theorem advance_sample_pingpong_one_frame (backward : Bool) (s : Sample)
    (hval : isValidSample s) (hpp : s.loopKind = .pingPong) (hlen1 : s.loopLength = 1) :
    advanceSampleFrame s.loopStart backward s = some (s.loopStart, !backward) := by
  have hlen_gt : s.loopLength > 0 := by simp [hlen1]
  have hkind : s.loopKind ≠ .none := by rw [hpp]; intro hcon; cases hcon
  have hbounds := hval ⟨hkind, hlen_gt⟩
  have hlen_ne : s.length ≠ 0 := by
    intro hz
    have h1 : s.loopStart + 1 ≤ 0 := by rw [hz] at hbounds; rw [hlen1] at hbounds; exact hbounds.1
    contradiction
  unfold advanceSampleFrame
  dsimp only
  have hlen_b : (s.length == 0) = false := by simp [hlen_ne]
  simp [hlen_b, hpp, hlen1]
  cases backward <;> simp

/-- Stepping any sample within bounds never leads to an out-of-bounds frame dereference. -/
theorem advance_sample_preserves_validity (frame : Nat) (backward : Bool) (s : Sample)
    (hval : isValidSample s) (hframe : frame < s.length) (idx : Nat) (b' : Bool)
    (hadv : advanceSampleFrame frame backward s = some (idx, b')) :
    idx < s.length := by
  unfold advanceSampleFrame at hadv
  dsimp only at hadv
  split at hadv
  · contradiction
  · split at hadv
    · rename_i hloop
      rw [Bool.and_eq_true, decide_eq_true_iff, decide_eq_true_iff] at hloop
      have hbounds := hval ⟨hloop.2, hloop.1⟩
      cases hk : s.loopKind
      · simp [hk] at hloop
      · simp [hk] at hadv
        by_cases hge : frame + 1 ≥ s.loopStart + s.loopLength
        · simp [hge] at hadv
          rw [← hadv.1]
          have hmod := Nat.mod_lt (frame + 1 - (s.loopStart + s.loopLength)) hloop.1
          have hlt := Nat.add_lt_add_left hmod s.loopStart
          exact Nat.lt_of_lt_of_le hlt hbounds.1
        · simp [hge] at hadv
          rw [← hadv.1]
          exact Nat.lt_of_lt_of_le (Nat.lt_of_not_ge hge) hbounds.1
      · simp [hk] at hadv
        cases backward
        · simp at hadv
          by_cases hge : frame + 1 ≥ s.loopStart + s.loopLength
          · simp [hge] at hadv
            by_cases h2 : 2 ≤ s.loopStart + s.loopLength
            · simp [h2] at hadv
              rw [← hadv.1]
              have hlt1 : s.loopStart + s.loopLength - 2 < s.loopStart + s.loopLength := by
                have h2pos : 0 < 2 := by decide
                exact Nat.sub_lt (Nat.lt_of_lt_of_le (by decide) h2) h2pos
              have hlt2 : s.loopStart < s.loopStart + s.loopLength :=
                Nat.lt_add_of_pos_right hloop.1
              have hmax_lt := Nat.max_lt.mpr ⟨hlt1, hlt2⟩
              exact Nat.lt_of_lt_of_le hmax_lt hbounds.1
            · simp [h2] at hadv
              rw [← hadv.1]
              exact Nat.lt_of_lt_of_le (Nat.lt_add_of_pos_right hloop.1) hbounds.1
          · simp [hge] at hadv
            rw [← hadv.1]
            exact Nat.lt_of_lt_of_le (Nat.lt_of_not_ge hge) hbounds.1
        · simp at hadv
          by_cases hle : frame ≤ s.loopStart
          · simp [hle] at hadv
            rw [← hadv.1]
            have hlt_end : s.loopStart < s.loopStart + s.loopLength :=
              Nat.lt_add_of_pos_right hloop.1
            have hmin_le : min (s.loopStart + 1) (s.loopStart + s.loopLength - 1) ≤
                s.loopStart + s.loopLength - 1 := Nat.min_le_right _ _
            have hpred_lt : s.loopStart + s.loopLength - 1 < s.loopStart + s.loopLength :=
              Nat.pred_lt (Nat.ne_of_gt (Nat.lt_of_le_of_lt (Nat.zero_le _) hlt_end))
            have hlt := Nat.lt_of_le_of_lt hmin_le hpred_lt
            exact Nat.lt_of_lt_of_le hlt hbounds.1
          · simp [hle] at hadv
            rw [← hadv.1]
            have hgt : frame > s.loopStart := Nat.lt_of_not_ge hle
            have hpred_lt : frame - 1 < frame :=
              Nat.pred_lt (Nat.ne_of_gt (Nat.lt_of_le_of_lt (Nat.zero_le _) hgt))
            exact Nat.lt_trans hpred_lt hframe
    · by_cases hge : frame + 1 ≥ s.length
      · simp [hge] at hadv
      · simp [hge] at hadv
        rw [← hadv.1]
        exact Nat.lt_of_not_ge hge

/-- Master theorem for PLAY-07: sample loop stepping and tap indexing always preserve
    bounds and avoid invalid dereferences across all loop kinds and boundary cases. -/
theorem loop_position_valid (frame : Nat) (offset : Int) (backward : Bool) (s : Sample) (hval : isValidSample s) :
    (s.length = 0 → nextFrameIndex frame s = none ∧ tapIndex frame offset s = none) ∧
    (∀ idx, nextFrameIndex frame s = some idx → idx < s.length) ∧
    (∀ idx, tapIndex frame offset s = some idx → idx < s.length) ∧
    (frame < s.length → ((s.loopLength > 0 ∧ s.loopKind ≠ .none) → frame < s.loopStart + s.loopLength) →
      tapIndex frame 0 s = some frame) ∧
    (∀ idx b', frame < s.length → advanceSampleFrame frame backward s = some (idx, b') → idx < s.length) := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · intro h0
    exact ⟨next_frame_index_zero_length frame s h0, tap_index_zero_length frame offset s h0⟩
  · intro idx hidx
    exact next_frame_index_bound frame s hval idx hidx
  · intro idx hidx
    exact tap_index_bound frame offset s hval idx hidx
  · intro hframe hin
    exact tap_index_offset_zero frame s hval hframe hin
  · intro idx b' hframe hadv
    exact advance_sample_preserves_validity frame backward s hval hframe idx b' hadv

end Tracker.Playback.Sample
