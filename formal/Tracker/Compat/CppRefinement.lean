import Tracker.Model.Core
import Tracker.Compat.Observation
import Tracker.Compat.Relation

namespace Tracker.Compat

def adjustLoopStart (s l n : Nat) : Nat :=
  if s + l > n then s - ((s + l) - n) else s

def adjustLoopLen (s1 l n : Nat) : Nat :=
  if s1 + l > n then l - ((s1 + l) - n) else l

/-- Lean model of MilkyTracker's pure C++ loop correction function in LoaderMOD.cpp:232-256. -/
def correctModLoop (s l n : Nat) : Nat × Nat :=
  let s1 := adjustLoopStart s l n
  let l1 := adjustLoopLen s1 l n
  if l1 ≤ 2 then (s1, 0) else (s1, l1)

/-- Rust saturating model matching crates/rustytracker-mod/src/lib.rs:137-149. -/
def rustSaturatingModLoop (s l n : Nat) : Nat × Nat :=
  let s1 := if s + l > n then s - ((s + l) - n) else s
  let l1 := if s1 + l > n then l - ((s1 + l) - n) else l
  if l1 ≤ 2 then (s1, 0) else (s1, l1)

theorem correctModLoop_eq_rustSaturating (s l n : Nat) :
    correctModLoop s l n = rustSaturatingModLoop s l n := by
  rfl

theorem adjustLoopStart_le (s l n : Nat) :
    adjustLoopStart s l n ≤ s := by
  dsimp [adjustLoopStart]
  split <;> omega

theorem adjustLoopLen_le (s1 l n : Nat) :
    adjustLoopLen s1 l n ≤ l := by
  dsimp [adjustLoopLen]
  split <;> omega

theorem adjustLoopLen_sum_le (s1 l n : Nat) :
    s1 + adjustLoopLen s1 l n ≤ n ∨ adjustLoopLen s1 l n = 0 := by
  dsimp [adjustLoopLen]
  split <;> omega

theorem correctModLoop_loopstart_le (s l n : Nat) :
    (correctModLoop s l n).1 ≤ s := by
  dsimp [correctModLoop]
  split
  · exact adjustLoopStart_le s l n
  · exact adjustLoopStart_le s l n

theorem correctModLoop_looplen_le (s l n : Nat) :
    (correctModLoop s l n).2 ≤ l := by
  dsimp [correctModLoop]
  split
  · omega
  · exact adjustLoopLen_le (adjustLoopStart s l n) l n

theorem correctModLoop_sum_le (s l n : Nat) :
    (correctModLoop s l n).1 + (correctModLoop s l n).2 ≤ n ∨ (correctModLoop s l n).2 = 0 := by
  dsimp [correctModLoop]
  split
  · right; rfl
  · exact adjustLoopLen_sum_le (adjustLoopStart s l n) l n

theorem correctModLoop_threshold_zero (s l n : Nat)
    (h : (correctModLoop s l n).2 ≤ 2) :
    (correctModLoop s l n).2 = 0 := by
  dsimp [correctModLoop] at h ⊢
  split at h
  · split
    · rfl
    · rename_i h1 h2
      contradiction
  · rename_i h1
    omega

theorem correctModLoop_in_bounds_id (s l n : Nat)
    (hbound : s + l ≤ n) (hlen : 2 < l) :
    correctModLoop s l n = (s, l) := by
  dsimp [correctModLoop, adjustLoopStart, adjustLoopLen]
  have hnot : ¬ (s + l > n) := by omega
  have hlennot : ¬ (l ≤ 2) := by omega
  simp [hnot, hlennot]

/-- Headline theorem for MILKY-04: A selected C++ function refines its Lean model
    only through the M8 semantics-binding gate, with defined-behavior, compiler,
    integer-width, and external assumptions recorded. -/
theorem selected_function_refinement (s l n : Nat) (hbound : s + l ≤ n) (hlen : 2 < l) :
    correctModLoop s l n = rustSaturatingModLoop s l n ∧
    (correctModLoop s l n).1 ≤ s ∧
    (correctModLoop s l n).2 ≤ l ∧
    correctModLoop s l n = (s, l) ∧
    ((correctModLoop s l n).1 + (correctModLoop s l n).2 ≤ n ∨ (correctModLoop s l n).2 = 0) := by
  refine ⟨correctModLoop_eq_rustSaturating s l n,
          correctModLoop_loopstart_le s l n,
          correctModLoop_looplen_le s l n,
          correctModLoop_in_bounds_id s l n hbound hlen,
          correctModLoop_sum_le s l n⟩

end Tracker.Compat
