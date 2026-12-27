# RustyTracker

RustyTracker is a Rust rewrite of MilkyTracker's core tracker engine.

The rewrite is intentionally test-first. The C++ MilkyTracker tree is treated as
the behavioral reference, while RustyTracker gets a smaller, typed core:

- module model
- XM/MOD load and save, S3M/IT load (converted to XM)
- pattern and instrument editing
- playback and offline rendering
- desktop editor and browser playback using the shared engine

The workspace includes a desktop tracker, a headless CLI/API, and a browser
player. Synthetic behavioral tests and pinned MilkyTracker fixtures validate
the shared parser, writer, editor, and playback crates.

The [review remediation specification](docs/specs/014-review-remediation.md)
defines the behavior covered by the combined AGY/CDX/CLD review. Its fourteen
findings are fixed; the [ordered follow-up plan](docs/superpowers/plans/2026-10-10-review-follow-ups.md)
covers callback and undo measurements, broader playback validation, and browser
audio transport maintenance.

The [Lean 4 verification design](docs/specs/015-lean4-verification.md) covers
the whole system and a pinned MilkyTracker reference. Of its
[59 theorem families](docs/formal/theorem-catalog.md), 48 are proved for the Lean
model and 11 are planned; the [headline audit](docs/formal/headline-audit.md)
gives the reasons. The proofs are about the model. What ties it to the Rust code:

- one extracted production helper, `wav_byte_len` ([M2](docs/formal/m2-evidence.md))
- bounded Lean/Rust/MilkyTracker comparisons ([M1](docs/formal/m1-evidence.md))
- a finite comparison of editor scenarios ([M3](docs/formal/m3-rows-evidence.md))

Current continuation notes and validation commands: [HANDOVER.md](HANDOVER.md).

### LLM-friendly API (`api` subcommand)

`rustytracker api` accepts a JSON request and returns a JSON response.

```json
{
  "id": "optional",
  "method": "module.render_wav",
  "params": {
    "module_path": "path/to/module.xm",
    "sample_rate": 44100,
    "duration_ms": 500,
    "mixer": "hifi",
    "include_wav": false,
    "output_path": "/tmp/preview.wav"
  }
}
```

Supported methods:

- `api.methods` – discover available methods and supported values.
- `module.load` / `module.dump` – validate and dump module metadata.
- `module.play_state` – step through playback state (rows).
- `module.render_wav` – render headless WAV. Use `duration_ms` or `max_frames` to bound output.
  Set `include_wav=false` and `output_path` for large file rendering.
- `module.launch_ui` – write module file and launch `rustytracker-ui` with that path.
- `module.new` – create an empty module and optionally apply creation/structure patches
  in one request.
- `module.apply_patch` – mutate notes/effects with deterministic operations.
- `module.write`, `module.write_xm`, `module.write_mod` – serialize module bytes.

`module.apply_patch` supports creation and structural operations for
`create_sample`, `create_instrument`, `create_pattern`, and track operations in
addition to note/effect edits:

- `insert_track` / `delete_track`
- `create_pattern` / `delete_pattern` (pattern operations)
- `create_instrument` / `delete_instrument` / `rename_instrument`
- `create_sample` / `attach_sample` / `delete_sample` / `rename_sample`

Discovery + deterministic examples for LLM tool use:

```json
{ "method": "api.methods" }
```

```json
{
  "id": "create-song",
  "method": "module.new",
  "params": {
    "module_title": "LLM Demo",
    "module_channel_count": 6,
    "patch": [
      { "op": "create_pattern", "rows": 64 },
      { "op": "create_sample", "index": 0, "sample": { "name": "Kick", "data": { "kind": "empty" } } },
      { "op": "create_instrument", "index": 0, "name": "Drums", "default_sample_index": 0 },
      { "op": "set_note", "pattern": 0, "channel": 0, "row": 0, "note": 49 },
      { "op": "set_instrument", "pattern": 0, "channel": 0, "row": 0, "instrument": 1 }
    ]
  }
}
```

```json
{
  "method": "module.render_wav",
  "params": {
    "module_bytes_b64": "<bytes from module.new.result.module_bytes_b64>",
    "duration_ms": 1500,
    "sample_rate": 22050
  }
}
```

```json
{
  "method": "module.launch_ui",
  "params": {
    "module_bytes_b64": "<bytes from module.new.result.module_bytes_b64>",
    "output_format": "xm"
  }
}
```

This API is intentionally request/response oriented for tool callers: every
response includes `schema_version`, `ok`, `id`, `method`, and either `result` or
`error`.

## API contracts

Request IDs are optional strings. Unknown request, parameter, and patch fields
return `invalid_request`. `module.new` and `module.apply_patch` return the dump
of the serialized bytes. They and the `module.write*` methods also return
`conversion`, which lists meaningful format conversions and omissions, plus a
separate pool-layout normalization notice. `losses` sums up what the format cannot
store, a line for each kind: for XM also filters and pitch envelopes of Impulse
Tracker songs, which `conversion` does not list. `module.launch_ui` returns it too.
`cells.note`, `cells.instrument` and
`cells.effect` entries group equal cell changes with a `count` and the `first`
position. MOD leaves notes 1-9, note-offs and effects above `0x0F` empty (extended
effects `0x30`-`0x3F` and arpeggio `0x20` are stored in MOD form). A MOD cell has
one effect: the effect column (slot 1) wins over the volume column (slot 0) unless
MOD cannot store it. Moving an effect between slots is not reported as a loss.
Patterns shorter than 64 rows are padded and end with an added pattern break
(`D00`); export fails if their last row has no free cell for it.

