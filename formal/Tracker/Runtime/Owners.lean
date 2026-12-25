import Tracker.Model.Core

namespace Tracker.Runtime.Owners

open Tracker.Model

/-- Local state of the audio callback thread tracking module ownership and retirement backpressure. -/
structure AudioCallbackState where
  currentModule : Option Nat := none
  retiredQueue : List Nat := []
  retirementCapacity : Nat := 256
  pendingUpdate : Option Nat := none
  callbackFinalDrops : Nat := 0
  deriving DecidableEq, Repr

/-- State machine step for incoming UpdateModule command inside the audio callback. -/
def processUpdateModule (state : AudioCallbackState) (newId : Nat) : AudioCallbackState :=
  match state.currentModule with
  | none =>
    { state with currentModule := some newId }
  | some oldId =>
    if state.retiredQueue.length < state.retirementCapacity then
      { state with
        currentModule := some newId,
        retiredQueue := state.retiredQueue ++ [oldId] }
    else
      { state with pendingUpdate := some newId }

/-! ### Theorems for RT-02 -/

/-- Initial audio callback state starts with strictly zero module drops. -/
theorem initial_drop_count_zero :
    (AudioCallbackState.mk none [] 256 none 0).callbackFinalDrops = 0 := rfl

/-- Module update transition strictly preserves zero callback drops under all branches. -/
theorem transition_preserves_zero_drops (state : AudioCallbackState) (newId : Nat)
    (h_drops : state.callbackFinalDrops = 0) :
    (processUpdateModule state newId).callbackFinalDrops = 0 := by
  dsimp [processUpdateModule]
  cases state.currentModule with
  | none => exact h_drops
  | some _ =>
    dsimp
    split
    · exact h_drops
    · exact h_drops

/-- Old module ownership is preserved: either delegated to the retired queue or retained in currentModule. -/
theorem transition_retains_owner (state : AudioCallbackState) (oldId newId : Nat)
    (h_curr : state.currentModule = some oldId) :
    let next := processUpdateModule state newId
    oldId ∈ next.retiredQueue ∨ next.currentModule = some oldId := by
  dsimp [processUpdateModule]
  rw [h_curr]
  dsimp
  split
  · left; simp
  · right; rfl

/-- Under retirement queue backpressure, the pending update is retained and current module is unchanged. -/
theorem backpressure_defers_update (state : AudioCallbackState) (oldId newId : Nat)
    (h_curr : state.currentModule = some oldId)
    (h_full : ¬(state.retiredQueue.length < state.retirementCapacity)) :
    let next := processUpdateModule state newId
    next.currentModule = some oldId ∧ next.pendingUpdate = some newId := by
  dsimp [processUpdateModule]
  rw [h_curr]
  dsimp
  simp [h_full]

/-- Under available retirement capacity, old module is transferred to the retired queue. -/
theorem available_capacity_retires (state : AudioCallbackState) (oldId newId : Nat)
    (h_curr : state.currentModule = some oldId)
    (h_avail : state.retiredQueue.length < state.retirementCapacity) :
    let next := processUpdateModule state newId
    next.currentModule = some newId ∧ oldId ∈ next.retiredQueue := by
  dsimp [processUpdateModule]
  rw [h_curr]
  dsimp
  simp [h_avail]

/-- Headline theorem for RT-02: the old module stays owned by the retired queue or
    the callback. The zero-drop conjunct is true by construction, because no
    transition of this model increases the counter. -/
theorem callback_has_no_final_module_drop (state : AudioCallbackState) (newId : Nat)
    (h_drops : state.callbackFinalDrops = 0) :
    (processUpdateModule state newId).callbackFinalDrops = 0 ∧
    (∀ oldId, state.currentModule = some oldId →
      let next := processUpdateModule state newId
      oldId ∈ next.retiredQueue ∨ next.currentModule = some oldId) := by
  exact ⟨transition_preserves_zero_drops state newId h_drops,
         fun oldId h_curr => transition_retains_owner state oldId newId h_curr⟩

end Tracker.Runtime.Owners
