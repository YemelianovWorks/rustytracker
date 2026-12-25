namespace Tracker.Codec

/-- Encode an 8-bit PCM sequence using XM-compatible modular wrapping delta differences. -/
def encodeDelta8 (values : List UInt8) (init : UInt8 := 0) : List UInt8 :=
  match values with
  | [] => []
  | v :: vs => (v - init) :: encodeDelta8 vs v

/-- Decode an 8-bit delta stream using XM-compatible modular accumulator addition. -/
def decodeDelta8 (deltas : List UInt8) (init : UInt8 := 0) : List UInt8 :=
  match deltas with
  | [] => []
  | d :: ds => (init + d) :: decodeDelta8 ds (init + d)

/-- Add then sub cancel for 8-bit wrapping integers. -/
theorem uint8_add_sub_cancel (a b : UInt8) : a + (b - a) = b := by
  have h1 := UInt8.toNat_add a (b - a)
  have h2 := UInt8.toNat_sub b a
  have ha := a.toNat_lt
  have hb := b.toNat_lt
  rw [← UInt8.toNat_inj]
  omega

/-- Sub then add cancel for 8-bit wrapping integers. -/
theorem uint8_sub_add_cancel (a b : UInt8) : (a + b) - a = b := by
  have h1 := UInt8.toNat_add a b
  have h2 := UInt8.toNat_sub (a + b) a
  have ha := a.toNat_lt
  have hb := b.toNat_lt
  rw [← UInt8.toNat_inj]
  omega

/-- Encoding 8-bit deltas preserves list length. -/
theorem delta8_encode_length (values : List UInt8) (init : UInt8) :
    (encodeDelta8 values init).length = values.length := by
  induction values generalizing init with
  | nil => rfl
  | cons v vs ih =>
    unfold encodeDelta8
    simp [ih v]

/-- Decoding 8-bit deltas preserves list length. -/
theorem delta8_decode_length (deltas : List UInt8) (init : UInt8) :
    (decodeDelta8 deltas init).length = deltas.length := by
  induction deltas generalizing init with
  | nil => rfl
  | cons d ds ih =>
    unfold decodeDelta8
    simp [ih (init + d)]

/-- 8-bit delta encoding followed by decoding restores original PCM values. -/
theorem delta8_roundtrip (values : List UInt8) (init : UInt8) :
    decodeDelta8 (encodeDelta8 values init) init = values := by
  induction values generalizing init with
  | nil => rfl
  | cons v vs ih =>
    unfold encodeDelta8
    unfold decodeDelta8
    rw [uint8_add_sub_cancel init v]
    rw [ih v]

/-- 8-bit delta decoding followed by encoding restores delta differences. -/
theorem delta8_encode_roundtrip (deltas : List UInt8) (init : UInt8) :
    encodeDelta8 (decodeDelta8 deltas init) init = deltas := by
  induction deltas generalizing init with
  | nil => rfl
  | cons d ds ih =>
    unfold decodeDelta8
    unfold encodeDelta8
    rw [uint8_sub_add_cancel init d]
    rw [ih (init + d)]

/-- Empty 8-bit inputs yield empty outputs. -/
theorem delta8_nil (init : UInt8) :
    encodeDelta8 [] init = [] ∧ decodeDelta8 [] init = [] := by
  refine ⟨rfl, rfl⟩

/-- Single 8-bit value encodes and decodes directly. -/
theorem delta8_singleton (v : UInt8) (init : UInt8) :
    encodeDelta8 [v] init = [v - init] ∧ decodeDelta8 [v - init] init = [v] := by
  refine ⟨rfl, ?_⟩
  unfold decodeDelta8
  rw [uint8_add_sub_cancel init v]
  rfl

/-- Encode a 16-bit PCM sequence using XM-compatible modular wrapping delta differences. -/
def encodeDelta16 (values : List UInt16) (init : UInt16 := 0) : List UInt16 :=
  match values with
  | [] => []
  | v :: vs => (v - init) :: encodeDelta16 vs v

/-- Decode a 16-bit delta stream using XM-compatible modular accumulator addition. -/
def decodeDelta16 (deltas : List UInt16) (init : UInt16 := 0) : List UInt16 :=
  match deltas with
  | [] => []
  | d :: ds => (init + d) :: decodeDelta16 ds (init + d)

