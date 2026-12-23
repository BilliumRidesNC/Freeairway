"""Build offline, technical-only FAA aircraft registration shards.
Input: FAA ReleasableAircraft.zip; no raw registry files are extracted.
Only exact status V records with a resolved aircraft reference are included.
"""
import argparse
import csv
import gzip
import hashlib
import io
import json
import re
import zipfile
from pathlib import Path

TAIL = re.compile(r"N[1-9](?:[0-9]{0,4}|[0-9]{0,3}[A-HJ-NP-Z]|[0-9]{0,2}[A-HJ-NP-Z]{2})\Z")


def rows(archive, filename, required):
    with archive.open(filename) as stream:
        reader = csv.DictReader(io.TextIOWrapper(stream, encoding="utf-8-sig", newline=""))
        if not reader.fieldnames:
            raise ValueError(f"Missing header: {filename}")
        reader.fieldnames = [h.strip().upper() for h in reader.fieldnames]
        if not set(required).issubset(reader.fieldnames):
            raise ValueError(f"Unexpected FAA schema: {filename}")
        for row in reader:
            yield {k: (row.get(k) or "").strip() for k in required}


def reference(archive, name):
    result = {}
    for row in rows(archive, name, ("CODE", "MFR", "MODEL")):
        value = (row["MFR"], row["MODEL"])
        if not row["CODE"] or not all(value):
            continue
        if row["CODE"] in result and result[row["CODE"]] != value:
            raise ValueError(f"Conflicting reference in {name}")
        result[row["CODE"]] = value
    if not result:
        raise ValueError(f"Empty reference: {name}")
    return result


def build(source, output, minimum=100000):
    shards = {str(n): {} for n in range(1, 10)}
    seen = set()
    ambiguous = set()
    with zipfile.ZipFile(source) as archive:
        aircraft = reference(archive, "ACFTREF.txt")
        engines = reference(archive, "ENGINE.txt")
        date = "%04d-%02d-%02d" % archive.getinfo("MASTER.txt").date_time[:3]
        for row in rows(archive, "MASTER.txt", ("N-NUMBER", "SERIAL NUMBER",
                        "MFR MDL CODE", "ENG MFR MDL", "YEAR MFR", "STATUS CODE")):
            tail = "N" + row["N-NUMBER"]
            if not TAIL.fullmatch(tail):
                continue
            if tail in seen:
                ambiguous.add(tail)
            seen.add(tail)
            model = aircraft.get(row["MFR MDL CODE"])
            if row["STATUS CODE"] != "V" or not model or not row["SERIAL NUMBER"]:
                continue
            engine = engines.get(row["ENG MFR MDL"], ("", ""))
            year = row["YEAR MFR"]
            if not re.fullmatch(r"[0-9]{4}", year) or int(year) < 1900:
                year = ""
            # Allowlist only technical identity fields. No owner, address, or performance.
            shards[tail[1]][tail] = [*model, row["SERIAL NUMBER"], year,
                                     *engine, row["MFR MDL CODE"]]
        for tail in ambiguous:
            shards[tail[1]].pop(tail, None)
    count = sum(map(len, shards.values()))
    if count < minimum or any(not shard for shard in shards.values()) and minimum >= 100000:
        raise ValueError(f"Registry coverage unexpectedly low: {count}")
    output.mkdir(parents=True, exist_ok=True)
    manifest_shards = {}
    for digit, records in shards.items():
        payload = json.dumps({"version": 1, "sourceDate": date, "records": records},
                             ensure_ascii=True, sort_keys=True, separators=(",", ":")).encode()
        target = output / f"aircraft_registry_{digit}.json.gz"
        compressed = gzip.compress(payload, mtime=0)
        target.write_bytes(compressed)
        manifest_shards[target.name] = {"sha256": hashlib.sha256(compressed).hexdigest(),
                                         "records": len(records), "bytes": len(compressed)}
    with open(source, "rb") as stream:
        source_hash = hashlib.file_digest(stream, "sha256").hexdigest()
    manifest = {"version": 1, "sourceDate": date, "sourceArchiveSha256": source_hash,
                "recordCount": count, "shards": manifest_shards}
    (output / "aircraft_registry_manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"FAA registry file date {date}; {count} technical records; "
          f"{sum(p.stat().st_size for p in output.glob('aircraft_registry_*.json.gz'))} compressed bytes")
    return count


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--output", type=Path, default=Path("assets/data"))
    args = parser.parse_args()
    build(args.source, args.output)
