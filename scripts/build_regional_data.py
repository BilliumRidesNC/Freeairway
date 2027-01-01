#!/usr/bin/env python3
"""Generate and audit the Dec 24 regional NASR data from official source archives."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
from audit_airspace import extract, SOURCE
from build_airspace_preview import build, SHA256
from collections import Counter

CYCLE = "2026-12-24"
STATES = ("NC", "SC", "VA", "DC", "GA")
BOUNDS = (-87.25, 30.0, -74.0, 40.0)
BASE = "https://nfdc.faa.gov/webContent/28DaySub/extra/24_Dec_2026_"
URLS = {n: BASE + n + "_CSV.zip" for n in ("APT", "FRQ", "NAV")}
URLS["airspace"] = SOURCE
REQUIRED_IDS = {"NC": ["KCLT", "KRDU"], "SC": ["KCHS", "KCAE"],
                "VA": ["KRIC", "KROA", "KCHO", "KPHF", "KORF"],
                "DC": ["KIAD", "KDCA"], "GA": ["KATL", "KSAV", "KAGS"]}
ROOT = Path(__file__).resolve().parents[1]

def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()

def download(url, dest):
    subprocess.run(["curl", "--fail", "--location", "--retry", "3",
                    "--max-time", "300", "--output", str(dest), url], check=True)

def run(output, lock=None):
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        csv_dir = root / "csv"
        csv_dir.mkdir()
        hashes = {}
        for name, url in URLS.items():
            archive = root / f"{name}.zip"
            download(url, archive)
            hashes[name] = digest(archive)
            if name == "airspace" and hashes[name] != SHA256:
                raise ValueError("Existing audited airspace source changed")
            if lock and hashes[name] != lock["sha256"][name]:
                raise ValueError(f"Source changed: {name}; re-audit")
            if name != "airspace":
                extract(archive, csv_dir)
        for name in ("APT_BASE.csv", "APT_RWY.csv", "FRQ.csv", "NAV_BASE.csv"):
            candidates = list(csv_dir.rglob(name))
            if len(candidates) != 1:
                raise ValueError(f"Expected unique {name}: {candidates}")
            if candidates[0] != csv_dir / name:
                candidates[0].rename(csv_dir / name)
        subprocess.run(["python3", str(ROOT / "scripts/update_nasr.py"), "--input", str(csv_dir),
                        "--output", str(output), "--states", *STATES, "--cycle", CYCLE], check=True)
        airfile = output / "airspace_preview.json.gz"
        regional_counts, names = build(root / "airspace.zip", airfile, pinned=lock is not None, bounds=BOUNDS,
              expected=lock["classCounts"] if lock else {},
              national=lock.get("nationalAirspace") if lock else None)
        if lock and 'nationalAirspace' in lock:
            from extended_airspace import extend, fetch_inputs
            extend(airfile, fetch_inputs(root, root / 'airspace.zip', root / 'NAV.zip'))
    counts = {}
    all_ids = set()
    examples = {}
    for state in STATES:
        doc = json.loads((output / "packs" / f"{state}.json").read_text())
        assert doc["cycle"] == CYCLE and doc["state"] == state
        rows = doc["waypoints"]
        ids = {r["id"] for r in rows}
        assert len(ids) == len(rows) and not (all_ids & ids)
        all_ids |= ids
        assert set(REQUIRED_IDS[state]) <= ids, (state, set(REQUIRED_IDS[state]) - ids)
        airports = [r for r in rows if not r["isVor"]]
        for r in rows:
            assert BOUNDS[0] <= r["lon"] <= BOUNDS[2] and BOUNDS[1] <= r["lat"] <= BOUNDS[3], (state, r["id"])
        counts[state] = {"airports": len(airports), "navaids": len(rows) - len(airports)}
        examples[state] = [r["id"] for r in airports if r["id"] in REQUIRED_IDS[state]]
    audit = {"cycle": CYCLE, "bounds": list(BOUNDS), "sha256": hashes,
             "counts": counts, "classCounts": regional_counts, "examples": examples}
    if lock and "nationalAirspace" in lock:
        audit["nationalAirspace"] = lock["nationalAirspace"]
    if lock and audit != lock:
        raise ValueError("Regional data differs from audited lock")
    (output / "regional-audit.json").write_text(json.dumps(audit, indent=2) + "\n")
    print("REGIONAL_AUDIT " + json.dumps(audit))
    print("REGIONAL_AIRSPACE_NAMES " + json.dumps(names))
    if not lock:
        # Return exact generated airport catalog, not raw FAA input, in bounded log chunks.
        for path in [output / "manifest.json", *(output / "packs" / f"{s}.json" for s in STATES)]:
            encoded = base64.b64encode(path.read_bytes()).decode("ascii")
            for i in range(0, len(encoded), 6000):
                print(f"REGIONAL_DATA {path.relative_to(output)} {i//6000} {encoded[i:i+6000]}")

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--lock", type=Path)
    args = parser.parse_args()
    lock = json.loads(args.lock.read_text()) if args.lock else None
    run(args.output, lock)
