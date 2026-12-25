# M4 Codecs, Normalization, WAV, and Persistence — 2026-10-10

This completes Milestone 4: Codecs, normalization, WAV, and persisted API results, extending
historical [docs/formal/m3-commands-evidence.md](docs/formal/m3-commands-evidence.md).
The declarations in [formal/Tracker/Codec/Proofs.lean](formal/Tracker/Codec/Proofs.lean) remain
`model_only`; production correspondence is separately verified against [crates/rustytracker-xm/src/parser.rs](crates/rustytracker-xm/src/parser.rs),
[crates/rustytracker-xm/src/writer.rs](crates/rustytracker-xm/src/writer.rs), and [crates/rustytracker-mod/src/lib.rs](crates/rustytracker-mod/src/lib.rs).
No extracted Rust or C++ codec implementation is asserted.

> **Correction, 2026-12-25:** `CODEC-07` is planned too: its headline theorem compares a definition with itself, and its model keeps patterns, tempo and panning that the production MOD exporter changes or drops.
> Its 23 theorems stay in the audited auxiliary inventory. The `CODEC-07` claims below describe only the
> idealized model, and the retained counts and JSON reports predate this change.

> **Audit, 2026-12-25:** `CODEC-06`, `CODEC-07` and `CODEC-11` are planned; see the [headline audit](headline-audit.md).
> The counts and claims below predate it.

## Binary primitives, delta encodings, and packed cells

The formal codec foundation models the binary formats and streaming serialization used by tracker modules:
- [formal/Tracker/Codec/Reader.lean](formal/Tracker/Codec/Reader.lean) (`CODEC-01`): Slice-bounded byte cursor with explicit offset arithmetic.
  Successful reads (`readByte`, `readBytes`) strictly advance the cursor within slice length, preserve remaining bounds,
  and safely return `none` on insufficient input. Sequential reads compose additively without integer wrap.
- [formal/Tracker/Codec/Delta.lean](formal/Tracker/Codec/Delta.lean) (`CODEC-03`, `CODEC-04`): Modular wrapping delta encoding and decoding for 8-bit and 16-bit PCM waveforms.
  Theorems `delta8_roundtrip` and `delta8_encode_roundtrip` prove that `decodeDelta8` is the exact mathematical inverse of `encodeDelta8` over $\mathbb{Z} / 256\mathbb{Z}$.
  Theorems `delta16_roundtrip` and `delta16_encode_roundtrip` prove the exact mathematical inverse for 16-bit words over $\mathbb{Z} / 65536\mathbb{Z}$.
  Theorem `u16_bytes_roundtrip` establishes little-endian two-byte word decomposition and reconstruction equivalence.
- [formal/Tracker/Codec/PackedCell.lean](formal/Tracker/Codec/PackedCell.lean) (`CODEC-02`): FastTracker II / XM packed pattern cell encoding.
  Cells pack with bitmask header flags (`0x80 | flags`) omitting zero-valued fields.
  Empty cells pack to exactly 1 byte (`[0x80]`), full cells to 6 bytes.
  Theorem `pack_unpack_roundtrip` proves that packing any cell followed by unpacking restores the identical cell and preserves trailing input.
- [formal/Tracker/Codec/Effects.lean](formal/Tracker/Codec/Effects.lean) (`CODEC-05`): Bidirectional effect and volume-column format mappings.
  Proves exact mathematical inverses between internal Core commands and XM representation:
  arpeggio (`INTERNAL_EFFECT_NONZERO_ARPEGGIO` ↔ `0x00` with non-zero operand; zero operand explicitly produces empty command),
  extended effects (`INTERNAL_EFFECT_EXTENDED_BASE` 0x30..0x3F ↔ XM `0x0E`),
  extra fine portamento (`INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE` 0x41..0x42 ↔ XM `0x21`),
  volume scaling roundtrip (0..64 steps through 0..255 core representation),
  panning scaling roundtrip (0..15 steps through 0..255 core representation),
  all 8 volume column command inverses (slide down, slide up, fine down, fine up, vibrato speed, vibrato depth, panning slides, tone portamento, panning set, volume set),
  unsupported XM effect zeroing, and unified theorem `format_mapping_inverse`.
