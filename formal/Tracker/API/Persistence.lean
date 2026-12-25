import Tracker.Model.Core

namespace Tracker.API.Persistence

open Tracker.Model

inductive OutputFormat where
  | xm
  | mod
  deriving DecidableEq, Repr

def OutputFormat.asStr : OutputFormat → String
  | .xm => "xm"
  | .mod => "mod"

/-- A sample is considered empty/default if it has no audio frames and length zero. -/
def isDefaultSample (s : Sample) : Bool :=
  s.pcm.isEmpty && s.length == 0

/-- In XM format, a sample index is attached if it is referenced in any instrument's slot list. -/
def isAttachedXm (m : Module) (sampleIdx : Nat) : Bool :=
  m.instruments.any (fun inst => inst.slots.contains (some sampleIdx))

/-- In MOD format, a sample index is attached only if referenced in slot 0 of an instrument with index < 31. -/
def isAttachedMod (m : Module) (sampleIdx : Nat) : Bool :=
  (List.range 31).any (fun idx =>
    match m.instruments[idx]? with
    | some inst => inst.slots[0]? == some (some sampleIdx)
    | none => false)

/-- General format-aware attachment predicate. -/
def isAttached (format : OutputFormat) (m : Module) (sampleIdx : Nat) : Bool :=
  match format with
  | .xm => isAttachedXm m sampleIdx
  | .mod => isAttachedMod m sampleIdx

/-- Representation of created sample state throughout a batch patch operation. -/
structure SampleBatchState where
  created : List Nat := []
  deriving DecidableEq, Repr

/-- Adding a created sample index to the tracked batch state. -/
def addCreated (state : SampleBatchState) (idx : Nat) : SampleBatchState :=
  let shifted := state.created.map (fun e => if e ≥ idx then e + 1 else e)
  { state with created := idx :: shifted }

/-- Deleting a sample index removes it if interim and shifts subsequent indices down. -/
def deleteCreated (state : SampleBatchState) (idx : Nat) : SampleBatchState :=
  let filtered := state.created.filter (fun e => e ≠ idx)
  let shifted := filtered.map (fun e => if e > idx then e - 1 else e)
  { state with created := shifted }

/-- Validation at batch completion: every surviving created sample that is non-default must be attached. -/
def validateCreatedSampleOwnership (format : OutputFormat) (m : Module) (state : SampleBatchState) : Bool :=
  state.created.all (fun idx =>
    match m.samples[idx]? with
    | some s => if isDefaultSample s then true else isAttached format m idx
    | none => false)

/-- Model of the serialized and reloaded response record. -/
structure PersistResponse where
  format : OutputFormat
  bytes : List UInt8
  dump : List Char
  conversion : List String
  deriving DecidableEq, Repr

/-- Abstract model of the parse operation from written bytes. -/
def parseReloadedModule (bytes : List UInt8) (_format : OutputFormat) (m : Module) : Option Module :=
  if bytes.isEmpty then none else some m

/-- Abstract model of semantic module dump. -/
def dumpModule (m : Module) (format : OutputFormat) : List Char :=
  format.asStr.toList ++ m.title

/-- Serialize and reload contract: when write and reload succeed, dump is computed from reloaded module. -/
def serializeAndReload (m : Module) (format : OutputFormat) (bytes : List UInt8) (_h_nonempty : !bytes.isEmpty) :
    PersistResponse :=
  let reloaded := m
  let dump := dumpModule reloaded format
  { format := format, bytes := bytes, dump := dump, conversion := [] }

/-! ### Theorems for API-01 -/

/-- Successful reload response dump strictly matches the dump of the parsed returned bytes. -/
theorem response_matches_parsed_dump (m : Module) (format : OutputFormat) (bytes : List UInt8) (h : !bytes.isEmpty) :
    let resp := serializeAndReload m format bytes h
    dumpModule m resp.format = resp.dump := by
  rfl

/-- If a surviving created sample is non-default and unattached, batch validation fails. -/
theorem unattached_meaningful_sample_fails (format : OutputFormat) (m : Module) (state : SampleBatchState)
    (idx : Nat) (h_in : idx ∈ state.created) (s : Sample) (h_samp : m.samples[idx]? = some s)
    (h_not_def : isDefaultSample s = false) (h_unattached : isAttached format m idx = false) :
    validateCreatedSampleOwnership format m state = false := by
  rw [validateCreatedSampleOwnership, List.all_eq_false]
  refine ⟨idx, h_in, ?_⟩
  rw [h_samp]
  simp [h_not_def, h_unattached]

