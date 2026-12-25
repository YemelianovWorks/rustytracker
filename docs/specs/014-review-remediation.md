# Review Remediation Contracts

Date: 2026-10-10

Status: F01–F14 implemented through `b220eb0`; follow-up work is pending.

Sources: [combined AGY/CDX/CLD review](../../combined-review.md),
[completed implementation plan](../superpowers/plans/2026-10-10-review-remediation.md),
[ordered follow-up plan](../superpowers/plans/2026-10-10-review-follow-ups.md).

## Purpose and scope

Preserve song identity through editing, serialization, and playback, and make
the local CLI's output predictable and bounded. The review diagnoses refer to
baseline `c33a0dcdeceb5b87e47839fc2a99de1a246ab1db`. This specification records
the resulting contracts so later changes can be checked against them.

The original fourteen findings are complete. The follow-ups below address
remaining measurement and coverage gaps; they do not reopen those findings.

## Compatibility constraints

- The empty core keeps 128 instruments, 16 slots per instrument, 2,048 samples,
  8 active song channels, and 32 allocated pattern channels. Active song width
  and editor allocation are distinct.
- Pattern instrument numbers are one-based; zero means retain playback's
  previous-instrument memory. Editor/API instrument, sample, and slot indexes
  are zero-based.
- PCM is shared through `Arc<Vec<_>>`. Structural undo retains at most 64
  commands. Changes to these policies require separate measured justification.
- Protocol v1 keeps optional string request IDs and the documented sample-zero
  default. Neither numeric IDs nor JSON-RPC compliance is introduced here.
- Preserve existing PCM goldens. A mismatch requires a diagnosis against the
  reference behavior before any baseline change.

## Stereo and track controls — F01, F06

The shared stereo mixer must retain effective voice panning, including sample
pan, song effects, and panning envelopes. Track pan is an adjustment about 128:

```text
effective_pan = clamp(voice_pan + track_pan - 128, 0, 255)
right_gain = effective_pan / 255
left_gain = 1 - right_gain
```

Neutral track controls preserve song panning. A fully left voice has no right
contribution, and a fully right voice has no left contribution. This behavior
applies to all four mixer modes, sample preview, desktop, offline, and WASM
playback through the shared engine.

Mute and solo exclusion suppress the output contribution while voice triggers,
updates, and sample progression continue. Restoring audibility must reveal the
current note, sample, pitch, gain, and envelope state. Stopped or disarmed tracks
have their separate voice-stopping behavior.

Acceptance: synthetic panning and track-state tests pass; the synthetic MOD
HiFi hash remains `747d6598ae73e1b4` without refreshing its golden.

## Instrument identity and sample ownership — F02–F04

Inserting an instrument at index `i` increments nonzero cell references greater
than `i`. Deleting index `i` clears references equal to `i + 1` and decrements
greater references. Remapping covers every row and every allocated channel,
including hidden channels. Clearing an instrument reference preserves the note
and zero's instrument-memory semantics; it does not insert a note-off.

Reject an insertion whose reference remapping would exceed the cell's `u8`
representation before changing the module or history. A successful structural
instrument edit and its reference remapping form one undo/redo command.

`create_instrument` populates only sample slot zero and maps its 96 notes to that
sample. Omitted `default_sample_index` uses global sample zero when the pool is
nonempty; an empty pool leaves the new instrument unmapped. This creation
contract differs from the preallocated empty-core pool described above.

Sample attachment is explicit:

```json
{"op":"attach_sample","instrument":0,"slot":0,"sample":2048}
```

Validate instrument, slot, and sample indexes before mutation. Replacing a slot
retargets notes mapped to its previous sample; assigning slot zero also
initializes unmapped notes. Record the attachment as one undo operation.

A patch may temporarily create an unattached sample. At batch completion,
every surviving newly created sample that differs from `Sample::default()`
must be attached to a slot the selected format can save. Named empty samples
are meaningful. XM supports the instrument's 16 slots; MOD supports slot zero
of its first 31 instruments. Unsupported attachments return
`sample_not_persisted` with instructions to attach the sample. Fully default
placeholders and samples deleted within the batch are exempt.

Track created-sample identity through subsequent pool insertions/deletions in
the same patch. A rejected API patch returns no successful module result.

Acceptance: verify surviving instrument identity, hidden references, overflow,
undo/redo, one default XM payload, named empty samples, and PCM identity by
loading returned bytes in a second API request. Use returned instrument slots
to locate samples after parser normalization; global indexes need not survive
a file roundtrip unchanged.

## Persisted-state responses — F05

`module.new` and `module.apply_patch` must serialize, parse those exact bytes,
and build `result.module` from the parsed representation. A fresh load of
`module_bytes_b64` must produce the same dump.

