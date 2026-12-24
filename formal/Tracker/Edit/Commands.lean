import Tracker.Edit.Cells
import Tracker.Edit.Structure
import Tracker.Edit.Rows
import Tracker.Edit.Samples

namespace Tracker.Edit
open Tracker.Model

/-- Algebraic representation of reversible editor commands matching production EditCommand. -/
inductive EditCommand where
  | setNote (pattern channel row : Nat) (oldNote newNote : Nat)
  | setInstrument (pattern channel row : Nat) (oldIns newIns : Nat)
  | setEffect (pattern channel row slot : Nat) (oldEff newEff : Nat × Nat)
  | clearCell (pattern channel row : Nat) (oldCell newCell : Cell)
  | setOrder (index oldPatternIdx newPatternIdx : Nat)
  | moveOrder (fromIdx toIdx : Nat)
  | insertRow (pattern row : Nat) (discardedRow : List Cell)
  | deleteRow (pattern row : Nat) (deletedRow : List Cell)
  | replaceModule (oldModule newModule : Module)
  | editInstrumentAndSample (insIdx : Nat) (sampleIdx : Option Nat) (oldIns newIns : Instrument) (oldSample newSample : Option Sample)
  deriving DecidableEq, Repr

/-- Inverting an EditCommand swaps its forward and backward actions. -/
def EditCommand.invert : EditCommand → EditCommand
  | .setNote p ch r old new => .setNote p ch r new old
  | .setInstrument p ch r old new => .setInstrument p ch r new old
  | .setEffect p ch r slot old new => .setEffect p ch r slot new old
  | .clearCell p ch r old new => .clearCell p ch r new old
  | .setOrder idx old new => .setOrder idx new old
  | .moveOrder fromIdx toIdx => .moveOrder toIdx fromIdx
  | .insertRow p r discarded => .deleteRow p r discarded
  | .deleteRow p r deleted => .insertRow p r deleted
  | .replaceModule old new => .replaceModule new old
  | .editInstrumentAndSample insIdx sampleIdx oldIns newIns oldSample newSample =>
    .editInstrumentAndSample insIdx sampleIdx newIns oldIns newSample oldSample

/-- Applies the forward (redo) action of an EditCommand to a module. -/
def EditCommand.applyRedo (cmd : EditCommand) (m : Module) : Except String Module :=
  match cmd with
  | .setNote pattern channel row _ newNote =>
    editCell m pattern row channel (.note newNote) |>.map (·.1)
  | .setInstrument pattern channel row _ newIns =>
    editCell m pattern row channel (.instrument newIns) |>.map (·.1)
  | .setEffect pattern channel row slot _ newEff =>
    editCell m pattern row channel (.effect slot newEff.1 newEff.2) |>.map (·.1)
  | .clearCell pattern channel row _ newCell => do
    let some p := m.patterns[pattern]? | throw "pattern"
    if channel ≥ p.allocated then throw "channel"
    if row ≥ p.rows then throw "row"
    let index := row * p.allocated + channel
    if index ≥ p.cells.length then throw "storage"
    return { m with patterns := m.patterns.set pattern { p with cells := p.cells.set index newCell } }
  | .setOrder index _ newPatternIdx =>
    Tracker.Edit.setOrder m index newPatternIdx |>.map (·.1)
  | .moveOrder fromIdx toIdx =>
    Tracker.Edit.moveOrder m fromIdx toIdx |>.map (·.1)
  | .insertRow pattern row _ =>
    editRow m pattern row true |>.map (·.1)
  | .deleteRow pattern row _ =>
    editRow m pattern row false |>.map (·.1)
  | .replaceModule _ newModule =>
    .ok newModule
  | .editInstrumentAndSample insIdx sampleIdx _ newIns _ newSample => do
    if insIdx ≥ m.instruments.length then throw "instrument"
    let updatedInsts := m.instruments.set insIdx newIns
    let updatedSamples := match sampleIdx, newSample with
      | some sIdx, some s => if sIdx < m.samples.length then m.samples.set sIdx s else m.samples
      | _, _ => m.samples
    return { m with instruments := updatedInsts, samples := updatedSamples }

