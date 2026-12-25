"""Produce coordinate-control review images from real FAA chart assets.

Requires GDAL Python bindings and numpy (Ubuntu gdal-bin).
This checks indexing and catalog agreement; visual review of the original
and tiled images remains necessary. It does not certify chart accuracy.
"""
import json
import math
from pathlib import Path
import numpy as np
from osgeo import gdal

CONTROLS = [["KHBI",35.654525,-79.8947372],["KJQF",35.3877703,-80.7091325],["KSCR",35.7042744,-79.5042978],["KVUJ",35.4166939,-80.1507911],["KEXX",35.7811414,-80.3037733],["KRUQ",35.6458833,-80.5202917],
            ["KGSO",36.10133,-79.94112],["KINT",36.13371,-80.22199],
            ["KRDU",35.87764,-78.78747],["KCLT",35.21319,-80.95138]]
# Four additional near-edge controls for raster coverage; not airport fixes.
EDGE = [("west", 35.5, -81.14), ("east", 35.5, -78.61),
        ("north", 36.15, -80.0), ("south", 35.06, -80.0)]

def xyz(lat, lon, z=12):
    n = 256 * 2**z
    return ((lon + 180) / 360 * n,
            (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * n)

def mark_and_save(rgb, path):
    rgb = rgb[:3].copy()
    _, height, width = rgb.shape
    cy, cx = height // 2, width // 2
    # Leave the exact center untouched so chart symbols remain visible.
    for dy, dx in ([ (0, i) for i in range(-20, 21) if abs(i) >= 7] +
                   [ (i, 0) for i in range(-20, 21) if abs(i) >= 7]):
        rgb[:, cy + dy, cx + dx] = [255, 35, 35]
    ds = gdal.GetDriverByName("MEM").Create("", width, height, 3, gdal.GDT_Byte)
    for i in range(3):
        ds.GetRasterBand(i+1).WriteArray(rgb[i])
    result = gdal.GetDriverByName("PNG").CreateCopy(str(path), ds)
    if result is None:
        raise ValueError("Could not write review PNG")
    result = None

def tile_crop(root, lat, lon):
    x, y = xyz(lat, lon)
    px, py = math.floor(x), math.floor(y)
    # Extract 128x128 without assuming the coordinate is in a single tile.
    left, top = px - 64, py - 64
    out = np.zeros((3, 128, 128), dtype=np.uint8)
    for tx in range(left // 256, (left + 127)//256 + 1):
        for ty in range(top // 256, (top + 127)//256 + 1):
            path = root / f"assets/charts/tiles/12/{tx}/{ty}.png"
            if not path.exists():
                raise ValueError(f"Missing control tile: {path}")
            ds = gdal.Open(str(path))
            a = ds.ReadAsArray()
            if a.ndim != 3 or a.shape[0] not in (3, 4):
                raise ValueError("Unexpected tile color model")
            sx, sy = max(left, tx*256), max(top, ty*256)
            ex, ey = min(left+128, (tx+1)*256), min(top+128, (ty+1)*256)
            cut = a[:, sy-ty*256:ey-ty*256, sx-tx*256:ex-tx*256]
            if a.shape[0] == 4 and np.any(cut[3] != 255):
                raise ValueError("Transparent imagery in control crop")
            out[:, sy-top:ey-top, sx-left:ex-left] = cut[:3]
    return out, [px//256, py//256, px%256, py%256]

def review(root, source, out_dir):
    root, out_dir = Path(root), Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    manifest = json.loads((root/"assets/charts/manifest.json").read_text())
    if manifest.get("available") is not True:
        raise ValueError("Real FAA chart pack required for review")
    data = json.loads((root/"assets/data/packs/NC.json").read_text())
    # Four additional controls use the locked December airport catalog.
    if data.get("cycle") != "2026-12-24":
        raise ValueError("Reference cycle changed; refresh control coordinates")
    airports = {w["id"]: w for w in data["waypoints"]}
    missing = {ident for ident, _, _ in CONTROLS} - airports.keys()
    if missing:
        raise ValueError(f"Missing airport controls: {sorted(missing)}")
    src = gdal.Open(str(source))
    transformer = gdal.Transformer(src, None, ["DST_SRS=EPSG:4326"])
    records = []
    for ident, lat, lon in CONTROLS + EDGE:
        record = {"id": ident, "latitude": lat, "longitude": lon}
        if ident in airports:
            w = airports[ident]
            meters = math.hypot((w["lat"]-lat)*111320,
                        (w["lon"]-lon)*111320*math.cos(math.radians(lat)))
            if meters > 2:
                raise ValueError(f"{ident} catalog difference {meters:.2f} m")
            record.update({"catalogDifferenceMeters": round(meters, 3),
                           "reference": "FAA December catalog" if ident in {"KGSO","KINT","KRDU","KCLT"} else f"https://www.airnav.com/airport/{ident}"})
        else:
            record["purpose"] = "near-edge coverage control"
        crop, tile = tile_crop(root, lat, lon)
        mark_and_save(crop, out_dir/f"{ident}-tiled.png")
        ok, (sx, sy, _) = transformer.TransformPoint(True, lon, lat)
        ix, iy = math.floor(sx), math.floor(sy)
        if not ok or ix < 64 or iy < 64 or ix+64 > src.RasterXSize or iy+64 > src.RasterYSize:
            raise ValueError(f"Control outside source imagery: {ident}")
        mark_and_save(src.ReadAsArray(ix-64, iy-64, 128, 128),
                      out_dir/f"{ident}-source.png")
        record.update({"xyz12": tile, "sourcePixel": [sx,sy]})
        records.append(record)
    (out_dir/"review.json").write_text(json.dumps({
        "status": "coordinate and coverage checks passed; manual visual comparison pending",
        "sourceSha256": manifest["sourceSha256"],
        "airportReferenceCycle": data["cycle"],
        "controls": records}, indent=2)+"\n")
    print(f"Chart review: {len(CONTROLS)} catalog controls and {len(EDGE)} edge controls passed")
