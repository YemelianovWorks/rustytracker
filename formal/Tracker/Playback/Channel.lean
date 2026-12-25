import Tracker.Model.Core
import Tracker.Proofs.Core

/-!
# PLAY-03: Playback Channel State and Instrument Memory

Formal model and verification of tracker channel state, instrument memory
tracking, note-off state transitions, and sample resolution bounds.

Corresponds to `crates/rustytracker-play/src/channel.rs`.
-/

namespace Tracker.Playback.Channel

open Tracker.Model

/-- Runtime channel state for sample playback and effect processing. -/
structure PlaybackChannelState where
  channel : Nat := 0
  active : Bool := false
  note : Note := .empty
  instrument : Nat := 0
  instrumentIndex : Option Nat := none
  sampleIndex : Option Nat := none
  sampleFrame : Nat := 0
  volume : Nat := 0
  panning : Nat := 128
  period : Nat := 0
  keyOn : Bool := true
  fadeoutVolume : Nat := 65535
  /-- Whether the instrument of the note being played has a volume envelope. -/
  volumeEnvelopeEnabled : Bool := false
  stopped : Bool := false
  deriving DecidableEq, Repr

/-- Create an initial quiescent playback channel. -/
def PlaybackChannelState.init (channel : Nat) : PlaybackChannelState :=
  { channel := channel }

/-- Instrument memory progression rules:
    - Note-off does not alter instrument memory.
    - Nonzero instrument updates memory to `some (ins - 1)`.
    - Zero instrument retains previous memory. -/
def stepInstrumentMemory (ins : Nat) (note : Note) (prev : Option Nat) : Option Nat :=
  if note = .off then prev
  else if ins ≠ 0 then some (ins - 1)
  else prev

/-- Instrument 1-based number progression rules matching memory. -/
def stepInstrumentNumber (ins : Nat) (note : Note) (prev : Nat) : Nat :=
  if note = .off then prev
  else if ins ≠ 0 then ins
  else prev

/-- Pure sample lookup for a triggered key using current instrument memory. -/
def sampleLookup (m : Module) (k : Fin 96) (insMem : Option Nat) : Option (Nat × Nat) := do
  let insIdx ← insMem
  let inst ← m.instruments[insIdx]?
  let entry ← inst.noteMap[k.val]?
  let smpIdx ← entry
  let smp ← m.samples[smpIdx]?
  some (smpIdx, smp.volume)

/-- Without a volume envelope the voice falls silent but plays on, so a later
    volume or instrument number brings it back. -/
def silenceKey (ch : PlaybackChannelState) (insMem : Option Nat) (insNum : Nat) : PlaybackChannelState :=
  { ch with
    note := .off
    keyOn := false
    volume := 0
    instrument := insNum
    instrumentIndex := insMem }

/-- Note-off handling: envelope release or immediate silence. -/
def noteOff (ch : PlaybackChannelState) (insMem : Option Nat) (insNum : Nat) : PlaybackChannelState :=
  if ch.volumeEnvelopeEnabled then
    { ch with
      note := .off
      keyOn := false
      instrument := insNum
      instrumentIndex := insMem }
  else
    silenceKey ch insMem insNum

/-- Key trigger handling: activate voice and resolve sample if mapping exists.
    Only a cell with its own instrument number brings back the sample's volume
    and presses the key again; a note alone keeps what it finds. -/
def triggerKey (m : Module) (k : Fin 96) (insMem : Option Nat) (insNum : Nat) (hasInstrument : Bool) (ch : PlaybackChannelState) : PlaybackChannelState :=
  let (act, smpIdx, vol) := match sampleLookup m k insMem with
    | some (idx, v) => (true, some idx, if hasInstrument then v else ch.volume)
    | none => (false, none, ch.volume)
  { ch with
    active := act
    note := .key k
    instrument := insNum
    instrumentIndex := insMem
    sampleIndex := smpIdx
    sampleFrame := 0
    volume := vol
    keyOn := hasInstrument || ch.keyOn
    stopped := false }

