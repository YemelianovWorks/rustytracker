import Tracker
import Lean
open Lean Tracker.Model Tracker.Edit
private def obj := Json.mkObj
private def nat (j : Json) (key : String) : Except String Nat := j.getObjValAs? Nat key

private def fixture (j : Json) : Except String Tracker.Model.Module := do
  let sampleCount ← nat j "samples"
  let instrumentCount ← nat j "instruments"
  let allocated : List Nat ← fromJson? (← j.getObjVal? "allocated")
  let refs : List Nat ← fromJson? (← j.getObjVal? "refs")
  let active ← nat j "active"
  let rows := (j.getObjValAs? Nat "initial_rows").toOption.getD 2
  let effectSlots := (j.getObjValAs? Nat "effect_slots").toOption.getD 2
  let blankSpare := (j.getObjValAs? Bool "blank_spare").toOption.getD false
  let occupiedRow := (j.getObjValAs? Nat "occupied_row").toOption
  let assetRefs : Option (List (Option Nat)) :=
    ((j.getObjVal? "asset_refs").bind fromJson?).toOption
  let samples : List Sample := (List.range sampleCount).map (fun i =>
    if i = 0 then { identity := i, name := "Named-empty".toList }
    else {
      identity := i, name := "PCM16".toList, bits := 16, pcm := [-32768, 7, 32767]
      length := 3, loopKind := .forward, loopStart := 1, loopLength := 2 })
  let instruments := (List.range instrumentCount).map (fun i =>
    let sample := if sampleCount = 0 then none else some (i % sampleCount)
    let inst := { defaultInstrument s!"Voice-{i}".toList sample with
      noteMap := none :: List.replicate 95 sample }
    match assetRefs with
    | none => inst
    | some entries => { inst with
        slots := (List.range 16).map (fun n => entries[n % entries.length]?.getD none)
        noteMap := (List.range 96).map (fun n => entries[n % entries.length]?.getD none) })
  let patterns : List Pattern := allocated.map (fun channels =>
    { rows, allocated := channels, effectSlots, cells := (List.range (rows * channels)).map (fun p =>
      if blankSpare && p % channels == active && occupiedRow != some (p / channels) then ({} : Cell) else {
        note := if p % 2 = 0 then 49 else 121
        instrument := refs[p % refs.length]?.getD 0
        effects := (List.range effectSlots).map (fun slot =>
          if slot = 0 then (p % 256, 7) else if slot = 1 then (8, 9) else ((p + slot) % 256, slot + 10)) }) })
  return {
    active, title := "Edit-fixture".toList
    samples, instruments, patterns
    orders := ((j.getObjVal? "orders").bind fromJson?).toOption.getD [0] }

private def optionalNat (j : Json) (key : String) : Except String (Option Nat) := do
  fromJson? (← j.getObjVal? key)

