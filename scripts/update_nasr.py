#!/usr/bin/env python3
"""
FreeAirway 28-Day FAA NASR CSV -> Regional JSON Pack Builder

Usage:
  python3 scripts/update_nasr.py --input ./nasr_csv --output ./assets/data --states NC SC VA --cycle 2026-11-26

Expected FAA NASR CSV files inside --input:
  - APT_BASE.csv  (Airports)
  - APT_RWY.csv   (Published physical runway lengths)
  - FRQ.csv       (Airport CTAF/UNICOM frequency assignments)
  - NAV_BASE.csv  (Navaids: VOR, VORTAC, VOR/DME)
"""

import argparse
import csv
import json
import os
import re
from collections import defaultdict
from datetime import date, datetime, timezone
from decimal import Decimal, InvalidOperation
import math


def safe_float(val):
    try:
        number = float(str(val).strip())
        return number if math.isfinite(number) else None
    except (ValueError, TypeError):
        return None


def safe_int(val):
    number = safe_float(val)
    return int(number) if number is not None and number.is_integer() else None


def format_elevation(value):
    """Preserve FAA decimal feet without changing integer-only runway parsing."""
    text = (value or "").strip()
    if not re.fullmatch(r"[+-]?[0-9]+(?:\.[0-9]+)?", text):
        return None
    number = Decimal(text)
    if number == number.to_integral_value():
        return f"{int(number):,} ft"
    return f"{number:,f} ft"


def field(row, name):
    return (row.get(name) or "").strip().upper()


def read_cycle_csv(path, cycle, required):
    """Reject missing inputs, unknown schemas, empty files and mixed cycles."""
    with open(path, mode="r", encoding="utf-8-sig", newline="") as f:
        reader = csv.DictReader(f)
        missing = (set(required) | {"EFF_DATE"}) - set(reader.fieldnames or [])
        if missing:
            raise ValueError(f"{path}: missing columns {', '.join(sorted(missing))}")
        found = False
        for row in reader:
            found = True
            actual = field(row, "EFF_DATE").replace("/", "-")
            if actual != cycle:
                raise ValueError(f"{path}: expected cycle {cycle}, found {actual!r}")
            yield row
        if not found:
            raise ValueError(f"{path}: no data rows")


def site_key(row):
    return field(row, "SITE_NO"), field(row, "SITE_TYPE_CODE")


def load_longest_runways(rwy_path, cycle):
    """Join by FAA landing facility site number and facility type."""
    longest = {}
    for row in read_cycle_csv(rwy_path, cycle, {"SITE_NO", "SITE_TYPE_CODE", "RWY_LEN"}):
        key = site_key(row)
        length = safe_int(row.get("RWY_LEN"))
        if not all(key) or length is None or length <= 0:
            continue
        longest[key] = max(length, longest.get(key, 0))
    if not longest:
        raise ValueError("No valid physical runway lengths found")
    return longest


SITE_TYPES = {
    "A": "AIRPORT", "H": "HELIPORT", "C": "SEAPLANE BASE",
    "U": "ULTRALIGHT", "G": "GLIDERPORT", "B": "BALLOONPORT",
}


def load_airport_frequencies(frq_path, cycle):
    """Read only explicitly labeled CTAF/UNICOM assignments, not remarks
    or approach frequencies. Retain multiple assignments rather than guessing.
    """
    frequencies = defaultdict(lambda: defaultdict(set))
    required = {"SERVICED_FACILITY", "SERVICED_STATE", "SERVICED_COUNTRY",
                "SERVICED_SITE_TYPE", "FREQ_USE", "FREQ"}
    for row in read_cycle_csv(frq_path, cycle, required):
        use = field(row, "FREQ_USE")
        if use not in {"CTAF", "UNICOM"} or field(row, "SERVICED_COUNTRY") != "US":
            continue
        key = (field(row, "SERVICED_STATE"), field(row, "SERVICED_FACILITY"),
               field(row, "SERVICED_SITE_TYPE"))
        if not all(key):
            continue
        try:
            mhz = Decimal(field(row, "FREQ"))
            if mhz.is_finite() and 100 <= mhz <= 400 and mhz == mhz.quantize(Decimal("0.001")):
                frequencies[key][use].add(mhz)
                continue
        except InvalidOperation:
            pass
        frequencies[key]["omitted"].add(use)
    if not any(v.get("CTAF") or v.get("UNICOM") for v in frequencies.values()):
        raise ValueError("No labeled CTAF/UNICOM assignments found")
    return frequencies


def airport_assignments(row, frequencies):
    key = (field(row, "STATE_CODE"), field(row, "ARPT_ID"),
           SITE_TYPES.get(field(row, "SITE_TYPE_CODE"), ""))
    return frequencies.get(key, {})


def airport_frequency(row, frequencies):
    assigned = airport_assignments(row, frequencies)
    # Do not substitute UNICOM for CTAF without making the service explicit.
    return "; ".join(
        f"{use} " + "/".join(f"{v:.3f}" for v in sorted(assigned[use])) + " MHz"
        for use in ("CTAF", "UNICOM") if assigned.get(use)
    ) or None


