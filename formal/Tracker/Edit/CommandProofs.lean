import Tracker.Edit.Commands
import Tracker.Edit.SampleProofs
import Tracker.Proofs.Core

namespace Tracker.Edit
open Tracker.Model

/-- Inverting an EditCommand twice yields the original command. -/
theorem invert_involutive (cmd : EditCommand) : cmd.invert.invert = cmd := by
  cases cmd <;> rfl

theorem set_note_undo_invert (p ch r old new : Nat) (m : Module) :
    (EditCommand.setNote p ch r old new).applyUndo m =
    (EditCommand.setNote p ch r old new).invert.applyRedo m := rfl

theorem set_instrument_undo_invert (p ch r old new : Nat) (m : Module) :
    (EditCommand.setInstrument p ch r old new).applyUndo m =
    (EditCommand.setInstrument p ch r old new).invert.applyRedo m := rfl

theorem set_effect_undo_invert (p ch r slot : Nat) (old new : Nat × Nat) (m : Module) :
    (EditCommand.setEffect p ch r slot old new).applyUndo m =
    (EditCommand.setEffect p ch r slot old new).invert.applyRedo m := rfl

theorem clear_cell_undo_invert (p ch r : Nat) (old new : Cell) (m : Module) :
    (EditCommand.clearCell p ch r old new).applyUndo m =
    (EditCommand.clearCell p ch r old new).invert.applyRedo m := rfl

theorem set_order_undo_invert (idx old new : Nat) (m : Module) :
    (EditCommand.setOrder idx old new).applyUndo m =
    (EditCommand.setOrder idx old new).invert.applyRedo m := rfl

theorem move_order_undo_invert (fromIdx toIdx : Nat) (m : Module) :
    (EditCommand.moveOrder fromIdx toIdx).applyUndo m =
    (EditCommand.moveOrder fromIdx toIdx).invert.applyRedo m := rfl

theorem replace_module_undo_invert (old new : Module) (m : Module) :
    (EditCommand.replaceModule old new).applyUndo m =
    (EditCommand.replaceModule old new).invert.applyRedo m := rfl

theorem edit_instrument_and_sample_undo_invert (insIdx : Nat) (sampleIdx : Option Nat)
    (oldIns newIns : Instrument) (oldSample newSample : Option Sample) (m : Module) :
    (EditCommand.editInstrumentAndSample insIdx sampleIdx oldIns newIns oldSample newSample).applyUndo m =
    (EditCommand.editInstrumentAndSample insIdx sampleIdx oldIns newIns oldSample newSample).invert.applyRedo m := rfl

/-- Pushing a command respects the configured history capacity limit. -/
theorem history_push_limit (h : CommandHistory) (cmd : EditCommand) :
    (h.push cmd).undoStack.length ≤ h.limit := by
  simp [CommandHistory.push, List.length_take]
  omega

/-- Pushing a new command invalidates redo branches. -/
theorem history_push_clears_redo (h : CommandHistory) (cmd : EditCommand) :
    (h.push cmd).redoStack = [] := rfl

/-- Pushing to a non-empty history capacity enables undo. -/
theorem history_push_can_undo (h : CommandHistory) (cmd : EditCommand) (hl : h.limit > 0) :
    (h.push cmd).canUndo = true := by
  cases hlimit : h.limit with
  | zero => omega
  | succ n =>
    simp [CommandHistory.push, CommandHistory.canUndo, hlimit, List.take_succ_cons]

/-- Calling undo on empty history fails with empty error. -/
theorem history_empty_undo (h : CommandHistory) (m : Module) (hu : h.undoStack = []) :
    h.undo m = .error "empty" := by
  simp [CommandHistory.undo, hu]
  rfl

/-- Calling redo on empty history fails with empty error. -/
theorem history_empty_redo (h : CommandHistory) (m : Module) (hr : h.redoStack = []) :
    h.redo m = .error "empty" := by
  simp [CommandHistory.redo, hr]
  rfl

