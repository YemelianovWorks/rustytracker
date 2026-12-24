import Tracker.Model.Core

namespace Tracker.Edit
open Tracker.Model

/-- Pattern instrument numbers are one based; zero is the memory sentinel. -/
def insertNumber (index number : Nat) : Nat :=
  if number > index then number + 1 else number

def deleteNumber (index number : Nat) : Nat :=
  if number = index + 1 then 0 else if number > index + 1 then number - 1 else number

def remapCell (f : Nat → Nat) (c : Cell) : Cell := { c with instrument := f c.instrument }
def remapPattern (f : Nat → Nat) (p : Pattern) : Pattern :=
  { p with cells := p.cells.map (remapCell f) }
def remapModule (f : Nat → Nat) (m : Module) : Module :=
  { m with patterns := m.patterns.map (remapPattern f) }

def defaultInstrument (name : List Char) (sample : Option Nat) : Instrument :=
  { vacantInstrument with
    name := fixedPrefix 22 name
    slots := sample :: List.replicate 15 none
    noteMap := List.replicate 96 sample }

/-- No iteration over active channels: every allocated cell participates. -/
def canInsertReferences (m : Module) (index : Nat) : Bool :=
  m.patterns.all (fun p => p.cells.all (fun c => c.instrument ≤ index || c.instrument < 255))

def createInstrument (m : Module) (index : Nat) (name : List Char)
    (sample : Option Nat) : Except String (Module × Nat) := do
  if m.instruments.length ≥ 255 || index > m.instruments.length then throw "instrument"
  if sample.any (fun n => n ≥ m.samples.length) then throw "sample"
  if !canInsertReferences m index then throw "overflow"
  let selected := sample.orElse (fun _ => if m.samples.isEmpty then none else some 0)
  let updated := remapModule (insertNumber index) m
  return ({ updated with instruments := m.instruments.insertIdx index (defaultInstrument name selected) }, index)

def deleteInstrument (m : Module) (index : Nat) : Except String (Module × Nat) := do
  if index ≥ m.instruments.length then throw "instrument"
  let updated := remapModule (deleteNumber index) m
  return ({ updated with instruments := m.instruments.eraseIdx index }, index)

def attachEntry (old : Option Nat) (slot sample : Nat) (entry : Option Nat) : Option Nat :=
  if (old.isSome ∧ entry = old) ∨ (slot = 0 ∧ entry = none) then some sample else entry

def attachInstrument (i : Instrument) (slot sample : Nat) : Instrument :=
  let old := (i.slots[slot]?.getD none)
  { i with
    slots := i.slots.set slot (some sample)
    noteMap := i.noteMap.map (attachEntry old slot sample) }

def attachSample (m : Module) (owner slot sample : Nat) : Except String (Module × Nat) := do
  let some i := m.instruments[owner]? | throw "instrument"
  if slot ≥ 16 then throw "slot"
  if sample ≥ m.samples.length then throw "sample"
  return ({ m with instruments := m.instruments.set owner (attachInstrument i slot sample) }, slot)

structure Snapshot where
  before : Module
  after : Module
  deriving DecidableEq, Repr

/-- Newest first. Only ReplaceModule commands are modeled in this leaf. -/
structure State where
  current : Module
  past : List Snapshot := []
  future : List Snapshot := []
  deriving DecidableEq, Repr

def commit (s : State) (updated : Module) : State :=
  { current := updated
    past := ({ before := s.current, after := updated } :: s.past).take 64
    future := [] }

def applyResult (s : State) : Except String (Module × Nat) → State
  | .error _ => s
  | .ok (updated, _) => commit s updated

def undo (s : State) : State × Bool :=
  match s.past with
  | [] => (s, false)
  | cmd :: rest =>
    ({ current := cmd.before, past := rest, future := (cmd :: s.future).take 64 }, true)

def redo (s : State) : State × Bool :=
  match s.future with
  | [] => (s, false)
  | cmd :: rest =>
    ({ current := cmd.after, past := (cmd :: s.past).take 64, future := rest }, true)

end Tracker.Edit
