import Tracker.Edit.Rows
import Tracker.Edit.TrackProofs

namespace Tracker.Edit
open Tracker.Model

theorem row_blank_fields (p : Pattern) :
    (rowBlank p).note = 0 ∧ (rowBlank p).instrument = 0 ∧
    (rowBlank p).effects.length = p.effectSlots := by simp [rowBlank]

theorem row_insert_shape (p : Pattern) (index : Nat) :
    { insertRowPattern p index with cells := p.cells } = p ∧
    (insertRowPattern p index).cells.length = p.rows * p.allocated := by
  simp [insertRowPattern, build_cells_length]

theorem row_delete_shape (p : Pattern) (index : Nat) :
    { deleteRowPattern p index with cells := p.cells } = p ∧
    (deleteRowPattern p index).cells.length = p.rows * p.allocated := by
  simp [deleteRowPattern, build_cells_length]

theorem row_insert_lookup (p : Pattern) (index row column : Nat)
    (hr : row < p.rows) (hc : column < p.allocated) :
    (insertRowPattern p index).cells[row * p.allocated + column]? =
      some (rowInsertCell p index row column) := build_cells_lookup _ _ _ _ _ hr hc

theorem row_delete_lookup (p : Pattern) (index row column : Nat)
    (hr : row < p.rows) (hc : column < p.allocated) :
    (deleteRowPattern p index).cells[row * p.allocated + column]? =
      some (rowDeleteCell p index row column) := build_cells_lookup _ _ _ _ _ hr hc

theorem row_insert_before (p : Pattern) (index row column : Nat) (h : row < index) :
    rowInsertCell p index row column = rowRead p row column := by
  simp [rowInsertCell, show row ≠ index by omega, show ¬index < row by omega]

theorem row_insert_blank (p : Pattern) (index column : Nat) :
    rowInsertCell p index index column = rowBlank p := by simp [rowInsertCell]

theorem row_insert_survivor (p : Pattern) (index row column : Nat) (h : index ≤ row) :
    rowInsertCell p index (row + 1) column = rowRead p row column := by
  simp [rowInsertCell, show row + 1 ≠ index by omega, show index < row + 1 by omega]

theorem row_delete_before (p : Pattern) (index row column : Nat) (h : row < index) (hi : index < p.rows) :
    rowDeleteCell p index row column = rowRead p row column := by
  simp [rowDeleteCell, show row ≠ p.rows - 1 by omega, show ¬index ≤ row by omega]

theorem row_delete_blank_tail (p : Pattern) (index column : Nat) :
    rowDeleteCell p index (p.rows - 1) column = rowBlank p := by simp [rowDeleteCell]

theorem row_delete_survivor (p : Pattern) (index row column : Nat)
    (hi : index ≤ row) (hr : row + 1 < p.rows) :
    rowDeleteCell p index row column = rowRead p (row + 1) column := by
  simp [rowDeleteCell, show row ≠ p.rows - 1 by omega, hi]

theorem row_capture_length (p : Pattern) (row : Nat) : (captureRow p row).length = p.allocated := by
  simp [captureRow]

theorem row_capture_lookup (p : Pattern) (row column : Nat) (hc : column < p.allocated) :
    (captureRow p row)[column]? = some (rowRead p row column) := by
  simp [captureRow, hc]

theorem row_undo_insert_shape (p : Pattern) (index : Nat) (saved : List Cell) :
    { undoInsertRowPattern p index saved with cells := p.cells } = p ∧
    (undoInsertRowPattern p index saved).cells.length = p.rows * p.allocated := by
  simp [undoInsertRowPattern, build_cells_length]

theorem row_undo_delete_shape (p : Pattern) (index : Nat) (saved : List Cell) :
    { undoDeleteRowPattern p index saved with cells := p.cells } = p ∧
    (undoDeleteRowPattern p index saved).cells.length = p.rows * p.allocated := by
  simp [undoDeleteRowPattern, build_cells_length]

