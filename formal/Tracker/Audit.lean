import Lean

open Lean Elab Command

namespace Tracker.Audit

private def declarationModule (env : Environment) (name : Name) : String :=
  match env.getModuleIdxFor? name with
  | some index => env.header.moduleNames[index.toNat]!.toString
  | none => ""

/-- Inspect the environment imported by the proof root, including axiom closure. -/
elab "#tracker_audit" requested:str* : command => do
  let env ← getEnv
  for text in requested do
    let name := text.getString.toName
    let some info := env.find? name
      | throwError "formal audit: missing declaration {name} in proof root"
    unless info.isTheorem do
      throwError "formal audit: {name} is not a theorem"
  let mut records : Array Json := #[]
  for (name, info) in env.constants.toList do
    let origin := declarationModule env name
    if info.isTheorem && name.toString.startsWith "Tracker." &&
        (origin == "Tracker" || origin.startsWith "Tracker.") &&
        !origin.startsWith "Tracker.Audit" then
      let axioms ← collectAxioms name
      let type ← liftTermElabM do
        return (← Meta.ppExpr info.type).pretty
      records := records.push <| Json.mkObj [
        ("declaration", toJson name.toString),
        ("module", toJson origin),
        ("type", toJson type),
        ("axioms", toJson (axioms.map Name.toString))]
  records := records.qsort fun a b => a.compress < b.compress
  let report := Json.mkObj [
    ("schema_version", toJson (1 : Nat)),
    ("lean_version", toJson Lean.versionString),
    ("modules", toJson (env.header.moduleNames.map Name.toString)),
    ("theorems", toJson records)]
  liftIO <| IO.println s!"TRACKER_AUDIT_JSON:{report.compress}"

end Tracker.Audit