/-- Apply a pattern cell to a channel state, updating memory, note, and voice. -/
def applyCell (m : Module) (cell : Cell) (ch : PlaybackChannelState) : PlaybackChannelState :=
  let decodedNote := Note.decode cell.note |>.getD .empty
  let newMemory := stepInstrumentMemory cell.instrument decodedNote ch.instrumentIndex
  let newInsNum := stepInstrumentNumber cell.instrument decodedNote ch.instrument
  match decodedNote with
  | .empty =>
    { ch with
      instrument := newInsNum
      instrumentIndex := newMemory }
  | .off =>
    noteOff ch newMemory newInsNum
  | .key k =>
    triggerKey m k newMemory newInsNum (cell.instrument != 0) ch

-- Auxiliary: stepInstrumentMemory properties

theorem step_memory_nonzero (ins : Nat) (note : Note) (prev : Option Nat)
    (h_ins : ins ≠ 0) (h_note : note ≠ .off) :
    stepInstrumentMemory ins note prev = some (ins - 1) := by
  simp [stepInstrumentMemory, h_note, h_ins]

theorem step_memory_zero (note : Note) (prev : Option Nat) :
    stepInstrumentMemory 0 note prev = prev := by
  cases note <;> simp [stepInstrumentMemory]

theorem step_memory_note_off (ins : Nat) (prev : Option Nat) :
    stepInstrumentMemory ins .off prev = prev := by
  simp [stepInstrumentMemory]

theorem step_memory_eq_remember (ins : Nat) (note : Note) (prev : Option Nat)
    (h_note : note ≠ .off) :
    stepInstrumentMemory ins note prev = rememberInstrument ins prev := by
  by_cases h_zero : ins = 0
  · subst h_zero
    simp [stepInstrumentMemory, rememberInstrument]
  · simp [stepInstrumentMemory, rememberInstrument, h_note, h_zero]

-- Auxiliary: sub-handler projections

theorem silenceKey_instrumentIndex (ch : PlaybackChannelState) (insMem : Option Nat) (insNum : Nat) :
    (silenceKey ch insMem insNum).instrumentIndex = insMem := rfl

theorem silenceKey_instrument (ch : PlaybackChannelState) (insMem : Option Nat) (insNum : Nat) :
    (silenceKey ch insMem insNum).instrument = insNum := rfl

theorem noteOff_instrumentIndex (ch : PlaybackChannelState) (insMem : Option Nat) (insNum : Nat) :
    (noteOff ch insMem insNum).instrumentIndex = insMem := by
  unfold noteOff
  split <;> rfl

theorem noteOff_instrument (ch : PlaybackChannelState) (insMem : Option Nat) (insNum : Nat) :
    (noteOff ch insMem insNum).instrument = insNum := by
  unfold noteOff
  split <;> rfl

theorem triggerKey_instrumentIndex (m : Module) (k : Fin 96) (insMem : Option Nat) (insNum : Nat) (hasIns : Bool) (ch : PlaybackChannelState) :
    (triggerKey m k insMem insNum hasIns ch).instrumentIndex = insMem := by
  unfold triggerKey
  rfl

theorem triggerKey_instrument (m : Module) (k : Fin 96) (insMem : Option Nat) (insNum : Nat) (hasIns : Bool) (ch : PlaybackChannelState) :
    (triggerKey m k insMem insNum hasIns ch).instrument = insNum := by
  unfold triggerKey
  rfl

theorem applyCell_instrumentIndex (m : Module) (cell : Cell) (ch : PlaybackChannelState) :
    (applyCell m cell ch).instrumentIndex =
      stepInstrumentMemory cell.instrument (Note.decode cell.note |>.getD .empty) ch.instrumentIndex := by
  unfold applyCell
  generalize (Note.decode cell.note |>.getD .empty) = dn
  cases dn with
  | empty => rfl
  | off => exact noteOff_instrumentIndex ch _ _
  | key k => exact triggerKey_instrumentIndex m k _ _ _ ch

