import Tracker.Proofs.Core
import Tracker.Compat.Observation

namespace Tracker.Model

set_option maxRecDepth 100000

theorem initial_xm_nonempty : ∃ m, InitialProfile .xmFT2 m := by
  refine ⟨populatedWitness, populated_playable _ (by decide), ?_⟩
  simp only [SharedText]
  decide

theorem initial_mod_nonempty : ∃ m, InitialProfile .modProTracker m := by
  refine ⟨{ populatedWitness with linear := false, isMod := true }, ?_, ?_⟩
  · exact ⟨by change StorageValid populatedWitness; exact populated_storage_valid, by decide, by decide⟩
  simp only [SharedText]
  decide

theorem initial_rusty_nonempty : ∃ m, InitialProfile .rustySynth m := by
  refine ⟨populatedWitness, populated_playable _ (by decide), ?_⟩
  simp only [SharedText]
  decide

theorem initial_malformed_empty : ¬ ∃ m, InitialProfile .malformed m := by
  rintro ⟨m, hm⟩
  exact malformed_has_no_playable m hm.1

end Tracker.Model
