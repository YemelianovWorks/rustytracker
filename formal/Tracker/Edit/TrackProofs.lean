import Tracker.Edit.Tracks
import Tracker.Proofs.Core

namespace Tracker.Edit
open Tracker.Model

theorem build_cells_length (rows width : Nat) (f : Nat → Nat → Cell) :
    (buildCells rows width f).length = rows * width := by simp [buildCells]

theorem build_cells_lookup (rows width row column : Nat) (f : Nat → Nat → Cell)
    (hr : row < rows) (hc : column < width) :
    (buildCells rows width f)[row * width + column]? = some (f row column) := by
  have hb := Pattern.index_bound rows width row column hr hc
  have coordinates := Pattern.coordinates_index width row column hc
  simp only [Pattern.coordinates, Prod.mk.injEq] at coordinates
  simp [buildCells, hb, coordinates.1, coordinates.2]

theorem track_insert_width_exact (active : Nat) : insertTrackWidth active active = active + 1 := by
  simp [insertTrackWidth]

theorem track_insert_width_spare (active allocated : Nat) (h : active < allocated) :
    insertTrackWidth active allocated = allocated := by simp [insertTrackWidth, show allocated ≠ active by omega]

theorem track_delete_width_exact (active : Nat) : deleteTrackWidth active active = active - 1 := by
  simp [deleteTrackWidth]

theorem track_delete_width_spare (active allocated : Nat) (h : active < allocated) :
    deleteTrackWidth active allocated = allocated := by simp [deleteTrackWidth, show allocated ≠ active by omega]

theorem track_insert_shape (p : Pattern) (active index : Nat) :
    (insertTrackPattern p active index).rows = p.rows ∧
    (insertTrackPattern p active index).effectSlots = p.effectSlots ∧
    (insertTrackPattern p active index).cells.length =
      p.rows * (insertTrackPattern p active index).allocated := by
  simp [insertTrackPattern, build_cells_length]

theorem track_delete_shape (p : Pattern) (active index : Nat) :
    (deleteTrackPattern p active index).rows = p.rows ∧
    (deleteTrackPattern p active index).effectSlots = p.effectSlots ∧
    (deleteTrackPattern p active index).cells.length =
      p.rows * (deleteTrackPattern p active index).allocated := by
  simp [deleteTrackPattern, build_cells_length]

theorem track_insert_lookup (p : Pattern) (active index row column : Nat)
    (hr : row < p.rows) (hc : column < insertTrackWidth active p.allocated) :
    (insertTrackPattern p active index).cells[row * insertTrackWidth active p.allocated + column]? =
      some (insertTrackCell p active index row column) := by
  exact build_cells_lookup _ _ _ _ _ hr hc

theorem track_delete_lookup (p : Pattern) (active index row column : Nat)
    (hr : row < p.rows) (hc : column < deleteTrackWidth active p.allocated) :
    (deleteTrackPattern p active index).cells[row * deleteTrackWidth active p.allocated + column]? =
      some (deleteTrackCell p active index row column) := by
  exact build_cells_lookup _ _ _ _ _ hr hc

theorem track_insert_surviving_column (p : Pattern) (active index row column : Nat)
    (_hi : index ≤ active) (hc : column < active) :
    insertTrackCell p active index row (if column < index then column else column + 1) =
      p.cells[row * p.allocated + column]?.getD {} := by
  by_cases h : column < index
  · simp [insertTrackCell, h, show column ≠ index by omega, show ¬index < column by omega]
  · simp [insertTrackCell, h, show column + 1 ≠ index by omega, show index < column + 1 by omega,
      show column + 1 ≤ active by omega]

theorem track_insert_new_column (p : Pattern) (active index row : Nat) :
    insertTrackCell p active index row index = {} := by simp [insertTrackCell]

theorem track_insert_later_hidden (p : Pattern) (active index row column : Nat)
    (hi : index ≤ active) (hc : active < column) :
    insertTrackCell p active index row column = p.cells[row * p.allocated + column]?.getD {} := by
  simp [insertTrackCell, show column ≠ index by omega, show ¬column ≤ active by omega]

theorem track_delete_surviving_column (p : Pattern) (active index row column : Nat)
    (hi : index < active) (hc : column < active) (hne : column ≠ index) :
    deleteTrackCell p active index row (if column < index then column else column - 1) =
      p.cells[row * p.allocated + column]?.getD {} := by
  by_cases h : column < index
  · simp [deleteTrackCell, h, show column ≠ active - 1 by omega,
      show ¬index ≤ column by omega]
  · have hp : 0 < column := by omega
    simp [deleteTrackCell, h, show column - 1 ≠ active - 1 by omega,
      show index ≤ column - 1 by omega, show column - 1 < active - 1 by omega,
      Nat.sub_add_cancel (by omega : 1 ≤ column)]

theorem track_delete_vacated_column (p : Pattern) (active index row : Nat) :
    deleteTrackCell p active index row (active - 1) = {} := by simp [deleteTrackCell]

theorem track_delete_later_hidden (p : Pattern) (active index row column : Nat)
    (hc : active ≤ column) (ha : 0 < active) :
    deleteTrackCell p active index row column = p.cells[row * p.allocated + column]?.getD {} := by
  simp [deleteTrackCell, show column ≠ active - 1 by omega, show ¬column < active - 1 by omega]

theorem track_insert_at_limit (m : Module) (index : Nat) (h : 32 ≤ m.active) :
    insertTrack m index = .error "channel_count" := by simp [insertTrack, h]; rfl

theorem track_delete_at_minimum (m : Module) (index : Nat) (h : m.active ≤ 1) :
    deleteTrack m index = .error "channel_count" := by simp [deleteTrack, h]; rfl

