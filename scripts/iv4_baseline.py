"""IV-4A: independently inspect the offline assets in the accepted 8501 APK.

Run with Python 3.10+ from the repository root. No network or extraction.
Checks internal consistency, not FAA source accuracy or flight suitability.
"""
import argparse
from collections import Counter
import gzip
import hashlib
import json
from pathlib import Path
import re
from zipfile import ZipFile

APK_SHA256 = "51cf7df9957857aa0fd69178e7c520e4865e78ed374ac342f536840ff3bd4022"
ROOT = "assets/flutter_assets/assets/"
REGIONS = set("""AK AL AR AZ CA CO CT DC DE FL GA HI IA ID IL IN KS KY LA MA MD ME
MI MN MO MS MT NC ND NE NH NJ NM NV NY OH OK OR PA RI SC SD TN TX UT VA VT WA WI WV WY""".split())


def check(condition, message):
    if not condition:
        raise ValueError(message)


def catalog(read, files, lock):
    manifest = read("data/manifest.json")
    entries = manifest["packs"]
    check(manifest["cycle"] == lock["cycle"], "NASR cycle mismatch")
    check(len(entries) == len(REGIONS) and {p["state"] for p in entries} == REGIONS,
          "Missing, unexpected or duplicate region")
    check({f for f in files if f.startswith("data/packs/") and f.endswith(".json")}
          == {f"data/packs/{s}.json" for s in REGIONS}, "Unexpected pack inventory")
    index, stations = {}, {}
    counts = Counter()
    for entry in entries:
        state = entry["state"]
        check(entry["file"] == f"packs/{state}.json", f"{state} path mismatch")
        pack = read("data/" + entry["file"])
        rows = pack["waypoints"]
        check(pack["state"] == state and pack["cycle"] == lock["cycle"], f"{state} metadata")
        check(len(rows) == entry["count"] == pack["count"], f"{state} row count")
        local = Counter()
        for row in rows:
            key = row["id"]
            check(key and key.strip().upper() == key and key not in index, f"Bad or duplicate ID {key}")
            index[key] = state
            lat, lon = row["lat"], row["lon"]
            check(all(type(v) in (int, float) for v in (lat, lon)) and
                  -90 <= lat <= 90 and -180 <= lon <= 180, f"Invalid coordinates for {key}")
            check(type(row["isVor"]) is bool, f"Invalid waypoint type for {key}")
            local["navaids" if row["isVor"] else "airports"] += 1
            station = row.get("wxStationId") or key
            if not row["isVor"] and re.fullmatch("[A-Z]{4}", station):
                point = [lat, lon]
                check(stations.setdefault(station, point) == point, f"Conflicting station {station}")
        for field in ("airports", "navaids"):
            check(local[field] == entry[field], f"{state} manifest {field}")
            if state in lock["counts"]:
                check(local[field] == lock["counts"][state][field], f"{state} locked {field}")
        counts.update(local)
    check(index == manifest["stateById"], "Identifier index mismatch")
    check(stations == manifest["weatherStations"], "Station coordinates or membership mismatch")
    for state, examples in lock["examples"].items():
        for key in examples:
            check(index.get(key) == state, f"Regional reference mismatch for {key}")
    print(f"{len(entries)} packs, {len(index)} IDs, {counts['airports']} airport facilities, "
          f"{counts['navaids']} navaids, {len(stations)} station index entries")


def airspace(read, lock):
    data = read("data/airspace_preview.json.gz")
    check(data["available"] is True and data["schema"] == 1, "Airspace unavailable")
    check(data["sourceSha256"] == lock["sha256"]["airspace"] and
          data["bounds"] == lock["bounds"], "Regional airspace lock mismatch")
    check((data["effective"], data["expires"]) ==
          ("2026-12-24T09:01:00Z", "2027-01-21T09:01:00Z"), "Airspace dates")
    features = data["features"]
    ids = {f["id"] for f in features}
    check(len(ids) == len(features) and all(ids), "Bad or duplicate airspace IDs")
    counts = Counter(f["class"] for f in features)
    check(dict(counts) == data["classCounts"] == lock["classCounts"], "Airspace class totals")
    print(f"{len(ids)} regional airspace features, {dict(sorted(counts.items()))}")


def charts(read, files, raw):
    base = read("charts/manifest.json")
    east = read("charts/nc-east.json")
    regional = read("charts/regions.json")
    for doc in (base, east, regional):
        check((doc["effective"], doc["expires"]) ==
              ("2026-12-24T09:01:00Z", "2027-02-18T09:01:00Z"), "Chart edition")
    check(base["available"] is True and base["sourceSha256"] == east["sourceSha256"]
          == regional["sources"]["Charlotte"], "Charlotte metadata mismatch")
    packaged = {"assets/" + f for f in files if f.startswith("charts/tiles/")}
    check(len(base["tiles"]) == len(packaged) and set(base["tiles"]) == packaged,
          "Missing, duplicate or unlisted packaged chart tile")
    levels = set()
    for path in packaged:
        match = re.fullmatch(r"assets/charts/tiles/(\d+)/(\d+)/(\d+)\.png", path)
        check(match, f"Invalid tile path {path}")
        zoom, x, y = map(int, match.groups())
        check(7 <= zoom <= 12 and max(x, y) < 2**zoom, f"Invalid tile coordinates {path}")
        levels.add(zoom)
        header = raw(path.removeprefix("assets/"))[:24]
        # PNG signature, IHDR length and type, then 256 x 256 dimensions.
        check(header == bytes.fromhex("89504e470d0a1a0a0000000d494844520000010000000100"),
              f"Unexpected PNG signature or tile size {path}")
    check(levels == set(range(7, 13)), "Incomplete chart zoom levels")
    # Optional packages live on device. Only their indexes are inside this APK.
    optional = [east, *regional["regions"]]
    names = ["NC-East", *(r["id"] for r in regional["regions"])]
    check(len(set(names)) == len(optional) == 15, "Unexpected optional chart inventory")
    for name, doc in zip(names, optional):
        check(doc["tiles"] and sum(size for size, _ in doc["tiles"].values()) == doc["bytes"],
              f"Optional tile byte total for {name}")
        for size, digest in doc["tiles"].values():
            check(size > 0 and re.fullmatch("[0-9a-f]{64}", digest), f"Bad tile metadata for {name}")
    print(f"{len(packaged)} embedded tiles, zooms 7–12, {len(names)} optional indexes")


def audit(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    check(digest.hexdigest() == APK_SHA256, "Expected the original signed build 8501")
    lock = json.loads(Path("docs/phase211-regional-lock.json").read_text(encoding="utf-8"))
    with ZipFile(path) as apk:
        check(len(apk.namelist()) == len(set(apk.namelist())), "Duplicate ZIP entry")
        check(apk.testzip() is None, "APK CRC failure")
        files = {p.removeprefix(ROOT) for p in apk.namelist() if p.startswith(ROOT)}

        def raw(name):
            return apk.read(ROOT + name)

        def read(name):
            data = raw(name)
            return json.loads(gzip.decompress(data) if name.endswith(".gz") else data)

        catalog(read, files, lock)
        airspace(read, lock)
        charts(read, files, raw)
    print("IV-4A packaged inventory passed for build 8501")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    audit(parser.parse_args().apk)
