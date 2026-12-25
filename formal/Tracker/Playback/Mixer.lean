import Tracker.Model.Core
import Tracker.Proofs.Core

/-!
# PLAY-09: Mixer Mute/Solo State Projection and Voice Evolution

Formal model and verification of track controls (mute, solo, armed, stopped),
audibility projection, command acceptance, and voice state invariance under
mute/solo toggling.

Corresponds to:
- `crates/rustytracker-play/src/mixer.rs`: `MixerTrackControl`, `has_any_solo`,
  `channel_is_solo_active`, `channel_is_muted_by_controls`, `handle_commands`,
  `set_track_controls`, `render_stereo_frame`, `render_mono_frame`
-/

namespace Tracker.Playback.Mixer

/-- Track control configuration for a single mixer channel.
    Corresponds to `MixerTrackControl` in `crates/rustytracker-play/src/mixer.rs`. -/
structure TrackControl where
  armed : Bool := true
  muted : Bool := false
  solo : Bool := false
  stopped : Bool := false
  volume : Nat := 255
  pan : Nat := 128
  deriving DecidableEq, Repr

/-- Default track control (armed, unmuted, unsoloed, unstopped, full volume, centered pan). -/
def defaultControl : TrackControl := {}

/-- Lookup track control for a channel with fallback to default. -/
def getControl (controls : List TrackControl) (ch : Nat) : TrackControl :=
  controls.getD ch defaultControl

/-- Check if any track has the solo flag enabled. -/
def hasAnySolo (controls : List TrackControl) : Bool :=
  controls.any (fun c => c.solo)

/-- Check if a channel is active under the current solo state. -/
def isSoloActive (controls : List TrackControl) (hasSolo : Bool) (ch : Nat) : Bool :=
  let c := getControl controls ch
  if !c.armed || c.stopped || c.muted then
    false
  else if !hasSolo then
    true
  else
    c.solo

/-- Determine whether a channel's audio is audible in the mix.
    Inaudible channels are gated to silence during mixdown. -/
def isAudible (controls : List TrackControl) (ch : Nat) : Bool :=
  let c := getControl controls ch
  let hasSolo := hasAnySolo controls
  c.armed && (!c.stopped) && (!c.muted) && isSoloActive controls hasSolo ch

/-- Determine whether sequencer commands (trigger, update) are accepted on a channel.
    Stopped and disarmed tracks ignore commands, while muted tracks accept and execute them. -/
def isCommandAccepted (controls : List TrackControl) (ch : Nat) : Bool :=
  let c := getControl controls ch
  c.armed && (!c.stopped)

/-- Voice runtime state in the mixer engine. -/
structure VoiceState where
  channel : Nat := 0
  active : Bool := false
  sampleIndex : Option Nat := none
  sampleFrame : Nat := 0
  volume : Nat := 0
  panning : Nat := 128
  period : Nat := 0
  keyOn : Bool := true
  sampleBackward : Bool := false
  fadeoutVolume : Nat := 65535
  volEnvVal : Nat := 256
  panEnvVal : Nat := 128
  deriving DecidableEq, Repr

/-- Sequencer commands dispatched to mixer voices. -/
inductive MixerCommand where
  | trigger (sampleIndex : Nat) (volume panning period : Nat)
  | update (volume panning period : Nat)
  | stop
  deriving DecidableEq, Repr

/-- Execute a command directly on a voice state. -/
def execCommand (cmd : MixerCommand) (v : VoiceState) : VoiceState :=
  match cmd with
  | .trigger sIdx vol pan per =>
    { v with active := true, sampleIndex := some sIdx, volume := vol,
             panning := pan, period := per, sampleFrame := 0, sampleBackward := false }
  | .update vol pan per =>
    { v with volume := vol, panning := pan, period := per }
  | .stop =>
    { v with active := false, sampleIndex := none, sampleFrame := 0 }

/-- Stop and deactivate a voice. -/
def stopVoice (v : VoiceState) : VoiceState :=
  { v with active := false, sampleIndex := none, sampleFrame := 0 }

/-- Apply a command conditioned on track control acceptance. -/
def applyCommand (controls : List TrackControl) (cmd : MixerCommand) (v : VoiceState) : VoiceState :=
  if isCommandAccepted controls v.channel then execCommand cmd v else v

/-- Apply track control changes to a voice (disarmed or stopped tracks halt the voice). -/
def applyTrackControl (c : TrackControl) (v : VoiceState) : VoiceState :=
  if !c.armed || c.stopped then stopVoice v else v

