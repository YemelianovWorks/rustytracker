import Tracker
import Lean

open Lean Tracker.Model

private def obj := Json.mkObj
private def nat (j : Json) (key : String) : Except String Nat := j.getObjValAs? Nat key
private def str (j : Json) (key : String) : Except String String := j.getObjValAs? String key
private def arr (j : Json) (key : String) : Except String (Array Json) := do
  (← j.getObjVal? key).getArr?

private def envelope (e : Envelope) : Json := obj [
  ("points", toJson (e.points.map fun p => [p.1, p.2])), ("point_count", toJson e.pointCount),
  ("sustain", toJson e.sustain), ("loop_start", toJson e.loopStart),
  ("loop_end", toJson e.loopEnd), ("flags", toJson e.flags)]

private def observe (m : Tracker.Model.Module) : Json :=
  obj [("header", obj [("title", toJson (String.ofList m.title)), ("active", toJson m.active),
    ("linear", toJson m.linear), ("is_mod", toJson m.isMod), ("bpm", toJson m.bpm), ("speed", toJson m.speed),
    ("main_volume", toJson m.mainVolume), ("restart", toJson m.restart)]),
    ("orders", toJson m.orders),
    ("patterns", toJson (m.patterns.map fun p => obj [("rows", toJson p.rows),
      ("allocated", toJson p.allocated), ("effect_slots", toJson p.effectSlots),
      ("cells", toJson (p.cells.map fun c => [c.note, c.instrument] ++
        c.effects.flatMap (fun e => [e.1, e.2])))])),
    ("instruments", toJson (m.instruments.map fun i => obj [("name", toJson (String.ofList i.name)),
      ("slots", toJson i.slots), ("note_map", toJson i.noteMap),
      ("volume_envelope", envelope i.volumeEnvelope), ("pan_envelope", envelope i.panEnvelope),
      ("vibrato", toJson [i.vibrato.1, i.vibrato.2.1, i.vibrato.2.2.1, i.vibrato.2.2.2]),
      ("fadeout", toJson i.fadeout)])),
    ("samples", toJson (m.samples.map fun s => obj [("name", toJson (String.ofList s.name)),
      ("bits", toJson s.bits), ("length", toJson s.length), ("loop_start", toJson s.loopStart),
      ("loop_length", toJson s.loopLength), ("loop_kind", toJson (match s.loopKind with
        | .none => 0 | .forward => 1 | .pingPong => 2 : Nat)),
      ("volume", toJson s.volume), ("pan", toJson s.pan), ("finetune", toJson s.finetune),
      ("relative_note", toJson s.relativeNote), ("flags", toJson s.flags),
      ("fadeout", toJson s.fadeout), ("sample_type", toJson s.sampleType), ("pcm", toJson s.pcm)]))]

private def moduleCase (j : Json) : Except String Tracker.Model.Module := do
  let channels ← nat j "channels"
  let rows ← nat j "rows"
  if channels == 0 || channels > 32 || rows == 0 || rows > 64 then throw "module dimensions"
  let title ← str j "title"
  let format ← str j "format"
  let rawCells ← arr j "cells"
  if rawCells.size > rows * channels then throw "cell budget"
  let mut cells := []
  for value in rawCells do
    let fields ← value.getArr?
    if fields.size != 2 then throw "cell arity"
    cells := cells ++ [{ note := (← fields[0]!.getNat?), instrument := (← fields[1]!.getNat?) }]
  let inputs ← arr j "instruments"
  if inputs.size > 2 then throw "instrument budget"
  let mut instruments := []
  let mut samples := []
  for index in [:inputs.size] do
    let i := inputs[index]!
    let sample ← i.getObjVal? "sample"
    let pcm : List Int ← fromJson? (← sample.getObjVal? "pcm")
    if pcm.length > 4096 then throw "PCM budget"
    let name ← str i "name"
    let sampleName ← str sample "name"
    let bits ← nat sample "bits"
    instruments := instruments ++ [{ vacantInstrument with
      name := fixedPrefix 22 name.toList
      slots := some index :: List.replicate 15 none
      noteMap := List.replicate 96 (some index) }]
    samples := samples ++ [{ identity := index, bits, pcm, length := pcm.length, name := fixedPrefix 22 sampleName.toList }]
  return {
    active := channels
    title := fixedPrefix 20 title.toList
    linear := format != "mod"
    isMod := format == "mod"
    instruments := instruments
    samples := samples
    patterns := [{ rows := rows, allocated := channels, cells := cells ++ List.replicate (rows * channels - cells.length) {} }]
  }

private def runCase (j : Json) : Except String Json := do
  match ← str j "op" with
  | "empty" =>
    match makeEmptyModule (← nat j "channels") with
    | some m => return obj [("ok", observe m)]
    | none => return obj [("error", toJson "channels")]
  | "index" =>
    let rows ← nat j "rows"
    let channels ← nat j "channels"
    let row ← nat j "row"
    let column ← nat j "column"
    let p : Pattern := { rows, allocated := channels, cells := [] }
    match p.index row column with
    | some index => return obj [("ok", toJson index)]
    | none => return obj [("error", toJson (if column ≥ channels then "channel" else "row"))]
  | "note" =>
    let octave ← nat j "octave"
    let semitone ← nat j "semitone"
    let raw := octave * 12 + semitone + 1
    match Note.decode raw with
    | some (.key _) => return obj [("ok", toJson raw)]
    | _ => return obj [("error", toJson "note")]
  | "text" =>
    let text := String.ofList (fixedPrefix (← nat j "capacity") (← str j "text").toList)
    return obj [("text", toJson text), ("bytes", toJson text.utf8ByteSize)]
  | "word" =>
    let bits ← nat j "bits"
    let a ← nat j "a"
    let b ← nat j "b"
    let value := if (← str j "kind") == "mul" then checkedMul bits a b else checkedAdd bits a b
    return obj [("value", toJson value)]
  | "module" =>
    let m ← moduleCase j
    let profile := if (← str j "format") == "mod" then Profile.modProTracker else Profile.xmFT2
    return obj [("before", observe m), ("projected", observe (projectInitialFile profile m))]
  | _ => throw "unsupported case"

def main (args : List String) : IO Unit := do
  if args.length != 1 then throw (IO.userError "usage: LeanObserver.lean cases.json")
  let input ← IO.FS.readFile args[0]!
  if input.utf8ByteSize > 1048576 then throw (IO.userError "input budget")
  let result := do
    let cases ← (← Json.parse input).getArr?
    if cases.size > 512 then throw "case count budget"
    cases.mapM runCase
  match result with
  | .error e => throw (IO.userError e)
  | .ok values => (← IO.getStdout).putStrLn (toJson values).compress
