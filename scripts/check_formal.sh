#!/usr/bin/env sh
set -eu

FORMAL_REPO_ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
python3 "$FORMAL_REPO_ROOT/scripts/check_formal_bindings.py" "$@"
python3 "$FORMAL_REPO_ROOT/scripts/tests/test_formal_gate.py"
python3 "$FORMAL_REPO_ROOT/scripts/check_rust_extraction.py"
python3 "$FORMAL_REPO_ROOT/scripts/tests/test_rust_extraction.py"
python3 "$FORMAL_REPO_ROOT/scripts/tests/test_wav_proof.py"
