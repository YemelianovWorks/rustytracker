import Tracker.Edit.Cells
import Tracker.Proofs.Core

namespace Tracker.Edit
open Tracker.Model

theorem transpose_key_bounds (note : Nat) (semitones : Int) :
    1 ≤ transposeKey note semitones ∧ transposeKey note semitones ≤ 96 := by
  unfold transposeKey
  omega

theorem transpose_key_unclipped (note : Nat) (semitones : Int)
    (h : 1 ≤ (note : Int) + semitones ∧ (note : Int) + semitones ≤ 96) :
    (transposeKey note semitones : Int) = (note : Int) + semitones := by
  unfold transposeKey
  omega

theorem transpose_key_low (note : Nat) (semitones : Int) (h : (note : Int) + semitones ≤ 1) :
    transposeKey note semitones = 1 := by unfold transposeKey; omega

theorem transpose_key_high (note : Nat) (semitones : Int) (h : 96 ≤ (note : Int) + semitones) :
    transposeKey note semitones = 96 := by unfold transposeKey; omega

theorem transpose_key_identity (note : Nat) (h : 1 ≤ note ∧ note ≤ 96) :
    transposeKey note 0 = note := by unfold transposeKey; omega

/-- Lossless inversion requires that the first transpose does not clip. -/
theorem transpose_key_inverse (note : Nat) (semitones : Int)
    (hn : 1 ≤ note ∧ note ≤ 96)
    (h : 1 ≤ (note : Int) + semitones ∧ (note : Int) + semitones ≤ 96) :
    transposeKey (transposeKey note semitones) (-semitones) = note := by
  have he := transpose_key_unclipped note semitones h
  unfold transposeKey
  omega

theorem transpose_empty (c : Cell) (semitones : Int) (h : c.note = 0) :
    transposeCell semitones c = c := by simp [transposeCell, h]

theorem transpose_off (c : Cell) (semitones : Int) (h : c.note = 121) :
    transposeCell semitones c = c := by simp [transposeCell, h]

theorem transpose_preserves_fields (c : Cell) (semitones : Int) :
    (transposeCell semitones c).instrument = c.instrument ∧
    (transposeCell semitones c).effects = c.effects := by
  unfold transposeCell; split <;> simp

theorem remap_selected_match (c : Cell) (fromNumber toNumber : Nat) (h : c.instrument = fromNumber) :
    remapSelectedInstrument fromNumber toNumber c = { c with instrument := toNumber } := by
  simp [remapSelectedInstrument, h]

theorem remap_selected_other (c : Cell) (fromNumber toNumber : Nat) (h : c.instrument ≠ fromNumber) :
    remapSelectedInstrument fromNumber toNumber c = c := by simp [remapSelectedInstrument, h]

theorem remap_selected_fields (c : Cell) (fromNumber toNumber : Nat) :
    (remapSelectedInstrument fromNumber toNumber c).note = c.note ∧
    (remapSelectedInstrument fromNumber toNumber c).effects = c.effects := by
  unfold remapSelectedInstrument; split <;> simp

theorem clear_fields_shape (c : Cell) (notes instruments effects : Bool) :
    (clearFields notes instruments effects c).effects.length = c.effects.length := by
  cases effects <;> simp [clearFields]

theorem clear_fields_disabled (c : Cell) : clearFields false false false c = c := rfl

theorem clear_fields_idempotent (c : Cell) (notes instruments effects : Bool) :
    clearFields notes instruments effects (clearFields notes instruments effects c) =
    clearFields notes instruments effects c := by
  cases notes <;> cases instruments <;> cases effects <;> simp [clearFields, List.map_map]

theorem selection_shape (p : Pattern) (s : Selection) (f : Cell → Cell) :
    (mapSelection p s f).cells.length = p.cells.length ∧
    { mapSelection p s f with cells := p.cells } = p := by simp [mapSelection]

theorem selection_lookup (p : Pattern) (s : Selection) (f : Cell → Cell) (index : Nat) :
    (mapSelection p s f).cells[index]? = p.cells[index]?.map (fun c =>
      if s.contains (index / p.allocated) (index % p.allocated) then f c else c) := by
  simp [mapSelection, List.getElem?_mapIdx]

theorem selection_outside (p : Pattern) (s : Selection) (f : Cell → Cell) (index : Nat)
    (h : ¬ s.contains (index / p.allocated) (index % p.allocated)) :
    (mapSelection p s f).cells[index]? = p.cells[index]? := by simp [selection_lookup, h]

theorem selection_inside (p : Pattern) (s : Selection) (f : Cell → Cell) (index : Nat)
    (h : s.contains (index / p.allocated) (index % p.allocated)) :
    (mapSelection p s f).cells[index]? = p.cells[index]?.map f := by simp [selection_lookup, h]