/-- Single-frame voice sequencer evolution step (pitch/sample/envelope advance).
    Crucially independent of track mute and solo states. -/
def stepVoice (v : VoiceState) : VoiceState :=
  if v.active then { v with sampleFrame := v.sampleFrame + 1 } else v

/-- Audio output mixing with mute/solo gating and volume scaling. -/
def mixAudio (controls : List TrackControl) (pcm : Int) (v : VoiceState) : Int :=
  if isAudible controls v.channel then
    let c := getControl controls v.channel
    pcm * (c.volume : Int) / 255
  else
    0

/-- Run a combined sequence of commands and frame steps. -/
def runPipeline (controls : List TrackControl) (cmds : List MixerCommand) (steps : Nat) (v : VoiceState) : VoiceState :=
  let vAfterCmds := cmds.foldl (fun acc cmd => applyCommand controls cmd acc) v
  (List.range steps).foldl (fun acc _ => stepVoice acc) vAfterCmds

/-! ## Published Theorems for PLAY-09 -/

/-- Exact condition for channel audibility in the mixer. -/
theorem is_audible_iff (controls : List TrackControl) (ch : Nat) :
    isAudible controls ch = true ↔
      (getControl controls ch).armed = true ∧
      (getControl controls ch).stopped = false ∧
      (getControl controls ch).muted = false ∧
      (hasAnySolo controls = true → (getControl controls ch).solo = true) := by
  unfold isAudible isSoloActive
  dsimp only
  generalize hc : getControl controls ch = c
  generalize hs : hasAnySolo controls = hasSolo
  cases c.armed <;> cases c.stopped <;> cases c.muted <;> cases hasSolo <;> cases c.solo <;> simp

/-- Muted channels are strictly inaudible. -/
theorem mute_implies_inaudible (controls : List TrackControl) (ch : Nat)
    (hmute : (getControl controls ch).muted = true) :
    isAudible controls ch = false := by
  unfold isAudible isSoloActive
  dsimp only
  rw [hmute]
  cases (getControl controls ch).armed <;> cases (getControl controls ch).stopped <;> simp

/-- Inaudible channels contribute silence (0) to the audio mix. -/
theorem inaudible_yields_silence (controls : List TrackControl) (pcm : Int) (v : VoiceState)
    (hinaudible : isAudible controls v.channel = false) :
    mixAudio controls pcm v = 0 := by
  unfold mixAudio
  simp [hinaudible]

/-- Soloed armed unmuted channels are audible. -/
theorem solo_active_audible (controls : List TrackControl) (ch : Nat)
    (h_arm : (getControl controls ch).armed = true)
    (h_stop : (getControl controls ch).stopped = false)
    (h_mute : (getControl controls ch).muted = false)
    (h_solo : (getControl controls ch).solo = true) :
    isAudible controls ch = true := by
  rw [is_audible_iff]
  exact ⟨h_arm, h_stop, h_mute, fun _ => h_solo⟩

/-- Muted channels continue to accept and execute sequencer commands. -/
theorem muted_channel_accepts_commands (controls : List TrackControl) (ch : Nat)
    (h_arm : (getControl controls ch).armed = true)
    (h_stop : (getControl controls ch).stopped = false) :
    isCommandAccepted controls ch = true := by
  unfold isCommandAccepted
  simp [h_arm, h_stop]

/-- Stopped or disarmed channels reject commands. -/
theorem stopped_disarmed_rejects_commands (controls : List TrackControl) (ch : Nat)
    (h : (getControl controls ch).armed = false ∨ (getControl controls ch).stopped = true) :
    isCommandAccepted controls ch = false := by
  unfold isCommandAccepted
  cases h with
  | inl harm => simp [harm]
  | inr hstop => simp [hstop]

/-- Command acceptance depends only on armed and stopped flags, invariant under mute/solo. -/
theorem mute_solo_preserves_command_acceptance (c1 c2 : List TrackControl) (ch : Nat)
    (harm : (getControl c1 ch).armed = (getControl c2 ch).armed)
    (hstop : (getControl c1 ch).stopped = (getControl c2 ch).stopped) :
    isCommandAccepted c1 ch = isCommandAccepted c2 ch := by
  unfold isCommandAccepted
  dsimp only
  rw [harm, hstop]

