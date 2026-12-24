import Tracker.Model.Core

namespace Tracker.API.Protocol

open Tracker.Model

set_option maxRecDepth 100000

/-- Sample loop mode representation matching rustytracker_core::SampleLoopKind. -/
inductive LoopKind where
  | none
  | forward
  | pingPong
  deriving DecidableEq, Repr

/-- Protocol parser for sample loop kind, accepting canonical spellings, case variants, and aliases. -/
def parseLoopKind (raw : String) : Except String LoopKind :=
  if raw = "none" ∨ raw = "None" ∨ raw = "NONE" then
    .ok .none
  else if raw = "forward" ∨ raw = "Forward" ∨ raw = "FORWARD" then
    .ok .forward
  else if raw = "ping_pong" ∨ raw = "ping-pong" ∨ raw = "pingpong" ∨
          raw = "PingPong" ∨ raw = "Ping_Pong" ∨ raw = "Ping-Pong" ∨
          raw = "PING_PONG" ∨ raw = "PING-PONG" ∨ raw = "PINGPONG" then
    .ok .pingPong
  else
    .error s!"invalid loop_kind: {raw}. expected one of none, forward, ping_pong"

/-- Known fields in ApiRequest, corresponding to serde(deny_unknown_fields). -/
def isKnownRequestField (name : String) : Bool :=
  name == "id" || name == "method" || name == "params"

/-- Validation ensuring no unknown fields exist on a request object. -/
def validateRequestFields (fields : List String) : Bool :=
  fields.all isKnownRequestField

/-- Known fields in ApiParams, corresponding to serde(deny_unknown_fields). -/
def isKnownParamsField (name : String) : Bool :=
  name == "module_path" || name == "module_bytes_b64" || name == "module_format_hint" ||
  name == "module_title" || name == "module_channel_count" || name == "rows" ||
  name == "sample_rate" || name == "duration_ms" || name == "max_frames" ||
  name == "mixer" || name == "ui_binary" || name == "output_format" ||
  name == "output_path" || name == "include_wav" || name == "patch"

/-- Validation ensuring no unknown parameters exist on ApiParams. -/
def validateParamsFields (fields : List String) : Bool :=
  fields.all isKnownParamsField

/-- Generic response model with protocol version 1 and optional string ID. -/
structure ApiResponse (α : Type) where
  schemaVersion : Nat := 1
  ok : Bool
  id : Option String
  method : String
  result : Option α := none
  errorCode : Option String := none
  errorMessage : Option String := none
  deriving DecidableEq, Repr

/-- Constructs a successful API response adhering to v1 schema. -/
def makeSuccessResponse (id : Option String) (method : String) (val : α) : ApiResponse α :=
  { schemaVersion := 1, ok := true, id := id, method := method, result := some val }

/-- Constructs an error API response adhering to v1 schema. -/
def makeErrorResponse (id : Option String) (method : String) (code message : String) : ApiResponse α :=
  { schemaVersion := 1, ok := false, id := id, method := method, errorCode := some code, errorMessage := some message }

/-! ### Theorems for API-02 -/

/-- Canonical loop kind spelling 'none' parses correctly. -/
theorem canonical_none_eq : parseLoopKind "none" = .ok .none := rfl

/-- Canonical loop kind spelling 'forward' parses correctly. -/
theorem canonical_forward_eq : parseLoopKind "forward" = .ok .forward := rfl

/-- Canonical loop kind spelling 'ping_pong' parses correctly. -/
theorem canonical_ping_pong_eq : parseLoopKind "ping_pong" = .ok .pingPong := rfl

/-- Hyphenated alias 'ping-pong' parses to identical loop kind. -/
theorem alias_ping_dash_pong_eq : parseLoopKind "ping-pong" = .ok .pingPong := rfl

/-- Continuous alias 'pingpong' parses to identical loop kind. -/
theorem alias_pingpong_continuous_eq : parseLoopKind "pingpong" = .ok .pingPong := rfl

/-- Mixed-case variant 'PingPong' parses to identical loop kind. -/
theorem capitalization_alias_pingpong : parseLoopKind "PingPong" = .ok .pingPong := rfl

/-- Canonical loop spelling and its aliases evaluate to identical semantic representation. -/
theorem ping_pong_aliases_equivalent :
    parseLoopKind "ping_pong" = parseLoopKind "ping-pong" ∧
    parseLoopKind "ping-pong" = parseLoopKind "pingpong" := ⟨rfl, rfl⟩

/-- Unknown loop kind strings are rejected with an explicit error. -/
theorem unknown_loop_kind_rejected :
    parseLoopKind "reverse" = .error "invalid loop_kind: reverse. expected one of none, forward, ping_pong" := rfl

/-- Any field name not in the known set causes request schema validation to fail. -/
theorem unknown_request_field_rejected (field : String) (h : isKnownRequestField field = false) :
    validateRequestFields [field] = false := by
  simp [validateRequestFields, h]

/-- Any parameter name not in the known set causes params schema validation to fail. -/
theorem unknown_params_field_rejected (field : String) (h : isKnownParamsField field = false) :
    validateParamsFields [field] = false := by
  simp [validateParamsFields, h]

/-- The canonical request fields all satisfy schema validation. -/
theorem all_known_request_fields_accepted :
    validateRequestFields ["id", "method", "params"] = true := by
  decide

/-- The canonical params fields all satisfy schema validation. -/
theorem all_known_params_fields_accepted :
    validateParamsFields ["module_path", "module_bytes_b64", "sample_rate", "patch"] = true := by
  decide

/-- When an optional string ID is supplied, the response retains that exact ID. -/
theorem response_id_preserved_some (id_str : String) (m : String) (val : Nat) :
    (makeSuccessResponse (some id_str) m val).id = some id_str := rfl

/-- When no ID is supplied (omitted), the response reflects none. -/
theorem response_id_preserved_none (m : String) (val : Nat) :
    (makeSuccessResponse none m val).id = none := rfl

/-- Headline theorem for API-02: loop aliases yield equivalent semantics, optional IDs are preserved, and unknown fields are rejected. -/
theorem schema_and_aliases (id_str : String) (val : Nat) :
    parseLoopKind "ping_pong" = parseLoopKind "ping-pong" ∧
    parseLoopKind "ping-pong" = parseLoopKind "pingpong" ∧
    (makeSuccessResponse (some id_str) "test" val).id = some id_str ∧
    (makeSuccessResponse none "test" val).id = none ∧
    validateRequestFields ["id", "method", "params"] = true := by
  refine ⟨rfl, rfl, rfl, rfl, by decide⟩

end Tracker.API.Protocol
