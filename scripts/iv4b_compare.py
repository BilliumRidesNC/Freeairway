"""Compare a generated catalog or extracted APK data with hash-locked FAA CSVs.

python3 scripts/iv4b_compare.py /path/to/catalog /path/to/archives
The first argument is the manifest directory or an APK. The second contains
APT.zip, FRQ.zip and NAV.zip from the locked cycle. No network or importer.
"""
import argparse
from collections import Counter, defaultdict
import csv
from decimal import Decimal
import hashlib
import io
import json
from pathlib import Path
from zipfile import ZipFile

REGIONS = set("""AK AL AR AZ CA CO CT DC DE FL GA HI IA ID IL IN KS KY LA MA MD ME
MI MN MO MS MT NC ND NE NH NJ NM NV NY OH OK OR PA RI SC SD TN TX UT VA VT WA WI WV WY""".split())
TYPES = dict(A="AIRPORT", B="BALLOONPORT", C="SEAPLANE BASE", G="GLIDERPORT",
             H="HELIPORT", U="ULTRALIGHT")


def source(folder, lock, group, name):
    path = folder / (group + ".zip")
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != lock["sha256"][group]:
        raise ValueError(f"Source digest mismatch for {group}")
    with ZipFile(io.BytesIO(data)) as archive:
        member, = [p for p in archive.namelist() if Path(p).name == name + ".csv"]
        with io.TextIOWrapper(archive.open(member), encoding="utf-8-sig", newline="") as f:
            for row in csv.DictReader(f):
                if row["EFF_DATE"].replace("/", "-") != lock["cycle"]:
                    raise ValueError(f"Unexpected cycle in {name}")
                yield {k: v.strip() for k, v in row.items()}


def unpack(read, cycle):
    manifest = read("manifest.json")
    packs = manifest["packs"]
    if manifest["cycle"] != cycle or Counter(p["state"] for p in packs) != Counter(REGIONS):
        raise ValueError("Unexpected catalog cycle or region list")
    records = {}
    for item in packs:
        region = item["state"]
        pack = read(f"packs/{region}.json")
        if pack["state"] != region or pack["cycle"] != cycle:
            raise ValueError(f"Unexpected pack metadata in {region}")
        for point in pack["waypoints"]:
            if point["id"] in records:
                raise ValueError(f"Duplicate packaged ID {point['id']}")
            records[point["id"]] = region, point
    return records, manifest.get('airportByLocalId', {})


def feet(label, suffix):
    if label is None:
        return None
    if not label.endswith(suffix):
        raise ValueError(f"Unexpected field units {label}")
    return Decimal(label.removesuffix(suffix).replace(",", ""))


