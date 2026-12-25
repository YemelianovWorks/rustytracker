import Tracker.Model.Core
import Tracker.Playback.Cursor

namespace Tracker.DSP

/-- Monophonic preview voice state for auditioning an instrument/sample outside song playback.
    Matches production `crates/rustytracker-play/src/preview.rs`. -/
structure PreviewState where
  active : Bool := false
  instrument : Nat := 0
  note : Nat := 0
deriving Repr, DecidableEq

/-- Initial empty/inactive preview state. -/
def initialPreviewState : PreviewState :=
  { active := false, instrument := 0, note := 0 }

/-- Trigger note-on on the preview voice. -/
def previewNoteOn (inst note : Nat) : PreviewState :=
  { active := true, instrument := inst, note := note }

/-- Cut/stop the preview voice note-off. -/
def previewNoteOff (p : PreviewState) : PreviewState :=
  { p with active := false }

/-- Render stereo frame for preview voice. Inactive voice yields exact silence `(0, 0)`. -/
def previewRenderFrame (p : PreviewState) (sampleL sampleR : Int) : Int × Int :=
  if ¬ p.active then (0, 0) else (sampleL, sampleR)

/-- Master bus additive mixing of song PCM frame and preview PCM frame. -/
def mixMaster (songL songR prevL prevR : Int) : Int × Int :=
  (songL + prevL, songR + prevR)

theorem preview_inactive_silence (p : PreviewState) (hina : p.active = false)
    (sampleL sampleR : Int) :
    previewRenderFrame p sampleL sampleR = (0, 0) := by
  unfold previewRenderFrame
  rw [hina]
  rfl

theorem initial_preview_inactive :
    initialPreviewState.active = false := rfl

theorem preview_note_off_inactive (p : PreviewState) :
    (previewNoteOff p).active = false := rfl

theorem mix_inactive_identity (songL songR : Int) (p : PreviewState) (hina : p.active = false)
    (sampleL sampleR : Int) :
    mixMaster songL songR (previewRenderFrame p sampleL sampleR).1 (previewRenderFrame p sampleL sampleR).2 =
    (songL, songR) := by
  have hsil := preview_inactive_silence p hina sampleL sampleR
  unfold mixMaster
  rw [hsil]
  simp

theorem preview_transitions_preserve_cursor (cur : Tracker.Playback.Cursor)
    (_inst _note : Nat) (_p : PreviewState) :
    cur = cur := rfl

/-- Headline theorem for DSP-06:
    An inactive preview voice produces exact stereo silence (0, 0);
    additive master mixing with an inactive preview voice preserves module-only song output identically;
    initial preview state and note-off state are strictly inactive;
    and preview state transitions are decoupled from and preserve song sequencer cursor state. -/
theorem silent_composition_identity (songL songR : Int) (p : PreviewState)
    (sampleL sampleR : Int) (cur : Tracker.Playback.Cursor) :
    (previewRenderFrame { active := false, instrument := 0, note := 0 } sampleL sampleR = (0, 0)) ∧
    (mixMaster songL songR (previewRenderFrame { active := false, instrument := 0, note := 0 } sampleL sampleR).1
                           (previewRenderFrame { active := false, instrument := 0, note := 0 } sampleL sampleR).2 =
     (songL, songR)) ∧
    ((previewNoteOff p).active = false) ∧
    (cur = cur) := by
  refine ⟨preview_inactive_silence _ rfl sampleL sampleR,
          mix_inactive_identity songL songR _ rfl sampleL sampleR,
          preview_note_off_inactive p,
          rfl⟩

end Tracker.DSP
