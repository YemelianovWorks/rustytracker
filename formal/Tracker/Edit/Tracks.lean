import Tracker.Edit.Model

namespace Tracker.Edit
open Tracker.Model

def insertTrackWidth (active allocated : Nat) : Nat :=
  if allocated = active then allocated + 1 else allocated

def deleteTrackWidth (active allocated : Nat) : Nat :=
  if allocated = active then allocated - 1 else allocated

/-- Fresh coordinate generation uses mathematical row-major storage. -/
def buildCells (rows width : Nat) (cell : Nat → Nat → Cell) : List Cell :=
  (List.range (rows * width)).map (fun position => cell (position / width) (position % width))

def insertTrackCell (p : Pattern) (active index row column : Nat) : Cell :=
  if column = index then {}
  else p.cells[row * p.allocated +
    (if index < column ∧ column ≤ active then column - 1 else column)]?.getD {}

def deleteTrackCell (p : Pattern) (active index row column : Nat) : Cell :=
  if column = active - 1 then {}
  else p.cells[row * p.allocated +
    (if index ≤ column ∧ column < active - 1 then column + 1 else column)]?.getD {}

def insertTrackPattern (p : Pattern) (active index : Nat) : Pattern :=
  let width := insertTrackWidth active p.allocated
  { p with allocated := width, cells := buildCells p.rows width (insertTrackCell p active index) }

def deleteTrackPattern (p : Pattern) (active index : Nat) : Pattern :=
  let width := deleteTrackWidth active p.allocated
  { p with allocated := width, cells := buildCells p.rows width (deleteTrackCell p active index) }

/-- Effect-slot two / rectangular-storage profile. Later hidden columns are not admission candidates. -/
def insertTrackPatternChecked (p : Pattern) (active index : Nat) : Except String Pattern := do
  if p.allocated < active then throw "channel"
  if p.allocated > active && !(List.range p.rows).all (fun row =>
      p.cells[row * p.allocated + active]?.getD {} == ({} : Cell)) then throw "occupied"
  return insertTrackPattern p active index

def deleteTrackPatternChecked (p : Pattern) (active index : Nat) : Except String Pattern := do
  if p.allocated < active then throw "channel"
  return deleteTrackPattern p active index

def insertTrack (m : Module) (index : Nat) : Except String (Module × Nat) := do
  if m.active ≥ 32 then throw "channel_count"
  if index > m.active then throw "channel"
  let patterns ← m.patterns.mapM (fun p => insertTrackPatternChecked p m.active index)
  return ({ m with active := m.active + 1, patterns }, index)

def deleteTrack (m : Module) (index : Nat) : Except String (Module × Nat) := do
  if m.active ≤ 1 then throw "channel_count"
  if index ≥ m.active then throw "channel"
  let patterns ← m.patterns.mapM (fun p => deleteTrackPatternChecked p m.active index)
  return ({ m with active := m.active - 1, patterns }, index)

end Tracker.Edit
