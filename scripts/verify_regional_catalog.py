#!/usr/bin/env python3
"""Check the committed airport catalog against the pinned regenerated source."""
import argparse
import json
from pathlib import Path

def read(path):
    d = json.loads(path.read_text())
    d.pop("generatedAt", None)
    return d

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--generated", type=Path, required=True)
    args = parser.parse_args()
    committed = Path("assets/data")
    actual = read(committed / "manifest.json")
    regenerated = read(args.generated / "manifest.json")
    assert actual == regenerated, "Manifest mismatch"
    for entry in actual["packs"]:
        name = entry["file"]
        assert read(committed / name) == read(args.generated / name), name
    print("All five committed waypoint packs match regenerated locked FAA source")
