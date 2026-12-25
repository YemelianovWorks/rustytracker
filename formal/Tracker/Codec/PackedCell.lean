namespace Tracker.Codec

/-- Structural representation of an XM packed cell bitmask. -/
structure CellMask where
  hasNote : Bool
  hasInstrument : Bool
  hasVolume : Bool
  hasEffectType : Bool
  hasEffectParam : Bool
deriving Repr, DecidableEq

/-- Construct the packed header byte: 0x80 bitmask with 5 field flags. -/
def CellMask.toByte (m : CellMask) : UInt8 :=
  UInt8.ofNat (128 +
  (if m.hasNote then 1 else 0) +
  (if m.hasInstrument then 2 else 0) +
  (if m.hasVolume then 4 else 0) +
  (if m.hasEffectType then 8 else 0) +
  (if m.hasEffectParam then 16 else 0))

/-- Parse an XM cell mask byte: accepted range [128, 160). -/
def parseMask (n : Nat) : Option CellMask :=
  if 128 ≤ n ∧ n < 160 then
    let d := n - 128
    some {
      hasNote := d % 2 == 1,
      hasInstrument := (d / 2) % 2 == 1,
      hasVolume := (d / 4) % 2 == 1,
      hasEffectType := (d / 8) % 2 == 1,
      hasEffectParam := (d / 16) % 2 == 1
    }
  else none

/-- Parsing the byte representation of any valid mask restores the exact mask. -/
theorem parse_toByte_roundtrip (m : CellMask) : parseMask m.toByte.toNat = some m := by
  cases m with
  | mk n i v et ep =>
    cases n <;> cases i <;> cases v <;> cases et <;> cases ep <;> decide

/-- A raw 5-tuple pattern cell in XM format. -/
structure XmCell where
  note : UInt8
  instrument : UInt8
  volume : UInt8
  effectType : UInt8
  effectParam : UInt8
deriving Repr, DecidableEq

/-- Extract the active field mask for an XM cell. -/
def XmCell.mask (c : XmCell) : CellMask :=
  { hasNote := c.note != 0,
    hasInstrument := c.instrument != 0,
    hasVolume := c.volume != 0,
    hasEffectType := c.effectType != 0,
    hasEffectParam := c.effectParam != 0 }

/-- Payload bytes for non-zero fields in canonical order. -/
def XmCell.payload (c : XmCell) : List UInt8 :=
  (if c.note != 0 then [c.note] else []) ++
  (if c.instrument != 0 then [c.instrument] else []) ++
  (if c.volume != 0 then [c.volume] else []) ++
  (if c.effectType != 0 then [c.effectType] else []) ++
  (if c.effectParam != 0 then [c.effectParam] else [])

/-- Pack an XM cell into a bitmask header byte followed by non-zero field bytes. -/
def XmCell.pack (c : XmCell) : List UInt8 :=
  c.mask.toByte :: c.payload

/-- Helper to read an optional field conditioned on a mask flag. -/
def readSlotField (flag : Bool) (bytes : List UInt8) : Option (UInt8 × List UInt8) :=
  if flag then
    match bytes with
    | b :: bs => some (b, bs)
    | [] => none
  else
    some (0, bytes)

/-- Auxiliary lemma: a value with false inequality test is zero. -/
theorem val_eq_zero_of_not_bne (val : UInt8) (h : ¬(val != 0) = true) : val = 0 := by
  simp only [bne_iff_ne, ne_eq] at h
  exact Classical.byContradiction (fun hn => h hn)

/-- Step lemma: reading an optional field from its corresponding conditional byte list. -/
theorem read_slot_field_step (val : UInt8) (rest : List UInt8) :
    readSlotField (val != 0) ((if val != 0 then [val] else []) ++ rest) = some (val, rest) := by
  unfold readSlotField
  split
  · simp
  · rename_i h
    have heq : val = 0 := val_eq_zero_of_not_bne val h
    subst heq
    simp