# Display-only classification; never infer access or surface from identifiers.
# FAA APT_BASE FACILITY_USE_CODE is independent of OWNERSHIP_TYPE_CODE.
MILITARY_OWNERS = {"MA", "MN", "MR", "CG"}
PAVED = {"ASPH", "CONC", "ASPH-CONC", "CONC-ASPH"}
UNPAVED_PARTS = {"TURF", "GRASS", "DIRT", "GRVL", "GRAVEL", "SAND", "CLAY", "SOD", "CALICHE", "TRTD"}


def load_runway_surfaces(rwy_path, cycle):
    surfaces = defaultdict(set)
    for row in read_cycle_csv(rwy_path, cycle, {"SITE_NO", "SITE_TYPE_CODE", "SURFACE_TYPE_CODE"}):
        key = site_key(row)
        if all(key):
            surfaces[key].add(field(row, "SURFACE_TYPE_CODE"))
    return surfaces


def airport_display_type(row, surfaces):
    kind = field(row, "SITE_TYPE_CODE")
    use = field(row, "FACILITY_USE_CODE")
    owner = field(row, "OWNERSHIP_TYPE_CODE")
    if owner in MILITARY_OWNERS and not (use == "PU" and field(row, "JOINT_USE_FLAG") == "Y"):
        return "military"
    if kind == "H":
        return "heliport"
    if kind == "C":
        return "seaplane"
    if kind != "A" or use not in {"PU", "PR"} or owner not in MILITARY_OWNERS | {"PU", "PR"}:
        return "unknown"
    if use == "PR":
        return "privateUse"
    values = surfaces.get(site_key(row), set())
    if any(value in PAVED for value in values):
        return "publicPaved"
    if values and all(set(value.split("-")) <= UNPAVED_PARTS and
                      set(value.split("-")) - {"TRTD"} for value in values):
        return "publicUnpaved"
    return "unknown"


def load_airports(apt_path, longest_runways, frequencies, target_states, cycle, surfaces=None):
    """Returns dict mapping STATE_CODE -> list of airport waypoint dicts."""
    by_state = defaultdict(list)
    required = {"SITE_NO", "SITE_TYPE_CODE", "ARPT_STATUS", "STATE_CODE", "ARPT_ID",
                "ICAO_ID", "LAT_DECIMAL", "LONG_DECIMAL", "ARPT_NAME", "CITY", "ELEV"}
    if surfaces is not None:
        required.update({"FACILITY_USE_CODE", "OWNERSHIP_TYPE_CODE", "JOINT_USE_FLAG"})
    for row in read_cycle_csv(apt_path, cycle, required):
        # Filter to open airports
        status = field(row, "ARPT_STATUS")
        if status != "O":
            continue

        state = (row.get("STATE_CODE") or "").strip().upper()
        if not state or (target_states and state not in target_states):
            continue

        # Prefer ICAO ID (e.g., KHBI) when available, fall back to FAA LID
        icao = (row.get("ICAO_ID") or "").strip().upper()
        lid = (row.get("ARPT_ID") or "").strip().upper()
        wp_id = icao if icao else lid
        if not wp_id:
            continue

        lat = safe_float(row.get("LAT_DECIMAL"))
        lon = safe_float(row.get("LONG_DECIMAL"))
        if lat is None or lon is None or not (-90 <= lat <= 90 and -180 <= lon <= 180):
            continue

        name = (row.get("ARPT_NAME") or wp_id).strip().title()
        city = (row.get("CITY") or "").strip().title()
        city_label = f"{city}, {state}" if city else state

        elev_str = format_elevation(row.get("ELEV"))

        freq = airport_frequency(row, frequencies)
        length = longest_runways.get(site_key(row))
        omitted = airport_assignments(row, frequencies).get("omitted")
        codes = sorted((surfaces or {}).get(site_key(row), set()))

        by_state[state].append({
            "id": wp_id,
            **({"faaId": lid} if lid and lid != wp_id else {}),
            **({"omittedServices": sorted(omitted)} if omitted else {}),
            "surfaces": codes,
            "wxStationId": icao if icao else None,
            "name": name,
            "city": city_label,
            "isVor": False,
            "airportType": airport_display_type(row, surfaces or {}),
            "lat": round(lat, 5),
            "lon": round(lon, 5),
            "runway": f"{length:,} ft (physical max)" if length is not None else None,
            "freq": freq,
            "elev": elev_str,
        })

    return by_state


