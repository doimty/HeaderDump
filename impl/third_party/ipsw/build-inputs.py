#!/usr/bin/env python3
"""Fingerprint local helper build inputs without compiling or executing ipsw."""
import argparse
import hashlib
from pathlib import Path
import sys


def fingerprint(directory: Path) -> str:
    digest = hashlib.sha256()
    for name in ("build-inputs.py", "build-ipsw.sh", "patch-source.py", "header-names_test.go", "ipsw.entitlements"):
        digest.update(name.encode() + b"\0")
        digest.update(hashlib.sha256((directory / name).read_bytes()).digest())
    return "Inputs-SHA256: " + digest.hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", type=Path, help="Require this UPSTREAM file to match current inputs")
    args = parser.parse_args()
    expected = fingerprint(Path(__file__).resolve().parent)
    if args.check is None:
        print(expected)
        return 0
    try:
        lines = args.check.read_text().splitlines()
    except (OSError, UnicodeError) as error:
        print("ipsw: cannot read cached build provenance: " + str(error), file=sys.stderr)
        return 1
    recorded = [line for line in lines if line.startswith("Inputs-SHA256:")]
    if recorded != [expected]:
        print("ipsw: cached helper build inputs differ from current sources", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
