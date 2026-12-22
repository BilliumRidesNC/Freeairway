#!/usr/bin/env python3
"""Inventory the pinned FAA class-airspace release before enabling rendering."""
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile
from osgeo import ogr, osr

CYCLE = "2026-12-24"
SOURCE = f"https://nfdc.faa.gov/webContent/28DaySub/{CYCLE}/class_airspace_shape_files.zip"
# Regional test envelope, not a claim of complete NC coverage.
BOUNDS = (-84.5, 33.5, -75.0, 37.0)

def extract(archive, target):
    with zipfile.ZipFile(archive) as z:
        for member in z.infolist():
            dest = (target / member.filename).resolve()
            if not dest.is_relative_to(target.resolve()):
                raise ValueError("Unsafe archive path")
            if member.is_dir():
                dest.mkdir(parents=True, exist_ok=True)
            else:
                dest.parent.mkdir(parents=True, exist_ok=True)
                with z.open(member) as source, dest.open("wb") as out:
                    shutil.copyfileobj(source, out)

def inspect(archive):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        archive = Path(archive)
        with archive.open("rb") as f:
            digest = hashlib.file_digest(f, "sha256").hexdigest()
        extract(archive, root)
        for i, nested in enumerate(sorted(root.rglob("*.zip"))):
            extract(nested, root / f"nested-{i}")
        layers = []
        for path in sorted(root.rglob("*.shp")):
            ds = ogr.Open(str(path), 0)
            if ds is None:
                raise ValueError(f"Cannot open {path.name}")
            layer = ds.GetLayer(0)
            crs = layer.GetSpatialRef()
            if crs is None:
                raise ValueError(f"No CRS in {path.name}")
            defn = layer.GetLayerDefn()
            fields = [defn.GetFieldDefn(i).GetName() for i in range(defn.GetFieldCount())]
            wgs = osr.SpatialReference()
            wgs.ImportFromEPSG(4326)
            wgs.SetAxisMappingStrategy(osr.OAMS_TRADITIONAL_GIS_ORDER)
            crs = crs.Clone()
            crs.SetAxisMappingStrategy(osr.OAMS_TRADITIONAL_GIS_ORDER)
            tx = osr.CoordinateTransformation(crs, wgs)
            counts, examples, geometry_types = {}, {}, {}
            regional = 0
            for feat in layer:
                geom = feat.GetGeometryRef()
                if geom is None or geom.IsEmpty():
                    raise ValueError(f"Missing geometry in {path.name}, FID {feat.GetFID()}")
                geom = geom.Clone()
                if geom.Transform(tx) != 0:
                    raise ValueError("CRS transformation failed")
                x0, x1, y0, y1 = geom.GetEnvelope()
                west, south, east, north = BOUNDS
                if x1 < west or x0 > east or y1 < south or y0 > north:
                    continue
                regional += 1
                row = feat.items()
                cls = str(row.get("CLASS") or row.get("CLASS_CODE") or row.get("TYPE_CODE") or "UNKNOWN")
                counts[cls] = counts.get(cls, 0) + 1
                kind = geom.GetGeometryName()
                geometry_types[kind] = geometry_types.get(kind, 0) + 1
                if len(examples.setdefault(cls, [])) < 3:
                    examples[cls].append({"fid": feat.GetFID(), "properties": row, "bbox": [x0,y0,x1,y1]})
            layers.append({"file": path.name, "fields": fields, "sourceCrs": crs.ExportToWkt(),
                           "total": layer.GetFeatureCount(), "regional": regional,
                           "classCounts": counts, "geometryTypes": geometry_types, "examples": examples})
        if not layers or not any(x["regional"] for x in layers):
            raise ValueError("No regional airspace shapes found")
        return {"cycle": CYCLE, "source": SOURCE, "sourceSha256": digest, "bounds": BOUNDS, "layers": layers}

if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser()
    parser.add_argument("--archive")
    parser.add_argument("--output", default="airspace-audit.json")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        archive = Path(args.archive) if args.archive else Path(tmp) / "class_airspace.zip"
        if not args.archive:
            subprocess.run(["curl", "--fail", "--location", "--retry", "3", "--max-time", "300",
                            "--output", str(archive), SOURCE], check=True)
        result = inspect(archive)
        Path(args.output).write_text(json.dumps(result, indent=2, allow_nan=False) + "\n")
        for layer in result["layers"]:
            print(layer["file"], layer["total"], layer["regional"], layer["classCounts"], layer["geometryTypes"])