theorem selection_coordinate (p : Pattern) (s : Selection) (f : Cell → Cell) (row column : Nat)
    (hc : column < p.allocated) :
    (mapSelection p s f).cells[row * p.allocated + column]? =
      p.cells[row * p.allocated + column]?.map (fun c => if s.contains row column then f c else c) := by
  have h := Pattern.coordinates_index p.allocated row column hc
  simp only [Pattern.coordinates, Prod.mk.injEq] at h
  simp [selection_lookup, h.1, h.2]

theorem selection_inclusive_end (s : Selection)
    (hc : s.startChannel ≤ s.endChannel) (hr : s.startRow ≤ s.endRow) :
    s.contains s.endRow s.endChannel := by unfold Selection.contains; omega

theorem selection_inverted (s : Selection) (row column : Nat)
    (h : s.endChannel < s.startChannel ∨ s.endRow < s.startRow) :
    ¬ s.contains row column := by unfold Selection.contains; omega

theorem cell_set_note_fields (p : Pattern) (c : Cell) (note : Nat) :
    editCellValue p (.note note) c = .ok { c with note } := rfl

theorem cell_set_instrument_fields (p : Pattern) (c : Cell) (instrument : Nat) :
    editCellValue p (.instrument instrument) c = .ok { c with instrument } := rfl

theorem cell_effect_success (p : Pattern) (c : Cell) (slot effect operand : Nat)
    (h : slot < c.effects.length) :
    editCellValue p (.effect slot effect operand) c =
      .ok { c with effects := c.effects.set slot (effect, operand) } := by simp [editCellValue, h]

theorem cell_effect_invalid (p : Pattern) (c : Cell) (slot effect operand : Nat)
    (h : c.effects.length ≤ slot) :
    editCellValue p (.effect slot effect operand) c = .error "effect_slot" := by
  simp [editCellValue, Nat.not_lt.mpr h]

theorem cell_effect_target (c : Cell) (slot effect operand : Nat) (h : slot < c.effects.length) :
    (c.effects.set slot (effect, operand))[slot]? = some (effect, operand) := List.getElem?_set_self h

theorem cell_effect_frame (c : Cell) (slot other effect operand : Nat) (h : slot ≠ other) :
    (c.effects.set slot (effect, operand))[other]? = c.effects[other]? := List.getElem?_set_ne h

theorem cell_storage_frame (p : Pattern) (index other : Nat) (c : Cell) (h : index ≠ other) :
    (p.cells.set index c)[other]? = p.cells[other]? := List.getElem?_set_ne h

theorem cell_storage_target (p : Pattern) (index : Nat) (c : Cell) (h : index < p.cells.length) :
    (p.cells.set index c)[index]? = some c := List.getElem?_set_self h

theorem cell_clear_shape (p : Pattern) (c : Cell) :
    editCellValue p .clear c = .ok { effects := List.replicate p.effectSlots (0, 0) } := rfl

theorem selection_invalid_pattern (m : Module) (pattern : Nat) (s : Selection) (f : Cell → Cell)
    (h : m.patterns[pattern]? = none) : editSelection m pattern s f = .error "pattern" := by
  simp [editSelection, h]; rfl

theorem selection_success (m : Module) (pattern : Nat) (s : Selection) (f : Cell → Cell) (p : Pattern)
    (h : m.patterns[pattern]? = some p) :
    editSelection m pattern s f = .ok ({ m with patterns := m.patterns.set pattern (mapSelection p s f) }, 0) := by
  simp [editSelection, h]; rfl

theorem cell_invalid_pattern (m : Module) (pattern row column : Nat) (edit : CellEdit)
    (h : m.patterns[pattern]? = none) : editCell m pattern row column edit = .error "pattern" := by
  simp [editCell, h]; rfl

theorem cell_invalid_channel (m : Module) (p : Pattern) (pattern row column : Nat) (edit : CellEdit)
    (hp : m.patterns[pattern]? = some p) (h : p.allocated ≤ column) :
    editCell m pattern row column edit = .error "channel" := by
  simp [editCell, hp, h]; rfl

theorem cell_invalid_row (m : Module) (p : Pattern) (pattern row column : Nat) (edit : CellEdit)
    (hp : m.patterns[pattern]? = some p) (hc : column < p.allocated) (h : p.rows ≤ row) :
    editCell m pattern row column edit = .error "row" := by
  simp [editCell, hp, Nat.not_le.mpr hc, h]; rfl

theorem cell_success (m : Module) (p : Pattern) (pattern row column : Nat) (edit : CellEdit)
    (c updated : Cell) (hp : m.patterns[pattern]? = some p)
    (hc : column < p.allocated) (hr : row < p.rows)
    (hv : p.cells[row * p.allocated + column]? = some c)
    (he : editCellValue p edit c = .ok updated) :
    editCell m pattern row column edit = .ok ({ m with patterns := m.patterns.set pattern ({ p with cells := p.cells.set (row * p.allocated + column) updated }) }, 0) := by
  simp [editCell, hp, Nat.not_le.mpr hc, Nat.not_le.mpr hr, hv, he]; rfl

end Tracker.Edit