/-- Applies the backward (undo) action of an EditCommand to a module. -/
def EditCommand.applyUndo (cmd : EditCommand) (m : Module) : Except String Module :=
  match cmd with
  | .setNote pattern channel row oldNote _ =>
    editCell m pattern row channel (.note oldNote) |>.map (·.1)
  | .setInstrument pattern channel row oldIns _ =>
    editCell m pattern row channel (.instrument oldIns) |>.map (·.1)
  | .setEffect pattern channel row slot oldEff _ =>
    editCell m pattern row channel (.effect slot oldEff.1 oldEff.2) |>.map (·.1)
  | .clearCell pattern channel row oldCell _ => do
    let some p := m.patterns[pattern]? | throw "pattern"
    if channel ≥ p.allocated then throw "channel"
    if row ≥ p.rows then throw "row"
    let index := row * p.allocated + channel
    if index ≥ p.cells.length then throw "storage"
    return { m with patterns := m.patterns.set pattern { p with cells := p.cells.set index oldCell } }
  | .setOrder index oldPatternIdx _ =>
    Tracker.Edit.setOrder m index oldPatternIdx |>.map (·.1)
  | .moveOrder fromIdx toIdx =>
    Tracker.Edit.moveOrder m toIdx fromIdx |>.map (·.1)
  | .insertRow pattern row discardedRow => do
    let some p := m.patterns[pattern]? | throw "pattern"
    if row ≥ p.rows then throw "row"
    return { m with patterns := m.patterns.set pattern (undoInsertRowPattern p row discardedRow) }
  | .deleteRow pattern row deletedRow => do
    let some p := m.patterns[pattern]? | throw "pattern"
    if row ≥ p.rows then throw "row"
    return { m with patterns := m.patterns.set pattern (undoDeleteRowPattern p row deletedRow) }
  | .replaceModule oldModule _ =>
    .ok oldModule
  | .editInstrumentAndSample insIdx sampleIdx oldIns _ oldSample _ => do
    if insIdx ≥ m.instruments.length then throw "instrument"
    let updatedInsts := m.instruments.set insIdx oldIns
    let updatedSamples := match sampleIdx, oldSample with
      | some sIdx, some s => if sIdx < m.samples.length then m.samples.set sIdx s else m.samples
      | _, _ => m.samples
    return { m with instruments := updatedInsts, samples := updatedSamples }

/-- Delta command history model matching production UndoHistory. -/
structure CommandHistory where
  undoStack : List EditCommand := []
  redoStack : List EditCommand := []
  limit : Nat := 64
  deriving DecidableEq, Repr

def CommandHistory.push (h : CommandHistory) (cmd : EditCommand) : CommandHistory :=
  { h with
    undoStack := (cmd :: h.undoStack).take h.limit
    redoStack := [] }

def CommandHistory.canUndo (h : CommandHistory) : Bool :=
  !h.undoStack.isEmpty

def CommandHistory.canRedo (h : CommandHistory) : Bool :=
  !h.redoStack.isEmpty

def CommandHistory.undo (h : CommandHistory) (m : Module) : Except String (CommandHistory × Module) :=
  match h.undoStack with
  | [] => throw "empty"
  | cmd :: rest => do
    let undone ← cmd.applyUndo m
    return ({ h with undoStack := rest, redoStack := (cmd :: h.redoStack).take h.limit }, undone)

def CommandHistory.redo (h : CommandHistory) (m : Module) : Except String (CommandHistory × Module) :=
  match h.redoStack with
  | [] => throw "empty"
  | cmd :: rest => do
    let redone ← cmd.applyRedo m
    return ({ h with undoStack := (cmd :: h.undoStack).take h.limit, redoStack := rest }, redone)

/-- Global module storage invariants. -/
def InBoundsCellInstruments (m : Module) : Prop :=
  ∀ p ∈ m.patterns, ∀ c ∈ p.cells, c.instrument = 0 ∨ c.instrument ≤ m.instruments.length

def InBoundsSampleSlots (m : Module) : Prop :=
  ∀ i ∈ m.instruments, ∀ opt ∈ i.slots, ∀ s, opt = some s → s < m.samples.length

def InBoundsNoteMap (m : Module) : Prop :=
  ∀ i ∈ m.instruments, ∀ opt ∈ i.noteMap, ∀ s, opt = some s → s < m.samples.length

def InBoundsOrders (m : Module) : Prop :=
  m.orders.length > 0 ∧ m.patterns.length > 0 ∧ ∀ idx ∈ m.orders, idx < m.patterns.length

def ValidPatternDimensions (m : Module) : Prop :=
  ∀ p ∈ m.patterns, p.rows > 0 ∧ p.allocated ≥ m.active ∧ p.cells.length = p.rows * p.allocated

def ModuleStorageInvariant (m : Module) : Prop :=
  1 ≤ m.active ∧ m.active ≤ 32 ∧
  InBoundsCellInstruments m ∧
  InBoundsSampleSlots m ∧
  InBoundsNoteMap m ∧
  InBoundsOrders m ∧
  ValidPatternDimensions m

end Tracker.Edit
