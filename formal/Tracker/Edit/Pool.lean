import Tracker.Edit.Model

namespace Tracker.Edit
open Tracker.Model

/-- Global pool positions are zero based; absence is Option.none, not index zero. -/
def insertSampleIndex (index reference : Nat) : Nat :=
  if reference < index then reference else reference + 1

def insertSampleRef (index : Nat) (entry : Option Nat) : Option Nat :=
  entry.map (insertSampleIndex index)

def deleteSampleRef (index : Nat) (entry : Option Nat) : Option Nat :=
  entry.bind (fun reference =>
    if reference = index then none
    else some (if reference > index then reference - 1 else reference))

def mapSampleReferences (f : Option Nat → Option Nat) (i : Instrument) : Instrument :=
  { i with slots := i.slots.map f, noteMap := i.noteMap.map f }

/-- Production fills a zero length from PCM but preserves an explicit nonzero length. -/
def normalizeNewSample (sample : Sample) : Sample :=
  { sample with length := if sample.length = 0 then sample.pcm.length else sample.length }

def createSample (m : Module) (index : Nat) (sample : Sample) : Except String (Module × Nat) := do
  if index > m.samples.length then throw "sample"
  return ({ m with
    samples := m.samples.insertIdx index (normalizeNewSample sample)
    instruments := m.instruments.map (mapSampleReferences (insertSampleRef index)) }, index)

def deleteSample (m : Module) (index : Nat) : Except String (Module × Nat) := do
  if index ≥ m.samples.length then throw "sample"
  return ({ m with
    samples := m.samples.eraseIdx index
    instruments := m.instruments.map (mapSampleReferences (deleteSampleRef index)) }, index)

end Tracker.Edit
