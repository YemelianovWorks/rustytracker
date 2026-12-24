import Tracker.Model.Core

namespace Tracker.Model

set_option maxRecDepth 100000

theorem Pattern.index_bound (rows channels row column : Nat)
    (hr : row < rows) (hc : column < channels) : row * channels + column < rows * channels := by
  calc
    row * channels + column < row * channels + channels := Nat.add_lt_add_left hc _
    _ = (row + 1) * channels := by simp [Nat.add_mul]
    _ ≤ rows * channels := Nat.mul_le_mul_right channels (Nat.succ_le_of_lt hr)

theorem Pattern.coordinates_index (channels row column : Nat) (hc : column < channels) :
    coordinates channels (row * channels + column) = (row, column) := by
  have hp : 0 < channels := by omega
  apply Prod.ext
  · simpa [coordinates, Nat.mul_comm, Nat.div_eq_of_lt hc] using
      Nat.mul_add_div hp row column
  · simp [coordinates, Nat.add_mod, Nat.mod_eq_of_lt hc]

theorem Pattern.index_injective (channels r₁ r₂ c₁ c₂ : Nat)
    (h₁ : c₁ < channels) (h₂ : c₂ < channels)
    (h : r₁ * channels + c₁ = r₂ * channels + c₂) : r₁ = r₂ ∧ c₁ = c₂ := by
  have e := congrArg (coordinates channels) h
  rw [coordinates_index channels r₁ c₁ h₁, coordinates_index channels r₂ c₂ h₂] at e
  exact ⟨congrArg Prod.fst e, congrArg Prod.snd e⟩

theorem Pattern.index_coordinates (channels index : Nat) :
    (coordinates channels index).1 * channels + (coordinates channels index).2 = index := by
  simp only [coordinates]
  simpa [Nat.mul_comm] using Nat.div_add_mod index channels

theorem checkedAdd_success (bits a b : Nat) (h : a + b < 2 ^ bits) :
    checkedAdd bits a b = some (a + b) := by simp [checkedAdd, h]

theorem checkedAdd_overflow (bits a b : Nat) (h : 2 ^ bits ≤ a + b) :
    checkedAdd bits a b = none := by simp [checkedAdd, Nat.not_lt.mpr h]

theorem checkedMul_success (bits a b : Nat) (h : a * b < 2 ^ bits) :
    checkedMul bits a b = some (a * b) := by simp [checkedMul, h]

theorem checkedMul_overflow (bits a b : Nat) (h : 2 ^ bits ≤ a * b) :
    checkedMul bits a b = none := by simp [checkedMul, Nat.not_lt.mpr h]

theorem wrapping_bound (bits value : Nat) : wrapping bits value < 2 ^ bits := by
  exact Nat.mod_lt _ (Nat.two_pow_pos bits)

theorem saturating_bound (bits value : Nat) : saturating bits value < 2 ^ bits := by
  have hp := Nat.two_pow_pos bits
  have hm := Nat.min_le_right value (2 ^ bits - 1)
  unfold saturating
  omega

theorem Note.decode_encode (note : Note) : decode note.encode = some note := by
  cases note with
  | empty => simp [decode, encode]
  | off => simp [decode, encode]
  | key n =>
    have hn := n.isLt
    have h : 1 ≤ n.val + 1 ∧ n.val + 1 ≤ 96 := by omega
    simp [decode, encode, h, show n.val + 1 ≠ 121 by omega]

theorem Note.encode_injective {a b : Note} (h : a.encode = b.encode) : a = b := by
  have e := congrArg decode h
  rw [decode_encode, decode_encode] at e
  exact Option.some.inj e

theorem Note.invalid_decode (raw : Nat) (h₀ : raw ≠ 0) (hOff : raw ≠ 121)
    (hRange : ¬(1 ≤ raw ∧ raw ≤ 96)) : decode raw = none := by
  simp [decode, h₀, hOff, hRange]

theorem fixedPrefix_is_prefix (capacity : Nat) (text : List Char) :
    ∃ suffix, fixedPrefix capacity text ++ suffix = text := by
  induction text generalizing capacity with
  | nil => exact ⟨[], rfl⟩
  | cons c cs ih =>
    simp only [fixedPrefix]
    split
    · obtain ⟨suffix, hs⟩ := ih (capacity - c.utf8Size)
      exact ⟨suffix, by simp [hs]⟩
    · exact ⟨c :: cs, rfl⟩

theorem fixedPrefix_byte_bound (capacity : Nat) (text : List Char) :
    utf8Bytes (fixedPrefix capacity text) ≤ capacity := by
  induction text generalizing capacity with
  | nil => simp [fixedPrefix, utf8Bytes]
  | cons c cs ih =>
    simp only [fixedPrefix]
    split
    · simp only [utf8Bytes]
      have hi := ih (capacity - c.utf8Size)
      omega
    · simp [utf8Bytes]

