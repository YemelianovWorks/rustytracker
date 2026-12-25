import Std

namespace Tracker.Model

abbrev Word (bits : Nat) := Fin (2 ^ bits)

def checkedAdd (bits a b : Nat) : Option Nat :=
  if a + b < 2 ^ bits then some (a + b) else none

def checkedMul (bits a b : Nat) : Option Nat :=
  if a * b < 2 ^ bits then some (a * b) else none

def wrapping (bits value : Nat) : Nat := value % (2 ^ bits)
def saturating (bits value : Nat) : Nat := min value (2 ^ bits - 1)

inductive WordProfile where
  | u8 | u16 | u32 | u64 | wasm32 | native64
  deriving DecidableEq, Repr

def WordProfile.bits : WordProfile → Nat
  | .u8 => 8 | .u16 => 16 | .u32 => 32 | .u64 => 64
  | .wasm32 => 32 | .native64 => 64

inductive Note where
  | empty | key (index : Fin 96) | off
  deriving DecidableEq, Repr

def Note.encode : Note → Nat
  | .empty => 0 | .key n => n.val + 1 | .off => 121

def Note.decode (raw : Nat) : Option Note :=
  if raw = 0 then some .empty
  else if raw = 121 then some .off
  else if h : 1 ≤ raw ∧ raw ≤ 96 then some (.key ⟨raw - 1, by omega⟩)
  else none

def utf8Bytes : List Char → Nat
  | [] => 0
  | c :: cs => c.utf8Size + utf8Bytes cs

/-- Stop at the first character that does not fit, matching FixedText::new. -/
def fixedPrefix : Nat → List Char → List Char
  | _, [] => []
  | capacity, c :: cs =>
    if c.utf8Size ≤ capacity then c :: fixedPrefix (capacity - c.utf8Size) cs else []

structure Cell where
  note : Nat := 0
  instrument : Nat := 0
  effects : List (Nat × Nat) := [(0, 0), (0, 0)]
  deriving DecidableEq, Repr

structure Pattern where
  rows : Nat
  allocated : Nat
  effectSlots : Nat := 2
  cells : List Cell
  deriving DecidableEq, Repr

def Pattern.index (p : Pattern) (row column : Nat) : Option Nat :=
  if column < p.allocated then
    if row < p.rows then some (row * p.allocated + column) else none
  else none

def Pattern.coordinates (channels index : Nat) : Nat × Nat :=
  (index / channels, index % channels)

inductive LoopKind where
  | none | forward | pingPong
  deriving DecidableEq, Repr

structure Envelope where
  points : List (Nat × Nat) := []
  pointCount : Nat := 0
  sustain : Nat := 0
  loopStart : Nat := 0
  loopEnd : Nat := 0
  flags : Nat := 0
  deriving DecidableEq, Repr

structure Sample where
  identity : Nat
  name : List Char := []
  bits : Nat := 8
  pcm : List Int := []
  length : Nat := 0
  loopStart : Nat := 0
  loopLength : Nat := 0
  loopKind : LoopKind := .none
  volume : Nat := 255
  pan : Nat := 128
  flags : Nat := 3
  fadeout : Nat := 65535
  sampleType : Nat := 0
  finetune : Int := 0
  relativeNote : Int := 0
  deriving DecidableEq, Repr

structure Instrument where
  name : List Char := []
  slots : List (Option Nat)
  noteMap : List (Option Nat)
  volumeEnvelope : Envelope := {}
  panEnvelope : Envelope := {}
  vibrato : Nat × Nat × Nat × Nat := (0, 0, 0, 0)
  fadeout : Nat := 65535
  deriving DecidableEq, Repr

structure Module where
  title : List Char := []
  active : Nat := 8
  linear : Bool := true
  bpm : Nat := 125
  speed : Nat := 6
  mainVolume : Nat := 255
  restart : Nat := 0
  isMod : Bool := false
  orders : List Nat := [0]
  patterns : List Pattern
  instruments : List Instrument
  samples : List Sample
  deriving DecidableEq, Repr

def emptyInstrument (index : Nat) : Instrument :=
  { slots := (List.range 16).map (fun slot => some (index * 16 + slot))
    noteMap := List.replicate 96 (some (index * 16)) }

def vacantInstrument : Instrument :=
  { slots := List.replicate 16 none, noteMap := List.replicate 96 none }

def emptyModule (channels : Nat) : Module :=
  { active := channels
    patterns := [{ rows := 64, allocated := 32, cells := List.replicate 2048 {} }]
    instruments := (List.range 128).map emptyInstrument
    samples := (List.range 2048).map (fun identity => { identity := identity }) }

def makeEmptyModule (channels : Nat) : Option Module :=
  if 1 ≤ channels ∧ channels ≤ 32 then some (emptyModule channels) else none

def rememberInstrument (number : Nat) (previous : Option Nat) : Option Nat :=
  if number = 0 then previous else some (number - 1)

/-- Note map entries are global sample positions, not file-local slot numbers. -/
def resolveSample (m : Module) (number : Nat) (previous : Option Nat) (key : Nat) : Option Sample := do
  let instrument ← rememberInstrument number previous
  let inst ← m.instruments[instrument]?
  let entry ← inst.noteMap[key]?
  let sample ← entry
  m.samples[sample]?

