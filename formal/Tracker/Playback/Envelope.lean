import Tracker.Model.Core

/-!
# PLAY-06: Envelope Step Validity and Value Bounds

Formal model and verification of tracker volume and panning envelope processing:
- Index and point ordering invariants preserved under advancing.
- Key-on / sustain holding and loop recycling.
- Linear interpolation output bounds strictly preserved within declared domain.

Corresponds to `crates/rustytracker-play/src/envelope.rs`.
-/

namespace Tracker.Playback.Envelope

open Tracker.Model

/-- Runtime state of a playback envelope tracker. -/
structure PlaybackEnvelopeState where
  a : Nat := 0
  b : Nat := 1
  step : Nat := 0
  deriving DecidableEq, Repr

/-- Create an initial quiescent envelope state. -/
def PlaybackEnvelopeState.init : PlaybackEnvelopeState :=
  { a := 0, b := 1, step := 0 }

/-- Valid envelope structural specification. -/
structure ValidEnvelope (env : Envelope) (maxVal : Nat) : Prop where
  points_len : 2 ≤ env.points.length
  loop_bounds : env.loopStart < env.loopEnd ∧ env.loopEnd < env.points.length
  val_bounds : ∀ p ∈ env.points, p.2 ≤ maxVal

/-- Check whether the envelope is currently holding at a valid sustain point. -/
def isSustainActive (env : Envelope) (st : PlaybackEnvelopeState) : Bool :=
  (env.flags &&& 2 != 0) && st.a == env.sustain &&
  match env.points[st.a]? with
  | some p => st.step == p.1
  | none => false