/-- Command application on voice state is invariant under mute and solo changes. -/
theorem mute_solo_preserves_apply_command (c1 c2 : List TrackControl) (cmd : MixerCommand) (v : VoiceState)
    (harm : (getControl c1 v.channel).armed = (getControl c2 v.channel).armed)
    (hstop : (getControl c1 v.channel).stopped = (getControl c2 v.channel).stopped) :
    applyCommand c1 cmd v = applyCommand c2 cmd v := by
  unfold applyCommand
  have heq := mute_solo_preserves_command_acceptance c1 c2 v.channel harm hstop
  rw [heq]

/-- Stopped or disarmed tracks halt the voice, setting active to false. -/
theorem stopped_disarmed_halts_voice (c : TrackControl) (v : VoiceState)
    (h : c.armed = false ∨ c.stopped = true) :
    (applyTrackControl c v).active = false := by
  unfold applyTrackControl stopVoice
  cases h with
  | inl harm =>
    have hb : (!c.armed || c.stopped) = true := by simp [harm]
    simp [hb]
  | inr hstop =>
    have hb : (!c.armed || c.stopped) = true := by simp [hstop]
    simp [hb]

/-- Muting leaves voice active status untouched (distinct from stopped/disarmed). -/
theorem mute_leaves_active_untouched (c : TrackControl) (v : VoiceState)
    (harm : c.armed = true) (hstop : c.stopped = false) :
    (applyTrackControl c v).active = v.active := by
  unfold applyTrackControl
  have hb : (!c.armed || c.stopped) = false := by simp [harm, hstop]
  simp [hb]

/-- Voice pipeline evolution over time is invariant under mute/solo changes. -/
theorem mute_solo_preserves_pipeline (c1 c2 : List TrackControl) (cmds : List MixerCommand) (steps : Nat) (v : VoiceState)
    (harm : (getControl c1 v.channel).armed = (getControl c2 v.channel).armed)
    (hstop : (getControl c1 v.channel).stopped = (getControl c2 v.channel).stopped) :
    runPipeline c1 cmds steps v = runPipeline c2 cmds steps v := by
  unfold runPipeline
  have hcmds : cmds.foldl (fun acc cmd => applyCommand c1 cmd acc) v =
               cmds.foldl (fun acc cmd => applyCommand c2 cmd acc) v := by
    induction cmds generalizing v with
    | nil => rfl
    | cons cmd rest ih =>
      dsimp only [List.foldl_cons]
      rw [mute_solo_preserves_apply_command c1 c2 cmd v harm hstop]
      have hch : (applyCommand c2 cmd v).channel = v.channel := by
        unfold applyCommand execCommand
        split <;> (try cases cmd <;> rfl)
      have harm' : (getControl c1 (applyCommand c2 cmd v).channel).armed =
                   (getControl c2 (applyCommand c2 cmd v).channel).armed := by
        rw [hch]; exact harm
      have hstop' : (getControl c1 (applyCommand c2 cmd v).channel).stopped =
                    (getControl c2 (applyCommand c2 cmd v).channel).stopped := by
        rw [hch]; exact hstop
      exact ih _ harm' hstop'
  rw [hcmds]

/-- Master theorem for PLAY-09: changing only mute/solo gates preserves voice evolution
    over matched inputs; audio mix projects inaudible channels to silence; stopped and
    disarmed states are distinct from muting. -/
theorem mute_solo_state_projection (c : List TrackControl) (v : VoiceState) (pcm : Int) :
    ((getControl c v.channel).muted = true → mixAudio c pcm v = 0) ∧
    ((getControl c v.channel).armed = true ∧ (getControl c v.channel).stopped = false →
      isCommandAccepted c v.channel = true) ∧
    ((getControl c v.channel).armed = false ∨ (getControl c v.channel).stopped = true →
      isCommandAccepted c v.channel = false ∧ (applyTrackControl (getControl c v.channel) v).active = false) ∧
    (∀ c2 cmds steps,
      (getControl c v.channel).armed = (getControl c2 v.channel).armed →
      (getControl c v.channel).stopped = (getControl c2 v.channel).stopped →
      runPipeline c cmds steps v = runPipeline c2 cmds steps v) := by
  refine ⟨fun hm => inaudible_yields_silence c pcm v (mute_implies_inaudible c v.channel hm), ?_, ?_, ?_⟩
  · intro ⟨harm, hstop⟩
    exact muted_channel_accepts_commands c v.channel harm hstop
  · intro h
    refine ⟨stopped_disarmed_rejects_commands c v.channel h, stopped_disarmed_halts_voice _ v h⟩
  · intro c2 cmds steps harm hstop
    exact mute_solo_preserves_pipeline c c2 cmds steps v harm hstop

end Tracker.Playback.Mixer
