import Tracker.Edit.Model

namespace Tracker.Edit
open Tracker.Model

theorem insert_zero (index : Nat) : insertNumber index 0 = 0 := by simp [insertNumber]
theorem delete_zero (index : Nat) : deleteNumber index 0 = 0 := by simp [deleteNumber]

/-- Equal instrument records retain names, slots, note maps and all metadata. -/
theorem insert_preserves_resolution (pool : List Instrument) (fresh : Instrument)
    (index number : Nat) (hn : 0 < number) :
    (pool.insertIdx index fresh)[insertNumber index number - 1]? = pool[number - 1]? := by
  by_cases h : number > index
  · simp only [insertNumber, h, ite_true]
    rw [List.getElem?_insertIdx_of_gt (by omega)]
    congr 1
  · simp only [insertNumber, h, ite_false]
    exact List.getElem?_insertIdx_of_lt (by omega)

theorem delete_clears_removed (index : Nat) : deleteNumber index (index + 1) = 0 := by
  simp [deleteNumber]

theorem delete_preserves_survivors (pool : List Instrument) (index number : Nat)
    (hn : 0 < number) (hne : number ≠ index + 1) :
    (pool.eraseIdx index)[deleteNumber index number - 1]? = pool[number - 1]? := by
  by_cases h : number > index + 1
  · simp only [deleteNumber, hne, ite_false, h, ite_true]
    rw [List.getElem?_eraseIdx_of_ge (by omega)]
    congr 1
    omega
  · simp only [deleteNumber, hne, ite_false, h]
    exact List.getElem?_eraseIdx_of_lt (by omega)

theorem insert_reference_bound (index number : Nat) (hn : number < 256)
    (h : number ≤ index ∨ number < 255) : insertNumber index number < 256 := by
  unfold insertNumber
  split <;> omega

theorem delete_reference_bound (index number : Nat) (hn : number < 256) :
    deleteNumber index number < 256 := by
  unfold deleteNumber
  split
  · omega
  · split <;> omega

theorem remap_preserves_note_effects (f : Nat → Nat) (c : Cell) :
    (remapCell f c).note = c.note ∧ (remapCell f c).effects = c.effects := by
  exact ⟨rfl, rfl⟩

theorem remap_all_allocated (f : Nat → Nat) (p : Pattern) (position : Nat) :
    (remapPattern f p).cells[position]? = p.cells[position]?.map (remapCell f) := by
  simp [remapPattern, List.getElem?_map]

theorem remap_preserves_storage_shape (f : Nat → Nat) (p : Pattern) :
    (remapPattern f p).rows = p.rows ∧ (remapPattern f p).allocated = p.allocated ∧
    (remapPattern f p).cells.length = p.cells.length := by simp [remapPattern]

theorem remap_preserves_assets (f : Nat → Nat) (m : Module) :
    (remapModule f m).samples = m.samples ∧ (remapModule f m).instruments = m.instruments := by
  exact ⟨rfl, rfl⟩

theorem default_one_slot (name : List Char) (sample : Nat) :
    (defaultInstrument name (some sample)).slots = some sample :: List.replicate 15 none ∧
    (defaultInstrument name (some sample)).noteMap = List.replicate 96 (some sample) := by
  exact ⟨rfl, rfl⟩

theorem default_no_sample (name : List Char) :
    (defaultInstrument name none).slots = List.replicate 16 none ∧
    (defaultInstrument name none).noteMap = List.replicate 96 none := by
  exact ⟨rfl, rfl⟩

theorem default_exactly_one_asset (name : List Char) (sample : Nat) :
    (defaultInstrument name (some sample)).slots.filterMap id = [sample] := by
  simp [defaultInstrument]

theorem omitted_default_with_pool (samples : List Sample) (h : samples ≠ []) :
    (none : Option Nat).orElse (fun _ => if samples.isEmpty then none else some 0) = some 0 := by
  simp [h]

theorem omitted_default_without_pool :
    (none : Option Nat).orElse (fun _ => if ([] : List Sample).isEmpty then none else some 0) = none := rfl

theorem attach_maps_replaced (i : Instrument) (slot sample : Nat) (entry : Option Nat)
    (h : entry = (i.slots[slot]?.getD none))
    (ha : ((i.slots[slot]?.getD none)).isSome = true) :
    attachEntry (i.slots[slot]?.getD none) slot sample entry = some sample := by
  simp [attachEntry, h, ha]

