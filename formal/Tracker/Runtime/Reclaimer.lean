import Tracker.Model.Core

namespace Tracker.Runtime.Reclaimer

open Tracker.Model

/-- A heap asset managed by the background reclaimer thread. -/
structure ManagedItem where
  id : Nat
  externalHolders : Nat
  deriving DecidableEq, Repr

/-- Reclaimer worker state tracking managed assets and successfully reclaimed identifiers. -/
structure ReclaimerState where
  managed : List ManagedItem := []
  reclaimed : List Nat := []
  deriving DecidableEq, Repr

/-- Discrete worker reclamation step: retains items with external holders and reclaims zero-holder items. -/
def reclaimerStep (state : ReclaimerState) : ReclaimerState :=
  let stillHeld := state.managed.filter (fun item => item.externalHolders > 0)
  let newlyReclaimed := state.managed.filter (fun item => item.externalHolders == 0)
  { state with
    managed := stillHeld,
    reclaimed := state.reclaimed ++ newlyReclaimed.map (·.id) }

/-! ### Theorems for RT-04 -/

/-- An asset with active external holders is preserved across the worker step. -/
theorem held_item_preserved (state : ReclaimerState) (target : ManagedItem)
    (h_in : target ∈ state.managed) (h_pos : 0 < target.externalHolders) :
    target ∈ (reclaimerStep state).managed := by
  dsimp [reclaimerStep]
  rw [List.mem_filter]
  simp [h_in, h_pos]

/-- An asset whose external holders have dropped to zero is added to the reclaimed list. -/
theorem unheld_item_reclaimed (state : ReclaimerState) (target : ManagedItem)
    (h_in : target ∈ state.managed) (h_zero : target.externalHolders = 0) :
    target.id ∈ (reclaimerStep state).reclaimed := by
  dsimp [reclaimerStep]
  apply List.mem_append_right
  apply List.mem_map_of_mem
  rw [List.mem_filter]
  simp [h_in, h_zero]

/-- An asset whose external holders have dropped to zero is removed from managed assets. -/
theorem unheld_item_removed_from_managed (state : ReclaimerState) (target : ManagedItem)
    (h_zero : target.externalHolders = 0) :
    target ∉ (reclaimerStep state).managed := by
  dsimp [reclaimerStep]
  rw [List.mem_filter]
  simp [h_zero]

/-- Headline theorem for RT-04: given eventual release of external owners (externalHolders = 0), a fair worker step reclaims the asset and removes it from managed memory. -/
theorem eventual_release (state : ReclaimerState) (target : ManagedItem)
    (h_in : target ∈ state.managed) (h_zero : target.externalHolders = 0) :
    target.id ∈ (reclaimerStep state).reclaimed ∧
    target ∉ (reclaimerStep state).managed := by
  exact ⟨unheld_item_reclaimed state target h_in h_zero,
         unheld_item_removed_from_managed state target h_zero⟩

end Tracker.Runtime.Reclaimer
