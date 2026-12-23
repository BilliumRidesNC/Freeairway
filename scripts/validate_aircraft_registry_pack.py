"""Validate the pinned FAA technical-only registry snapshot before APK builds."""
import argparse
import datetime
import gzip
import hashlib
import json
import re
from pathlib import Path

from build_aircraft_registry import TAIL


def validate(root):
    manifest = json.loads((root / "aircraft_registry_manifest.json").read_text())
    names = {f"aircraft_registry_{i}.json.gz" for i in range(1, 10)}
    if (manifest["version"] != 1 or set(manifest["shards"]) != names
            or {p.name for p in root.glob("aircraft_registry_*.json.gz")} != names
            or not re.fullmatch(r"[0-9a-f]{64}", manifest["sourceArchiveSha256"])):
        raise ValueError("Unexpected registry manifest")
    date = manifest["sourceDate"]
    if datetime.date.fromisoformat(date).isoformat() != date:
        raise ValueError("Invalid source date")
    total = 0
    for name in sorted(names):
        data = (root / name).read_bytes()
        metadata = manifest["shards"][name]
        if hashlib.sha256(data).hexdigest() != metadata["sha256"] or len(data) != metadata["bytes"]:
            raise ValueError(f"Digest or size mismatch in {name}")
        payload = json.loads(gzip.decompress(data))
        if set(payload) != {"version", "sourceDate", "records"} or payload["version"] != 1 or payload["sourceDate"] != date:
            raise ValueError(f"Schema or date mismatch in {name}")
        records = payload["records"]
        if not isinstance(records, dict) or not records or len(records) != metadata["records"]:
            raise ValueError(f"Unexpected record count in {name}")
        digit = name.split("_")[2][0]
        for tail, row in records.items():
            if (not TAIL.fullmatch(tail) or tail[1] != digit or not isinstance(row, list)
                    or len(row) != 7 or not all(isinstance(v, str) for v in row)
                    or not all(row[i].strip() for i in (0, 1, 2, 6))):
                raise ValueError(f"Invalid technical record in {name}")
        total += len(records)
    if total != manifest["recordCount"] or total < 100000:
        raise ValueError("Registry coverage unexpectedly low")
    print(f"Validated {total} technical records from FAA master file {date} across nine verified shards")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=Path("assets/data"))
    validate(parser.parse_args().output)
