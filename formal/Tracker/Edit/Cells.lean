import Tracker.Edit.Model

namespace Tracker.Edit
open Tracker.Model

structure Selection where
  startChannel : Nat
  endChannel : Nat
  startRow : Nat
  endRow : Nat
  deriving DecidableEq, Repr

def Selection.contains (s : Selection) (row column : Nat) : Prop :=
  s.startChannel ≤ column ∧ column ≤ s.endChannel ∧ s.startRow ≤ row ∧ row ≤ s.endRow
instance (s : Selection) (row column : Nat) : Decidable (s.contains row column) :=
  inferInstanceAs (Decidable (_ ∧ _ ∧ _ ∧ _))

/-- Int widening matches i16 addition for u8 keys and i8 semitones. -/
def transposeKey (note : Nat) (semitones : Int) : Nat :=
  (min 96 (max 1 ((note : Int) + semitones))).toNat

/-- Empty and Off are distinct from keys in the admitted canonical note profile. -/
def transposeCell (semitones : Int) (c : Cell) : Cell :=
  if 1 ≤ c.note ∧ c.note ≤ 96 then { c with note := transposeKey c.note semitones } else c

def remapSelectedInstrument (fromNumber toNumber : Nat) (c : Cell) : Cell :=
  if c.instrument = fromNumber then { c with instrument := toNumber } else c

def clearFields (notes instruments effects : Bool) (c : Cell) : Cell :=
  { note := if notes then 0 else c.note
    instrument := if instruments then 0 else c.instrument
    effects := if effects then c.effects.map (fun _ => (0, 0)) else c.effects }

def mapSelection (p : Pattern) (s : Selection) (f : Cell → Cell) : Pattern :=
  { p with cells := p.cells.mapIdx (fun index c =>
      if s.contains (index / p.allocated) (index % p.allocated) then f c else c) }

def editSelection (m : Module) (pattern : Nat) (s : Selection) (f : Cell → Cell) :
    Except String (Module × Nat) := do
  let some p := m.patterns[pattern]? | throw "pattern"
  return ({ m with patterns := m.patterns.set pattern (mapSelection p s f) }, 0)

inductive CellEdit where
  | note (value : Nat)
  | instrument (value : Nat)
  | effect (slot effect operand : Nat)
  | clear

def editCellValue (p : Pattern) (edit : CellEdit) (c : Cell) : Except String Cell :=
  match edit with
  | .note n => .ok { c with note := n }
  | .instrument n => .ok { c with instrument := n }
  | .effect slot effect operand =>
    if slot < c.effects.length then .ok { c with effects := c.effects.set slot (effect, operand) }
    else .error "effect_slot"
  | .clear => .ok { effects := List.replicate p.effectSlots (0, 0) }

/-- Column validation precedes row validation, as in Pattern::index. Rectangular storage is admitted. -/
def editCell (m : Module) (pattern row column : Nat) (edit : CellEdit) :
    Except String (Module × Nat) := do
  let some p := m.patterns[pattern]? | throw "pattern"
  if column ≥ p.allocated then throw "channel"
  if row ≥ p.rows then throw "row"
  let some c := p.cells[row * p.allocated + column]? | throw "storage"
  let updated ← editCellValue p edit c
  let changed := { p with cells := p.cells.set (row * p.allocated + column) updated }
  return ({ m with patterns := m.patterns.set pattern changed }, 0)

end Tracker.Edit
