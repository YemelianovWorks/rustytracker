import Tracker.Model.Core

namespace Tracker.Runtime.Shutdown

open Tracker.Model

/-- Discrete lifecycle phases of the audio engine and background reclaimer. -/
inductive LifecyclePhase where
  | running
  | streamDropped
  | workerDrained
  | fullyTerminated
  deriving DecidableEq, Repr

/-- Engine teardown state tracking phase and activity flags. -/
structure EngineTeardownState where
  phase : LifecyclePhase := .running
  callbackActive : Bool := true
  workerActive : Bool := true
  deriving DecidableEq, Repr

/-- First step of teardown: drop the cpal audio output stream, halting callback execution. -/
def dropStream (s : EngineTeardownState) : EngineTeardownState :=
  { s with phase := .streamDropped, callbackActive := false }

/-- Second step of teardown: reclaimer worker drains remaining channels and terminates. -/
def drainAndStopWorker (s : EngineTeardownState) (_h_dropped : s.phase = .streamDropped) : EngineTeardownState :=
  { s with phase := .workerDrained, workerActive := false }

/-- Final step of teardown: UI and engine resources are dropped. -/
def finalizeTeardown (s : EngineTeardownState) (_h_worker : s.phase = .workerDrained) : EngineTeardownState :=
  { s with phase := .fullyTerminated }

/-! ### Theorems for RT-05 -/

/-- Dropping the output stream strictly halts the audio callback. -/
theorem stream_drop_halts_callback (s : EngineTeardownState) :
    (dropStream s).callbackActive = false := rfl

/-- Reclaimer worker draining executes strictly after the callback has halted. -/
theorem worker_drain_callback_inactive (s : EngineTeardownState) :
    let s1 := dropStream s
    let s2 := drainAndStopWorker s1 rfl
    s2.callbackActive = false := rfl

/-- Across all post-stream teardown phases, the audio callback remains permanently inactive. -/
theorem teardown_sequence_callback_inactive (s : EngineTeardownState) :
    let s1 := dropStream s
    let s2 := drainAndStopWorker s1 rfl
    let s3 := finalizeTeardown s2 rfl
    s1.callbackActive = false ∧
    s2.callbackActive = false ∧
    s3.callbackActive = false := by
  refine ⟨rfl, rfl, rfl⟩

/-- `dropStream` clears the callback flag by definition and no later step can set
    it, so the stop barrier is assumed rather than proved; RT-05 stays planned. -/
theorem no_callback_after_worker_release (s : EngineTeardownState) :
    let s1 := dropStream s
    let s2 := drainAndStopWorker s1 rfl
    let s3 := finalizeTeardown s2 rfl
    s1.phase = .streamDropped ∧
    s2.phase = .workerDrained ∧
    s3.phase = .fullyTerminated ∧
    s2.callbackActive = false ∧
    s3.callbackActive = false := by
  refine ⟨rfl, rfl, rfl, rfl, rfl⟩

end Tracker.Runtime.Shutdown