Sample indexes address the global pool. Ownership is explicit: after creating a
sample, attach it using `{"op":"attach_sample","instrument":0,"slot":0,"sample":2048}`
or pass its index to `create_instrument.default_sample_index` in the same patch.
New meaningful samples must have an attachment that the output format can save,
or the request returns `sample_not_persisted`. XM supports 16 slots per
instrument; MOD saves slot zero in its first 31 instruments. Replacing a slot
moves notes using its previous sample to the replacement; assigning empty slot
zero initializes unmapped notes. Newly created instruments populate only slot
zero. Protocol v1 still uses global sample zero when `default_sample_index` is
omitted. Parsing may normalize pool indexes; use returned instrument slots to
locate samples in a subsequent request. The empty core retains 128 instruments,
16 slots each, and 32 allocated pattern channels.

Pattern instrument numbers are one-based. Insertion/deletion remaps surviving
references across all allocated channels. References to a deleted instrument
become zero, preserving the note. Zero retains the existing previous-instrument
memory semantics during playback. Structural edits are single undo operations;
track edits stage all patterns before mutation. A nonempty hidden channel that
would be activated/overwritten makes insertion fail atomically.

WAV rendering defaults to five seconds. Choose exactly one explicit bound:
`duration_ms` or `max_frames`. Rates range from 1 to 192,000 Hz; rendering is
limited to one hour and checked RIFF sizes. Inline WAV data is limited to 8 MiB
before base64 encoding. For longer renders provide explicit bounds,
`include_wav:false`, and a `.wav` output path; this streams PCM to the file.
`include_wav:false` requires an output path. The library's memory wrapper has a
256 MiB limit; `PlaybackState::render_wav_to` streams without that buffer.
Loop kinds are `none`, `forward`, and `ping_pong`; `ping-pong` and `pingpong`
remain accepted aliases.

The CLI is a trusted local tool: file destinations replace existing files, and
`module.launch_ui.ui_binary` selects a local executable. Launch requires an
extension matching the chosen module format. Child stdin/stdout are detached;
stderr goes to `<module_path>.ui.log`, returned as `log_path`. The response and
EOF do not wait for the UI to exit. Embeddings that expose these capabilities
outside the local trust boundary should define their own executable and path
restrictions.

Desktop audio downmixes stereo to mono by averaging, writes stereo to the first
two device channels, and silences extra channels and incomplete trailing frames.
Mute/solo gates output while tracking notes/effects; stopped/disarmed tracks stop
voices. A bounded retirement queue defers module updates under pressure. A
worker keeps a final registered module owner through callback/queue release and
stream shutdown so destruction happens outside the audio callback.

## Repository Layout

```text
crates/
  rustytracker-core/          Typed module model and validation
  rustytracker-edit/          Editing commands, undo, transformations
  rustytracker-xm/            XM parser and writer
  rustytracker-mod/           MOD parser and writer
  rustytracker-play/          Playback, effects, mixer, WAV rendering
  rustytracker-cli/           Headless CLI/API and golden regression tests
  rustytracker-ui/            Desktop tracker and device playback
  rustytracker-wasm/          Browser playback bindings
  rustytracker-test-support/  Shared fixture discovery and required coverage
docs/specs/                  Rewrite specs and TDD policy
web/                         Browser player harness
ios/                         iPhone and iPad prototype
```

## Browser Harness

The WASM engine can be packaged for a local browser player:

```sh
cargo install --locked wasm-bindgen-cli --version 0.2.123
./scripts/build_wasm_web.sh
python3 -m http.server 8080
```

Open `http://localhost:8080/web/` and load an XM, MOD, S3M or IT file.

## iPhone and iPad Prototype

A SwiftUI tracker on the Rust engine, laid out for a phone held either way. The
cursor stands on a note, instrument, volume or effect, and the panel below enters
just that. Mark, copy, paste and transpose blocks, insert and delete rows, change
the order and length of patterns, add, move and delete channels, mute them, repeat a
pattern or the song, transpose or swap instruments in the whole song, fade volumes, clear
out what is not used, watch a scope of every channel, and enter notes into the song while it plays.
Pinch the pattern to resize it, save as XM or MOD, and export WAV.

Instruments have a screen of their own: load a sound file or record one, select part
of the wave to copy, crop, fade, resample, filter or loop, add echo and reverb, make
computed waves, draw volume and panning envelopes, and
set a vibrato. Instruments can be loaded from and saved as `.xi` files. Several
samples can share an instrument, each with keys of its own.