The `conversion` array reports meaningful conversions and omissions, such as
MOD's Amiga frequency table, unsupported effects, or omitted meaningful samples.
Report pool-index and placeholder-padding normalization separately. Placeholder
count changes alone are not evidence of lost composition data.

`module.write`, `module.write_xm` and `module.write_mod` return the same array.
Changed notes, instruments and effects are listed by value with a count and the
first position. The MOD writer leaves unrepresentable notes and effects empty
instead of truncating them into different ones. When a cell uses both effect
slots, it keeps the effect column if MOD can store it, otherwise the volume
column; the other effect is reported as an omission. Patterns shorter than 64
rows are padded, with a pattern break in a free cell of their last real row
unless it already jumps. Without a free cell, or with a pattern loop there,
export fails. Longer patterns are rejected.

Acceptance: cover XM and MOD, sample names and PCM, instrument references,
frequency-table conversion, and supported/unsupported format features.

## Atomic track structure — F07, F08

Insertion/deletion must stage all affected patterns before committing. Any
failure preserves the full module and undo history. Successful operations form
one structural undo/redo command.

With spare allocation, shift active cells within that allocation and blank the
inserted or vacated active column. When allocation equals active width, grow or
shrink the pattern as appropriate. Preserve later hidden columns. Insertion
fails if the first spare column contains data that the shift would overwrite.
Reject malformed capacities and insertion beyond 32 active channels.

`insert_track(index)` returns `index`, including beginning, middle, and end
insertions. Insertion into `Module::empty()` must succeed while active width is
below the maximum. Mixed parsed/editor capacities, including `[1, 32]`, must
be handled consistently without partial mutation.

## CLI protocol and local capabilities — F09, F11

Reject unknown JSON request, parameter, patch, and nested sample fields with
`invalid_request`. Canonical loop kinds are `none`, `forward`, and `ping_pong`;
retain `ping-pong` and `pingpong` aliases. A dumped loop kind must be usable in
a patch.

`module.launch_ui` must detach child stdin/stdout and route stderr to
`<output_path>.ui.log`. Return the child's PID and `log_path`. Callers must
receive one valid JSON response and EOF while a successfully launched child
continues running. Persistent fake-child tests must clean up the process even
on failure.

The CLI is a trusted local tool. `ui_binary` selects a local executable, and
output destinations may replace existing files. Module destination extensions
must match the selected XM/MOD format; WAV destinations use `.wav`. Extension
checks express format consistency. A future restricted embedding needs its own
caller, executable, and filesystem policy before exposing these capabilities.

## Bounded WAV output — F10, F14

| Setting | Contract |
| --- | --- |
| Default sample rate | 44,100 Hz |
| Supported sample rates | 1–192,000 Hz, inclusive |
| Default render bound | Five seconds |
| Explicit bound | Exactly one of `duration_ms` or `max_frames`; neither selects the default |
| Maximum requested duration | One hour at the selected rate |
| Output encoding | Stereo signed 16-bit PCM, four bytes per frame, 44-byte WAV header |
| Inline size limit | 8 MiB of WAV bytes before base64 encoding |
| Library memory-wrapper limit | 256 MiB of logical WAV bytes |
| File-only rendering | `include_wav:false` requires a `.wav` output path |

Validate rates, positive bounds, duration conversion, byte rate, and RIFF/data
sizes with checked arithmetic before rendering. Invalid requests, including
two-billion-Hz input, return a structured error in debug and release builds.
Very low rates remain supported and must advance playback without a zero-step
clock hang.

Inline size validation uses the requested upper bound; callers must choose a
smaller bound or file-only output even if a song might end early. Renders that
exceed the inline limit require an explicit bound and file-only output. The
memory-wrapper limit bounds logical output length, not total process memory or
`Vec` capacity.

Memory and streaming outputs use the same WAV writer and produce identical
bytes for the same rendered frames. Streaming must avoid an entire-song PCM or
base64 buffer. Writer/seek/flush failures return playback errors. Song end may
shorten output; finalize header sizes from actual written frames.

## Physical device frames and module lifetime — F12, F13

Advance playback and preview once per complete physical device frame, using the
configured channel count. Mono receives `(left + right) / 2`. Stereo occupies
the first two channels; additional channels and incomplete trailing frames are
silenced. Equivalent 1/2/6-channel buffers must advance song and preview state
by the same duration.

Registered module owners must retain their final reference outside the callback.
Replacing the callback's module retires its old owner through a bounded queue
to a worker. If retirement is full, retain the pending update and defer it,
preserving command order. Stop/destroy the stream before shutting down the
worker; drain registered/retired owners and reclaim module/PCM allocations off
the callback, including shutdown and failed command submission.

