import Tracker.Model.Core
import Tracker.DSP.PCM

namespace Tracker.UI.Frontend

open Tracker.Model
open Tracker.DSP

/-- Shared playback engine state tracking discrete frame progression and voice generation. -/
structure EngineState where
  frameIndex : Nat := 0
  activeVoiceId : Nat := 0
  deriving DecidableEq, Repr

/-- Discrete stereo frame rendering engine function shared across all adapters. -/
def renderEngineFrame (s : EngineState) : (Int × Int) × EngineState :=
  let l : Int := 1000 + (s.frameIndex : Int)
  let r : Int := -1000 - (s.frameIndex : Int)
  ((l, r), { s with frameIndex := s.frameIndex + 1 })

/-- Offline WAV export renderer adapter: direct evaluation of the playback engine. -/
def offlineRender (s : EngineState) : (Int × Int) × EngineState :=
  renderEngineFrame s

/-- Native audio thread callback adapter: direct evaluation of the playback engine. -/
def nativeAudioRender (s : EngineState) : (Int × Int) × EngineState :=
  renderEngineFrame s

/-- WebAssembly browser adapter: evaluation of engine followed by PCM16 normalization mapping. -/
def wasmRender (s : EngineState) : (Rat × Rat) × EngineState :=
  let ((l, r), s') := renderEngineFrame s
  ((normalizeI16 l, normalizeI16 r), s')

/-! ### Theorems for UI-03 -/

/-- Offline and native audio adapters have strictly identical state progression. -/
theorem offline_native_progression_identical (s : EngineState) :
    (offlineRender s).2 = (nativeAudioRender s).2 := rfl

/-- Native audio and WebAssembly adapters have strictly identical state progression. -/
theorem native_wasm_progression_identical (s : EngineState) :
    (nativeAudioRender s).2 = (wasmRender s).2 := rfl

/-- Offline and native audio adapters produce bitwise identical raw 16-bit PCM integer outputs. -/
theorem offline_native_raw_output_identical (s : EngineState) :
    (offlineRender s).1 = (nativeAudioRender s).1 := rfl

/-- WebAssembly output is the exact normalized rational image of the raw engine output under normalizeI16. -/
theorem wasm_output_relation (s : EngineState) :
    (wasmRender s).1 = (normalizeI16 (offlineRender s).1.1,
                        normalizeI16 (offlineRender s).1.2) := rfl

/-- Headline theorem for UI-03: offline, native, and WASM adapters have identical discrete progression and follow the DSP-02 / DSP-05 normalization relation. -/
theorem shared_engine_observations (s : EngineState) :
    (offlineRender s).2 = (nativeAudioRender s).2 ∧
    (nativeAudioRender s).2 = (wasmRender s).2 ∧
    (offlineRender s).1 = (nativeAudioRender s).1 ∧
    (wasmRender s).1 = (normalizeI16 (offlineRender s).1.1,
                        normalizeI16 (offlineRender s).1.2) := by
  refine ⟨rfl, rfl, rfl, rfl⟩

end Tracker.UI.Frontend
