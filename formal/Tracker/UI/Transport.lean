import Tracker.Model.Core

namespace Tracker.UI.Transport

open Tracker.Model

/-- Transport playback state machine states. -/
inductive TransportState where
  | stopped
  | playing
  | paused
  deriving DecidableEq, Repr

/-- User and controller transport commands. -/
inductive TransportCmd where
  | play
  | pause
  | stop
  | load
  | reload
  deriving DecidableEq, Repr

/-- Engine transport controller state tracking active state and generation counter. -/
structure EngineTransport where
  state : TransportState := .stopped
  generation : Nat := 0
  deriving DecidableEq, Repr

/-- Transition function for playback transport and module load/reload operations. -/
def stepTransport (t : EngineTransport) (cmd : TransportCmd) : EngineTransport :=
  match cmd with
  | .play => { t with state := .playing }
  | .pause => { t with state := if t.state == .playing then .paused else t.state }
  | .stop => { t with state := .stopped }
  | .load => { state := .stopped, generation := t.generation + 1 }
  | .reload => { state := .stopped, generation := t.generation + 1 }

/-- Audio chunk admission filter: only chunks matching the current generation are accepted. -/
def isChunkAdmitted (t : EngineTransport) (chunkGen : Nat) : Bool :=
  chunkGen == t.generation

/-! ### Theorems for UI-02 -/

/-- Play command transitions state to playing without altering the generation counter. -/
theorem play_transitions_to_playing (t : EngineTransport) :
    (stepTransport t .play).state = .playing ∧
    (stepTransport t .play).generation = t.generation := by
  dsimp [stepTransport]
  exact ⟨rfl, rfl⟩

/-- Stop command resets transport state to stopped. -/
theorem stop_transitions_to_stopped (t : EngineTransport) :
    (stepTransport t .stop).state = .stopped := rfl

/-- Pause command transitions from playing to paused. -/
theorem pause_from_playing (gen : Nat) :
    (stepTransport { state := .playing, generation := gen } .pause).state = .paused := rfl

/-- Load command resets transport to stopped and increments generation counter. -/
theorem load_resets_and_increments (t : EngineTransport) :
    (stepTransport t .load).state = .stopped ∧
    (stepTransport t .load).generation = t.generation + 1 := by
  dsimp [stepTransport]
  exact ⟨rfl, rfl⟩

/-- Reload command resets transport to stopped and increments generation counter. -/
theorem reload_resets_and_increments (t : EngineTransport) :
    (stepTransport t .reload).state = .stopped ∧
    (stepTransport t .reload).generation = t.generation + 1 := by
  dsimp [stepTransport]
  exact ⟨rfl, rfl⟩

/-- Any audio output from an older generation is strictly rejected. -/
theorem obsolete_generation_rejected (t : EngineTransport) (oldGen : Nat)
    (h_old : oldGen < t.generation) :
    isChunkAdmitted t oldGen = false := by
  dsimp [isChunkAdmitted]
  have h_ne : oldGen ≠ t.generation := by omega
  have h_b : (oldGen == t.generation) = false := by
    cases h : (oldGen == t.generation)
    · rfl
    · simp only [beq_iff_eq] at h
      contradiction
  exact h_b

/-- Headline theorem for UI-02: completed load/reload resets state machine and strictly excludes obsolete generation output. -/
theorem generation_and_reset (t : EngineTransport) :
    let next := stepTransport t .reload
    next.state = .stopped ∧
    next.generation = t.generation + 1 ∧
    (∀ oldGen < next.generation, isChunkAdmitted next oldGen = false) := by
  dsimp [stepTransport]
  refine ⟨rfl, rfl, fun oldGen h_lt => ?_⟩
  exact obsolete_generation_rejected { state := .stopped, generation := t.generation + 1 } oldGen h_lt

end Tracker.UI.Transport