/-- Add then sub cancel for 16-bit wrapping integers. -/
theorem uint16_add_sub_cancel (a b : UInt16) : a + (b - a) = b := by
  have h1 := UInt16.toNat_add a (b - a)
  have h2 := UInt16.toNat_sub b a
  have ha := a.toNat_lt
  have hb := b.toNat_lt
  rw [← UInt16.toNat_inj]
  omega

/-- Sub then add cancel for 16-bit wrapping integers. -/
theorem uint16_sub_add_cancel (a b : UInt16) : (a + b) - a = b := by
  have h1 := UInt16.toNat_add a b
  have h2 := UInt16.toNat_sub (a + b) a
  have ha := a.toNat_lt
  have hb := b.toNat_lt
  rw [← UInt16.toNat_inj]
  omega

/-- Encoding 16-bit deltas preserves list length. -/
theorem delta16_encode_length (values : List UInt16) (init : UInt16) :
    (encodeDelta16 values init).length = values.length := by
  induction values generalizing init with
  | nil => rfl
  | cons v vs ih =>
    unfold encodeDelta16
    simp [ih v]

/-- Decoding 16-bit deltas preserves list length. -/
theorem delta16_decode_length (deltas : List UInt16) (init : UInt16) :
    (decodeDelta16 deltas init).length = deltas.length := by
  induction deltas generalizing init with
  | nil => rfl
  | cons d ds ih =>
    unfold decodeDelta16
    simp [ih (init + d)]

/-- 16-bit delta encoding followed by decoding restores original PCM values. -/
theorem delta16_roundtrip (values : List UInt16) (init : UInt16) :
    decodeDelta16 (encodeDelta16 values init) init = values := by
  induction values generalizing init with
  | nil => rfl
  | cons v vs ih =>
    unfold encodeDelta16
    unfold decodeDelta16
    rw [uint16_add_sub_cancel init v]
    rw [ih v]

/-- 16-bit delta decoding followed by encoding restores delta differences. -/
theorem delta16_encode_roundtrip (deltas : List UInt16) (init : UInt16) :
    encodeDelta16 (decodeDelta16 deltas init) init = deltas := by
  induction deltas generalizing init with
  | nil => rfl
  | cons d ds ih =>
    unfold decodeDelta16
    unfold encodeDelta16
    rw [uint16_sub_add_cancel init d]
    rw [ih (init + d)]

/-- Empty 16-bit inputs yield empty outputs. -/
theorem delta16_nil (init : UInt16) :
    encodeDelta16 [] init = [] ∧ decodeDelta16 [] init = [] := by
  refine ⟨rfl, rfl⟩

/-- Single 16-bit value encodes and decodes directly. -/
theorem delta16_singleton (v : UInt16) (init : UInt16) :
    encodeDelta16 [v] init = [v - init] ∧ decodeDelta16 [v - init] init = [v] := by
  refine ⟨rfl, ?_⟩
  unfold decodeDelta16
  rw [uint16_add_sub_cancel init v]
  rfl

/-- Little-endian decomposition of a 16-bit word into two bytes. -/
def u16ToBytes (w : UInt16) : UInt8 × UInt8 :=
  (w.toUInt8, (w / 256).toUInt8)

/-- Little-endian reconstruction of a 16-bit word from two bytes. -/
def bytesToU16 (b0 b1 : UInt8) : UInt16 :=
  b0.toUInt16 + b1.toUInt16 * 256

/-- Little-endian byte decomposition and reconstruction form an exact roundtrip. -/
theorem u16_bytes_roundtrip (w : UInt16) :
    bytesToU16 (u16ToBytes w).1 (u16ToBytes w).2 = w := by
  have hw := w.toNat_lt
  rw [← UInt16.toNat_inj]
  dsimp [bytesToU16, u16ToBytes]
  rw [UInt16.toNat_add]
  rw [UInt16.toNat_mul]
  rw [UInt8.toNat_toUInt16, UInt8.toNat_toUInt16]
  rw [UInt16.toNat_toUInt8]
  rw [UInt16.toNat_toUInt8]
  have hdiv : (w / 256).toNat = w.toNat / 256 := by
    rw [UInt16.toNat_div]
    rfl
  have h256 : (256 : UInt16).toNat = 256 := rfl
  rw [hdiv, h256]
  omega

end Tracker.Codec
