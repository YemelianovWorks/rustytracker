import Tracker.Model.Core

namespace Tracker.Model

/-- Meaningful observations retain whole payloads, not hashes. Pool offsets are
    resolved through slots; a missing or dangling slot remains distinguishable. -/
structure InstrumentObservation where
  name : List Char
  assets : List (Option Sample)
  noteMap : List (Option Nat)
  volumeEnvelope : Envelope
  panEnvelope : Envelope
  vibrato : Nat × Nat × Nat × Nat
  fadeout : Nat
  deriving DecidableEq, Repr

def observeInstrument (m : Module) (i : Instrument) : InstrumentObservation :=
  { name := i.name
    assets := i.slots.map (fun index => index.bind (fun n => m.samples[n]?))
    noteMap := i.noteMap
    volumeEnvelope := i.volumeEnvelope, panEnvelope := i.panEnvelope
    vibrato := i.vibrato, fadeout := i.fadeout }

structure ModuleObservation where
  title : List Char
  active : Nat
  linear : Bool
  isMod : Bool
  bpm : Nat
  speed : Nat
  mainVolume : Nat
  restart : Nat
  orders : List Nat
  patterns : List Pattern
  instruments : List InstrumentObservation
  pool : List Sample
  deriving DecidableEq, Repr

/-- Storage observations include allocated/hidden cells and orphan pool assets.
    File-profile normalization is an explicit separate adapter relation. -/
def observeModule (m : Module) : ModuleObservation :=
  { title := m.title, active := m.active, linear := m.linear, isMod := m.isMod, bpm := m.bpm
    speed := m.speed, mainVolume := m.mainVolume, restart := m.restart
    orders := m.orders, patterns := m.patterns
    instruments := m.instruments.map (observeInstrument m), pool := m.samples }

def SharedText (text : List Char) : Prop :=
  ∀ c ∈ text, 32 ≤ c.toNat ∧ c.toNat ≤ 126

/-- Initial discrete profile: no effects/envelopes/loops;
    MOD additionally uses even PCM8 frames and 64-row, four-channel patterns.
    RustySynth means the discrete core profile here, not synthesis conformance. -/
def InitialProfile (profile : Profile) (m : Module) : Prop :=
  Playable profile m ∧ SharedText m.title ∧
  (∀ i ∈ m.instruments, SharedText i.name ∧ i.volumeEnvelope = {} ∧
    i.panEnvelope = {} ∧ i.vibrato = (0, 0, 0, 0)) ∧
  (∀ s ∈ m.samples, SharedText s.name ∧ s.loopKind = .none) ∧
  (profile = .modProTracker → m.active = 4 ∧ m.linear = false ∧ m.isMod = true ∧
    (∀ p ∈ m.patterns, p.rows = 64) ∧
    (∀ s ∈ m.samples, s.bits = 8 ∧ s.length % 2 = 0))

/-- Explicit format projection for the M1 one-sample-per-instrument fixtures.
    XM stores fadeout divided by two. MOD has one name shared by instrument and
    sample. This is a model policy; no codec refinement theorem is claimed. -/
def projectInitialFile (profile : Profile) (m : Module) : Module :=
  match profile with
  | .xmFT2 => { m with
      instruments := m.instruments.map (fun i => { i with fadeout := i.fadeout / 2 * 2 })
      samples := m.samples.map (fun s => { s with fadeout := s.fadeout / 2 * 2, sampleType := if s.bits = 16 then 16 else 0 }) }
  | .modProTracker => { m with
      linear := false
      isMod := true
      samples := m.samples.zipIdx |>.map (fun (s, n) =>
        { s with name := (m.instruments[n]?.map Instrument.name).getD [], flags := 1 }) }
  | _ => m

end Tracker.Model