/-- Unpack cell payload fields using an explicit mask. -/
def unpackWithMask (m : CellMask) (bytes : List UInt8) : Option (XmCell × List UInt8) :=
  match readSlotField m.hasNote bytes with
  | none => none
  | some (note, b1) =>
    match readSlotField m.hasInstrument b1 with
    | none => none
    | some (inst, b2) =>
      match readSlotField m.hasVolume b2 with
      | none => none
      | some (vol, b3) =>
        match readSlotField m.hasEffectType b3 with
        | none => none
        | some (eff, b4) =>
          match readSlotField m.hasEffectParam b4 with
          | none => none
          | some (param, b5) =>
            some (⟨note, inst, vol, eff, param⟩, b5)

/-- Reading cell payload with its active mask restores the exact cell and remaining stream. -/
theorem unpack_payload (c : XmCell) (rest : List UInt8) :
    unpackWithMask c.mask (c.payload ++ rest) = some (c, rest) := by
  dsimp [unpackWithMask, XmCell.mask, XmCell.payload]
  rw [List.append_assoc, List.append_assoc, List.append_assoc, List.append_assoc]
  rw [read_slot_field_step c.note]; dsimp
  rw [read_slot_field_step c.instrument]; dsimp
  rw [read_slot_field_step c.volume]; dsimp
  rw [read_slot_field_step c.effectType]; dsimp
  rw [read_slot_field_step c.effectParam]

/-- Decode an XM cell from a byte stream: handles packed header or 5-byte unpacked form. -/
def unpackXmCell (bytes : List UInt8) : Option (XmCell × List UInt8) :=
  match bytes with
  | [] => none
  | first :: rest =>
    match parseMask first.toNat with
    | some m => unpackWithMask m rest
    | none =>
      match rest with
      | inst :: vol :: eff :: param :: rest5 =>
        some (⟨first, inst, vol, eff, param⟩, rest5)
      | _ => none

/-- Packing an XM cell followed by unpacking restores the exact cell and preserves trailing input. -/
theorem pack_unpack_roundtrip (c : XmCell) (rest : List UInt8) :
    unpackXmCell (c.pack ++ rest) = some (c, rest) := by
  change (match parseMask c.mask.toByte.toNat with
          | some m => unpackWithMask m (c.payload ++ rest)
          | none => _) = some (c, rest)
  rw [parse_toByte_roundtrip]
  exact unpack_payload c rest

/-- Packing an empty cell produces exactly a single byte `[0x80]`. -/
theorem empty_cell_pack :
    (⟨0, 0, 0, 0, 0⟩ : XmCell).pack = [128] := by
  decide

/-- An empty packed cell has length exactly 1. -/
theorem empty_cell_pack_length :
    (⟨0, 0, 0, 0, 0⟩ : XmCell).pack.length = 1 := by
  decide

/-- Packed cell length is bounded below by 1. -/
theorem pack_length_ge_one (c : XmCell) : 1 ≤ c.pack.length := by
  unfold XmCell.pack
  simp

/-- Packed cell length is bounded above by 6 (1 header byte + 5 field bytes). -/
theorem pack_length_le_six (c : XmCell) : c.pack.length ≤ 6 := by
  unfold XmCell.pack XmCell.payload
  simp only [List.length_cons, List.length_append]
  have h1 : (if c.note != 0 then [c.note] else [] : List UInt8).length ≤ 1 := by split <;> simp
  have h2 : (if c.instrument != 0 then [c.instrument] else [] : List UInt8).length ≤ 1 := by split <;> simp
  have h3 : (if c.volume != 0 then [c.volume] else [] : List UInt8).length ≤ 1 := by split <;> simp
  have h4 : (if c.effectType != 0 then [c.effectType] else [] : List UInt8).length ≤ 1 := by split <;> simp
  have h5 : (if c.effectParam != 0 then [c.effectParam] else [] : List UInt8).length ≤ 1 := by split <;> simp
  omega

end Tracker.Codec
