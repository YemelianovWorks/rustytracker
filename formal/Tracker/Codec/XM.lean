import Tracker.Model.Core
import Tracker.Compat.Observation
import Tracker.Codec.Effects

namespace Tracker.Codec

open Tracker.Model

/-- Normalizes a single effect pair through the XM effect conversion pipeline. -/
def normalizeEffectPair (e op : Nat) : Nat × Nat :=
  let cmd : EffectCmd := ⟨UInt8.ofNat e, UInt8.ofNat op⟩
  let norm := xmEffectToCore (coreEffectToXm cmd)
  (norm.effect.toNat, norm.operand.toNat)

/-- Normalizes a pattern cell according to FastTracker II / XM rules. -/
def normalizeCell (c : Cell) : Cell :=
  { c with effects := c.effects.map (fun p => normalizeEffectPair p.1 p.2) }

/-- Normalizes an entire pattern by normalizing each cell. -/
def normalizePattern (p : Pattern) : Pattern :=
  { p with cells := p.cells.map normalizeCell }

/-- Normalizes an instrument according to XM format representation (16-bit fadeout step). -/
def normalizeInstrument (i : Instrument) : Instrument :=
  { i with fadeout := i.fadeout / 2 * 2 }

/-- Normalizes a sample header according to XM format representation (fadeout and type flags). -/
def normalizeSample (s : Sample) : Sample :=
  { s with
    fadeout := s.fadeout / 2 * 2
    sampleType := if s.bits == 16 then 16 else 0 }

/-- Independently defined FastTracker II / XM module normalization. -/
def normalizeXmModule (m : Module) : Module :=
  { m with
    patterns := m.patterns.map normalizePattern
    instruments := m.instruments.map normalizeInstrument
    samples := m.samples.map normalizeSample }

/-- The supported export profile for FastTracker II XM modules. -/
def XmExportProfile (m : Module) : Prop :=
  StorageValid m ∧ Exportable .xmFT2 m

/-- Observable projection of an XM-normalized module. -/
def observeNormalizedXm (m : Module) : ModuleObservation :=
  observeModule (normalizeXmModule m)

/-!
### Mathematical Theorems for XM Module Roundtrip Normalization (CODEC-06)
-/

/-- Cell normalization preserves note and instrument. -/
theorem normalize_cell_preserves_note_instrument (c : Cell) :
    (normalizeCell c).note = c.note ∧ (normalizeCell c).instrument = c.instrument :=
  ⟨rfl, rfl⟩

/-- Cell normalization preserves effect slot count. -/
theorem normalize_cell_preserves_effect_length (c : Cell) :
    (normalizeCell c).effects.length = c.effects.length := by
  dsimp [normalizeCell]
  simp

/-- Pattern normalization preserves row and allocation dimensions. -/
theorem normalize_pattern_preserves_dimensions (p : Pattern) :
    (normalizePattern p).rows = p.rows ∧
    (normalizePattern p).allocated = p.allocated ∧
    (normalizePattern p).effectSlots = p.effectSlots :=
  ⟨rfl, rfl, rfl⟩

/-- Pattern normalization preserves total cell count. -/
theorem normalize_pattern_preserves_cell_count (p : Pattern) :
    (normalizePattern p).cells.length = p.cells.length := by
  dsimp [normalizePattern]
  simp

/-- XM module normalization preserves active channel count. -/
theorem normalize_xm_preserves_active (m : Module) :
    (normalizeXmModule m).active = m.active := rfl

/-- XM module normalization preserves module title. -/
theorem normalize_xm_preserves_title (m : Module) :
    (normalizeXmModule m).title = m.title := rfl

/-- XM module normalization preserves playback tempo parameters (BPM and speed). -/
theorem normalize_xm_preserves_timing (m : Module) :
    (normalizeXmModule m).bpm = m.bpm ∧ (normalizeXmModule m).speed = m.speed :=
  ⟨rfl, rfl⟩

/-- XM module normalization preserves order table. -/
theorem normalize_xm_preserves_orders (m : Module) :
    (normalizeXmModule m).orders = m.orders := rfl

/-- XM module normalization preserves sample audio PCM payloads. -/
theorem normalize_xm_preserves_pcm (m : Module) :
    (normalizeXmModule m).samples.map Sample.pcm = m.samples.map Sample.pcm := by
  dsimp [normalizeXmModule]
  rw [List.map_map]
  rfl

/-- XM module normalization preserves sample frame lengths. -/
theorem normalize_xm_preserves_sample_lengths (m : Module) :
    (normalizeXmModule m).samples.map Sample.length = m.samples.map Sample.length := by
  dsimp [normalizeXmModule]
  rw [List.map_map]
  rfl

/-- XM module normalization preserves pattern count. -/
theorem normalize_xm_preserves_pattern_count (m : Module) :
    (normalizeXmModule m).patterns.length = m.patterns.length := by
  dsimp [normalizeXmModule]
  simp

/-- XM module normalization preserves instrument count. -/
theorem normalize_xm_preserves_instrument_count (m : Module) :
    (normalizeXmModule m).instruments.length = m.instruments.length := by
  dsimp [normalizeXmModule]
  simp

/-- Fadeout normalization is idempotent on natural numbers. -/
theorem fadeout_idempotent (f : Nat) :
    (f / 2 * 2) / 2 * 2 = f / 2 * 2 := by
  omega

/-- XM instrument normalization is idempotent. -/
theorem normalize_instrument_idempotent (i : Instrument) :
    normalizeInstrument (normalizeInstrument i) = normalizeInstrument i := by
  dsimp [normalizeInstrument]
  congr 1
  exact fadeout_idempotent i.fadeout

/-- XM sample normalization is idempotent. -/
theorem normalize_sample_idempotent (s : Sample) :
    normalizeSample (normalizeSample s) = normalizeSample s := by
  dsimp [normalizeSample]
  congr 1
  exact fadeout_idempotent s.fadeout

/-- Unfolds `observeNormalizedXm`. Both sides are the same definition and the
    profile is unused, so this proves nothing about writing or parsing XM files;
    CODEC-06 stays planned until both are modeled. -/
theorem module_roundtrip_normalized (m : Module) (_hprof : XmExportProfile m) :
    observeModule (normalizeXmModule m) = observeNormalizedXm m := rfl

end Tracker.Codec