/-- Discrete envelope transition cases for formal reasoning. -/
inductive EnvelopeTransition where
  | hold (step' : Nat)
  | loop (step' : Nat)
  | next (step' : Nat)
  deriving DecidableEq, Repr

/-- Compute the next envelope transition action based on flags, sustain, and loop points. -/
def computeTransition (env : Envelope) (keyon : Bool) (st : PlaybackEnvelopeState) : EnvelopeTransition :=
  if env.points.isEmpty || (env.flags &&& 1 == 0) then .hold st.step
  else if isSustainActive env st && keyon then .hold st.step
  else
    match env.points[st.b]? with
    | none => .hold st.step
    | some pb =>
      let step' := if st.step ≠ pb.1 then st.step + 1 else st.step
      if step' == pb.1 then
        let isLoop := (env.flags &&& 4 != 0)
        let breakLoop := (!keyon) && (env.flags &&& 2 != 0) && env.sustain == env.loopEnd
        if isLoop && (!breakLoop) && st.b == env.loopEnd then
          .loop step'
        else if st.b + 1 < env.points.length then
          .next step'
        else
          .hold step'
      else
        .hold step'

/-- Apply an envelope transition action to produce the next state. -/
def applyTransition (env : Envelope) (st : PlaybackEnvelopeState) : EnvelopeTransition → PlaybackEnvelopeState
  | .hold step' => { st with step := step' }
  | .loop step' =>
    let newStep := match env.points[env.loopStart]? with | some pa => pa.1 | none => step'
    { a := env.loopStart, b := env.loopStart + 1, step := newStep }
  | .next step' => { a := st.a + 1, b := st.b + 1, step := step' }

/-- Advance envelope by one tick matching production advance logic. -/
def advanceEnvelope (env : Envelope) (keyon : Bool) (st : PlaybackEnvelopeState) : PlaybackEnvelopeState :=
  applyTransition env st (computeTransition env keyon st)

-- Published Theorems: PLAY-06 Transition and Invariant Proofs

theorem advance_cases (env : Envelope) (keyon : Bool) (st : PlaybackEnvelopeState) :
    (∃ step', advanceEnvelope env keyon st = { st with step := step' }) ∨
    (∃ step', advanceEnvelope env keyon st =
      { a := env.loopStart, b := env.loopStart + 1,
        step := match env.points[env.loopStart]? with | some pa => pa.1 | none => step' }) ∨
    (∃ step', advanceEnvelope env keyon st = { a := st.a + 1, b := st.b + 1, step := step' }) := by
  unfold advanceEnvelope
  generalize computeTransition env keyon st = tr
  cases tr with
  | hold step' => left; exact ⟨step', rfl⟩
  | loop step' => right; left; exact ⟨step', rfl⟩
  | next step' => right; right; exact ⟨step', rfl⟩

theorem advance_preserves_a_bound (env : Envelope) (maxVal : Nat) (h_env : ValidEnvelope env maxVal)
    (keyon : Bool) (st : PlaybackEnvelopeState)
    (_hab : st.a < st.b) (hb : st.b < env.points.length) :
    (advanceEnvelope env keyon st).a < env.points.length := by
  rcases advance_cases env keyon st with (⟨step', h⟩ | ⟨step', h⟩ | ⟨step', h⟩)
  · rw [h]; dsimp; omega
  · rw [h]; dsimp; have := h_env.loop_bounds; omega
  · rw [h]; dsimp; omega

theorem advance_preserves_b_bound (env : Envelope) (maxVal : Nat) (h_env : ValidEnvelope env maxVal)
    (keyon : Bool) (st : PlaybackEnvelopeState)
    (_hab : st.a < st.b) (hb : st.b < env.points.length) :
    (advanceEnvelope env keyon st).b < env.points.length ∨
    (advanceEnvelope env keyon st).b = env.points.length := by
  rcases advance_cases env keyon st with (⟨step', h⟩ | ⟨step', h⟩ | ⟨step', h⟩)
  · rw [h]; dsimp; exact Or.inl hb
  · rw [h]; dsimp; have := h_env.loop_bounds; exact Or.inl (by omega)
  · rw [h]; dsimp; omega

theorem advance_preserves_order (env : Envelope) (maxVal : Nat) (_h_env : ValidEnvelope env maxVal)
    (keyon : Bool) (st : PlaybackEnvelopeState)
    (hab : st.a < st.b) (_hb : st.b < env.points.length) :
    (advanceEnvelope env keyon st).a < (advanceEnvelope env keyon st).b := by
  rcases advance_cases env keyon st with (⟨step', h⟩ | ⟨step', h⟩ | ⟨step', h⟩)
  · rw [h]; dsimp; exact hab
  · rw [h]; dsimp; omega
  · rw [h]; dsimp; omega

/-- Evaluate envelope value with linear interpolation between envelope points. -/
def getEnvelopeValue (env : Envelope) (st : PlaybackEnvelopeState) (defaultVal : Nat) : Nat :=
  if env.points.isEmpty || (env.flags &&& 1 == 0) then defaultVal
  else
    let num := env.points.length
    let idxA := min st.a (num - 1)
    let idxB := min st.b (num - 1)
    if idxA = idxB then
      match env.points[idxA]? with | some pa => pa.2 | none => defaultVal
    else
      match env.points[idxA]?, env.points[idxB]? with
      | some pa, some pb =>
        if st.step ≤ pa.1 then pa.2
        else if pb.1 ≤ pa.1 then pb.2
        else
          let dx := pb.1 - pa.1
          let dist := min dx (st.step - pa.1)
          if pa.2 ≤ pb.2 then
            pa.2 + (dist * (pb.2 - pa.2)) / dx
          else
            pa.2 - (dist * (pa.2 - pb.2)) / dx
      | _, _ => defaultVal

theorem getEnvelopeValue_bound (env : Envelope) (maxVal : Nat) (h_env : ValidEnvelope env maxVal)
    (st : PlaybackEnvelopeState) (defaultVal : Nat) (h_def : defaultVal ≤ maxVal) :
    getEnvelopeValue env st defaultVal ≤ maxVal := by
  unfold getEnvelopeValue
  split
  · exact h_def
  · dsimp
    split
    · split
      · rename_i pa h_pa
        have h_mem : pa ∈ env.points := List.mem_of_getElem? h_pa
        exact h_env.val_bounds pa h_mem
      · exact h_def
    · split
      · rename_i pa pb h_pa h_pb
        have h_mem_a : pa ∈ env.points := List.mem_of_getElem? h_pa
        have h_mem_b : pb ∈ env.points := List.mem_of_getElem? h_pb
        have ha_val := h_env.val_bounds pa h_mem_a
        have hb_val := h_env.val_bounds pb h_mem_b
        split
        · exact ha_val
        · split
          · exact hb_val
          · split
            · have h_dist : min (pb.1 - pa.1) (st.step - pa.1) ≤ pb.1 - pa.1 := Nat.min_le_left _ _
              have h_mul : min (pb.1 - pa.1) (st.step - pa.1) * (pb.2 - pa.2) ≤ (pb.1 - pa.1) * (pb.2 - pa.2) :=
                Nat.mul_le_mul_right (pb.2 - pa.2) h_dist
              have h_pos : 0 < pb.1 - pa.1 := by omega
              have h_div : min (pb.1 - pa.1) (st.step - pa.1) * (pb.2 - pa.2) / (pb.1 - pa.1) ≤
                           (pb.1 - pa.1) * (pb.2 - pa.2) / (pb.1 - pa.1) := Nat.div_le_div_right h_mul
              rw [Nat.mul_div_cancel_left _ h_pos] at h_div
              omega
            · exact Nat.le_trans (Nat.sub_le _ _) ha_val
      · exact h_def

-- Headline Theorem: PLAY-06 Envelope Step and Value Validity

theorem step_valid (env : Envelope) (maxVal : Nat) (h_env : ValidEnvelope env maxVal)
    (keyon : Bool) (st : PlaybackEnvelopeState) (defaultVal : Nat)
    (hab : st.a < st.b) (hb : st.b < env.points.length) (h_def : defaultVal ≤ maxVal) :
    (advanceEnvelope env keyon st).a < (advanceEnvelope env keyon st).b ∧
    (advanceEnvelope env keyon st).a < env.points.length ∧
    ((advanceEnvelope env keyon st).b < env.points.length ∨ (advanceEnvelope env keyon st).b = env.points.length) ∧
    getEnvelopeValue env (advanceEnvelope env keyon st) defaultVal ≤ maxVal := by
  refine ⟨advance_preserves_order env maxVal h_env keyon st hab hb,
          advance_preserves_a_bound env maxVal h_env keyon st hab hb,
          advance_preserves_b_bound env maxVal h_env keyon st hab hb,
          getEnvelopeValue_bound env maxVal h_env (advanceEnvelope env keyon st) defaultVal h_def⟩

end Tracker.Playback.Envelope
