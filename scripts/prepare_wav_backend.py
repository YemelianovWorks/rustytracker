#!/usr/bin/env python3
"""Provision the reviewed, pinned Lean 4.34.1 backend without changing global defaults."""

from pathlib import Path
import argparse
import subprocess
import sys

import check_wav_proof as proof


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=proof.ROOT)
    parser.add_argument("--cache", action="store_true", help="download pinned Mathlib compiled cache")
    args = parser.parse_args()
    root = args.root.resolve()
    checkout = root / "formal/.lake/aeneas"
    try:
        proof.validate_binding(root)
        if not checkout.exists():
            checkout.parent.mkdir(parents=True, exist_ok=True)
            proof.run(["git", "clone", "--no-checkout", "https://github.com/AeneasVerif/aeneas.git", str(checkout)], root)
            proof.run(["git", "checkout", "--detach", proof.extraction.AENEAS], checkout)
            proof.run(["git", "apply", str(root / proof.PATCH)], checkout)
        backend = checkout / "backends/lean"
        proof.require(proof.run(["git", "diff", "--binary", "HEAD"], checkout) == (root / proof.PATCH).read_text(),
                      "existing backend differs; refusing to overwrite local edits")
        proof.run(["elan", "toolchain", "install", proof.LEAN], root)
        proof.run(["lake", "update"], backend)
        if args.cache:
            proof.run(["lake", "exe", "cache", "get"], backend)
        proof.run(["lake", "update"], root / "formal/extraction")
        proof.validate_binding(root)
        proof.validate_backend(root)
        print("WAV backend prepared at formal/.lake/aeneas; global Lean default unchanged")
        return 0
    except (proof.Error, OSError, ValueError, KeyError, subprocess.TimeoutExpired) as error:
        print(f"WAV backend preparation FAILED: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