theorem fixedPrefix_of_fits (capacity : Nat) (text : List Char)
    (h : utf8Bytes text ≤ capacity) : fixedPrefix capacity text = text := by
  induction text generalizing capacity with
  | nil => rfl
  | cons c cs ih =>
    simp only [utf8Bytes] at h
    have hc : c.utf8Size ≤ capacity := by omega
    simp only [fixedPrefix, ite_eq_left hc]
    rw [ih (capacity - c.utf8Size) (by omega)]

theorem fixedPrefix_idempotent (capacity : Nat) (text : List Char) :
    fixedPrefix capacity (fixedPrefix capacity text) = fixedPrefix capacity text :=
  fixedPrefix_of_fits capacity _ (fixedPrefix_byte_bound capacity text)

theorem remember_zero (previous : Option Nat) : rememberInstrument 0 previous = previous := rfl

theorem remember_nonzero (number : Nat) (previous : Option Nat) (h : number ≠ 0) :
    rememberInstrument number previous = some (number - 1) := by simp [rememberInstrument, h]

theorem resolve_identity (m : Module) (number key index pool : Nat) (previous : Option Nat)
    (inst : Instrument) (sample : Sample)
    (hi : rememberInstrument number previous = some index)
    (hinst : m.instruments[index]? = some inst)
    (hmap : inst.noteMap[key]? = some (some pool))
    (hpool : m.samples[pool]? = some sample) :
    resolveSample m number previous key = some sample ∧
    (resolveSample m number previous key).map Sample.identity = some sample.identity := by
  simp [resolveSample, hi, hinst, hmap, hpool]

theorem resolve_no_memory (m : Module) (key : Nat) : resolveSample m 0 none key = none := by
  simp [resolveSample, rememberInstrument]

theorem empty_shape (channels : Nat) :
    (emptyModule channels).active = channels ∧
    (emptyModule channels).patterns.length = 1 ∧
    (emptyModule channels).instruments.length = 128 ∧
    (emptyModule channels).samples.length = 2048 ∧
    (emptyModule channels).orders = [0] ∧
    (emptyModule channels).bpm = 125 ∧ (emptyModule channels).speed = 6 := by
  simp only [emptyModule, List.length_map, List.length_range, List.length_cons,
    List.length_nil]
  exact ⟨trivial, trivial, trivial, trivial, trivial, trivial, trivial⟩

theorem empty_slot_bound (instrument slot : Nat) (hi : instrument < 128) (hs : slot < 16) :
    instrument * 16 + slot < 2048 := by omega

theorem empty_slot_shape (index : Nat) :
    (emptyInstrument index).slots.length = 16 ∧
    (emptyInstrument index).noteMap = List.replicate 96 (some (index * 16)) := by
  simp [emptyInstrument]

theorem vacant_slot_shape : vacantInstrument.slots = List.replicate 16 none ∧
    vacantInstrument.noteMap = List.replicate 96 none := ⟨rfl, rfl⟩

set_option maxRecDepth 100000 in
set_option maxHeartbeats 0 in
theorem empty_storage_body (channels : Nat) : storageBody (emptyModule channels) = true := by
  change storageBody (emptyModule 8) = true
  decide

theorem empty_storage_valid (channels : Nat) (h : 1 ≤ channels ∧ channels ≤ 32) :
    StorageValid (emptyModule channels) := by
  refine ⟨h, ?_, empty_storage_body channels⟩
  simp only [emptyModule, List.mem_cons, List.not_mem_nil, or_false, forall_eq]
  exact h.2

theorem makeEmpty_accepts (channels : Nat) (h : 1 ≤ channels ∧ channels ≤ 32) :
    makeEmptyModule channels = some (emptyModule channels) := by simp [makeEmptyModule, h]

theorem makeEmpty_rejects (channels : Nat) (h : ¬(1 ≤ channels ∧ channels ≤ 32)) :
    makeEmptyModule channels = none := by simp [makeEmptyModule, h]

set_option maxRecDepth 100000 in
set_option maxHeartbeats 0 in
theorem empty_playback_body (channels : Nat) : playbackBody (emptyModule channels) = true := by
  change playbackBody (emptyModule 8) = true
  decide

theorem empty_playable (channels : Nat) (h : 1 ≤ channels ∧ channels ≤ 32)
    (profile : Profile) (hp : profile ≠ .malformed) : Playable profile (emptyModule channels) :=
  ⟨empty_storage_valid channels h, hp, empty_playback_body channels⟩

theorem malformed_has_no_playable (m : Module) : ¬ Playable .malformed m := by
  intro h
  exact h.2.1 rfl

