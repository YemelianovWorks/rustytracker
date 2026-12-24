import Tracker.Model.Core

namespace Tracker.Runtime.Retirement

open Tracker.Model

/-- Enumeration of tracker playback runtime commands. -/
inductive AudioCmd where
  | play
  | pause
  | stop
  | updateModule (id : Nat)
  deriving DecidableEq, Repr

/-- Command buffer holding a single pending deferred command alongside the FIFO queue. -/
structure CommandBuffer where
  pending : Option AudioCmd := none
  queue : List AudioCmd := []
  capacity : Nat := 256
  deriving DecidableEq, Repr

/-- Retrieves the next command to execute, strictly prioritizing the deferred pending slot. -/
def nextCommand (buf : CommandBuffer) : Option (AudioCmd × CommandBuffer) :=
  match buf.pending with
  | some cmd => some (cmd, { buf with pending := none })
  | none => match buf.queue with
    | [] => none
    | cmd :: rest => some (cmd, { buf with queue := rest })

/-- Complete ordered command stream represented by the buffer state. -/
def bufferStream (buf : CommandBuffer) : List AudioCmd :=
  buf.pending.toList ++ buf.queue

/-! ### Theorems for RT-03 -/

/-- When pending contains a deferred command, it is chosen first. -/
theorem pending_takes_precedence (cmd : AudioCmd) (q : List AudioCmd) (cap : Nat) :
    let buf : CommandBuffer := { pending := some cmd, queue := q, capacity := cap }
    (nextCommand buf).map Prod.fst = some cmd := rfl

/-- When pending is cleared, the queue head is consumed next in FIFO order. -/
theorem queue_head_fifo (head : AudioCmd) (tail : List AudioCmd) (cap : Nat) :
    let buf : CommandBuffer := { pending := none, queue := head :: tail, capacity := cap }
    (nextCommand buf).map Prod.fst = some head := rfl

/-- Next command step strictly reflects the head of the combined bufferStream. -/
theorem next_command_stream_head (buf : CommandBuffer) (cmd : AudioCmd) (buf' : CommandBuffer)
    (h_next : nextCommand buf = some (cmd, buf')) :
    bufferStream buf = cmd :: bufferStream buf' := by
  unfold nextCommand at h_next
  cases h_p : buf.pending with
  | some p =>
    simp [h_p] at h_next
    rcases h_next with ⟨rfl, rfl⟩
    simp [bufferStream, h_p]
  | none =>
    simp [h_p] at h_next
    cases h_q : buf.queue with
    | nil =>
      simp [h_q] at h_next
    | cons qhead qtail =>
      simp [h_q] at h_next
      rcases h_next with ⟨rfl, rfl⟩
      simp [bufferStream, h_p, h_q]

/-- Deferring an incoming command preserves the entire queue without alterations. -/
theorem deferral_preserves_queue (buf : CommandBuffer) (cmd : AudioCmd) :
    ({ buf with pending := some cmd }).queue = buf.queue := rfl

/-- Headline theorem for RT-03: pending deferral takes precedence and preserves the strict FIFO ordering of remaining commands. -/
theorem deferral_preserves_order (cmd : AudioCmd) (q : List AudioCmd) (cap : Nat) :
    let buf : CommandBuffer := { pending := some cmd, queue := q, capacity := cap }
    (nextCommand buf).map Prod.fst = some cmd ∧
    ({ buf with pending := some cmd }).queue = q ∧
    bufferStream buf = cmd :: q := by
  refine ⟨rfl, rfl, rfl⟩

end Tracker.Runtime.Retirement