theorem applyCell_instrument (m : Module) (cell : Cell) (ch : PlaybackChannelState) :
    (applyCell m cell ch).instrument =
      stepInstrumentNumber cell.instrument (Note.decode cell.note |>.getD .empty) ch.instrument := by
  unfold applyCell
  generalize (Note.decode cell.note |>.getD .empty) = dn
  cases dn with
  | empty => rfl
  | off => exact noteOff_instrument ch _ _
  | key k => exact triggerKey_instrument m k _ _ _ ch

-- Published Theorems: PLAY-03 Channel Memory and Transitions

theorem applyCell_nonzero_instrument (m : Module) (cell : Cell) (ch : PlaybackChannelState)
    (h_ins : cell.instrument ≠ 0) (h_not_off : Note.decode cell.note ≠ some .off) :
    (applyCell m cell ch).instrumentIndex = some (cell.instrument - 1) ∧
    (applyCell m cell ch).instrument = cell.instrument := by
  have hd : (Note.decode cell.note |>.getD .empty) ≠ .off := by
    intro h_eq
    have hn : Note.decode cell.note = some (Note.decode cell.note |>.getD .empty) := by
      cases hc : Note.decode cell.note with
      | none => simp [hc] at h_eq
      | some n => rfl
    rw [h_eq] at hn
    exact h_not_off hn
  rw [applyCell_instrumentIndex, applyCell_instrument]
  unfold stepInstrumentMemory stepInstrumentNumber
  simp [hd, h_ins]

theorem applyCell_zero_instrument (m : Module) (cell : Cell) (ch : PlaybackChannelState)
    (h_ins : cell.instrument = 0) :
    (applyCell m cell ch).instrumentIndex = ch.instrumentIndex ∧
    (applyCell m cell ch).instrument = ch.instrument := by
  rw [applyCell_instrumentIndex, applyCell_instrument]
  unfold stepInstrumentMemory stepInstrumentNumber
  cases Note.decode cell.note |>.getD .empty with
  | off => simp
  | empty => simp [h_ins]
  | key k => simp [h_ins]

theorem applyCell_note_off (m : Module) (cell : Cell) (ch : PlaybackChannelState)
    (h_off : Note.decode cell.note = some .off) :
    (applyCell m cell ch).instrumentIndex = ch.instrumentIndex ∧
    (applyCell m cell ch).instrument = ch.instrument ∧
    (applyCell m cell ch).note = .off ∧
    (applyCell m cell ch).keyOn = false ∧
    (applyCell m cell ch).active = ch.active ∧
    (applyCell m cell ch).sampleIndex = ch.sampleIndex ∧
    (applyCell m cell ch).volume = if ch.volumeEnvelopeEnabled then ch.volume else 0 := by
  have hd : (Note.decode cell.note |>.getD .empty) = .off := by
    simp [h_off]
  have h_idx : (applyCell m cell ch).instrumentIndex = ch.instrumentIndex := by
    rw [applyCell_instrumentIndex, hd]
    rfl
  have h_num : (applyCell m cell ch).instrument = ch.instrument := by
    rw [applyCell_instrument, hd]
    rfl
  refine ⟨h_idx, h_num, ?_, ?_, ?_, ?_, ?_⟩ <;>
    simp only [applyCell, hd, noteOff, silenceKey] <;>
    split <;> rfl

