# Headline theorem audit

Date: 2026-12-25

All 59 families of the [theorem catalog](theorem-catalog.md) were checked by
reading the catalog claim next to the statements published for it. A family
keeps its `proved` status only if a published theorem establishes the main claim
for the model. It returns to `planned` when the claim holds by definition,
compares a definition with itself, or is not stated at all.

This was a manual reading of models and statements. It does not compare the
models with the Rust or C++ source; every published leaf remains `model_only`.

## Returned to planned

| Family | Why the claim is not proved |
| --- | --- |
| `CODEC-06` | Both sides of the roundtrip theorem are one definition and its premise is unused. Writing and parsing XM bytes are not modeled together. |
| `CODEC-07` | Same defect; the model also keeps patterns, tempo and panning that the MOD exporter changes or drops. |
| `CODEC-11` | The memory and streaming renderers are two copies of one function. Sinks and sink errors are not modeled. |
| `DSP-05` | No implementation is compared with a specification, and there are no rounding or error bounds. |
| `API-01` | The response model never parses the returned bytes: it uses the original module as the reloaded one. |
| `RT-05` | Dropping the stream sets the inactive flag by definition and no later step can change it. |
| `UI-03` | The three frontends are defined as the same function over a two-field placeholder engine. |
| `MILKY-01` | Only one module representation exists, so no Rust/MilkyTracker relation is stated. |
| `MILKY-02` | One step function stands for both engines. |
| `MILKY-03` | Lists constants and range checks; no two codec models are compared. |
| `MILKY-04` | Compares two handwritten Lean copies of one formula, not C++. |

Their theorems are true and stay in the audited auxiliary inventory. Several are
useful parts of a future proof, such as the WAV length theorems of `CODEC-11`
and the sample ownership theorems of `API-01`. The separate `rust_extracted`
proof of `wav_byte_len` for `CODEC-11` is unaffected.

## Kept, with a narrower meaning

| Family | What is not covered |
| --- | --- |
| `RT-02` | No transition can increase the drop counter, so "zero drops" is true by construction. Retaining the old owner is proved. |
| `RT-03` | FIFO order is proved; the capacity limit is not enforced by the model. |
| `RT-04` | One worker step for an item that is already released. Fairness and eventual release are assumed, not modeled. |
| `DSP-06` | Silence of an inactive preview is proved. The sequencer clause is `cur = cur` and says nothing about an active preview. |

The other 44 families have published theorems that establish their main claim
within the model.