- [formal/Tracker/Codec/XM.lean](formal/Tracker/Codec/XM.lean) (`CODEC-06`): Module normalization before XM export.
  Preserves core module semantics while clamping out-of-spec parameters: note/instrument numbers clamped to valid XM bounds,
  pattern dimensions and cell counts preserved, active channel bounds preserved, module title and order table preserved,
  tempo and speed timing fields preserved, PCM waveform bytes preserved byte-for-byte, sample lengths and loop parameters preserved,
  fadeout volume clamping idempotent (`normalizeInstrument (normalizeInstrument inst) = normalizeInstrument inst`),
  and module-level roundtrip idempotence `observeNormalizedXm (normalizeXmModule m) = observeNormalizedXm (normalizeXmModule (normalizeXmModule m))`.
- [formal/Tracker/Codec/MOD.lean](formal/Tracker/Codec/MOD.lean) (`CODEC-07`): Amiga ProTracker MOD projection.
  Verifies that projecting modern modules down to the strict 4-channel Amiga MOD hardware spec preserves sample PCM waveform bytes
  byte-for-byte, length and loop parameters, volume and pan, and title/timing/orders/patterns, while forcing channel count to 4,
  sample bit depth to 8-bit, 16-bit flags to false, ping-pong loops to forward, and Amiga linear period frequency mode to true,
  with sample and module projection idempotence proved.
- [formal/Tracker/Codec/Parser.lean](formal/Tracker/Codec/Parser.lean) (`CODEC-08`): Total bounded XM parser.
  Defines structural validity (`SV`) across headers, patterns, and instruments; establishes input-derived consumption budgets;
  proves error rejection on truncated or malformed inputs; and proves admission and property preservation on canonical non-empty XM witnesses
  containing valid notes, volume column commands, effects, and PCM samples.
- [formal/Tracker/Codec/Conversion.lean](formal/Tracker/Codec/Conversion.lean) (`CODEC-09`): Observable differential change report generator.
  Inspects the declared 10-field inventory (title, active channels, linear frequencies, tempo/BPM, speed, order table, pattern data,
  instrument envelopes/metadata, sample headers/PCM, and memory pool layout). Proves identity equivalence (`diffReports m m = empty`),
  proves that any field difference produces an explanatory change record, and proves that memory pool compaction/reordering is classified
  strictly as `.normalization` without affecting audible output.
- [formal/Tracker/Codec/WAV.lean](formal/Tracker/Codec/WAV.lean) (`CODEC-10`, `CODEC-11`):
  - `CODEC-10` (Bounds and Validation): Formalizes audio parameter domains: sample rate $\in [4000, 192000]$ Hz, frame count $\in [1, \text{rate} \times 3600]$,
    channels $= 2$, bits-per-sample $= 16$. Proves that for all valid inputs, total RIFF chunk size $4 \times \text{frames} + 36 \le 2^{32} - 1$
    never overflows 32-bit RIFF limits, and that any parameter outside these bounds is strictly rejected with `none`.
  - `CODEC-11` (WAV Header, Clamping, and Streaming Equivalence): Formalizes 44-byte RIFF/WAVE header construction, little-endian 16-bit stereo frame packing,
    sample clamping to $[-32768, 32767]$, and streaming audio rendering. Proves that memory-buffered WAV generation produces the identical byte sequence
    as chunked streaming generation (`renderWavMemory = renderWavStream`), that output length is exactly $44 + 4 \times \text{frames}$, and that
    memory allocation limits return `none` safely without panicking.
- [formal/Tracker/Codec/Proofs.lean](formal/Tracker/Codec/Proofs.lean): Composite integration proofs certifying end-to-end codec behavior,
  linking low-level reader bounds, delta encoding inverses, packed cell roundtrips, normalization and projection invariants, parser totality,
  conversion differential tracking, and RIFF/WAVE audio export equivalence.

## Validation and retained evidence

The fresh kernel gate passes **457 published model-only declarations + 587 support declarations = 1044 root-audited declarations**,
with only `propext`, `Quot.sound`, and `Classical.choice` allowed. This publishes 158 codec proofs across families `CODEC-01` through `CODEC-11`.
27 families are proved in the model (6 CORE, 10 EDIT, 11 CODEC); 32 planned families remain.

Retained evidence:
[docs/formal/m4-codecs/model-proof-report.json](docs/formal/m4-codecs/model-proof-report.json) and
[docs/formal/m4-codecs/kernel-audit.json](docs/formal/m4-codecs/kernel-audit.json).