theorem track_pattern_underallocated_insert (p : Pattern) (active index : Nat) (h : p.allocated < active) :
    insertTrackPatternChecked p active index = .error "channel" := by
  simp [insertTrackPatternChecked, h]; rfl

theorem track_pattern_underallocated_delete (p : Pattern) (active index : Nat) (h : p.allocated < active) :
    deleteTrackPatternChecked p active index = .error "channel" := by
  simp [deleteTrackPatternChecked, h]; rfl

theorem track_insert_preserves_cell (p : Pattern) (active index row column : Nat) (cell : Cell)
    (hr : row < p.rows) (hi : index ≤ active) (hc : column < active)
    (ha : active ≤ p.allocated) (hcell : p.cells[row * p.allocated + column]? = some cell) :
    (insertTrackPattern p active index).cells[row * insertTrackWidth active p.allocated +
      (if column < index then column else column + 1)]? = some cell := by
  have hb : (if column < index then column else column + 1) < insertTrackWidth active p.allocated := by
    unfold insertTrackWidth
    split <;> split <;> omega
  rw [track_insert_lookup p active index row _ hr hb,
    track_insert_surviving_column p active index row column hi hc]
  simp [hcell]

theorem track_delete_preserves_cell (p : Pattern) (active index row column : Nat) (cell : Cell)
    (hr : row < p.rows) (hi : index < active) (hc : column < active) (hne : column ≠ index)
    (ha : active ≤ p.allocated) (hcell : p.cells[row * p.allocated + column]? = some cell) :
    (deleteTrackPattern p active index).cells[row * deleteTrackWidth active p.allocated +
      (if column < index then column else column - 1)]? = some cell := by
  have hb : (if column < index then column else column - 1) < deleteTrackWidth active p.allocated := by
    unfold deleteTrackWidth
    split <;> split <;> omega
  rw [track_delete_lookup p active index row _ hr hb,
    track_delete_surviving_column p active index row column hi hc hne]
  simp [hcell]

theorem track_insert_preserves_hidden_cell (p : Pattern) (active index row column : Nat) (cell : Cell)
    (hr : row < p.rows) (hi : index ≤ active) (hc : active < column) (ha : column < p.allocated)
    (hcell : p.cells[row * p.allocated + column]? = some cell) :
    (insertTrackPattern p active index).cells[row * insertTrackWidth active p.allocated + column]? = some cell := by
  have hb : column < insertTrackWidth active p.allocated := by
    rw [track_insert_width_spare active p.allocated (by omega)]; exact ha
  rw [track_insert_lookup p active index row column hr hb, track_insert_later_hidden p active index row column hi hc]
  simp [hcell]

theorem track_delete_preserves_hidden_cell (p : Pattern) (active index row column : Nat) (cell : Cell)
    (hr : row < p.rows) (hc : active ≤ column) (ha : column < p.allocated) (hp : 0 < active)
    (hcell : p.cells[row * p.allocated + column]? = some cell) :
    (deleteTrackPattern p active index).cells[row * deleteTrackWidth active p.allocated + column]? = some cell := by
  have hb : column < deleteTrackWidth active p.allocated := by
    rw [track_delete_width_spare active p.allocated (by omega)]; exact ha
  rw [track_delete_lookup p active index row column hr hb, track_delete_later_hidden p active index row column hc hp]
  simp [hcell]

theorem track_occupied_spare_rejected (p : Pattern) (active index row : Nat) (cell : Cell)
    (ha : active < p.allocated) (hr : row < p.rows)
    (hcell : p.cells[row * p.allocated + active]? = some cell) (hn : cell ≠ ({} : Cell)) :
    insertTrackPatternChecked p active index = .error "occupied" := by
  have allFalse : (List.range p.rows).all (fun r => p.cells[r * p.allocated + active]?.getD {} == ({} : Cell)) = false := by
    apply List.all_eq_false.mpr
    exact ⟨row, List.mem_range.mpr hr, by simp [hcell, hn]⟩
  simp [insertTrackPatternChecked, show ¬p.allocated < active by omega, ha, allFalse]
  rfl

theorem track_exact_pattern_accepts (p : Pattern) (active index : Nat) (h : p.allocated = active) :
    insertTrackPatternChecked p active index = .ok (insertTrackPattern p active index) := by
  simp [insertTrackPatternChecked, h]
  rfl

theorem track_insert_returns_requested (m updated : Module) (index returned : Nat)
    (h : insertTrack m index = .ok (updated, returned)) : returned = index := by
  by_cases ha : 32 ≤ m.active
  · rw [track_insert_at_limit m index ha] at h
    cases h
  · by_cases hi : m.active < index
    · have bad : insertTrack m index = .error "channel" := by simp [insertTrack, ha, hi]; rfl
      rw [bad] at h
      cases h
    · cases hm : m.patterns.mapM (fun p => insertTrackPatternChecked p m.active index) with
      | error e =>
        simp [insertTrack, ha, hi, hm] at h
        change Except.error e = Except.ok (updated, returned) at h
        cases h
      | ok patterns =>
        simp [insertTrack, ha, hi, hm] at h
        change Except.ok ({ m with active := m.active + 1, patterns }, index) = Except.ok (updated, returned) at h
        exact (congrArg Prod.snd (Except.ok.inj h)).symm

theorem track_rejection_preserves_state (s : State) (index : Nat) (error : String)
    (h : insertTrack s.current index = .error error) :
    applyResult s (insertTrack s.current index) = s := by rw [h]; rfl

end Tracker.Edit
