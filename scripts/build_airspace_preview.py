#!/usr/bin/env python3
"""Generate an offline B/C/D preview from audited FAA NAD83 shapes."""
import argparse
import hashlib
import gzip
import json
from pathlib import Path
import subprocess
import tempfile
from collections import Counter
from osgeo import ogr, osr
from audit_airspace import BOUNDS, SOURCE, extract

SHA256 = "f1853fe928bb25df346d170d2fdcc1422aaacc58ba9e741e25285e12f349e61c"
EFFECTIVE = "2026-12-24T09:01:00Z"
EXPIRES = "2027-01-21T09:01:00Z"
EXPECTED = {"B": 20, "C": 29, "D": 30}
REQUIRED = {"IDENT", "NAME", "CLASS", "TYPE_CODE", "SECTOR", "EXCLUSION",
            "UPPER_DESC", "UPPER_VAL", "UPPER_UOM", "UPPER_CODE",
            "LOWER_DESC", "LOWER_VAL", "LOWER_UOM", "LOWER_CODE",
            "WKHR_CODE", "WKHR_RMK"}

def clean(value):
    return "" if value is None else str(value).strip()

def limit(row, side):
    val, unit, code, desc = (clean(row.get(f"{side}_{x}")) for x in ("VAL", "UOM", "CODE", "DESC"))
    if code == "UNLTD":
        label = "Unlimited"
    elif code == "BYNOTAM":
        label = "By NOTAM"
    elif val == "0" and code == "SFC":
        label = "SFC"
    elif val and float(val) >= 0 and unit in {"FT", "FL"} and code in {"MSL", "SFC", "STD"}:
        label = f"{val} {unit} {code}"
    else:
        label = "Unresolved FAA limit (verify official source)"
    description = {"TI": "inclusive", "TNI": "exclusive", "AA": "and above",
                   "ANI": "above, not including"}.get(desc, desc)
    return label + (f" • {description}" if description else "")

def build(archive, output, *, pinned=True, bounds=BOUNDS, expected=EXPECTED):
    with archive.open("rb") as stream:
        sha = hashlib.file_digest(stream, "sha256").hexdigest()
    if pinned and sha != SHA256:
        raise ValueError(f"FAA source changed: {sha}; re-audit before building")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        extract(archive, root)
        for i, nested in enumerate(sorted(root.rglob("*.zip"))):
            extract(nested, root / f"nested-{i}")
        paths = list(root.rglob("Class_Airspace.shp"))
        if len(paths) != 1:
            raise ValueError("Expected one audited Class_Airspace.shp")
        ds = ogr.Open(str(paths[0]), 0)
        layer = ds.GetLayer(0)
        schema = layer.GetLayerDefn()
        fields = {schema.GetFieldDefn(i).GetName() for i in range(schema.GetFieldCount())}
        if not REQUIRED.issubset(fields):
            raise ValueError(f"Missing fields: {REQUIRED - fields}")
        crs = layer.GetSpatialRef()
        if crs is None:
            raise ValueError("Missing source CRS")
        crs = crs.Clone()
        crs.SetAxisMappingStrategy(osr.OAMS_TRADITIONAL_GIS_ORDER)
        wgs = osr.SpatialReference()
        wgs.ImportFromEPSG(4326)
        wgs.SetAxisMappingStrategy(osr.OAMS_TRADITIONAL_GIS_ORDER)
        tx = osr.CoordinateTransformation(crs, wgs)
        features = []
        counts = Counter()
        west, south, east, north = bounds
        for feat in layer:
            row = feat.items()
            cls = clean(row["CLASS"])
            if cls not in EXPECTED:
                continue
            geom = feat.GetGeometryRef()
            if geom is None or geom.IsEmpty():
                raise ValueError("Empty class geometry")
            geom = geom.Clone()
            if geom.Transform(tx) != 0:
                raise ValueError("Transformation failed")
            x0, x1, y0, y1 = geom.GetEnvelope()
            if x1 < west or x0 > east or y1 < south or y0 > north:
                continue
            if geom.GetGeometryName() not in {"POLYGON", "MULTIPOLYGON"} or not geom.IsValid():
                raise ValueError(f"Invalid geometry for {feat.GetFID()}")
            exclusion = clean(row["EXCLUSION"])
            if exclusion not in {"0", "1"}:
                raise ValueError(f"Unknown exclusion flag for {feat.GetFID()}")
            if clean(row["TYPE_CODE"]) != "CLASS":
                raise ValueError(f"Unexpected airspace type for {feat.GetFID()}")
            name = clean(row["NAME"])
            if not name:
                raise ValueError("Missing name")
            lower, upper = limit(row, "LOWER"), limit(row, "UPPER")
            hours = " • ".join(filter(None, [clean(row["WKHR_CODE"]), clean(row["WKHR_RMK"])]))
            remarks = " • ".join(filter(None, [clean(row["IDENT"]), clean(row["SECTOR"]),
                       "FAA exclusion record" if exclusion == "1" else ""]))
            features.append({"id": f"{feat.GetFID()}", "class": cls, "name": name,
                             "lower": lower, "upper": upper, "hours": hours or "Not specified",
                             "remarks": remarks, "exclusion": exclusion == "1",
                             "geometry": json.loads(geom.ExportToJson()),
                             "sourceFields": {k: row[k] for k in sorted(REQUIRED)}})
            counts[cls] += 1
        if not features or (pinned and dict(counts) != expected):
            raise ValueError(f"Unexpected regional class counts: {counts}")
        data = {"schema": 1, "available": pinned, "source": SOURCE, "sourceSha256": sha,
                "effective": EFFECTIVE, "expires": EXPIRES, "bounds": bounds,
                "classCounts": dict(counts), "features": features}
        encoded = json.dumps(data, separators=(",", ":"), allow_nan=False)
        raw = (encoded + "\n").encode()
        compressed = gzip.compress(raw, compresslevel=9, mtime=0)
        if len(raw) > 64 * 1024 * 1024 or len(compressed) > 12 * 1024 * 1024:
            raise ValueError(f"Preview exceeds budget: {len(raw)} raw, {len(compressed)} compressed")
        output.parent.mkdir(parents=True, exist_ok=True)
        if output.suffix == ".gz":
            output.write_bytes(compressed)
        else:
            output.write_bytes(raw)
        def vertex_count(value):
            if value and isinstance(value[0], (int, float)):
                return 1
            return sum(vertex_count(x) for x in value)
        vertices = sum(vertex_count(f["geometry"]["coordinates"]) for f in features)
        print(f"Class counts: {dict(counts)}; exclusions: {sum(f['exclusion'] for f in features)}; vertices: {vertices:,}; bytes: {len(raw):,} raw, {len(compressed):,} compressed")

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--archive", type=Path, help="Synthetic test only; disabled asset")
    parser.add_argument("--output", type=Path, default=Path("assets/data/airspace_preview.json.gz"))
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as temp:
        archive = args.archive or Path(temp) / "airspace.zip"
        if not args.archive:
            subprocess.run(["curl", "--fail", "--location", "--retry", "3", "--max-time", "300",
                            "--output", str(archive), SOURCE], check=True)
        build(archive, args.output, pinned=args.archive is None)