private def step (s : State) (j : Json) : Except String (State × Json) := do
  let op : String ← j.getObjValAs? String "op"
  if op = "undo" then
    let (next, ok) := undo s
    return (next, obj [("ok", toJson ok)])
  if op = "redo" then
    let (next, ok) := redo s
    return (next, obj [("ok", toJson ok)])
  let selection : Selection := {
    startChannel := (j.getObjValAs? Nat "start_channel").toOption.getD 0
    endChannel := (j.getObjValAs? Nat "end_channel").toOption.getD 0
    startRow := (j.getObjValAs? Nat "start_row").toOption.getD 0
    endRow := (j.getObjValAs? Nat "end_row").toOption.getD 0 }
  let result ← match op with
    | "create" => pure (createInstrument s.current
        ((← optionalNat j "index").getD s.current.instruments.length)
        "Inserted-я".toList (← optionalNat j "sample"))
    | "delete" => pure (deleteInstrument s.current (← nat j "index"))
    | "attach" => pure (attachSample s.current (← nat j "owner") (← nat j "slot") (← nat j "sample"))
    | "sample_create" => do
      let empty : Bool ← j.getObjValAs? Bool "empty"
      let sample : Sample := {
        identity := 1000, name := (if empty then "Named-new-empty" else "New-я").toList
        bits := if empty then 8 else 16
        pcm := if empty then [] else [-7, 0, 7, 99]
        length := (← nat j "length") }
      pure (createSample s.current ((← optionalNat j "index").getD s.current.samples.length) sample)
    | "sample_delete" => pure (deleteSample s.current (← nat j "index"))
    | "set_note" => pure (editCell s.current (← nat j "pattern") (← nat j "row") (← nat j "channel") (.note (← nat j "note")))
    | "set_instrument" => pure (editCell s.current (← nat j "pattern") (← nat j "row") (← nat j "channel") (.instrument (← nat j "instrument")))
    | "set_effect" => pure (editCell s.current (← nat j "pattern") (← nat j "row") (← nat j "channel") (.effect (← nat j "slot") (← nat j "effect") (← nat j "operand")))
    | "clear_cell" => pure (editCell s.current (← nat j "pattern") (← nat j "row") (← nat j "channel") .clear)
    | "transpose" => pure (editSelection s.current (← nat j "pattern") selection (transposeCell (← j.getObjValAs? Int "semitones")))
    | "remap" => pure (editSelection s.current (← nat j "pattern") selection (remapSelectedInstrument (← nat j "from") (← nat j "to")))
    | "clear_selection" => pure (editSelection s.current (← nat j "pattern") selection (clearFields (← j.getObjValAs? Bool "notes") (← j.getObjValAs? Bool "instruments") (← j.getObjValAs? Bool "effects")))
    | "order_duplicate" => pure (duplicateOrder s.current (← nat j "index"))
    | "order_delete" => pure (deleteOrder s.current (← nat j "index"))
    | "order_set" => pure (setOrder s.current (← nat j "index") (← nat j "target"))
    | "order_move" => pure (moveOrder s.current (← nat j "index") (← nat j "target"))
    | "pattern_create" => pure (createPattern s.current ((← optionalNat j "rows").getD 64))
    | "pattern_delete" => pure (deletePattern s.current (← nat j "index"))
    | "row_insert" => pure (editRow s.current (← nat j "pattern") (← nat j "row") true)
    | "row_delete" => pure (editRow s.current (← nat j "pattern") (← nat j "row") false)
    | "track_insert" => pure (insertTrack s.current (← nat j "index"))
    | "track_delete" => pure (deleteTrack s.current (← nat j "index"))
    | "sample_loop" => do
      let kindNum ← nat j "kind"
      let kind := match kindNum with
        | 1 => LoopKind.forward
        | 2 => LoopKind.pingPong
        | _ => LoopKind.none
      pure (editSampleLoop s.current (← nat j "index") kind (← nat j "loop_start") (← nat j "loop_length"))
    | "sample_crop" => pure (editSampleCrop s.current (← nat j "index") (← nat j "start") (← nat j "finish"))
    | "sample_reverse" => pure (editSampleReverse s.current (← nat j "index"))
    | _ => throw "unknown operation"
  return (applyResult s result, match result with
    | .ok (_, n) => obj [("ok", toJson n)]
    | .error e => obj [("error", toJson e)])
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
      ("bits", toJson s.bits), ("length", toJson s.length), ("frame_count", toJson s.pcm.length), ("loop_start", toJson s.loopStart),
      ("loop_length", toJson s.loopLength), ("loop_kind", toJson (match s.loopKind with
        | .none => 0 | .forward => 1 | .pingPong => 2 : Nat)),
      ("volume", toJson s.volume), ("pan", toJson s.pan), ("finetune", toJson s.finetune),
      ("relative_note", toJson s.relativeNote), ("flags", toJson s.flags),
      ("fadeout", toJson s.fadeout), ("sample_type", toJson s.sampleType), ("pcm", toJson s.pcm)]))]


private def runCase (j : Json) : Except String Json := do
  let mut s : State := { current := (← fixture j) }
  let mut trace := #[obj [("module", observe s.current), ("undo", toJson false), ("redo", toJson false)]]
  let operations ← (← j.getObjVal? "operations").getArr?
  for op in operations do
    let (next, result) ← step s op
    s := next
    trace := trace.push (obj [("result", result), ("module", observe s.current),
      ("undo", toJson (!s.past.isEmpty)), ("redo", toJson (!s.future.isEmpty))])
  return obj [("id", (← j.getObjVal? "id")), ("trace", toJson trace)]

def main (args : List String) : IO UInt32 := do
  try
    let some path := args.head? | throw (IO.userError "input")
    let input ← IO.FS.readFile path
    let json ← IO.ofExcept (Json.parse input)
    let cases ← IO.ofExcept json.getArr?
    let output ← IO.ofExcept (cases.mapM runCase)
    (← IO.getStdout).putStrLn (toJson output).compress
    return 0
  catch error =>
    (← IO.getStderr).putStrLn error.toString
    return 1
