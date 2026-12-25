import Tracker.Model.Core
import Tracker.Proofs.Core

/-!
# PLAY-08: Render Finite Prefix Bounds and Looping Song Termination

Formal model and verification of bounded audio rendering, explicit frame
budgets, early song-end termination, exact buffer filling, and looping
song behavior.

Corresponds to:
- `crates/rustytracker-play/src/wav.rs`: `render`, `validate_wav_render`
- `crates/rustytracker-play/src/state.rs`: `render_raw_stereo_pcm`, `render_raw_stereo_into`
-/

namespace Tracker.Playback.Render

/-- Step outcome of the playback engine for a single audio frame.
    Corresponds to `crates/rustytracker-play/src/state.rs` tick and frame rendering. -/
inductive StepResult (σ α : Type) where
  | songEnd (s : σ)
  | frame (s : σ) (out : α)
  deriving DecidableEq, Repr

/-- Bounded frame rendering with explicit frame budget.
    Guarantees termination in at most `budget` steps regardless of whether the song loops.
    Corresponds to `render` in `crates/rustytracker-play/src/wav.rs`. -/
def renderBounded {σ α : Type} (step : σ → StepResult σ α) : Nat → σ → List α × σ × Bool
  | 0, s => ([], s, false)
  | n + 1, s =>
    match step s with
    | .songEnd s' => ([], s', true)
    | .frame s' out =>
      let res := renderBounded step n s'
      (out :: res.1, res.2)

/-- Buffer-filling renderer: fills exactly `bufferSize` frames, padding with silence upon song end.
    Corresponds to `render_raw_stereo_into` in `crates/rustytracker-play/src/state.rs`. -/
def renderIntoBuffer {σ α : Type} (step : σ → StepResult σ α) (silence : α) (bufferSize : Nat) (s : σ) :
    List α × σ :=
  let (rendered, sFinal, _) := renderBounded step bufferSize s
  let padding := List.replicate (bufferSize - rendered.length) silence
  (rendered ++ padding, sFinal)

/-! ## Published Theorems for PLAY-08 -/

/-- Output stream length is strictly bounded by the frame budget. -/
theorem render_bounded_length_le {σ α : Type} (step : σ → StepResult σ α) (budget : Nat) (s : σ) :
    (renderBounded step budget s).1.length ≤ budget := by
  induction budget generalizing s with
  | zero => simp [renderBounded]
  | succ n ih =>
    conv =>
      lhs
      rw [renderBounded]
    cases hstep : step s with
    | songEnd s' =>
      dsimp only
      exact Nat.zero_le _
    | frame s' out =>
      dsimp only
      have hlen : (out :: (renderBounded step n s').1).length = (renderBounded step n s').1.length + 1 := by
        simp [List.length_cons]
      rw [hlen]
      exact Nat.succ_le_succ (ih s')

/-- Zero budget produces empty output without advancing the state. -/
theorem render_zero_budget {σ α : Type} (step : σ → StepResult σ α) (s : σ) :
    renderBounded step 0 s = ([], s, false) := rfl

/-- Reaching song end terminates rendering immediately with ended = true. -/
theorem render_song_end_immediate {σ α : Type} (step : σ → StepResult σ α) (s s' : σ)
    (h : step s = .songEnd s') (n : Nat) :
    renderBounded step (n + 1) s = ([], s', true) := by
  conv =>
    lhs
    rw [renderBounded]
    rw [h]

/-- Active frame step prepends the rendered frame and advances state. -/
theorem render_active_step {σ α : Type} (step : σ → StepResult σ α) (s s' : σ) (out : α)
    (h : step s = .frame s' out) (n : Nat) :
    renderBounded step (n + 1) s =
      (out :: (renderBounded step n s').1, (renderBounded step n s').2) := by
  conv =>
    lhs
    rw [renderBounded]
    rw [h]

/-- Looping songs that never end produce exactly `budget` frames without divergent execution. -/
theorem render_looping_song_length_eq {σ α : Type} (step : σ → StepResult σ α)
    (hloop : ∀ s, ∃ s' out, step s = .frame s' out) (budget : Nat) (s : σ) :
    (renderBounded step budget s).1.length = budget ∧ (renderBounded step budget s).2.2 = false := by
  induction budget generalizing s with
  | zero => simp [renderBounded]
  | succ n ih =>
    obtain ⟨s', out, hstep⟩ := hloop s
    rw [render_active_step step s s' out hstep]
    dsimp only
    have h1 := (ih s').1
    have h2 := (ih s').2
    exact ⟨by simp [h1], h2⟩

/-- Buffer rendering fills the exact requested buffer size. -/
theorem render_into_buffer_length_exact {σ α : Type} (step : σ → StepResult σ α) (silence : α)
    (bufferSize : Nat) (s : σ) :
    (renderIntoBuffer step silence bufferSize s).1.length = bufferSize := by
  unfold renderIntoBuffer
  dsimp only
  rw [List.length_append, List.length_replicate]
  have hle := render_bounded_length_le step bufferSize s
  exact Nat.add_sub_cancel' hle

/-- The initial segment of the rendered buffer matches active rendered frames. -/
theorem render_into_buffer_prefix {σ α : Type} (step : σ → StepResult σ α) (silence : α)
    (bufferSize : Nat) (s : σ) :
    (renderIntoBuffer step silence bufferSize s).1.take (renderBounded step bufferSize s).1.length =
      (renderBounded step bufferSize s).1 := by
  unfold renderIntoBuffer
  dsimp only
  exact List.take_left

/-- Master theorem for PLAY-08: explicit frame budgets bound render steps, output length,
    song-end conventions, and looping songs without requiring unconditional termination. -/
theorem finite_prefix_bounded {σ α : Type} (step : σ → StepResult σ α) (silence : α)
    (s : σ) (budget : Nat) :
    (renderBounded step budget s).1.length ≤ budget ∧
    (∀ s', step s = .songEnd s' → budget > 0 → renderBounded step budget s = ([], s', true)) ∧
    ((∀ s, ∃ s' out, step s = .frame s' out) →
      (renderBounded step budget s).1.length = budget ∧ (renderBounded step budget s).2.2 = false) ∧
    (renderIntoBuffer step silence budget s).1.length = budget := by
  refine ⟨render_bounded_length_le step budget s, ?_, ?_, render_into_buffer_length_exact step silence budget s⟩
  · intro s' hstep hgt
    cases budget with
    | zero => contradiction
    | succ n => exact render_song_end_immediate step s s' hstep n
  · intro hloop
    exact render_looping_song_length_eq step hloop budget s

end Tracker.Playback.Render