This contract covers module/PCM lifetime. Other callback-owned playback state,
controls, preview setup, and per-tick scratch allocations still require the
broader audit specified below. The completed timing experiment is not a
real-time deadline guarantee.

## Validation requirements and traceability

Critical regression tests use synthetic modules and always execute. Optional
fixture mode emits visible skip notices; `MILKYTRACKER_REQUIRE_FIXTURES=1` fails
if the configured reference corpus is missing. CI supplies MilkyTracker revision
`e3ceb05105e8c5bdc907d6451245bf5a1926b1f9` through `MILKYTRACKER_ROOT`.
Generated regression fixtures use failure-safe temporary directories.

| Finding | Contract | Primary acceptance coverage |
| --- | --- | --- |
| F01 | Effective stereo pan | [panning](../../crates/rustytracker-play/tests/panning.rs), [PCM regression](../../crates/rustytracker-cli/tests/regression.rs) |
| F02 | Instrument-reference identity | [editor assets](../../crates/rustytracker-edit/tests/assets.rs), [API persistence](../../crates/rustytracker-cli/tests/persistence.rs) |
| F03 | Explicit persisted sample attachment | [editor assets](../../crates/rustytracker-edit/tests/assets.rs), [API persistence](../../crates/rustytracker-cli/tests/persistence.rs) |
| F04 | One default slot/payload | [API persistence](../../crates/rustytracker-cli/tests/persistence.rs) |
| F05 | Dump matches returned bytes | [API persistence](../../crates/rustytracker-cli/tests/persistence.rs) |
| F06 | Current muted/solo-excluded voices | [track state](../../crates/rustytracker-play/tests/track_state.rs) |
| F07 | Capacity-aware atomic edits | [editor tracks](../../crates/rustytracker-edit/tests/tracks.rs) |
| F08 | Requested insertion index returned | [editor tracks](../../crates/rustytracker-edit/tests/tracks.rs) |
| F09 | Child-independent JSON/EOF | [API launch](../../crates/rustytracker-cli/tests/api_launch.rs) |
| F10 | Checked WAV rate/size arithmetic | [WAV](../../crates/rustytracker-play/tests/wav.rs), [API limits](../../crates/rustytracker-cli/tests/api_limits.rs) |
| F11 | Canonical loop spelling and aliases | [API limits](../../crates/rustytracker-cli/tests/api_limits.rs) |
| F12 | Physical device frame stride | [callback tests](../../crates/rustytracker-ui/src/playback.rs) |
| F13 | Worker-owned module reclamation | [callback tests](../../crates/rustytracker-ui/src/playback.rs), [reclaimer tests](../../crates/rustytracker-ui/src/reclaimer.rs) |
| F14 | Bounded defaults and useful destination | [API limits](../../crates/rustytracker-cli/tests/api_limits.rs) |

The completed plan records 301 passing required-fixture test bodies, clean
strict tooling, unchanged goldens, and physical stereo/browser smoke results.
These existing Rust goldens do not establish exhaustive runtime C++ parity.

## Follow-up requirements

| ID | Remaining concern | Required result |
| --- | --- | --- |
| H01 | Callback allocation and reclamation audit extends beyond F13 | Attribute allocations/deallocations to operations and threads; fix measured callback hot paths with preallocation or deferred destruction; preserve PCM and transport behavior |
| H02 | Structural undo cost is unmeasured | Measure metadata/pattern allocation and latency across bounded history; preserve shared PCM; add an undo-free API mode only if measurements justify it |
| H03 | Interactive desktop and physical layout coverage is incomplete | Record desktop edit/save/reload/playback evidence and available device configurations; retain synthetic coverage for unavailable hardware |
| H04 | Browser smoke retains the existing ScriptProcessor warning | Specify and migrate the browser audio transport separately, preserving shared-engine rendering and load/play/stop/reload semantics |

H01 and H02 begin with measurements, not a blanket claim of a performance
regression. H04 is browser maintenance discovered during validation, outside
the original fourteen fixes. A restricted remote API and exhaustive C++ parity
remain separate projects until their caller model and reference methodology are
defined. Follow the [ordered follow-up plan](../superpowers/plans/2026-10-10-review-follow-ups.md)
for dependencies, files, acceptance checks, and completion evidence.

## Planned proof coverage

The [whole-system Lean 4 design](015-lean4-verification.md) and
[implementation roadmap](../superpowers/plans/2026-10-10-lean4-verification.md)
extend these implemented contracts into planned proof obligations. The
[theorem catalog](../formal/theorem-catalog.md#relation-to-the-consolidated-review)
maps every F01–F14 finding to its proposed families. Proof implementation and
source bindings remain pending; the completed Rust remediation evidence is
not formal verification evidence.
