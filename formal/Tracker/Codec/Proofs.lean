import Tracker.Codec.Reader
import Tracker.Codec.Delta
import Tracker.Codec.PackedCell
import Tracker.Codec.Effects
import Tracker.Codec.XM
import Tracker.Codec.MOD
import Tracker.Codec.Parser
import Tracker.Codec.Conversion
import Tracker.Codec.WAV

namespace Tracker.Codec

/-- Bounded reading of delta8 encoded PCM stream: reading the exact encoded length succeeds and matches. -/
theorem reader_read_delta8_stream (vs : List UInt8) (init : UInt8) :
    let encoded := encodeDelta8 vs init
    let r : ByteReader := ⟨encoded, 0⟩
    r.readBytes vs.length = some (encoded, ⟨encoded, vs.length⟩) := by
  dsimp
  have hlen : (encodeDelta8 vs init).length = vs.length := delta8_encode_length vs init
  unfold ByteReader.readBytes
  split
  · rename_i hle
    congr 1
    congr 1
    · rw [← hlen]
      exact List.take_length
    · rw [Nat.zero_add]
  · rename_i hnot
    dsimp at hnot
    rw [hlen] at hnot
    omega

/-- Bounded reading of delta16 encoded PCM stream: reading the exact encoded length succeeds and matches. -/
theorem reader_read_delta16_stream (vs : List UInt16) (init : UInt16) :
    let encoded := encodeDelta16 vs init
    let r : ByteReader := ⟨encoded.map (fun w => w.toUInt8), 0⟩
    r.readBytes vs.length = some (encoded.map (fun w => w.toUInt8), ⟨encoded.map (fun w => w.toUInt8), vs.length⟩) := by
  dsimp
  have hlen : (encodeDelta16 vs init).length = vs.length := delta16_encode_length vs init
  have hmaplen : ((encodeDelta16 vs init).map (fun w => w.toUInt8)).length = vs.length := by simp [hlen]
  unfold ByteReader.readBytes
  split
  · rename_i hle
    congr 1
    congr 1
    · rw [← hmaplen]
      exact List.take_length
    · rw [Nat.zero_add]
  · rename_i hnot
    dsimp at hnot
    rw [hmaplen] at hnot
    omega

/-- Bounded reading of packed cell: reading exactly the packed byte length yields the pack payload. -/
theorem reader_read_packed_cell (c : XmCell) :
    let r : ByteReader := ⟨c.pack, 0⟩
    r.readBytes c.pack.length = some (c.pack, ⟨c.pack, c.pack.length⟩) := by
  dsimp
  unfold ByteReader.readBytes
  split
  · rename_i hle
    congr 1
    congr 1
    · exact List.take_length
    · rw [Nat.zero_add]
  · rename_i hnot
    dsimp at hnot
    omega

end Tracker.Codec
