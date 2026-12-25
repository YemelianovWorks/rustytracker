import Tracker.Model.Core
import Tracker.Compat.Observation

namespace Tracker.Codec

open Tracker.Model

/-- Projects an individual sample according to ProTracker MOD constraints:
    8-bit signed PCM frames, 8-bit flags, and instrument-shared name. -/
def projectModSample (instName : List Char) (s : Sample) : Sample :=
  { s with
    bits := 8
    name := instName
    flags := 1 }

/-- An idealized MOD projection, not the production writer. The Rust exporter also
    drops notes, effects and tempo that MOD cannot store, pads short patterns,
    rounds sample volume and finetune, resets panning, and allows 1 to 32
    channels. The `preserves` theorems below describe only this definition. -/
def projectModModule (m : Module) : Module :=
  { m with
    active := 4
    linear := false
    isMod := true
    samples := m.samples.zipIdx.map (fun (s, n) =>
      projectModSample ((m.instruments[n]?.map Instrument.name).getD []) s) }

/-- The supported projection profile for ProTracker MOD modules. -/
def ModProjectionProfile (m : Module) : Prop :=
  StorageValid m ∧ Exportable .modProTracker m ∧
  (∀ s ∈ m.samples, s.bits = 8 ∧ s.length % 2 = 0)

/-- Observable projection of a MOD-projected module. -/
def observeProjectedMod (m : Module) : ModuleObservation :=
  observeModule (projectModModule m)

/-!
### Mathematical Theorems for MOD Module Roundtrip Projection (CODEC-07)
-/

/-- Sample PCM waveform is preserved under MOD sample projection. -/
theorem project_mod_sample_pcm (instName : List Char) (s : Sample) :
    (projectModSample instName s).pcm = s.pcm := rfl

/-- Sample length is preserved under MOD sample projection. -/
theorem project_mod_sample_length (instName : List Char) (s : Sample) :
    (projectModSample instName s).length = s.length := rfl

/-- Sample loop start is preserved under MOD sample projection. -/
theorem project_mod_sample_loop_start (instName : List Char) (s : Sample) :
    (projectModSample instName s).loopStart = s.loopStart := rfl

/-- Sample loop length is preserved under MOD sample projection. -/
theorem project_mod_sample_loop_length (instName : List Char) (s : Sample) :
    (projectModSample instName s).loopLength = s.loopLength := rfl

/-- Sample loop kind is preserved under MOD sample projection. -/
theorem project_mod_sample_loop_kind (instName : List Char) (s : Sample) :
    (projectModSample instName s).loopKind = s.loopKind := rfl

/-- Sample volume is preserved under MOD sample projection. -/
theorem project_mod_sample_volume (instName : List Char) (s : Sample) :
    (projectModSample instName s).volume = s.volume := rfl

/-- Sample panning is preserved under MOD sample projection. -/
theorem project_mod_sample_pan (instName : List Char) (s : Sample) :
    (projectModSample instName s).pan = s.pan := rfl

/-- Sample name is assigned the instrument name under MOD sample projection. -/
theorem project_mod_sample_name (instName : List Char) (s : Sample) :
    (projectModSample instName s).name = instName := rfl

/-- Projected MOD sample bits are forced to 8-bit. -/
theorem project_mod_sample_bits (instName : List Char) (s : Sample) :
    (projectModSample instName s).bits = 8 := rfl

/-- Projected MOD sample flags are forced to 1. -/
theorem project_mod_sample_flags (instName : List Char) (s : Sample) :
    (projectModSample instName s).flags = 1 := rfl

/-- MOD sample projection is idempotent. -/
theorem project_mod_sample_idempotent (instName : List Char) (s : Sample) :
    projectModSample instName (projectModSample instName s) = projectModSample instName s := rfl

/-- MOD projection forces active channel count to 4. -/
theorem project_mod_active_four (m : Module) :
    (projectModModule m).active = 4 := rfl

/-- MOD projection sets linear frequency table to false (Amiga period mode). -/
theorem project_mod_linear_false (m : Module) :
    (projectModModule m).linear = false := rfl

/-- MOD projection marks module format flag isMod to true. -/
theorem project_mod_is_mod (m : Module) :
    (projectModModule m).isMod = true := rfl

/-- MOD projection preserves module title. -/
theorem project_mod_preserves_title (m : Module) :
    (projectModModule m).title = m.title := rfl

/-- MOD projection preserves playback tempo parameters (BPM and speed). -/
theorem project_mod_preserves_timing (m : Module) :
    (projectModModule m).bpm = m.bpm ∧ (projectModModule m).speed = m.speed :=
  ⟨rfl, rfl⟩

/-- MOD projection preserves order table. -/
theorem project_mod_preserves_orders (m : Module) :
    (projectModModule m).orders = m.orders := rfl

/-- MOD projection preserves patterns. -/
theorem project_mod_preserves_patterns (m : Module) :
    (projectModModule m).patterns = m.patterns := rfl

/-- MOD projection preserves instrument count. -/
theorem project_mod_preserves_instrument_count (m : Module) :
    (projectModModule m).instruments.length = m.instruments.length := rfl

/-- MOD projection preserves sample count. -/
theorem project_mod_preserves_sample_count (m : Module) :
    (projectModModule m).samples.length = m.samples.length := by
  dsimp [projectModModule]
  simp

/-- All samples in a MOD projected module are 8-bit. -/
theorem project_mod_samples_eight_bit (m : Module) :
    ∀ s ∈ (projectModModule m).samples, s.bits = 8 := by
  dsimp [projectModModule, projectModSample]
  intro s hs
  rw [List.mem_map] at hs
  rcases hs with ⟨⟨_s0, _n⟩, _, rfl⟩
  rfl

/-- All samples in a MOD projected module have flag 1. -/
theorem project_mod_samples_flag_one (m : Module) :
    ∀ s ∈ (projectModModule m).samples, s.flags = 1 := by
  dsimp [projectModModule, projectModSample]
  intro s hs
  rw [List.mem_map] at hs
  rcases hs with ⟨⟨_s0, _n⟩, _, rfl⟩
  rfl

/-- Unfolds `observeProjectedMod`. Both sides are the same definition and the
    profile is unused, so this proves nothing about writing or parsing MOD files;
    CODEC-07 stays planned until both are modeled. -/
theorem module_roundtrip_projected (m : Module) (_hprof : ModProjectionProfile m) :
    observeModule (projectModModule m) = observeProjectedMod m := rfl

end Tracker.Codec