theorem empty_xm_exportable (channels : Nat) (h : 1 ≤ channels ∧ channels ≤ 32) :
    Exportable .xmFT2 (emptyModule channels) := ⟨empty_storage_valid channels h, trivial⟩

theorem utf8Bytes_matches_string (text : List Char) :
    (String.ofList text).utf8ByteSize = utf8Bytes text := by
  induction text with
  | nil => rfl
  | cons c cs ih => simp [String.ofList_cons, String.utf8ByteSize_append, utf8Bytes, ih]

theorem fixedPrefix_valid_utf8 (capacity : Nat) (text : List Char) :
    (String.ofList (fixedPrefix capacity text)).toByteArray.IsValidUTF8 := by
  rw [String.toByteArray_ofList]
  exact ByteArray.isValidUTF8_utf8Encode

theorem fixedPrefix_string_byte_bound (capacity : Nat) (text : List Char) :
    (String.ofList (fixedPrefix capacity text)).utf8ByteSize ≤ capacity := by
  rw [utf8Bytes_matches_string]
  exact fixedPrefix_byte_bound capacity text

theorem empty_pattern_defaults (channels : Nat) :
    (emptyModule channels).patterns =
      [{ rows := 64, allocated := 32, effectSlots := 2, cells := List.replicate 2048 {} }] ∧
    (emptyModule channels).linear = true ∧ (emptyModule channels).mainVolume = 255 ∧
    (emptyModule channels).restart = 0 ∧ (emptyModule channels).title = [] := by
  exact ⟨rfl, rfl, rfl, rfl, rfl⟩

set_option maxRecDepth 100000 in
theorem empty_sample_identity (channels : Nat) (index : Nat) (h : index < 2048) :
    ((emptyModule channels).samples[index]?).map Sample.identity = some index := by
  change (((List.range 2048).map (fun n => ({ identity := n } : Sample)))[index]?).map
    Sample.identity = some index
  rw [List.getElem?_map, List.getElem?_range h]
  rfl

theorem resolve_missing_instrument (m : Module) (number key index : Nat)
    (previous : Option Nat) (hi : rememberInstrument number previous = some index)
    (h : m.instruments[index]? = none) : resolveSample m number previous key = none := by
  simp [resolveSample, hi, h]

theorem resolve_absent_mapping (m : Module) (number key index : Nat)
    (previous : Option Nat) (inst : Instrument)
    (hi : rememberInstrument number previous = some index)
    (hinst : m.instruments[index]? = some inst)
    (hmap : inst.noteMap[key]? = some none) : resolveSample m number previous key = none := by
  simp [resolveSample, hi, hinst, hmap]

theorem checkedAdd_profile (profile : WordProfile) (a b : Nat)
    (h : a + b < 2 ^ profile.bits) : checkedAdd profile.bits a b = some (a + b) :=
  checkedAdd_success profile.bits a b h

theorem checkedMul_profile (profile : WordProfile) (a b : Nat)
    (h : a * b < 2 ^ profile.bits) : checkedMul profile.bits a b = some (a * b) :=
  checkedMul_success profile.bits a b h

/-- A small audible asset/reference witness shared by all three initial profiles. -/
def populatedWitness : Module :=
  { active := 4
    patterns := [{ rows := 64, allocated := 4, cells := { note := 49, instrument := 1 } :: List.replicate 255 {} }]
    instruments := [{ vacantInstrument with slots := some 0 :: List.replicate 15 none, noteMap := List.replicate 96 (some 0) }]
    samples := [{ identity := 17, length := 4, pcm := [-128, 127, 0, 1] }] }

theorem populated_storage_valid : StorageValid populatedWitness := by
  unfold StorageValid
  decide

theorem populated_playable (profile : Profile) (h : profile ≠ .malformed) :
    Playable profile populatedWitness := ⟨populated_storage_valid, h, by decide⟩

theorem populated_mod_exportable : Exportable .modProTracker populatedWitness := by
  exact ⟨populated_storage_valid, by decide, by decide, by decide⟩

theorem populated_resolves_identity :
    (resolveSample populatedWitness 1 none 48).map Sample.identity = some 17 := by decide

theorem zero_channels_invalid : ¬ StorageValid (emptyModule 0) := by
  intro h
  have := h.1.1
  change 1 ≤ 0 at this
  omega

theorem zero_tempo_not_playable :
    ¬ Playable .xmFT2 { populatedWitness with bpm := 0 } := by
  intro h
  have hb := h.2.2
  simp [playbackBody] at hb

theorem dangling_sample_invalid :
    ¬ StorageValid { populatedWitness with samples := [] } := by
  intro h
  have hb := h.2.2
  have hf : storageBody { populatedWitness with samples := [] } = false := by decide
  rw [hf] at hb
  contradiction

end Tracker.Model