theorem applyCell_note_only_reuses_memory (m : Module) (cell : Cell) (ch : PlaybackChannelState)
    (k : Fin 96) (h_note : Note.decode cell.note = some (.key k))
    (h_zero : cell.instrument = 0) :
    (applyCell m cell ch).instrumentIndex = ch.instrumentIndex ∧
    (applyCell m cell ch).instrument = ch.instrument ∧
    (applyCell m cell ch).note = .key k ∧
    (applyCell m cell ch).keyOn = ch.keyOn ∧
    (applyCell m cell ch).volume = ch.volume ∧
    (applyCell m cell ch).stopped = false := by
  have hd : (Note.decode cell.note |>.getD .empty) = .key k := by simp [h_note]
  have h_idx : (applyCell m cell ch).instrumentIndex = ch.instrumentIndex := by
    rw [applyCell_instrumentIndex, hd]
    simp [stepInstrumentMemory, h_zero]
  have h_num : (applyCell m cell ch).instrument = ch.instrument := by
    rw [applyCell_instrument, hd]
    simp [stepInstrumentNumber, h_zero]
  refine ⟨h_idx, h_num, ?_, ?_, ?_, ?_⟩
  · unfold applyCell; simp [hd, triggerKey]
  · unfold applyCell; simp [hd, triggerKey, h_zero]
  · unfold applyCell
    simp only [hd, triggerKey, h_zero]
    split <;> simp_all
  · unfold applyCell; simp [hd, triggerKey]

-- Auxiliary: storage/instrument validity properties

theorem playable_instruments_all (m : Module) (prof : Profile) (h_play : Playable prof m) :
    m.instruments.all (instrumentValid m.samples.length) = true := by
  have h_stor := h_play.1.2.2
  unfold storageBody at h_stor
  rw [Bool.and_eq_true] at h_stor
  have h_left := h_stor.1
  rw [Bool.and_eq_true] at h_left
  exact h_left.2

theorem playable_instrument_valid (m : Module) (prof : Profile) (h_play : Playable prof m)
    (insIdx : Nat) (h_ins : insIdx < m.instruments.length) :
    instrumentValid m.samples.length m.instruments[insIdx] = true := by
  have h_all := playable_instruments_all m prof h_play
  have h_mem := m.instruments.getElem_mem h_ins
  exact List.all_eq_true.mp h_all m.instruments[insIdx] h_mem

theorem instrument_noteMap_length (count : Nat) (inst : Instrument)
    (h_iv : instrumentValid count inst = true) : inst.noteMap.length = 96 := by
  unfold instrumentValid at h_iv
  repeat rw [Bool.and_eq_true] at h_iv
  have h_len := h_iv.1.1.1.1.1.1.1.1.1.2
  simpa using h_len

theorem instrument_noteMap_all (count : Nat) (inst : Instrument)
    (h_iv : instrumentValid count inst = true) :
    inst.noteMap.all (fun entry => entry.isNone || entry.any (fun index => index < count && inst.slots.contains entry)) = true := by
  unfold instrumentValid at h_iv
  repeat rw [Bool.and_eq_true] at h_iv
  exact h_iv.1.1.1.1.1.1.1.2

-- Published Theorems: Sample Resolution in Playable Domain

theorem playable_sample_in_bounds (m : Module) (prof : Profile) (h_play : Playable prof m)
    (insIdx : Nat) (h_ins : insIdx < m.instruments.length)
    (k : Nat) (hk : k < 96) (smpIdx : Nat)
    (h_entry : m.instruments[insIdx].noteMap[k]? = some (some smpIdx)) :
    smpIdx < m.samples.length := by
  have h_iv := playable_instrument_valid m prof h_play insIdx h_ins
  have h_len := instrument_noteMap_length m.samples.length m.instruments[insIdx] h_iv
  have h_all := instrument_noteMap_all m.samples.length m.instruments[insIdx] h_iv
  have hk_len : k < m.instruments[insIdx].noteMap.length := by
    rw [h_len]; exact hk
  have h_get : m.instruments[insIdx].noteMap[k] = some smpIdx := by
    rw [List.getElem?_eq_getElem hk_len] at h_entry
    injection h_entry
  have h_mem := m.instruments[insIdx].noteMap.getElem_mem hk_len
  have h_all_at := List.all_eq_true.mp h_all m.instruments[insIdx].noteMap[k] h_mem
  rw [h_get] at h_all_at
  simp only [Option.isNone_some, Bool.false_or, Option.any_some, Bool.and_eq_true] at h_all_at
  have h_dec := h_all_at.1
  revert h_dec
  intro h
  exact of_decide_eq_true h