def compare(catalog, folder):
    lock = json.loads(Path("docs/phase211-regional-lock.json").read_text())
    if catalog.is_dir():
        records, packaged_aliases = unpack(lambda name: json.loads((catalog / name).read_bytes()), lock["cycle"])
    else:
        with ZipFile(catalog) as apk:
            records, packaged_aliases = unpack(lambda name: json.loads(apk.read("assets/flutter_assets/assets/data/" + name)),
                             lock["cycle"])

    lengths = defaultdict(list)
    surfaces = defaultdict(set)
    for row in source(folder, lock, "APT", "APT_RWY"):
        key = row["SITE_NO"], row["SITE_TYPE_CODE"]
        surfaces[key].add(row["SURFACE_TYPE_CODE"])
        if row["RWY_LEN"] and Decimal(row["RWY_LEN"]) > 0:
            lengths[key].append(Decimal(row["RWY_LEN"]))
    channels = defaultdict(set)
    outside = defaultdict(set)
    for row in source(folder, lock, "FRQ", "FRQ"):
        if row["SERVICED_COUNTRY"] == "US" and row["FREQ_USE"] in {"CTAF", "UNICOM"}:
            key = row["SERVICED_STATE"], row["SERVICED_FACILITY"], row["SERVICED_SITE_TYPE"]
            value = Decimal(row["FREQ"])
            # Keep unsupported assignments visible for review, separate from
            # a mismatch in a service the importer promises to preserve.
            if not 100 <= value <= 400:
                outside[key].add((row["FREQ_USE"], value))
            else:
                channels[key, row["FREQ_USE"]].add(value)

    errors = Counter()
    seen = set()
    aliases = {}
    counts = Counter()

    def expect(code, field, valid):
        if not valid:
            errors[field] += 1
            if errors[field] <= 3:
                print(f"{code} mismatch in {field}")

    def match(code, row, nav):
        if not code or code in seen:
            raise ValueError(f"Missing or duplicate source ID {code!r}")
        seen.add(code)
        expect(code, "missing", code in records)
        if code not in records:
            return None
        region, point = records[code]
        expect(code, "region", region == row["STATE_CODE"])
        expect(code, "type", point["isVor"] is nav)
        for axis, field in [("lat", "LAT_DECIMAL"), ("lon", "LONG_DECIMAL")]:
            delta = Decimal(str(point[axis])) - Decimal(row[field])
            expect(code, axis, abs(delta) <= Decimal("0.000005"))
        return point

    for row in source(folder, lock, "APT", "APT_BASE"):
        if row["STATE_CODE"] not in REGIONS or row["ARPT_STATUS"] != "O":
            continue
        counts["facilities"] += 1
        code = row["ICAO_ID"] or row["ARPT_ID"]
        point = match(code, row, False)
        if point is None:
            continue
        if code != row["ARPT_ID"]:
            if row["ARPT_ID"] in aliases:
                raise ValueError("Duplicate local FAA airport ID")
            aliases[row["ARPT_ID"]] = code
            expect(code, "local ID", point.get("faaId") == row["ARPT_ID"])
        else:
            expect(code, "spurious local ID", not point.get("faaId"))
        expect(code, "weather ID", point["wxStationId"] == (row["ICAO_ID"] or None))
        elevation = Decimal(row["ELEV"]) if row["ELEV"] else None
        expect(code, "elevation", feet(point["elev"], " ft") == elevation)
        site = row["SITE_NO"], row["SITE_TYPE_CODE"]
        maximum = max(lengths[site], default=None)
        expect(code, "physical maximum", feet(point["runway"], " ft (physical max)") == maximum)
        key = row["STATE_CODE"], row["ARPT_ID"], TYPES[row["SITE_TYPE_CODE"]]
        for service, value in sorted(outside[key]):
            counts["assignments outside importer range"] += 1
            print(f"Review {code} {service} outside importer range ({value})")
        expected = []
        for label in ("CTAF", "UNICOM"):
            values = sorted(channels[key, label])
            if values:
                expected.append(label + " " + "/".join(f"{v:.3f}" for v in values) + " MHz")
        expect(code, "labeled radio", point["freq"] == ("; ".join(expected) or None))
        omitted = sorted({service for service, _ in outside[key]})
        expect(code, "omitted radio services", point.get("omittedServices", []) == omitted)
        expect(code, "surface codes", point.get("surfaces") == sorted(surfaces[site]))
        category = point["airportType"]
        # Independently check the eligibility of each positive display claim.
        if category == "publicPaved":
            paved = {"ASPH", "CONC", "ASPH-CONC", "CONC-ASPH"}
            expect(code, "paving evidence", bool(surfaces[site] & paved))
        owner = row["OWNERSHIP_TYPE_CODE"]
        if owner in {"MA", "MN", "MR", "CG"}:
            joint = row["JOINT_USE_FLAG"] == "Y" and row["FACILITY_USE_CODE"] == "PU"
            expect(code, "military access", (category == "military") == (not joint))
        elif site[1] in {"C", "H"}:
            expect(code, "special facility", category == {"C": "seaplane", "H": "heliport"}[site[1]])
        if category in {"publicPaved", "publicUnpaved"}:
            expect(code, "public access label", row["FACILITY_USE_CODE"] == "PU" and site[1] == "A")
            if category == "publicUnpaved":
                expect(code, "unpaved label", bool(surfaces[site]) and not any(
                    set(s.split("-")) & {"ASPH", "CONC", "PEM"} for s in surfaces[site]))
        if category == "privateUse":
            expect(code, "private access label", row["FACILITY_USE_CODE"] == "PR")

    expect("manifest", "FAA local ID index", aliases == packaged_aliases)
    counts["airport aliases"] = len(aliases)
    for row in source(folder, lock, "NAV", "NAV_BASE"):
        if (row["STATE_CODE"] not in REGIONS or row["NAV_STATUS"] == "SHUTDOWN"
                or row["NAV_TYPE"] not in {"VOR", "VORTAC", "VOR/DME"}):
            continue
        code = row["NAV_ID"]
        counts["navaids"] += 1
        point = match(code, row, True)
        if point is None:
            continue
        expect(code, "navaid class", point["name"].endswith(" " + row["NAV_TYPE"]))
        expect(code, "navaid frequency", point["freq"] == (row["FREQ"] or None))
        for column, field in [("PUBLIC_USE_FLAG", "publicUse"), ("NAV_STATUS", "navStatus"),
                              ("RESTRICTION_FLAG", "restrictionFlag")]:
            expect(code, field, point.get(field) == row[column])
        counts["identifier overlaps"] += int(code in aliases)
        if row["PUBLIC_USE_FLAG"] != "Y":
            counts["navaids without public-use flag Y"] += 1
            print(f"Review {code} public use flag {row['PUBLIC_USE_FLAG']}")
    if records.keys() - seen:
        errors["unexpected"] = len(records.keys() - seen)
    print("Inventory", dict(counts))
    print("Mismatches", dict(errors))
    return not errors


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("catalog", type=Path)
    parser.add_argument("archives", type=Path)
    args = parser.parse_args()
    raise SystemExit(0 if compare(args.catalog, args.archives) else 1)