Unsaved changes are kept if iOS closes the app, with the steps to undo. Songs come from Files, from the few
in the app ([sources](ios/SONGS.md)), from the [Modland](https://ftp.modland.com/)
archive, or start empty with a small set of computed instruments.
S3M and IT songs open as XM: AdLib instruments stay silent, and speeds stop at
31. Notes of IT songs that go on after the next one starts get channels of their own,
or play in the background when all 32 are taken. An XM has no such notes, no
resonant filters, pitch envelopes or panbrello, and no third effect in a cell. They
are lost when a song is saved; the app says so first.
Cells of songs with a third effect are wider, and it can be edited like the others.
A radio plays random songs from Modland: all of them, one style, one artist, a search or
your favorites. It shows itself on the Lock Screen and in the Dynamic Island, goes back to
earlier songs, and can stop after a while. Stations can be downloaded for offline.
Its screen has no editor, only the notes and pictures to swipe through: worn analogue VU meters,
the song as a disc, an LED spectrum and the wave. Their sensitivity can be set, and a tap or a
turned phone makes them fill the screen. A cue wheel winds through the song,
and the needle of an old tuner dial changes the station.

The app looks like a machine: brushed aluminium with cut letters, walnut, moulded keys with
lamps behind them, and displays under scratched glass. Shaders compute all of it from the
place on the screen, so there are no pictures and no two pieces are alike.
Patterns are shown by lamps, 5 by 7 for each character. They stay in place with their faults
while the text moves through them, and numbers have seven segments. Only what never changes is cut into the metal.
The radio draws the notes, and a key above the row numbers does so in the editor: as segments of a vacuum
fluorescent display, or as glass tubes. The colour is the instrument, the width how loud the note is from row to
row, and the white segment or the filament its pitch, moved by slides, vibrato and arpeggios. Lines cross the channels where the song jumps, loops or changes its tempo. A
ribbon beside them has the whole pattern, and the radio can show the whole song as the disc of a musical box. The editor
has the disc too: a touch goes to that place in the song. Either can be turned by hand, in the radio by a
finger that starts sideways.
All of it comes from a silent run of the song, so it shows what is heard rather than what is written.
Samples, envelopes and vibrato are drawn on the green phosphor of an oscilloscope. While a sample
sounds, a beam shows where in it each note is.
Meters and displays lie behind the panel: the gyroscope shows them from the side as the phone
is turned, unless Reduce Motion is on. The settings can turn this and the flicker of old lamps on or off.
It needs Xcode, `xcodegen` and the `aarch64-apple-ios-sim` Rust target, and tests
run muted in a simulator.

```sh
rustup target add aarch64-apple-ios-sim
./scripts/ios.sh generate                 # then open ios/RustyTracker.xcodeproj
./scripts/ios.sh test                     # unit tests in the first iPad simulator
./scripts/ios.sh test path/to/song.xm     # and open, edit and save it in the app
DEVELOPMENT_TEAM=… ./scripts/ios.sh install   # put it on a paired iPhone or iPad
```

## Test Policy

No compatibility-sensitive behavior is implemented without a test first.

The test ladder is:

1. Unit tests for typed domain invariants.
2. Parser/writer roundtrip fixtures.
3. Golden JSON dumps generated from MilkyTracker.
4. Offline PCM render comparison against MilkyTracker.
5. UI behavior tests only after the core is stable.

Current coverage:

- `rustytracker-core`: empty module defaults, pattern bounds, fixed text,
  orders, notes, instruments, samples, envelopes, vibrato, and sample loop
  kinds.
- `rustytracker-xm`: MilkyTracker-bundled XM headers, pattern headers, packed
  pattern cell expansion, instrument/sample-header metadata, delta-coded sample
  payload decoding, ModPlug stereo sample mixing, loop-kind normalization,
  ADPCM unsupported errors, sparse order references, XM header/order and simple
  pattern writing, XM instrument metadata and delta-coded sample payload
  writing, end-to-end load into `rustytracker-core::Module`, and malformed
  input checks.
- `rustytracker-cli`: `rustytracker dump <module.xm> --format json`, schema
  validation, and golden structural dumps for bundled fixtures.

This API path is optimized for LLM/tool-driven composition and playback workflows (headless or headed).

Required compatibility checks use MilkyTracker revision
`e3ceb05105e8c5bdc907d6451245bf5a1926b1f9` (also pinned in CI):

```sh
MILKYTRACKER_ROOT=/path/to/MilkyTracker MILKYTRACKER_REQUIRE_FIXTURES=1 \
  cargo test --workspace --no-fail-fast
cargo fmt --check
cargo clippy --workspace --all-targets -- -D warnings
```

Without the reference checkout, optional local fixture tests print a visible
skip notice. Required mode fails instead. Core API/persistence/playback
regressions use synthetic fixtures and always run. Physical output and callback
timing experiments are opt-in UI tests; run their ignored tests explicitly with
`--nocapture`. See the [remediation evidence](docs/superpowers/plans/2026-10-10-review-remediation.md)
for fixture counts, PCM results, and smoke-test coverage.

## License

RustyTracker is free software under the [GNU General Public License](LICENSE),
version 3 or later.