def wordValid (bits value : Nat) : Bool := value < 2 ^ bits

def cellValid (slots : Nat) (cell : Cell) : Bool :=
  wordValid 8 cell.note && wordValid 8 cell.instrument && cell.effects.length == slots &&
    cell.effects.all (fun e => wordValid 8 e.1 && wordValid 8 e.2)

def patternValid (p : Pattern) : Bool :=
  p.rows > 0 && p.rows < 65536 && p.allocated > 0 && p.allocated < 65536 &&
  p.effectSlots > 0 && p.effectSlots < 256 && p.cells.length == p.rows * p.allocated &&
  p.cells.all (cellValid p.effectSlots)

def sampleValid (s : Sample) : Bool :=
  utf8Bytes s.name ≤ 22 && (s.bits == 8 || s.bits == 16) && s.length == s.pcm.length &&
  s.length < 2 ^ 32 && wordValid 32 s.loopStart && wordValid 32 s.loopLength &&
  wordValid 8 s.sampleType && wordValid 8 s.volume && wordValid 8 s.pan && wordValid 8 s.flags &&
  wordValid 16 s.fadeout && s.finetune ≥ -128 && s.finetune ≤ 127 &&
  s.relativeNote ≥ -128 && s.relativeNote ≤ 127 &&
  s.pcm.all (fun v => if s.bits == 8 then -128 ≤ v && v ≤ 127 else -32768 ≤ v && v ≤ 32767)

def envelopeValid (e : Envelope) : Bool :=
  wordValid 8 e.pointCount && wordValid 8 e.sustain && wordValid 8 e.loopStart &&
  wordValid 8 e.loopEnd && wordValid 8 e.flags &&
  e.points.all (fun p => wordValid 16 p.1 && wordValid 16 p.2)

def instrumentValid (count : Nat) (i : Instrument) : Bool :=
  utf8Bytes i.name ≤ 22 && i.slots.length == 16 && i.noteMap.length == 96 &&
  i.slots.all (fun entry => entry.isNone || entry.any (fun index => index < count)) &&
  i.noteMap.all (fun entry => entry.isNone || entry.any (fun index => index < count && i.slots.contains entry)) &&
  envelopeValid i.volumeEnvelope && envelopeValid i.panEnvelope && wordValid 16 i.fadeout &&
  wordValid 8 i.vibrato.1 && wordValid 8 i.vibrato.2.1 &&
  wordValid 8 i.vibrato.2.2.1 && wordValid 8 i.vibrato.2.2.2

/-- A declared editor storage profile, not all modules accepted by every loader. -/
def storageBody (m : Module) : Bool :=
  utf8Bytes m.title ≤ 20 && wordValid 16 m.bpm && wordValid 16 m.speed &&
  wordValid 16 m.mainVolume && m.orders.length > 0 && m.orders.length ≤ 255 &&
  m.patterns.length > 0 && m.patterns.length ≤ 256 && m.instruments.length ≤ 255 &&
  m.orders.all (fun index => index < m.patterns.length) && m.restart < m.orders.length &&
  m.patterns.all patternValid &&
  m.instruments.all (instrumentValid m.samples.length) && m.samples.all sampleValid

def StorageValid (m : Module) : Prop :=
  (1 ≤ m.active ∧ m.active ≤ 32) ∧
  (∀ p ∈ m.patterns, m.active ≤ p.allocated) ∧ storageBody m = true

inductive Profile where
  | xmFT2 | modProTracker | rustySynth | malformed
  deriving DecidableEq, Repr

def loopValid (s : Sample) : Bool :=
  match s.loopKind with
  | .none => true
  | _ => s.loopLength > 0 && s.loopStart + s.loopLength ≤ s.length

/-- Initial discrete domain: valid references, notes, timing, and no-op effects. -/
def playbackBody (m : Module) : Bool :=
  m.bpm > 0 && m.speed > 0 && m.samples.all loopValid &&
  m.patterns.all (fun p => p.cells.all (fun c =>
    (Note.decode c.note).isSome && (c.instrument == 0 || c.instrument ≤ m.instruments.length) &&
    c.effects.all (fun e => e == (0, 0))))

def Playable (profile : Profile) (m : Module) : Prop :=
  StorageValid m ∧ profile ≠ .malformed ∧ playbackBody m = true

/-- Structural admission only. Codec preservation and conversions are M4 obligations. -/
def Exportable (profile : Profile) (m : Module) : Prop :=
  StorageValid m ∧ match profile with
  | .xmFT2 | .rustySynth => True
  | .modProTracker => m.active = 4 ∧ m.instruments.length ≤ 31 ∧
      ∀ p ∈ m.patterns, p.rows = 64
  | .malformed => False

structure PlaybackObservation where
  order : Nat := 0
  row : Nat := 0
  tick : Nat := 0
  instrumentMemory : List (Option Nat) := []
  samplePositions : List Nat := []
  deriving DecidableEq, Repr

end Tracker.Model