private theorem row_read_insert (p : Pattern) (index row column : Nat)
    (hr : row < p.rows) (hc : column < p.allocated) :
    rowRead (insertRowPattern p index) row column = rowInsertCell p index row column := by
  unfold rowRead
  simp only [insertRowPattern] at hr hc ⊢
  rw [build_cells_lookup _ _ _ _ _ hr hc]
  rfl

private theorem row_read_delete (p : Pattern) (index row column : Nat)
    (hr : row < p.rows) (hc : column < p.allocated) :
    rowRead (deleteRowPattern p index) row column = rowDeleteCell p index row column := by
  unfold rowRead
  simp only [deleteRowPattern] at hr hc ⊢
  rw [build_cells_lookup _ _ _ _ _ hr hc]
  rfl

/-- Undo needs the saved edge row, rather than attempting a lossy opposite edit. -/
theorem row_undo_insert_coordinate (p : Pattern) (index row column : Nat)
    (_hi : index < p.rows) (hr : row < p.rows) (hc : column < p.allocated) :
    undoRowInsertCell (insertRowPattern p index) index (captureRow p (p.rows - 1)) row column =
      rowRead p row column := by
  by_cases ht : row = p.rows - 1
  · simp [undoRowInsertCell, insertRowPattern, ht, row_capture_lookup p (p.rows - 1) column hc]
  · unfold undoRowInsertCell
    simp only [insertRowPattern] at ht ⊢
    simp only [ht, ite_false]
    by_cases hs : index ≤ row
    · simp only [hs, ite_true]
      change rowRead (insertRowPattern p index) (row + 1) column = rowRead p row column
      rw [row_read_insert p index (row + 1) column (by omega) hc]
      exact row_insert_survivor p index row column hs
    · simp only [hs, ite_false]
      change rowRead (insertRowPattern p index) row column = rowRead p row column
      rw [row_read_insert p index row column hr hc]
      exact row_insert_before p index row column (by omega)

theorem row_undo_delete_coordinate (p : Pattern) (index row column : Nat)
    (hi : index < p.rows) (hr : row < p.rows) (hc : column < p.allocated) :
    undoRowDeleteCell (deleteRowPattern p index) index (captureRow p index) row column =
      rowRead p row column := by
  by_cases he : row = index
  · simp [undoRowDeleteCell, deleteRowPattern, he, row_capture_lookup p index column hc]
  · unfold undoRowDeleteCell
    simp only [he, ite_false]
    by_cases hs : index < row
    · simp only [hs, ite_true]
      rw [row_read_delete p index (row - 1) column (by omega) hc]
      rw [row_delete_survivor p index (row - 1) column (by omega) (by omega)]
      congr 1
      omega
    · simp only [hs, ite_false]
      rw [row_read_delete p index row column hr hc]
      exact row_delete_before p index row column (by omega) hi


private theorem row_rebuild (p : Pattern) (hl : p.cells.length = p.rows * p.allocated) :
    buildCells p.rows p.allocated (rowRead p) = p.cells := by
  apply List.ext_getElem?
  intro index
  by_cases hb : index < p.rows * p.allocated
  · have hcell : index < p.cells.length := by omega
    have hidx : index / p.allocated * p.allocated + index % p.allocated = index := by
      simpa [Nat.mul_comm] using Nat.div_add_mod index p.allocated
    simp [buildCells, hb, rowRead, hidx, List.getElem?_eq_getElem hcell]
  · have hcell : p.cells.length ≤ index := by omega
    simp [buildCells, Nat.not_lt.mp hb, List.getElem?_eq_none hcell]

private theorem row_build_ext (rows width : Nat) (f g : Nat → Nat → Cell)
    (h : ∀ row column, row < rows → column < width → f row column = g row column) :
    buildCells rows width f = buildCells rows width g := by
  apply List.ext_getElem?
  intro index
  by_cases hb : index < rows * width
  · have hw : 0 < width := Nat.pos_of_mul_pos_left (by omega : 0 < rows * width)
    have hr : index / width < rows := (Nat.div_lt_iff_lt_mul hw).mpr hb
    have hc : index % width < width := Nat.mod_lt _ hw
    simp [buildCells, hb, h (index / width) (index % width) hr hc]
  · simp [buildCells, Nat.not_lt.mp hb]