theorem playable_sampleLookup_success (m : Module) (prof : Profile) (h_play : Playable prof m)
    (k : Fin 96) (insIdx : Nat) (h_ins : insIdx < m.instruments.length)
    (smpIdx : Nat)
    (h_entry : m.instruments[insIdx].noteMap[k.val]? = some (some smpIdx)) :
    ∃ vol, sampleLookup m k (some insIdx) = some (smpIdx, vol) := by
  have h_smp_bound := playable_sample_in_bounds m prof h_play insIdx h_ins k.val k.isLt smpIdx h_entry
  unfold sampleLookup
  have h_inst_elem : m.instruments[insIdx]? = some (m.instruments[insIdx]) :=
    List.getElem?_eq_getElem h_ins
  have h_smp_elem : m.samples[smpIdx]? = some (m.samples[smpIdx]'h_smp_bound) :=
    List.getElem?_eq_getElem h_smp_bound
  simp [h_inst_elem, h_entry, h_smp_elem]

theorem playable_triggerKey_success (m : Module) (prof : Profile) (h_play : Playable prof m)
    (k : Fin 96) (insIdx : Nat) (h_ins : insIdx < m.instruments.length)
    (insNum : Nat) (hasIns : Bool) (ch : PlaybackChannelState) (smpIdx : Nat)
    (h_entry : m.instruments[insIdx].noteMap[k.val]? = some (some smpIdx)) :
    (triggerKey m k (some insIdx) insNum hasIns ch).active = true ∧
    (triggerKey m k (some insIdx) insNum hasIns ch).sampleIndex = some smpIdx := by
  obtain ⟨vol, h_lookup⟩ := playable_sampleLookup_success m prof h_play k insIdx h_ins smpIdx h_entry
  unfold triggerKey
  simp [h_lookup]

-- Headline Theorem: PLAY-03 Channel Instrument Memory & Resolution

theorem instrument_memory (m : Module) (prof : Profile) (cell : Cell) (ch : PlaybackChannelState) :
    ((cell.instrument ≠ 0 ∧ Note.decode cell.note ≠ some .off) →
      (applyCell m cell ch).instrumentIndex = some (cell.instrument - 1) ∧
      (applyCell m cell ch).instrument = cell.instrument) ∧
    (cell.instrument = 0 →
      (applyCell m cell ch).instrumentIndex = ch.instrumentIndex ∧
      (applyCell m cell ch).instrument = ch.instrument) ∧
    (Note.decode cell.note = some .off →
      (applyCell m cell ch).instrumentIndex = ch.instrumentIndex ∧
      (applyCell m cell ch).instrument = ch.instrument ∧
      (applyCell m cell ch).note = .off ∧
      (applyCell m cell ch).keyOn = false ∧
      (applyCell m cell ch).active = ch.active ∧
      (applyCell m cell ch).sampleIndex = ch.sampleIndex ∧
      (applyCell m cell ch).volume = if ch.volumeEnvelopeEnabled then ch.volume else 0) ∧
    (Playable prof m →
      ∀ (insIdx : Nat) (h_ins : insIdx < m.instruments.length) (k : Fin 96) (smpIdx : Nat),
        m.instruments[insIdx].noteMap[k.val]? = some (some smpIdx) →
        smpIdx < m.samples.length ∧ ∃ vol, sampleLookup m k (some insIdx) = some (smpIdx, vol)) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro ⟨h_ins, h_not_off⟩
    exact applyCell_nonzero_instrument m cell ch h_ins h_not_off
  · intro h_zero
    exact applyCell_zero_instrument m cell ch h_zero
  · intro h_off
    exact applyCell_note_off m cell ch h_off
  · intro h_play insIdx h_ins k smpIdx h_entry
    have h_bound := playable_sample_in_bounds m prof h_play insIdx h_ins k.val k.isLt smpIdx h_entry
    have h_lookup := playable_sampleLookup_success m prof h_play k insIdx h_ins smpIdx h_entry
    exact ⟨h_bound, h_lookup⟩

end Tracker.Playback.Channel
