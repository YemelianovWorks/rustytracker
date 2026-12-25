namespace Tracker.Codec

/-- A slice-bounded cursor for binary parsing. -/
structure ByteReader where
  bytes : List UInt8
  cursor : Nat
deriving Repr

/-- Remaining byte count from the current cursor. -/
def ByteReader.remaining (r : ByteReader) : Nat :=
  r.bytes.length - r.cursor

/-- Check if at least `n` bytes remain. -/
def ByteReader.hasRemaining (r : ByteReader) (n : Nat) : Bool :=
  r.cursor + n ≤ r.bytes.length

/-- Read a single byte, advancing cursor by 1 if available. -/
def ByteReader.readByte (r : ByteReader) : Option (UInt8 × ByteReader) :=
  if h : r.cursor < r.bytes.length then
    some (r.bytes.get ⟨r.cursor, h⟩, { r with cursor := r.cursor + 1 })
  else
    none

/-- Read exactly `n` bytes, advancing cursor by `n` if available. -/
def ByteReader.readBytes (r : ByteReader) (n : Nat) : Option (List UInt8 × ByteReader) :=
  if r.cursor + n ≤ r.bytes.length then
    some ((r.bytes.drop r.cursor).take n, { r with cursor := r.cursor + n })
  else
    none

/-- Reading zero bytes succeeds when cursor is within bounds. -/
theorem read_bytes_zero {r : ByteReader} (h : r.cursor ≤ r.bytes.length) :
    r.readBytes 0 = some ([], r) := by
  unfold ByteReader.readBytes
  split
  · cases r; rfl
  · rename_i hnot; omega

/-- Successful single byte read advances cursor by exactly 1. -/
theorem read_byte_progress {r r' : ByteReader} {b : UInt8} (h : r.readByte = some (b, r')) :
    r'.cursor = r.cursor + 1 := by
  unfold ByteReader.readByte at h
  split at h
  · cases h; rfl
  · contradiction

/-- Successful single byte read stays within slice length. -/
theorem read_byte_bounds {r r' : ByteReader} {b : UInt8} (h : r.readByte = some (b, r')) :
    r'.cursor ≤ r.bytes.length := by
  unfold ByteReader.readByte at h
  split at h
  · rename_i hlt
    cases h
    exact Nat.succ_le_of_lt hlt
  · contradiction

/-- Single byte read fails when cursor is at or past end of input. -/
theorem read_byte_eof (r : ByteReader) (h : r.cursor ≥ r.bytes.length) :
    r.readByte = none := by
  unfold ByteReader.readByte
  split
  · rename_i hlt
    omega
  · rfl

/-- Successful read of `n` bytes advances cursor by `n` and returns `n` bytes. -/
theorem read_bytes_progress {r r' : ByteReader} {n : Nat} {bs : List UInt8}
    (h : r.readBytes n = some (bs, r')) :
    r'.cursor = r.cursor + n ∧ bs.length = n := by
  unfold ByteReader.readBytes at h
  split at h
  · rename_i hle
    cases h
    refine ⟨rfl, ?_⟩
    rw [List.length_take]
    rw [List.length_drop]
    omega
  · contradiction

/-- Successful read of `n` bytes keeps cursor within slice bounds. -/
theorem read_bytes_bounds {r r' : ByteReader} {n : Nat} {bs : List UInt8}
    (h : r.readBytes n = some (bs, r')) :
    r'.cursor ≤ r.bytes.length := by
  unfold ByteReader.readBytes at h
  split at h
  · rename_i hle
    cases h
    exact hle
  · contradiction

/-- Reading `n` bytes fails when insufficient bytes remain. -/
theorem read_bytes_eof (r : ByteReader) (n : Nat) (h : r.cursor + n > r.bytes.length) :
    r.readBytes n = none := by
  unfold ByteReader.readBytes
  split
  · rename_i hle
    omega
  · rfl

/-- Successful read returns the exact subslice `(drop cursor).take n`. -/
theorem read_bytes_take_drop {r r' : ByteReader} {n : Nat} {bs : List UInt8}
    (h : r.readBytes n = some (bs, r')) :
    bs = (r.bytes.drop r.cursor).take n := by
  unfold ByteReader.readBytes at h
  split at h
  · cases h; rfl
  · contradiction

/-- Sequential reads of `n` then `m` bytes advance cursor by `n + m`. -/
theorem read_bytes_sequential {r r1 r2 : ByteReader} {n m : Nat}
    {bs1 bs2 : List UInt8}
    (h1 : r.readBytes n = some (bs1, r1))
    (h2 : r1.readBytes m = some (bs2, r2)) :
    r2.cursor = r.cursor + n + m := by
  have ⟨hp1, _⟩ := read_bytes_progress h1
  have ⟨hp2, _⟩ := read_bytes_progress h2
  omega

end Tracker.Codec