theorem row_undo_insert_roundtrip (p : Pattern) (index : Nat)
    (hl : p.cells.length = p.rows * p.allocated) (hi : index < p.rows) :
    undoInsertRowPattern (insertRowPattern p index) index (captureRow p (p.rows - 1)) = p := by
  have restored : buildCells p.rows p.allocated
      (undoRowInsertCell (insertRowPattern p index) index (captureRow p (p.rows - 1))) = p.cells := by
    rw [row_build_ext p.rows p.allocated _ (rowRead p)
      (fun row column hr hc => row_undo_insert_coordinate p index row column hi hr hc)]
    exact row_rebuild p hl
  change { p with cells := buildCells p.rows p.allocated (undoRowInsertCell (insertRowPattern p index) index (captureRow p (p.rows - 1))) } = p
  rw [restored]

theorem row_undo_delete_roundtrip (p : Pattern) (index : Nat)
    (hl : p.cells.length = p.rows * p.allocated) (hi : index < p.rows) :
    undoDeleteRowPattern (deleteRowPattern p index) index (captureRow p index) = p := by
  have restored : buildCells p.rows p.allocated
      (undoRowDeleteCell (deleteRowPattern p index) index (captureRow p index)) = p.cells := by
    rw [row_build_ext p.rows p.allocated _ (rowRead p)
      (fun row column hr hc => row_undo_delete_coordinate p index row column hi hr hc)]
    exact row_rebuild p hl
  change { p with cells := buildCells p.rows p.allocated (undoRowDeleteCell (deleteRowPattern p index) index (captureRow p index)) } = p
  rw [restored]

theorem row_opposite_edit_loses_inserted_tail (p : Pattern) (index column : Nat)
    (hr : 0 < p.rows) (hc : column < p.allocated) :
    (deleteRowPattern (insertRowPattern p index) index).cells[(p.rows - 1) * p.allocated + column]? =
      some (rowBlank p) := by
  have h := row_delete_lookup (insertRowPattern p index) index (p.rows - 1) column (by simpa [insertRowPattern] using (show p.rows - 1 < p.rows by omega)) (by simpa [insertRowPattern] using hc)
  simpa [rowDeleteCell, insertRowPattern, rowBlank] using h

theorem row_opposite_edit_not_undo (p : Pattern) (index column : Nat) (cell : Cell)
    (hr : 0 < p.rows) (hc : column < p.allocated)
    (hcell : p.cells[(p.rows - 1) * p.allocated + column]? = some cell)
    (hne : cell ≠ rowBlank p) :
    deleteRowPattern (insertRowPattern p index) index ≠ p := by
  intro heq
  have h := row_opposite_edit_loses_inserted_tail p index column hr hc
  rw [heq, hcell] at h
  exact hne (Option.some.inj h)

theorem row_edit_invalid_pattern (m : Module) (pattern index : Nat) (insert : Bool)
    (h : m.patterns[pattern]? = none) : editRow m pattern index insert = .error "pattern" := by
  simp [editRow, h]; rfl

theorem row_edit_invalid_row (m : Module) (p : Pattern) (pattern index : Nat) (insert : Bool)
    (hp : m.patterns[pattern]? = some p) (h : p.rows ≤ index) :
    editRow m pattern index insert = .error "row" := by simp [editRow, hp, h]; rfl

theorem row_edit_success (m : Module) (p : Pattern) (pattern index : Nat) (insert : Bool)
    (hp : m.patterns[pattern]? = some p) (hi : index < p.rows) :
    editRow m pattern index insert = .ok ({ m with patterns := m.patterns.set pattern (if insert then insertRowPattern p index else deleteRowPattern p index) }, 0) := by
  simp [editRow, hp, Nat.not_le.mpr hi]; rfl

end Tracker.Edit
