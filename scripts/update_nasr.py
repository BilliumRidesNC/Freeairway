#!/usr/bin/env python3
"""
FreeAirway 28-Day FAA NASR CSV -> Regional JSON Pack Builder

Usage:
  python3 scripts/update_nasr.py --input ./nasr_csv --output ./assets/data --states NC SC VA --cycle 2026-12-21

Expected FAA NASR CSV files inside --input:
  - APT_BASE.csv  (Airports)
  - APT_RWY.csv   (Runways - optional, used to populate longest runway length)
  - NAV_BASE.csv  (Navaids: VOR, VORTAC, VOR/DME)
"""

import argparse
import csv
import json
import os
from collections import defaultdict
from datetime import datetime, timezone


def safe_float(val):
    try:
        return float(str(val).strip())
    except (ValueError, TypeError):
        return None


def safe_int(val):
    try:
        return int(float(str(val).strip()))
    except (ValueError, TypeError):
        return None


def load_longest_runways(rwy_path):
    """Returns dict mapping ARPT_ID -> formatted longest runway string (e.g., '5,501 ft')."""
    longest = {}
    if not os.path.exists(rwy_path):
        print(f"Note: {rwy_path} not found; runway lengths will be omitted.")
        return longest

    with open(rwy_path, mode="r", encoding="utf-8-sig", newline="") as f:
        reader = csv.DictReader(f)
        for row in reader:
            arpt_id = (row.get("ARPT_ID") or row.get("SITE_NO") or "").strip().upper()
            length = safe_int(row.get("RWY_LEN"))
            if not arpt_id or length is None or length <= 0:
                continue
            if length > longest.get(arpt_id, 0):
                longest[arpt_id] = length

    return {k: f"{v:,} ft" for k, v in longest.items()}


def load_airports(apt_path, longest_runways, target_states):
    """Returns dict mapping STATE_CODE -> list of airport waypoint dicts."""
    by_state = defaultdict(list)
    if not os.path.exists(apt_path):
        raise FileNotFoundError(f"Missing required file: {apt_path}")

    with open(apt_path, mode="r", encoding="utf-8-sig", newline="") as f:
        reader = csv.DictReader(f)
        for row in reader:
            # Filter to open airports
            status = (row.get("ARPT_STATUS") or "O").strip().upper()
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
            if lat is None or lon is None:
                continue

            name = (row.get("ARPT_NAME") or wp_id).strip().title()
            city = (row.get("CITY") or "").strip().title()
            city_label = f"{city}, {state}" if city else state

            elev_val = safe_int(row.get("ELEV"))
            elev_str = f"{elev_val:,} ft" if elev_val is not None else None

            # Use CTAF or UNICOM if present in APT_BASE
            freq = (row.get("CTAF_FREQ") or row.get("UNICOM_FREQ") or "").strip() or None

            by_state[state].append({
                "id": wp_id,
                "wxStationId": icao if icao else None,
                "name": name,
                "city": city_label,
                "isVor": False,
                "lat": round(lat, 5),
                "lon": round(lon, 5),
                "runway": longest_runways.get(lid) or longest_runways.get(wp_id),
                "freq": freq,
                "elev": elev_str,
            })

    return by_state


def load_navaids(nav_path, target_states):
    """Returns dict mapping STATE_CODE -> list of VOR/VORTAC/VOR-DME waypoint dicts."""
    by_state = defaultdict(list)
    if not os.path.exists(nav_path):
        print(f"Note: {nav_path} not found; navaids will be skipped.")
        return by_state

    allowed_types = {"VOR", "VORTAC", "VOR/DME"}
    with open(nav_path, mode="r", encoding="utf-8-sig", newline="") as f:
        reader = csv.DictReader(f)
        for row in reader:
            nav_type = (row.get("NAV_TYPE") or "").strip().upper()
            if nav_type not in allowed_types:
                continue

            state = (row.get("STATE_CODE") or "").strip().upper()
            if not state or (target_states and state not in target_states):
                continue

            nav_id = (row.get("NAV_ID") or "").strip().upper()
            if not nav_id:
                continue

            lat = safe_float(row.get("LAT_DECIMAL"))
            lon = safe_float(row.get("LONG_DECIMAL"))
            if lat is None or lon is None:
                continue

            name = (row.get("NAME") or nav_id).strip().title()
            city = (row.get("CITY") or "").strip().title()
            city_label = f"{city}, {state}" if city else state
            freq = (row.get("FREQ") or "").strip() or None

            by_state[state].append({
                "id": nav_id,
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
    parser.add_argument("--input", required=True, help="Directory containing APT_BASE.csv, APT_RWY.csv, NAV_BASE.csv")
    parser.add_argument("--output", default="assets/data", help="Output directory for packs/ and manifest.json")
    parser.add_argument("--states", nargs="*", help="Optional state codes to include (e.g., NC SC VA)")
    parser.add_argument("--cycle", default=datetime.now(timezone.utc).strftime("%Y-%m-%d"), help="FAA effective cycle date")
    args = parser.parse_args()

    target_states = {s.upper() for s in args.states} if args.states else set()
    packs_dir = os.path.join(args.output, "packs")
    os.makedirs(packs_dir, exist_ok=True)

    runways = load_longest_runways(os.path.join(args.input, "APT_RWY.csv"))
    airports = load_airports(os.path.join(args.input, "APT_BASE.csv"), runways, target_states)
    navaids = load_navaids(os.path.join(args.input, "NAV_BASE.csv"), target_states)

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