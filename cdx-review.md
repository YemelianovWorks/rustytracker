# Repository review

Reviewed on 2026-10-10 at commit `c33a0dcdeceb5b87e47839fc2a99de1a246ab1db`.

The review covered the core model, editing operations, XM/MOD parsing and writing,
playback and mixing, the CLI API, and the desktop/browser audio paths. Code
discovery used the repository's knowledge graph. Four correctness bugs were
confirmed with the existing suite and isolated reproduction programs. No
production code was changed.

## Findings

### 1. [P1] Stereo mixing discards the song's panning

**Location:** `crates/rustytracker-play/src/mixer.rs:467–475`

`MixerVoice::render_sample` computes panning from the voice and its panning
envelope, but `Mixer::render_stereo_frame` discards that result as `_pan` and
uses only `MixerTrackControl::pan`. The default track pan is 128, so even
playback without custom track controls overrides the song's stereo placement.
MOD channel panning, XM sample panning, panning effects, and panning envelopes
therefore do not reach the rendered output. This affects every frontend using
the shared stereo mixer.

**Evidence:** The synthetic MOD fixture's first channel reports `panning: 0`
(fully left), but its first nonzero WAV frame is `(241, 243)`, approximately
centered. `cargo test --workspace` fails at
`crates/rustytracker-cli/tests/regression.rs:209`: the synthetic MOD's HiFi PCM
hash is `88e5efec581056c2`, versus the recorded `747d6598ae73e1b4`. The mixer
change that replaced the voice pan with the track pan is visible in commit
`6b39844`.

**Suggested fix:** Preserve the voice's effective pan and combine any track pan
adjustment with it so that default track controls preserve existing audio.
Cover fully left/right voices, panning effects, and panning envelopes in stereo
render tests. Resolve the regression before considering any golden update.

### 2. [P1] Instrument insertion and deletion silently retarget existing notes

**Locations:** `crates/rustytracker-edit/src/lib.rs:936–942` and
`crates/rustytracker-edit/src/lib.rs:955–960`

`create_instrument` inserts into the instrument vector and `delete_instrument`
removes from it, but neither updates `PatternCell::instrument`. Pattern cells
use one-based instrument numbers, so moving vector entries changes which
instrument existing notes select. A successful API patch can consequently
change unrelated music, and serialization preserves the wrong references.

**Reproduction:** Create instruments named `Original` and `Remaining` at indexes
0 and 1, then put note 49 with instrument number 1 in the first cell. Submit
`module.apply_patch` with either an insertion or deletion at index 0. Loading
the returned bytes and calling `module.play_state` gives:

| Operation | Cell instrument | Playback index | Selected instrument |
| --- | --- | --- | --- |
| Before editing | 1 | 0 | Original |
| Insert `Inserted` at index 0 | 1 | 0 | Inserted |
| Delete instrument at index 0 | 1 | 0 | Remaining |

**Suggested fix:** Remap pattern instrument numbers when vector entries move,
preserve the zero sentinel, and define how references to a deleted instrument
are cleared or replaced. Record reference changes in the same undo operation.
Add tests covering insertion/deletion before a referenced instrument and an
API serialization roundtrip.

### 3. [P2] Muting and soloing prevent voices from following the song

**Locations:** `crates/rustytracker-play/src/mixer.rs:378–383` and
`crates/rustytracker-play/src/mixer.rs:416–421`

`handle_commands` skips both `Trigger` and `Update` commands for muted tracks
and tracks excluded by solo. Their voices miss note changes, sample changes,
pitch, volume, and envelope updates while the song continues. Unmuting then
exposes the old voice state. `sync_to_channels` also writes the stale sample
index and activity back into the sequencer.

**Evidence:** An isolated playback probe starts instrument 1/sample 0 on row 0
and instrument 2/sample 16 on row 1. After rendering 6,000 frames at 44,100 Hz
with the track muted, then unmuting, the track still uses sample 0. Uninterrupted
playback correctly uses sample 16. The next frames are respectively
`(4079, 4112)` and `(8159, 8224)`.

**Suggested fix:** Continue processing voice state while mute/solo suppresses
the output contribution. Handle stopped/disarmed tracks separately. Add tests
that mute or solo across a note change and then restore audibility.

### 4. [P2] Track insertion rejects a freshly constructed module

**Location:** `crates/rustytracker-edit/src/lib.rs:782–803`, particularly
`pattern.insert_channel(index)` at line 798

`Module::empty()` has 8 active channels but allocates an editor pattern with 32
channels. `ModuleEditor::insert_track` checks the active channel count, then
calls `Pattern::insert_channel`, which tries to grow the allocated pattern to
33 channels and rejects it. Thus the public editing operation cannot add a
track to the standard empty module even though 24 active-channel slots remain.
The CLI's new-module normalization avoids this particular case; library
callers using the core constructor still encounter it.

**Minimal reproduction:**

```rust
let mut editor = ModuleEditor::new(Module::empty());
assert_eq!(editor.module().header.channel_count, 8);
assert_eq!(editor.module().patterns[0].channels(), 32);
println!("{:?}", editor.insert_track(0));
// Err(InvalidChannelCount(33))
```

**Suggested fix:** Support insertion within the existing editor allocation,
distinguishing active channels from allocated pattern capacity. Test fresh
modules, parsed modules, and undo/redo at the active-channel limit.

## Validation and limitations

- `cargo test --workspace`: **failed** on the synthetic MOD PCM regression
  described in finding 1.
- `cargo test --workspace -- --skip run_regression_fixtures`: **passed** all
  remaining executed tests.
- `cargo fmt --check`: **passed**.
- `cargo clippy --workspace --all-targets -- -D warnings`: **failed** on eight
  lints in `crates/rustytracker-core/src/validation.rs`, including uninlined
  format arguments and a needless range loop. The test build also reports an
  unused `AudioPlaybackEngine::get_position` method.
- `git diff --check`: **passed** before adding this report.
- CLI requests and temporary Rust probes independently confirmed the four
  findings above. The probes ran outside the repository and were removed.

The MilkyTracker reference fixture root is unavailable in this workspace.
Tests guarded by `fixtures_available()` return early, so passing fixture-test
names do not establish compatibility with the bundled XM corpus here. The
synthetic MOD regression did run. Desktop GUI behavior, physical audio devices,
and browser playback were inspected in source but were not exercised manually.


## Remediation completion — 2026-10-10

The ordered [remediation plan](docs/superpowers/plans/2026-10-10-review-remediation.md)
is complete. All fourteen findings in the [combined review](combined-review.md)
have regression coverage or measured evidence. The original findings above are
retained as the baseline record.

The required pinned MilkyTracker run passed 301 test bodies with zero fixture
skips. Formatting, strict workspace clippy, and diff checks pass. All existing
fixture and synthetic PCM goldens remain unchanged; the synthetic HiFi hash is
`747d6598ae73e1b4`. Seven API/WAV boundary tests also passed in release mode.

Physical stereo desktop playback and browser/WASM load/play/stop/reload passed.
Mono and six-channel layouts are covered synthetically. Callback timing with
large module replacements measured p50 2.708 µs and p99 6.958 µs locally; this
is not a real-time deadline guarantee. Full commands, fixture revision,
ownership tests, counts, intentional API contracts, and coverage limitations
are recorded in the completed plan and README.
