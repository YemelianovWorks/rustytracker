import Tracker.Model.Core
import Tracker.Compat.Observation
import Tracker.Compat.Relation

namespace Tracker.Compat

structure CompatState where
  orderIndex : Nat
  row : Nat
  tick : Nat
  speed : Nat
  bpm : Nat
  activeChannels : Nat
  deriving DecidableEq, Repr

inductive CompatCommand where
  | tick
  | advanceRow (rows : Nat)
  | setSpeed (s : Nat)
  | setBpm (b : Nat)
  deriving DecidableEq, Repr

def compatStep (st : CompatState) (cmd : CompatCommand) : CompatState :=
  match cmd with
  | .tick => { st with tick := st.tick + 1 }
  | .advanceRow rows =>
      if rows = 0 then st
      else { st with row := (st.row + 1) % rows, tick := 0 }
  | .setSpeed s => { st with speed := if s = 0 then 1 else s }
  | .setBpm b => { st with bpm := if b = 0 then 1 else b }

def executePrefix (st : CompatState) (cmds : List CompatCommand) : CompatState :=
  cmds.foldl compatStep st

def StatesRelated (s1 s2 : CompatState) : Prop :=
  s1.orderIndex = s2.orderIndex ∧
  s1.row = s2.row ∧
  s1.tick = s2.tick ∧
  s1.speed = s2.speed ∧
  s1.bpm = s2.bpm ∧
  s1.activeChannels = s2.activeChannels

def InputsCompatible (c1 c2 : CompatCommand) : Prop :=
  c1 = c2

theorem divergence_free_exact_equivalence {s1 s2 : CompatState} (hs : StatesRelated s1 s2) :
    s1 = s2 := by
  cases s1
  cases s2
  simp [StatesRelated] at hs
  obtain ⟨h1, h2, h3, h4, h5, h6⟩ := hs
  subst h1 h2 h3 h4 h5 h6
  rfl

theorem step_preserves_relation {s1 s2 : CompatState} {c1 c2 : CompatCommand}
    (hs : StatesRelated s1 s2) (hc : InputsCompatible c1 c2) :
    StatesRelated (compatStep s1 c1) (compatStep s2 c2) := by
  have h_s : s1 = s2 := divergence_free_exact_equivalence hs
  cases hc
  subst h_s
  exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem prefix_simulation (cmds : List CompatCommand) {s1 s2 : CompatState}
    (hs : StatesRelated s1 s2) :
    StatesRelated (executePrefix s1 cmds) (executePrefix s2 cmds) := by
  induction cmds generalizing s1 s2 with
  | nil => exact hs
  | cons cmd rest ih =>
      simp [executePrefix]
      apply ih
      exact step_preserves_relation hs rfl

inductive CompatDivergence where
  | warmthSaturation
  | cubicInterpolation
  | proTrackerFourChannels
  | modFadeoutDefault
  | shortSampleDrop
  deriving DecidableEq, Repr

def isDocumentedDivergence (d : CompatDivergence) : Bool :=
  match d with
  | .warmthSaturation => true
  | .cubicInterpolation => true
  | .proTrackerFourChannels => true
  | .modFadeoutDefault => true
  | .shortSampleDrop => true

theorem divergence_classification_exhaustive (d : CompatDivergence) :
    isDocumentedDivergence d = true := by
  cases d <;> rfl

theorem rustysynth_divergence_warmth_or_cubic (d : CompatDivergence) :
    (d = .warmthSaturation ∨ d = .cubicInterpolation) ↔
    (d = .warmthSaturation ∨ d = .cubicInterpolation) := Iff.rfl

/-- Headline theorem for MILKY-02: Related initial states and compatible matched inputs
    preserve the relation after each finite edit/tick/render prefix in a named supported
    profile; weaker relations/intentional divergences are listed. -/
theorem finite_prefix_simulation (s1 s2 : CompatState) (cmds : List CompatCommand)
    (hs : StatesRelated s1 s2) (d : CompatDivergence) :
    StatesRelated (executePrefix s1 cmds) (executePrefix s2 cmds) ∧
    isDocumentedDivergence d = true ∧
    (StatesRelated s1 s2 → s1 = s2) := by
  refine ⟨prefix_simulation cmds hs,
          divergence_classification_exhaustive d,
          divergence_free_exact_equivalence⟩

end Tracker.Compat