def load_navaids(nav_path, target_states, cycle):
    """Returns dict mapping STATE_CODE -> list of VOR/VORTAC/VOR-DME waypoint dicts."""
    by_state = defaultdict(list)
    allowed_types = {"VOR", "VORTAC", "VOR/DME"}
    required = {"NAV_TYPE", "STATE_CODE", "NAV_ID", "LAT_DECIMAL", "LONG_DECIMAL",
                "NAME", "CITY", "FREQ", "NAV_STATUS", "PUBLIC_USE_FLAG", "RESTRICTION_FLAG"}
    for row in read_cycle_csv(nav_path, cycle, required):
        nav_type = (row.get("NAV_TYPE") or "").strip().upper()
        if nav_type not in allowed_types or field(row, "NAV_STATUS") == "SHUTDOWN":
            continue

        state = (row.get("STATE_CODE") or "").strip().upper()
        if not state or (target_states and state not in target_states):
            continue

        nav_id = (row.get("NAV_ID") or "").strip().upper()
        if not nav_id:
            continue

        lat = safe_float(row.get("LAT_DECIMAL"))
        lon = safe_float(row.get("LONG_DECIMAL"))
        if lat is None or lon is None or not (-90 <= lat <= 90 and -180 <= lon <= 180):
            continue

        name = (row.get("NAME") or nav_id).strip().title()
        city = (row.get("CITY") or "").strip().title()
        city_label = f"{city}, {state}" if city else state
        freq = (row.get("FREQ") or "").strip() or None

        by_state[state].append({
            "id": nav_id,
            "navStatus": field(row, "NAV_STATUS"),
            "publicUse": field(row, "PUBLIC_USE_FLAG"),
            "restrictionFlag": field(row, "RESTRICTION_FLAG"),
            "wxStationId": None,
            "name": f"{name} {nav_type}",
            "city": city_label,
            "isVor": True,
            "lat": round(lat, 5),
            "lon": round(lon, 5),
            "runway": None,
            "freq": freq,
            "elev": None,
        })

    return by_state


def main():
    parser = argparse.ArgumentParser(description="Build FreeAirway regional JSON packs from FAA NASR CSVs.")
    parser.add_argument("--input", required=True, help="Directory containing APT_BASE.csv, APT_RWY.csv, FRQ.csv, NAV_BASE.csv")
    parser.add_argument("--output", default="assets/data", help="Output directory for packs/ and manifest.json")
    parser.add_argument("--states", nargs="*", help="Optional state codes to include (e.g., NC SC VA)")
    parser.add_argument("--cycle", required=True, type=date.fromisoformat, help="FAA effective cycle date (YYYY-MM-DD)")
    args = parser.parse_args()

    args.cycle = args.cycle.isoformat()
    target_states = {s.upper() for s in args.states} if args.states else set()
    packs_dir = os.path.join(args.output, "packs")
    os.makedirs(packs_dir, exist_ok=True)

    runways = load_longest_runways(os.path.join(args.input, "APT_RWY.csv"), args.cycle)
    frequencies = load_airport_frequencies(os.path.join(args.input, "FRQ.csv"), args.cycle)
    surfaces = load_runway_surfaces(os.path.join(args.input, "APT_RWY.csv"), args.cycle)
    airports = load_airports(os.path.join(args.input, "APT_BASE.csv"), runways, frequencies, target_states, args.cycle, surfaces)
    navaids = load_navaids(os.path.join(args.input, "NAV_BASE.csv"), target_states, args.cycle)
    if not airports or any(not airports.get(state) for state in target_states):
        raise ValueError("Requested state is missing airport records")
    ids = set()
    for state in set(airports) | set(navaids):
        for item in airports.get(state, []) + navaids.get(state, []):
            if item["id"] in ids:
                raise ValueError(f"Duplicate waypoint ID: {item['id']}")
            ids.add(item["id"])
    for state, items in airports.items():
        if not any(item["runway"] for item in items) or not any(item["freq"] for item in items):
            raise ValueError(f"{state}: no joined runway lengths or frequencies")


    all_states = sorted(set(airports.keys()) | set(navaids.keys()))
    manifest_packs = []

    for state in all_states:
        items = airports.get(state, []) + navaids.get(state, [])
        items.sort(key=lambda x: x["id"])

        pack_path = os.path.join(packs_dir, f"{state}.json")
        pack_data = {
            "state": state,
            "cycle": args.cycle,
            "generatedAt": datetime.now(timezone.utc).isoformat(),
            "count": len(items),
            "waypoints": items,
        }
        with open(pack_path, mode="w", encoding="utf-8") as f:
            json.dump(pack_data, f, separators=(",", ":"))

        size_kb = round(os.path.getsize(pack_path) / 1024, 1)
        manifest_packs.append({
            "state": state,
            "file": f"packs/{state}.json",
            "count": len(items),
            "airports": len(airports.get(state, [])),
            "navaids": len(navaids.get(state, [])),
            "sizeKb": size_kb,
        })
        print(f"Wrote {pack_path} ({len(items)} waypoints, {size_kb} KB)")

    manifest_path = os.path.join(args.output, "manifest.json")
    manifest = {
        "cycle": args.cycle,
        "generatedAt": datetime.now(timezone.utc).isoformat(),
        "packs": manifest_packs,
    }
    with open(manifest_path, mode="w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2)

    print(f"\nDone! Manifest written to {manifest_path} with {len(manifest_packs)} state packs.")


if __name__ == "__main__":
    main()