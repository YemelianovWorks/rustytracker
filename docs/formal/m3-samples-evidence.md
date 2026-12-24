# M3 sample waveform transforms & loop relocation — 2026-10-10

This extends the historical [docs/formal/m3-rows-evidence.md](docs/formal/m3-rows-evidence.md).
The declarations in [formal/Tracker/Edit/SampleProofs.lean](formal/Tracker/Edit/SampleProofs.lean) remain
`model_only`; production correspondence is separately recorded finite conformance.
No extracted Rust or C++ waveform command is asserted.

## Sample loop and waveform semantics

Sample operations operate over discrete PCM frames and loop points.
Setting a sample loop requires either disabling the loop (`None`, which zeroes
loop start and loop length), or specifying active loop bounds within physical
frame count with nonzero loop length. Cropping slices PCM frames to `start..finish`
and updates advertised length. If an active loop was fully contained within the
crop interval `[start, finish]`, its start point is relocated symmetrically by
`-start`; if clipped by the crop boundary or outside, the loop is disabled.
Cropping is destructive: discarding prefix or suffix frames cannot be recovered
without the saved sample payload. Reversing flips the PCM frame sequence and
relocates loop points symmetrically (`frame_count - (loop_start + loop_length)`).
Reverse is an exact mathematical involution (`reverse(reverse(s)) = s`).

Every sample transformation preserves unrelated module structures:
instrument definitions and sample slot/note assignments are untouched, pattern
cells and track rows are preserved, orders and header configurations remain
identical. Out-of-bounds sample indices are rejected atomically with `"sample"`,
invalid ranges with `"range"`, and invalid loop configurations with `"loop"`.

## Validation and retained evidence

The fresh kernel gate passes **256 published model-only declarations + 364
support declarations = 620 root-audited declarations**, with only `propext`,
`Quot.sound` and `Classical.choice` allowed. The new leaf publishes 36 sample
proofs; there are now 202 editor declarations. Unchanged M2 adds 2+23 separately
audited declarations, giving 645 across both packages.

The native gate passes **375 scenarios / 2360 complete observations**, retaining
all previous scenarios and adding 18 sample loop, crop, reverse and mixed history
scenarios. It exercises real ModuleEditor methods, including native undo/redo, and
observes complete PCM frames, lengths, loop points, instruments, and pattern cells.

**37 actual semantic mutations are rejected**, comprising 21 Rust observation
mismatches and 16 Lean kernel compilation failures. Three new Rust mutations cover
failure to zero disabled loop points, failure to relocate loop start on crop, and
loop relocation ignoring loop length on reverse. Three new Lean mutations cover loop
shift omission on crop, reverse loop length omission, and retention of disabled loop
points. Original source fingerprints remain unchanged throughout the disposable
mutation runs.

Retained evidence:
[docs/formal/m3-samples/model-proof-report.json](docs/formal/m3-samples/model-proof-report.json),
[docs/formal/m3-samples/kernel-audit.json](docs/formal/m3-samples/kernel-audit.json),
[docs/formal/m3-samples/native-conformance-report.json](docs/formal/m3-samples/native-conformance-report.json),
[docs/formal/m3-samples/semantic-mutations.json](docs/formal/m3-samples/semantic-mutations.json),
[docs/formal/m3-samples/cases.json](docs/formal/m3-samples/cases.json), and full gzip-compressed
[docs/formal/m3-samples/lean-traces.json.gz](docs/formal/m3-samples/lean-traces.json.gz) /
[docs/formal/m3-samples/rust-traces.json.gz](docs/formal/m3-samples/rust-traces.json.gz) traces.
