"""IV-4C.1 offline comparison. Supply the original FAA ZIP, not the app pack."""
import base64
import gzip
import hashlib
import json
import math
from pathlib import Path
import struct
import sys

from osgeo import ogr, osr

ROOT = Path(__file__).resolve().parents[1]


def require(ok, msg):
    if not ok:
        raise ValueError(msg)


def verify(archive):
    ogr.UseExceptions()
    lock = json.loads((ROOT / "docs/phase211-regional-lock.json").read_text())
    with archive.open("rb") as stream:
        require(hashlib.file_digest(stream, "sha256").hexdigest() == lock["sha256"]["airspace"],
                "Unrecognized shape archive")
    with gzip.open(ROOT / "assets/data/airspace_preview.json.gz") as stream:
        rows = [r for r in json.load(stream)["features"] if r["class"] in ("B","C","D")]
    records = {row["id"]: row for row in rows}
    require(len(records) == len(rows), "Duplicate IDs")
    source = ogr.Open(f"/vsizip/{archive.resolve()}/Shape_Files/Class_Airspace.shp")
    layer = source.GetLayer()
    native = layer.GetSpatialRef().Clone()
    geo, merc = osr.SpatialReference(), osr.SpatialReference()
    geo.ImportFromEPSG(4326)
    merc.ImportFromEPSG(3857)
    for ref in (native, geo, merc):
        ref.SetAxisMappingStrategy(osr.OAMS_TRADITIONAL_GIS_ORDER)
    to_geo = osr.CoordinateTransformation(native, geo)
    project = osr.CoordinateTransformation(geo, merc)
    cases = json.loads((ROOT / "test/fixtures/iv4c1-routes.json").read_text())
    legs = []
    for test in cases:
        line = ogr.Geometry(ogr.wkbLineString)
        for lat, lon in (test["start"], test["end"]):
            line.AddPoint_2D(*project.TransformPoint(lon, lat)[:2])
        # Unwrap to the western hemisphere for the Alaska test legs.
        if abs(test["start"][1] - test["end"][1]) > 180:
            i = 0 if line.GetX(0) > 0 else 1
            line.SetPoint_2D(i, line.GetX(i) - 2 * math.pi * 6378137, line.GetY(i))
        legs.append((line, []))
    count = 0
    for f in layer:
        if f["CLASS"] not in ("B", "C", "D"):
            continue
        key = str(f.GetFID())
        row = records.pop(key)
        require(row["class"] == f["CLASS"] and row["name"] == f["NAME"].strip()
                and row["exclusion"] == (str(f["EXCLUSION"]) == "1")
                and all(f[k] == v for k, v in row["sourceFields"].items()), key)
        g = f.GetGeometryRef().Clone()
        g.Transform(to_geo)
        rings = row["geometry"]["rings"]
        require(g.GetGeometryCount() == len(rings), key)
        for ring, encoded in zip(g, rings):
            pairs = list(struct.iter_unpack("<dd", base64.b64decode(encoded, validate=True)))
            require(pairs == [p[:2] for p in ring.GetPoints()], f"Boundary changed at {key}")
            count += len(pairs)
        g.Transform(project)
        for line, hits in legs:
            if g.Intersects(line):
                hits.append(key)
    require(not records and count == lock["nationalAirspace"]["vertices"], "Inventory mismatch")
    for case, (_, hits) in zip(cases, legs):
        require(sorted(hits) == sorted(case["ids"]), f"Intersection mismatch {case}")
    print(f"{len(rows)} source records, {count} coordinate pairs, {len(legs)} exhaustive routes verified")


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
