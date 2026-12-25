import Tracker.Edit.Pool

namespace Tracker.Edit
open Tracker.Model

/-- Relocate loop boundaries after cropping to `start..finish`. If the loop was entirely
    contained in `[start, finish]`, shift its start by `start`; otherwise disable it. -/
def cropLoop (kind : LoopKind) (start finish loopStart loopLength : Nat) : LoopKind × Nat × Nat :=
  if kind ≠ .none ∧ loopLength > 0 then
    if start ≤ loopStart ∧ loopStart + loopLength ≤ finish then
      (kind, loopStart - start, loopLength)
    else
      (.none, 0, 0)
  else
    (.none, 0, 0)

/-- Slices PCM frames to `start..finish`, updates advertised length, and relocates the loop. -/
def cropSample (s : Sample) (start finish : Nat) : Except String Sample :=
  if start > finish || finish > s.pcm.length then
    .error "range"
  else
    let croppedPcm := (s.pcm.drop start).take (finish - start)
    let (loopKind, loopStart, loopLength) := cropLoop s.loopKind start finish s.loopStart s.loopLength
    let newLen := finish - start
    .ok { s with
      pcm := croppedPcm
      length := newLen
      loopKind := loopKind
      loopStart := loopStart
      loopLength := loopLength }

/-- Symmetric loop relocation when reversing sample playback frames. -/
def reverseLoop (kind : LoopKind) (frameCount loopStart loopLength : Nat) : Nat :=
  if kind ≠ .none ∧ loopStart + loopLength ≤ frameCount then
    frameCount - (loopStart + loopLength)
  else loopStart

/-- Reverses PCM frame sequence and symmetrically relocates loop points. -/
def reverseSample (s : Sample) : Sample :=
  let frameCount := s.pcm.length
  let loopStart := reverseLoop s.loopKind frameCount s.loopStart s.loopLength
  { s with
    pcm := s.pcm.reverse
    loopStart := loopStart }

/-- Validates and updates loop kind and points on a sample. -/
def setSampleLoop (s : Sample) (kind : LoopKind) (loopStart loopLength : Nat) : Except String Sample :=
  if kind ≠ .none then
    if s.pcm.length = 0 || loopLength = 0 then
      .error "loop"
    else if loopStart + loopLength > s.pcm.length then
      .error "loop"
    else
      .ok { s with loopKind := kind, loopStart := loopStart, loopLength := loopLength }
  else
    .ok { s with loopKind := .none, loopStart := 0, loopLength := 0 }

def editSampleLoop (m : Module) (index : Nat) (kind : LoopKind) (loopStart loopLength : Nat) :
    Except String (Module × Nat) := do
  let some s := m.samples[index]? | throw "sample"
  let updated ← setSampleLoop s kind loopStart loopLength
  return ({ m with samples := m.samples.set index updated }, index)

def editSampleCrop (m : Module) (index : Nat) (start finish : Nat) : Except String (Module × Nat) := do
  let some s := m.samples[index]? | throw "sample"
  let updated ← cropSample s start finish
  return ({ m with samples := m.samples.set index updated }, index)

def editSampleReverse (m : Module) (index : Nat) : Except String (Module × Nat) := do
  let some s := m.samples[index]? | throw "sample"
  let updated := reverseSample s
  return ({ m with samples := m.samples.set index updated }, index)

end Tracker.Edit