/-- Single-step undo moves head command to redo stack and yields undone module. -/
theorem history_undo_step (h : CommandHistory) (cmd : EditCommand) (rest : List EditCommand)
    (m m' : Module) (hu : h.undoStack = cmd :: rest) (happly : cmd.applyUndo m = .ok m') :
    h.undo m = .ok ({ h with undoStack := rest, redoStack := (cmd :: h.redoStack).take h.limit }, m') := by
  simp [CommandHistory.undo, hu, happly, bind, Except.bind, pure, Except.pure]

/-- Single-step redo moves head command to undo stack and yields redone module. -/
theorem history_redo_step (h : CommandHistory) (cmd : EditCommand) (rest : List EditCommand)
    (m m' : Module) (hr : h.redoStack = cmd :: rest) (happly : cmd.applyRedo m = .ok m') :
    h.redo m = .ok ({ h with undoStack := (cmd :: h.undoStack).take h.limit, redoStack := rest }, m') := by
  simp [CommandHistory.redo, hr, happly, bind, Except.bind, pure, Except.pure]

/-- Undo followed by redo roundtrips on a single isolated history entry. -/
theorem history_undo_redo_roundtrip (h : CommandHistory) (cmd : EditCommand)
    (m m' : Module) (hu : h.undoStack = [cmd]) (hr : h.redoStack = [])
    (hundo : cmd.applyUndo m = .ok m') (hredo : cmd.applyRedo m' = .ok m)
    (hl : h.limit ≥ 1) :
    ∃ h', h.undo m = .ok (h', m') ∧
          h'.redo m' = .ok ({ h with undoStack := [cmd], redoStack := [] }, m) := by
  have htake : ([cmd] : List EditCommand).take h.limit = [cmd] :=
    List.take_of_length_le (by simp [hl])
  have step1 : h.undo m = .ok ({ h with undoStack := [], redoStack := [cmd] }, m') := by
    have hu' := history_undo_step h cmd [] m m' hu hundo
    rw [hr, htake] at hu'
    exact hu'
  refine ⟨{ h with undoStack := [], redoStack := [cmd] }, step1, ?_⟩
  have step2 := history_redo_step { h with undoStack := [], redoStack := [cmd] } cmd [] m' m rfl hredo
  rw [htake] at step2
  exact step2

/-- An empty module has only instrument 0 cells. -/
theorem empty_module_inbounds_cell_instruments (c : Nat) :
    InBoundsCellInstruments (emptyModule c) := by
  intro p hp
  simp only [emptyModule, List.mem_singleton] at hp
  subst hp
  intro cell hcell
  have heq : cell = {} := List.eq_of_mem_replicate hcell
  subst heq
  left
  rfl

/-- An empty module's initial 128 instruments occupy valid sample indices. -/
theorem empty_module_inbounds_sample_slots (c : Nat) :
    InBoundsSampleSlots (emptyModule c) := by
  intro inst hinst
  simp only [emptyModule, List.mem_map, List.mem_range] at hinst
  rcases hinst with ⟨idx, hidx, rfl⟩
  intro opt hopt s hs
  simp only [emptyInstrument, List.mem_map, List.mem_range] at hopt
  rcases hopt with ⟨slot, hslot, hseq⟩
  have hsval : opt = some (idx * 16 + slot) := by rw [← hseq]
  rw [hsval] at hs
  injection hs with hs'
  subst hs'
  simp only [emptyModule, List.length_map, List.length_range]
  omega

/-- An empty module's note map points to valid initial samples. -/
theorem empty_module_inbounds_note_map (c : Nat) :
    InBoundsNoteMap (emptyModule c) := by
  intro inst hinst
  simp only [emptyModule, List.mem_map, List.mem_range] at hinst
  rcases hinst with ⟨idx, hidx, rfl⟩
  intro opt hopt s hs
  simp only [emptyInstrument] at hopt
  have heq : opt = some (idx * 16) := List.eq_of_mem_replicate hopt
  rw [heq] at hs
  injection hs with hs'
  subst hs'
  simp only [emptyModule, List.length_map, List.length_range]
  omega

/-- An empty module's initial order [0] references pattern 0. -/
theorem empty_module_inbounds_orders (c : Nat) :
    InBoundsOrders (emptyModule c) := by
  have hs := empty_shape c
  rcases hs with ⟨_, hp, _, _, ho, _⟩
  unfold InBoundsOrders
  refine ⟨by rw [ho]; decide, by rw [hp]; decide, ?_⟩
  intro idx hidx
  rw [ho] at hidx
  simp only [List.mem_singleton] at hidx
  subst hidx
  rw [hp]
  decide

/-- An empty module's pattern dimensions are valid for c ≤ 32. -/
theorem empty_module_pattern_dimensions (c : Nat) (h : c ≤ 32) :
    ValidPatternDimensions (emptyModule c) := by
  intro p hp
  simp only [emptyModule, List.mem_singleton] at hp
  subst hp
  refine ⟨by decide, h, ?_⟩
  change (List.replicate 2048 ({} : Cell)).length = 64 * 32
  rw [List.length_replicate]

/-- The canonical empty module satisfies the full ModuleStorageInvariant. -/
theorem empty_module_storage_invariant (c : Nat) (h1 : 1 ≤ c) (h32 : c ≤ 32) :
    ModuleStorageInvariant (emptyModule c) := by
  refine ⟨h1, h32, ?_, ?_, ?_, ?_, ?_⟩
  · exact empty_module_inbounds_cell_instruments c
  · exact empty_module_inbounds_sample_slots c
  · exact empty_module_inbounds_note_map c
  · exact empty_module_inbounds_orders c
  · exact empty_module_pattern_dimensions c h32

/-- Membership in updated list is either the replaced element or from the original list. -/
theorem mem_or_eq_of_mem_set {α : Type} (l : List α) (i : Nat) (a b : α) (h : a ∈ l.set i b) :
    a = b ∨ a ∈ l := by
  induction l generalizing i with
  | nil => cases h
  | cons x xs ih =>
    cases i with
    | zero =>
      cases h with
      | head _ => left; rfl
      | tail _ hmem => right; exact List.Mem.tail _ hmem
    | succ n =>
      cases h with
      | head _ => right; exact List.Mem.head _
      | tail _ hmem =>
        cases ih n hmem with
        | inl h1 => left; exact h1
        | inr h2 => right; exact List.Mem.tail _ h2

/-- Setting an order within existing pattern bounds preserves InBoundsOrders. -/
theorem set_order_preserves_orders (m : Module) (index target : Nat) (m' : Module) (ret : Nat)
    (ho : InBoundsOrders m) (ht : target < m.patterns.length)
    (hs : Tracker.Edit.setOrder m index target = .ok (m', ret)) :
    InBoundsOrders m' := by
  unfold Tracker.Edit.setOrder at hs
  split at hs
  · contradiction
  · cases hs
    rcases ho with ⟨hlen, hplen, hbound⟩
    refine ⟨by simp [hlen], hplen, ?_⟩
    intro idx hidx
    cases mem_or_eq_of_mem_set m.orders index idx target hidx with
    | inl heq => subst heq; exact ht
    | inr hmem => exact hbound idx hmem

/-- Setting sample loop preserves instruments. -/
theorem set_sample_loop_preserves_instruments (m : Module) (index : Nat)
    (kind : LoopKind) (start len : Nat) (m' : Module) (ret : Nat)
    (hs : editSampleLoop m index kind start len = .ok (m', ret)) :
    m'.instruments = m.instruments := by
  unfold editSampleLoop at hs
  cases heq : m.samples[index]? with
  | none => simp [heq] at hs
  | some s =>
    simp only [heq] at hs
    revert hs
    cases setSampleLoop s kind start len with
    | error _ => intro hs; contradiction
    | ok updated => intro hs; cases hs; rfl

/-- Setting sample loop preserves patterns. -/
theorem set_sample_loop_preserves_patterns (m : Module) (index : Nat)
    (kind : LoopKind) (start len : Nat) (m' : Module) (ret : Nat)
    (hs : editSampleLoop m index kind start len = .ok (m', ret)) :
    m'.patterns = m.patterns := by
  unfold editSampleLoop at hs
  cases heq : m.samples[index]? with
  | none => simp [heq] at hs
  | some s =>
    simp only [heq] at hs
    revert hs
    cases setSampleLoop s kind start len with
    | error _ => intro hs; contradiction
    | ok updated => intro hs; cases hs; rfl

/-- Setting sample loop preserves orders. -/
theorem set_sample_loop_preserves_orders (m : Module) (index : Nat)
    (kind : LoopKind) (start len : Nat) (m' : Module) (ret : Nat)
    (hs : editSampleLoop m index kind start len = .ok (m', ret)) :
    m'.orders = m.orders := by
  unfold editSampleLoop at hs
  cases heq : m.samples[index]? with
  | none => simp [heq] at hs
  | some s =>
    simp only [heq] at hs
    revert hs
    cases setSampleLoop s kind start len with
    | error _ => intro hs; contradiction
    | ok updated => intro hs; cases hs; rfl

/-- Setting sample loop preserves sample count. -/
theorem set_sample_loop_preserves_samples_length (m : Module) (index : Nat)
    (kind : LoopKind) (start len : Nat) (m' : Module) (ret : Nat)
    (hs : editSampleLoop m index kind start len = .ok (m', ret)) :
    m'.samples.length = m.samples.length := by
  unfold editSampleLoop at hs
  cases heq : m.samples[index]? with
  | none => simp [heq] at hs
  | some s =>
    simp only [heq] at hs
    revert hs
    cases setSampleLoop s kind start len with
    | error _ => intro hs; contradiction
    | ok updated => intro hs; cases hs; simp

/-- Setting sample loop preserves active channels. -/
theorem set_sample_loop_preserves_active (m : Module) (index : Nat)
    (kind : LoopKind) (start len : Nat) (m' : Module) (ret : Nat)
    (hs : editSampleLoop m index kind start len = .ok (m', ret)) :
    m'.active = m.active := by
  unfold editSampleLoop at hs
  cases heq : m.samples[index]? with
  | none => simp [heq] at hs
  | some s =>
    simp only [heq] at hs
    revert hs
    cases setSampleLoop s kind start len with
    | error _ => intro hs; contradiction
    | ok updated => intro hs; cases hs; rfl

/-- Setting sample loop preserves ModuleStorageInvariant. -/
theorem set_sample_loop_preserves_storage_invariant (m : Module) (index : Nat)
    (kind : LoopKind) (start len : Nat) (m' : Module) (ret : Nat)
    (hi : ModuleStorageInvariant m)
    (hs : editSampleLoop m index kind start len = .ok (m', ret)) :
    ModuleStorageInvariant m' := by
  rcases hi with ⟨h1, h32, hinst, hslots, hmap, horders, hpats⟩
  have ha := set_sample_loop_preserves_active m index kind start len m' ret hs
  have hi_eq := set_sample_loop_preserves_instruments m index kind start len m' ret hs
  have hp_eq := set_sample_loop_preserves_patterns m index kind start len m' ret hs
  have ho_eq := set_sample_loop_preserves_orders m index kind start len m' ret hs
  have hsl := set_sample_loop_preserves_samples_length m index kind start len m' ret hs
  refine ⟨by rw [ha]; exact h1, by rw [ha]; exact h32, ?_, ?_, ?_, ?_, ?_⟩
  · intro p hp c hc
    rw [hp_eq] at hp
    rw [hi_eq]
    exact hinst p hp c hc
  · intro i hi opt hopt s hs'
    rw [hi_eq] at hi
    have hprev := hslots i hi opt hopt s hs'
    rw [hsl]
    exact hprev
  · intro i hi opt hopt s hs'
    rw [hi_eq] at hi
    have hprev := hmap i hi opt hopt s hs'
    rw [hsl]
    exact hprev
  · unfold InBoundsOrders at *
    rw [ho_eq, hp_eq]
    exact horders
  · unfold ValidPatternDimensions at *
    rw [hp_eq, ha]
    exact hpats

/-- Reversing a sample preserves instruments. -/
theorem reverse_sample_preserves_instruments (m : Module) (index : Nat)
    (m' : Module) (ret : Nat) (hs : editSampleReverse m index = .ok (m', ret)) :
    m'.instruments = m.instruments := by
  unfold editSampleReverse at hs
  cases heq : m.samples[index]? with
  | none => simp [heq] at hs
  | some s =>
    simp only [heq] at hs
    cases hs
    rfl

/-- Reversing a sample preserves patterns. -/
theorem reverse_sample_preserves_patterns (m : Module) (index : Nat)
    (m' : Module) (ret : Nat) (hs : editSampleReverse m index = .ok (m', ret)) :
    m'.patterns = m.patterns := by
  unfold editSampleReverse at hs
  cases heq : m.samples[index]? with
  | none => simp [heq] at hs
  | some s =>
    simp only [heq] at hs
    cases hs
    rfl

/-- Reversing a sample preserves orders. -/
theorem reverse_sample_preserves_orders (m : Module) (index : Nat)
    (m' : Module) (ret : Nat) (hs : editSampleReverse m index = .ok (m', ret)) :
    m'.orders = m.orders := by
  unfold editSampleReverse at hs
  cases heq : m.samples[index]? with
  | none => simp [heq] at hs
  | some s =>
    simp only [heq] at hs
    cases hs
    rfl

/-- Reversing a sample preserves sample count. -/
theorem reverse_sample_preserves_samples_length (m : Module) (index : Nat)
    (m' : Module) (ret : Nat) (hs : editSampleReverse m index = .ok (m', ret)) :
    m'.samples.length = m.samples.length := by
  unfold editSampleReverse at hs
  cases heq : m.samples[index]? with
  | none => simp [heq] at hs
  | some s =>
    simp only [heq] at hs
    cases hs
    simp

/-- Reversing a sample preserves active channels. -/
theorem reverse_sample_preserves_active (m : Module) (index : Nat)
    (m' : Module) (ret : Nat) (hs : editSampleReverse m index = .ok (m', ret)) :
    m'.active = m.active := by
  unfold editSampleReverse at hs
  cases heq : m.samples[index]? with
  | none => simp [heq] at hs
  | some s =>
    simp only [heq] at hs
    cases hs
    rfl

/-- Reversing a sample preserves ModuleStorageInvariant. -/
theorem reverse_sample_preserves_storage_invariant (m : Module) (index : Nat)
    (m' : Module) (ret : Nat) (hi : ModuleStorageInvariant m)
    (hs : editSampleReverse m index = .ok (m', ret)) :
    ModuleStorageInvariant m' := by
  rcases hi with ⟨h1, h32, hinst, hslots, hmap, horders, hpats⟩
  have ha := reverse_sample_preserves_active m index m' ret hs
  have hi_eq := reverse_sample_preserves_instruments m index m' ret hs
  have hp_eq := reverse_sample_preserves_patterns m index m' ret hs
  have ho_eq := reverse_sample_preserves_orders m index m' ret hs
  have hsl := reverse_sample_preserves_samples_length m index m' ret hs
  refine ⟨by rw [ha]; exact h1, by rw [ha]; exact h32, ?_, ?_, ?_, ?_, ?_⟩
  · intro p hp c hc
    rw [hp_eq] at hp
    rw [hi_eq]
    exact hinst p hp c hc
  · intro i hi opt hopt s hs'
    rw [hi_eq] at hi
    have hprev := hslots i hi opt hopt s hs'
    rw [hsl]
    exact hprev
  · intro i hi opt hopt s hs'
    rw [hi_eq] at hi
    have hprev := hmap i hi opt hopt s hs'
    rw [hsl]
    exact hprev
  · unfold InBoundsOrders at *
    rw [ho_eq, hp_eq]
    exact horders
  · unfold ValidPatternDimensions at *
    rw [hp_eq, ha]
    exact hpats

/-- Cropping a sample preserves instruments. -/
theorem crop_sample_preserves_instruments (m : Module) (index start finish : Nat)
    (m' : Module) (ret : Nat) (hs : editSampleCrop m index start finish = .ok (m', ret)) :
    m'.instruments = m.instruments := by
  unfold editSampleCrop at hs
  cases heq : m.samples[index]? with
  | none => simp [heq] at hs
  | some s =>
    simp only [heq] at hs
    revert hs
    cases cropSample s start finish with
    | error _ => intro hs; contradiction
    | ok updated => intro hs; cases hs; rfl

/-- Cropping a sample preserves patterns. -/
theorem crop_sample_preserves_patterns (m : Module) (index start finish : Nat)
    (m' : Module) (ret : Nat) (hs : editSampleCrop m index start finish = .ok (m', ret)) :
    m'.patterns = m.patterns := by
  unfold editSampleCrop at hs
  cases heq : m.samples[index]? with
  | none => simp [heq] at hs
  | some s =>
    simp only [heq] at hs
    revert hs
    cases cropSample s start finish with
    | error _ => intro hs; contradiction
    | ok updated => intro hs; cases hs; rfl

/-- Cropping a sample preserves orders. -/
theorem crop_sample_preserves_orders (m : Module) (index start finish : Nat)
    (m' : Module) (ret : Nat) (hs : editSampleCrop m index start finish = .ok (m', ret)) :
    m'.orders = m.orders := by
  unfold editSampleCrop at hs
  cases heq : m.samples[index]? with
  | none => simp [heq] at hs
  | some s =>
    simp only [heq] at hs
    revert hs
    cases cropSample s start finish with
    | error _ => intro hs; contradiction
    | ok updated => intro hs; cases hs; rfl

/-- Cropping a sample preserves sample count. -/
theorem crop_sample_preserves_samples_length (m : Module) (index start finish : Nat)
    (m' : Module) (ret : Nat) (hs : editSampleCrop m index start finish = .ok (m', ret)) :
    m'.samples.length = m.samples.length := by
  unfold editSampleCrop at hs
  cases heq : m.samples[index]? with
  | none => simp [heq] at hs
  | some s =>
    simp only [heq] at hs
    revert hs
    cases cropSample s start finish with
    | error _ => intro hs; contradiction
    | ok updated => intro hs; cases hs; simp

/-- Cropping a sample preserves active channels. -/
theorem crop_sample_preserves_active (m : Module) (index start finish : Nat)
    (m' : Module) (ret : Nat) (hs : editSampleCrop m index start finish = .ok (m', ret)) :
    m'.active = m.active := by
  unfold editSampleCrop at hs
  cases heq : m.samples[index]? with
  | none => simp [heq] at hs
  | some s =>
    simp only [heq] at hs
    revert hs
    cases cropSample s start finish with
    | error _ => intro hs; contradiction
    | ok updated => intro hs; cases hs; rfl

/-- Cropping a sample preserves ModuleStorageInvariant. -/
theorem crop_sample_preserves_storage_invariant (m : Module) (index start finish : Nat)
    (m' : Module) (ret : Nat) (hi : ModuleStorageInvariant m)
    (hs : editSampleCrop m index start finish = .ok (m', ret)) :
    ModuleStorageInvariant m' := by
  rcases hi with ⟨h1, h32, hinst, hslots, hmap, horders, hpats⟩
  have ha := crop_sample_preserves_active m index start finish m' ret hs
  have hi_eq := crop_sample_preserves_instruments m index start finish m' ret hs
  have hp_eq := crop_sample_preserves_patterns m index start finish m' ret hs
  have ho_eq := crop_sample_preserves_orders m index start finish m' ret hs
  have hsl := crop_sample_preserves_samples_length m index start finish m' ret hs
  refine ⟨by rw [ha]; exact h1, by rw [ha]; exact h32, ?_, ?_, ?_, ?_, ?_⟩
  · intro p hp c hc
    rw [hp_eq] at hp
    rw [hi_eq]
    exact hinst p hp c hc
  · intro i hi opt hopt s hs'
    rw [hi_eq] at hi
    have hprev := hslots i hi opt hopt s hs'
    rw [hsl]
    exact hprev
  · intro i hi opt hopt s hs'
    rw [hi_eq] at hi
    have hprev := hmap i hi opt hopt s hs'
    rw [hsl]
    exact hprev
  · unfold InBoundsOrders at *
    rw [ho_eq, hp_eq]
    exact horders
  · unfold ValidPatternDimensions at *
    rw [hp_eq, ha]
    exact hpats

end Tracker.Edit
