# Extracted production WAV proof (M2)

The unedited `RustytrackerPlay/{Types,Funs}.lean` files translate the actual
production `wav_byte_len`. `TrackerWav/Spec.lean` supplies an independent Nat
specification. The full refinement and its observational consequence quantify
over every `U64`: the computation terminates with the correct byte count or
exactly `WavSizeOverflow`. The helper accepts zero frames; render validation is
outside this proof.

Success means `4 * frames + 36 ≤ 2^32 - 1`, returning `4 * frames + 44` bytes.
The maximum accepted input is 1,073,741,814 frames and its length is 4,294,967,300
bytes. There are two published theorems and 23 audited support declarations.
Their transitive axiom closure contains only `propext`, `Quot.sound` and
`Classical.choice`.

From the repository root (Python 3.11+, Cargo 1.88+, Git and Elan):

```sh
python3 scripts/prepare_wav_backend.py --cache
python3 scripts/check_wav_proof.py --kernel-only
python3 scripts/tests/test_wav_proof.py
```

The preparer clones the fixed Aeneas revision into ignored `formal/.lake`,
applies the retained [Lean 4.34.1 port](../../docs/formal/m2/lean434-final.patch),
and checks the exact Mathlib/dependency revisions. It preserves existing local
edits and global Lean defaults. This package shares the backend dependency cache;
the M0/M1 proof root stays dependency-free. Provisioning uses several GB of disk.

`--kernel-only` rebuilds the patched backend and generated/local proof modules,
compiles an independent fixed contract, and audits actual theorem types and
transitive axioms. It checks source fingerprints but reports
`binding=generated_artifact_only`; Linux CI uses this mode. It cannot promote a
native production binding without re-extraction.

For the full gate on the recorded **aarch64-apple-darwin/default features** profile:

```sh
python3 scripts/check_wav_proof.py --aeneas-root /path/to/clean/pinned/aeneas
python3 scripts/tests/test_wav_semantics.py --aeneas-root /path/to/clean/pinned/aeneas
```

The extractor checkout is separate from the patched Lean backend. It needs
Aeneas `d119a474f852781f8ae88a85424f2f8ba8407b82`, its Charon pin
`798016509139eb51f0d764645f76d068d34ba5f6`, the recorded native binaries, and Rust
`nightly-2026-09-17` with `rustc-dev`. Follow the pinned
[upstream build instructions](https://github.com/AeneasVerif/aeneas/tree/d119a474f852781f8ae88a85424f2f8ba8407b82#installation--build).
The full gate regenerates in a fresh Cargo target directory, compares the two
artifacts, checks binary digests, rebuilds/audits, rechecks all inputs, and only
then records `binding=rust_extracted` in `formal/.lake/wav-proof-report.json`.
Failures remove old success evidence. Do not run two builds against the shared
backend cache concurrently.

The real semantic mutation changes the Rust header constant from 44 to 45 and
re-extracts it in a temporary copy. The full refinement rejects it even after
its constant lemma is updated. Rebasing the mathematical spec and boundary
lemmas to 45 makes the mutated package compile, but the gate's independently
compiled contract rejects that attempted bypass. Production Rust is unchanged.
Nineteen binding/audit tests also cover stale proofs/specs, extra modules,
redirected dependencies, changed ports/auditors/pins, forged scopes, omitted or
changed compiled declarations, forbidden axioms and stale-report removal.

`manifest.json` and `check_rust_extraction.py` remain a separate freshness-only
inventory (39 inputs, 15 tests); that schema deliberately cannot certify a
proof. `binding.json` inventories the audited package, fixed scope and types.
Regenerating inventory hashes with `--write` never promotes either proof status.

[Evidence and trust boundaries](../../docs/formal/m2-evidence.md) retain the
actual kernel audit, port, native report and mutations. Charon/Aeneas translation,
native binary provenance, Rust standard-library models and the pinned upstream
compiled dependency cache remain trusted inputs. Extraction uses nightly,
not the application MSRV compiler. This proves one helper on one profile;
WAV file I/O, playback, other targets and C++ semantics remain outside its scope.
