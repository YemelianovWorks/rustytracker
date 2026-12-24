import Tracker.Edit.Tracks

namespace Tracker.Edit
open Tracker.Model

/-- Newly vacated cells use the pattern's actual number of effect slots. -/
def rowBlank (p : Pattern) : Cell := { effects := List.replicate p.effectSlots (0, 0) }

def rowRead (p : Pattern) (row column : Nat) : Cell :=
  p.cells[row * p.allocated + column]?.getD (rowBlank p)

def rowInsertCell (p : Pattern) (index row column : Nat) : Cell :=
  if row = index then rowBlank p
  else rowRead p (if index < row then row - 1 else row) column

def rowDeleteCell (p : Pattern) (index row column : Nat) : Cell :=
  if row = p.rows - 1 then rowBlank p
  else rowRead p (if index ≤ row then row + 1 else row) column

def insertRowPattern (p : Pattern) (index : Nat) : Pattern :=
  { p with cells := buildCells p.rows p.allocated (rowInsertCell p index) }

def deleteRowPattern (p : Pattern) (index : Nat) : Pattern :=
  { p with cells := buildCells p.rows p.allocated (rowDeleteCell p index) }

/-- This is only the discarded/deleted row, not a whole-pattern snapshot. -/
def captureRow (p : Pattern) (row : Nat) : List Cell :=
  (List.range p.allocated).map (rowRead p row)

def undoRowInsertCell (p : Pattern) (index : Nat) (saved : List Cell) (row column : Nat) : Cell :=
  if row = p.rows - 1 then saved[column]?.getD (rowBlank p)
  else rowRead p (if index ≤ row then row + 1 else row) column

def undoRowDeleteCell (p : Pattern) (index : Nat) (saved : List Cell) (row column : Nat) : Cell :=
  if row = index then saved[column]?.getD (rowBlank p)
  else rowRead p (if index < row then row - 1 else row) column

def undoInsertRowPattern (p : Pattern) (index : Nat) (saved : List Cell) : Pattern :=
  { p with cells := buildCells p.rows p.allocated (undoRowInsertCell p index saved) }

def undoDeleteRowPattern (p : Pattern) (index : Nat) (saved : List Cell) : Pattern :=
  { p with cells := buildCells p.rows p.allocated (undoRowDeleteCell p index saved) }

def editRow (m : Module) (pattern index : Nat) (insert : Bool) : Except String (Module × Nat) := do
  let some p := m.patterns[pattern]? | throw "pattern"
  if index ≥ p.rows then throw "row"
  let changed := if insert then insertRowPattern p index else deleteRowPattern p index
  return ({ m with patterns := m.patterns.set pattern changed }, 0)

end Tracker.Edit
