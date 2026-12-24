import Tracker.Playback.Cursor
import Tracker.Playback.Timing
import Tracker.Playback.Channel
import Tracker.Playback.Effects
import Tracker.Playback.Envelope
import Tracker.Playback.Sample
import Tracker.Playback.Render
import Tracker.Playback.Mixer

/-!
# Milestone 5: Playback Engine Verification (PLAY-01 .. PLAY-09)

Re-exports and top-level integration of playback engine proofs:
- `Tracker.Playback.Cursor`: Sequencer bounds, order/row/tick progression (`PLAY-01`).
- `Tracker.Playback.Timing`: Exact rational/integer clock arithmetic, BPM, and frame advance (`PLAY-02`).
- `Tracker.Playback.Channel`: Channel state, instrument memory reuse, note-off transitions, and playable sample resolution (`PLAY-03`).
- `Tracker.Playback.Effects`: Effects operand memory, tick/row ordering, and strict value bounds (`PLAY-04`, `PLAY-05`).
- `Tracker.Playback.Envelope`: Envelope step progression, sustain/loop recycling, and linear interpolation output bounds (`PLAY-06`).
- `Tracker.Playback.Sample`: Sample loop stepping, forward and ping-pong transitions, and tap index bounds (`PLAY-07`).
- `Tracker.Playback.Render`: Explicit frame budget bounds, early song-end termination, buffer filling, and looping song finiteness (`PLAY-08`).
- `Tracker.Playback.Mixer`: Track controls, audibility projection, command acceptance, and voice evolution invariance under mute/solo (`PLAY-09`).
-/