theorem attach_preserves_other_notes (i : Instrument) (slot sample : Nat) (entry : Option Nat)
    (h : entry ≠ (i.slots[slot]?.getD none)) (hz : slot ≠ 0 ∨ entry ≠ none) :
    attachEntry (i.slots[slot]?.getD none) slot sample entry = entry := by
  rcases hz with hz | hz <;> simp [attachEntry, h, hz]

theorem attach_initializes_empty_note (old : Option Nat) (sample : Nat) :
    attachEntry old 0 sample none = some sample := by simp [attachEntry]

theorem attach_note_lookup (i : Instrument) (slot sample note : Nat) :
    (attachInstrument i slot sample).noteMap[note]? =
    i.noteMap[note]?.map (attachEntry (i.slots[slot]?.getD none) slot sample) := by
  simp [attachInstrument, List.getElem?_map]

theorem attach_other_slot (i : Instrument) (slot sample other : Nat) (h : other ≠ slot) :
    (attachInstrument i slot sample).slots[other]? = i.slots[other]? := by
  simp [attachInstrument, Ne.symm h]

theorem attach_selected_slot (i : Instrument) (slot sample : Nat) (h : slot < i.slots.length) :
    (attachInstrument i slot sample).slots[slot]? = some (some sample) := by
  simp [attachInstrument, h]

theorem create_success (m : Module) (index : Nat) (name : List Char) (sample : Option Nat)
    (hl : m.instruments.length < 255) (hi : index ≤ m.instruments.length)
    (hs : sample.any (fun n => n ≥ m.samples.length) = false)
    (hr : canInsertReferences m index = true) :
    createInstrument m index name sample = .ok
      ({ remapModule (insertNumber index) m with
        instruments := m.instruments.insertIdx index (defaultInstrument name
          (sample.orElse (fun _ => if m.samples.isEmpty then none else some 0))) }, index) := by
  simp [createInstrument, Nat.not_le.mpr hl, Nat.not_lt.mpr hi, hs, hr]
  rfl

theorem create_overflow (m : Module) (index : Nat) (name : List Char) (sample : Option Nat)
    (hl : m.instruments.length < 255) (hi : index ≤ m.instruments.length)
    (hs : sample.any (fun n => n ≥ m.samples.length) = false)
    (hr : canInsertReferences m index = false) :
    createInstrument m index name sample = .error "overflow" := by
  simp [createInstrument, Nat.not_le.mpr hl, Nat.not_lt.mpr hi, hs, hr]
  rfl

theorem delete_success (m : Module) (index : Nat) (hi : index < m.instruments.length) :
    deleteInstrument m index = .ok
      ({ remapModule (deleteNumber index) m with instruments := m.instruments.eraseIdx index }, index) := by
  simp [deleteInstrument, Nat.not_le.mpr hi]
  rfl

theorem delete_invalid (m : Module) (index : Nat) (hi : m.instruments.length ≤ index) :
    deleteInstrument m index = .error "instrument" := by
  simp [deleteInstrument, hi]
  rfl

theorem error_atomic (s : State) (error : String) : applyResult s (.error error) = s := rfl

theorem rejected_operation_atomic (s : State) (result : Except String (Module × Nat))
    (error : String) (h : result = .error error) : applyResult s result = s := by rw [h]; rfl

theorem commit_truncates_redo (s : State) (updated : Module) :
    (commit s updated).future = [] := rfl

theorem commit_history_bound (s : State) (updated : Module) :
    (commit s updated).past.length ≤ 64 := by simp [commit, List.length_take]; omega

theorem undo_restores_exact_module (s : State) (updated : Module) :
    (undo (commit s updated)).1.current = s.current ∧ (undo (commit s updated)).2 = true := by
  simp [commit, undo, List.take_succ_cons]

theorem undo_redo_restores_exact_module (s : State) (updated : Module) :
    (redo (undo (commit s updated)).1).1.current = updated ∧
    (redo (undo (commit s updated)).1).2 = true := by
  simp [commit, undo, redo, List.take_succ_cons]

theorem undo_redo_restores_committed_state (s : State) (updated : Module) :
    redo (undo (commit s updated)).1 = (commit s updated, true) := by
  simp [commit, undo, redo, List.take_succ_cons, List.take_take]

theorem undo_empty (s : State) (h : s.past = []) : undo s = (s, false) := by simp [undo, h]
theorem redo_empty (s : State) (h : s.future = []) : redo s = (s, false) := by simp [redo, h]

end Tracker.Edit
