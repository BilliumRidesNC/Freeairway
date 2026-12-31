"""Build the offline US waypoint catalog from the same locked NASR cycle as the regional preview."""
import hashlib
import re
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

STATES = """AK AL AR AZ CA CO CT DC DE FL GA HI IA ID IL IN KS KY LA MA MD ME MI MN
MO MS MT NC ND NE NH NJ NM NV NY OH OK OR PA RI SC SD TN TX UT VA VT WA WI WV WY""".split()
SOURCES = {"APT": ["APT_BASE.csv", "APT_RWY.csv"], "FRQ": ["FRQ.csv"], "NAV": ["NAV_BASE.csv"]}
SAMPLES = {"AK": "PANC", "HI": "PHNL", "WA": "KSEA", "CA": "KLAX", "TX": "KDFW",
           "FL": "KMIA", "NY": "KJFK", "IL": "KORD", "CO": "KDEN", "DC": "KIAD"}


def index_catalog(output, lock):
    path = output / "manifest.json"
    manifest = json.loads(path.read_text())
    packs = manifest["packs"]
    if manifest["cycle"] != lock["cycle"] or [p["state"] for p in packs] != STATES:
        raise ValueError("Expected all 50 states and DC for the pinned cycle")
    index = {}
    local_airports = {}
    stations = {}
    for pack in packs:
        state = pack["state"]
        doc = json.loads((output / pack["file"]).read_text())
        rows = doc["waypoints"]
        if (doc["state"] != state or doc["cycle"] != manifest["cycle"]
                or len(rows) != pack["count"] or len(rows) != doc["count"]
                or sum(r["isVor"] for r in rows) != pack["navaids"]
                or len(rows) - pack["navaids"] != pack["airports"]):
            raise ValueError(f"Bad pack metadata for {state}")
        if state in lock["counts"]:
            old = json.loads(Path("assets/data/packs", state + ".json").read_text())
            if old["waypoints"] != rows:
                raise ValueError(f"Regional regression in {state}")
        for r in rows:
            code = r["id"]
            if not code or code in index or code != code.strip().upper():
                raise ValueError(f"Invalid or ambiguous identifier {code}")
            index[code] = state
            if not r["isVor"]:
                lid = r.get("faaId", code)
                if not lid or lid.strip().upper() != lid or lid in local_airports:
                    raise ValueError(f"Invalid or duplicate airport identifier {lid}")
                local_airports[lid] = code
            station = r.get("wxStationId") or code
            if not r["isVor"] and re.fullmatch("[A-Z]{4}", station):
                stations.setdefault(station, [r["lat"], r["lon"]])
        if state in SAMPLES and not any(r["id"] == SAMPLES[state] and not r["isVor"] for r in rows):
            raise ValueError(f"Missing reference airport in {state}")
    nav = sum(p["navaids"] for p in packs)
    if not nav or nav <= sum(p["navaids"] for p in lock["counts"].values()):
        raise ValueError("No expansion of VOR coverage")
    # Only search uses aliases. Persistence always uses the canonical ID.
    manifest["airportByLocalId"] = {lid: code for lid, code in local_airports.items() if lid != code}
    manifest["stateById"] = index
    manifest["weatherStations"] = stations
    path.write_text(json.dumps(manifest, separators=(",", ":")))
    print(f"NATIONAL: {len(packs)} packs, {len(index)-nav} airport facilities, {nav} VOR-family navaids")


def main():
    lock = json.loads(Path("docs/phase211-regional-lock.json").read_text())
    if lock["cycle"] != "2026-12-24":
        raise ValueError("Re-audit nationwide inputs before changing cycles")
    base = "https://nfdc.faa.gov/webContent/28DaySub/extra/24_Dec_2026_"
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        for kind, names in SOURCES.items():
            archive = root / (kind + ".zip")
            subprocess.run(["curl", "-fsSL", "--retry", "3", "--max-time", "300",
                            base + kind + "_CSV.zip", "-o", str(archive)], check=True)
            with archive.open("rb") as data:
                if hashlib.file_digest(data, "sha256").hexdigest() != lock["sha256"][kind]:
                    raise ValueError(f"Source changed: {kind}")
            with zipfile.ZipFile(archive) as z:
                for name in names:
                    member, = [m for m in z.namelist() if Path(m).name == name]
                    (root / name).write_bytes(z.read(member))
        output = root / "us"
        subprocess.run([sys.executable, "scripts/update_nasr.py", "--input", tmp,
                        "--output", str(output), "--cycle", lock["cycle"], "--states", *STATES], check=True)
        index_catalog(output, lock)
        for pack in (output / "packs").glob("*.json"):
            (Path("assets/data/packs") / pack.name).write_bytes(pack.read_bytes())
        Path("assets/data/manifest.json").write_bytes((output / "manifest.json").read_bytes())


if __name__ == "__main__":
    main()