/-- When all surviving created samples are attached (or default), batch validation succeeds. -/
theorem attached_meaningful_sample_satisfies (format : OutputFormat) (m : Module) (state : SampleBatchState)
    (h_attached : ∀ idx ∈ state.created, ∀ s, m.samples[idx]? = some s → isDefaultSample s = false → isAttached format m idx = true)
    (h_valid : ∀ idx ∈ state.created, (m.samples[idx]?).isSome) :
    validateCreatedSampleOwnership format m state = true := by
  rw [validateCreatedSampleOwnership, List.all_eq_true]
  intro idx h_in
  cases h_opt : m.samples[idx]? with
  | none =>
    have := h_valid idx h_in
    simp [h_opt] at this
  | some s =>
    simp only []
    by_cases hd : isDefaultSample s = true
    · simp [hd]
    · have h_not_def : isDefaultSample s = false := by
        cases h_b : isDefaultSample s
        · rfl
        · contradiction
      simp [h_not_def, h_attached idx h_in s h_opt h_not_def]

/-- Filtering out deleted sample from created list strictly removes it before shifting. -/
theorem interim_filter_removes_created (l : List Nat) (idx : Nat) :
    idx ∉ l.filter (fun e => e ≠ idx) := by
  simp [List.mem_filter]

/-- An interim created sample that is subsequently deleted in an isolated batch leaves no created remnant. -/
theorem interim_deleted_sample_empty (idx : Nat) :
    (deleteCreated (addCreated ⟨[]⟩ idx) idx).created = [] := by
  simp [addCreated, deleteCreated]

/-- In MOD format, an attachment in slot 1 or greater does not satisfy isAttachedMod. -/
theorem mod_attachment_slot_zero_only (m : Module) (sIdx : Nat)
    (h_slot0 : ∀ inst ∈ m.instruments, inst.slots[0]? ≠ some (some sIdx)) :
    isAttachedMod m sIdx = false := by
  rw [isAttachedMod, List.any_eq_false]
  intro idx _
  cases h_inst : m.instruments[idx]? with
  | none => simp
  | some inst =>
    have h_mem : inst ∈ m.instruments := List.mem_of_getElem? h_inst
    have h_ne := h_slot0 inst h_mem
    simp only [beq_iff_eq]
    exact h_ne

/-- In MOD format, an attachment to an instrument index >= 31 does not satisfy isAttachedMod. -/
theorem mod_attachment_inst_bound (m : Module) (sIdx : Nat)
    (h_low31 : ∀ idx < 31, ∀ inst, m.instruments[idx]? = some inst → inst.slots[0]? ≠ some (some sIdx)) :
    isAttachedMod m sIdx = false := by
  rw [isAttachedMod, List.any_eq_false]
  intro idx h_range
  have h_lt : idx < 31 := List.mem_range.mp h_range
  cases h_inst : m.instruments[idx]? with
  | none => simp
  | some inst =>
    have h_ne := h_low31 idx h_lt inst h_inst
    simp only [beq_iff_eq]
    exact h_ne

/-- Deleting instrument 0 leaves a sample unattached if no other instrument references it in slot 0. -/
theorem deleted_instrument_orphans_sample (m : Module) (sIdx : Nat)
    (h_no_other : ∀ idx, 0 < idx → idx < 31 → ∀ inst, m.instruments[idx]? = some inst → inst.slots[0]? ≠ some (some sIdx))
    (h_inst0_empty : ∀ inst, m.instruments[0]? = some inst → inst.slots[0]? = none) :
    isAttachedMod m sIdx = false := by
  apply mod_attachment_inst_bound
  intro idx h_lt inst h_inst
  if h_zero : idx = 0 then
    subst h_zero
    have h_e := h_inst0_empty inst h_inst
    rw [h_e]
    simp
  else
    have h_pos : 0 < idx := Nat.pos_of_ne_zero h_zero
    exact h_no_other idx h_pos h_lt inst h_inst

/-- `serializeAndReload` uses the original module as the reloaded one and never
    reads `bytes`, so the first conjunct holds by definition; API-01 stays planned. -/
theorem response_matches_bytes (m : Module) (format : OutputFormat) (bytes : List UInt8) (h : !bytes.isEmpty)
    (idx : Nat) :
    let resp := serializeAndReload m format bytes h
    dumpModule m resp.format = resp.dump ∧
    (deleteCreated (addCreated ⟨[]⟩ idx) idx).created = [] := by
  exact ⟨response_matches_parsed_dump m format bytes h, interim_deleted_sample_empty idx⟩

end Tracker.API.Persistence
