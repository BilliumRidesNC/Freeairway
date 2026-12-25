#!/usr/bin/env python3
"""Build a limited, pinned FAA Charlotte sectional preview for ground testing.

No chart binaries are committed. Requires curl, GDAL CLI tools and Python 3.
The rectangular NC sample is deliberately limited; it is not a whole chart
or a certified neatline mask. The output uses XYZ Web Mercator tiles.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import zipfile

SOURCE = "https://aeronav.faa.gov/visual/12-24-2026/sectional-files/Charlotte.zip"
EFFECTIVE = "2026-12-24T09:01:00Z"
EXPIRES = "2027-02-18T09:01:00Z"
# west, south, east, north; central NC excerpt, not the entire sectional.
BOUNDS = (-81.2, 35.0, -78.55, 36.2)
ASSET_ROOT = Path("assets/charts")
MAX_BYTES = 100 * 1024 * 1024

def run(*args):
    subprocess.run([str(a) for a in args], check=True)

def info(path):
    return json.loads(subprocess.check_output(["gdalinfo", "-json", str(path)]))

def build(root, archive=None, review_dir=None, regional=False,
          expected_digest="73f54ad52fe7900e4e7443d1f1514e242e9fe02da1aa895a4fd93075c672b6f9"):
    root = Path(root).resolve()
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        zip_path = Path(archive).resolve() if archive else work / "Charlotte.zip"
        if not archive:
            run("curl", "--fail", "--location", "--retry", "3", "--max-time", "300",
                "--output", zip_path, SOURCE)
        with zip_path.open("rb") as source_file:
            digest = hashlib.file_digest(source_file, "sha256").hexdigest()
        if not archive and digest != expected_digest:
            raise ValueError("Charlotte source changed; review before enabling")
        with zipfile.ZipFile(zip_path) as z:
            candidates = [n for n in z.namelist()
                          if n.lower().endswith((".tif", ".tiff")) and "charlotte" in n.lower()]
            if len(candidates) != 1:
                raise ValueError("Expected exactly one Charlotte TIFF")
            src = work / "source.tif"
            with z.open(candidates[0]) as stream, src.open("wb") as dest:
                shutil.copyfileobj(stream, dest)
        metadata = info(src)
        if not metadata.get("coordinateSystem") or not metadata.get("geoTransform"):
            raise ValueError("Source TIFF is not georeferenced")
        bands = metadata["bands"]
        if len(bands) == 1 and bands[0].get("colorInterpretation") == "Palette":
            rgb = work / "rgb.tif"
            run("gdal_translate", "-expand", "rgb", "-co", "COMPRESS=DEFLATE", src, rgb)
        elif [b.get("colorInterpretation") for b in bands[:3]] == ["Red", "Green", "Blue"]:
            rgb = src
        else:
            raise ValueError("Unexpected chart color model")
        warped = work / "mercator.tif"
        run("gdalwarp", "-t_srs", "EPSG:3857", "-te_srs", "EPSG:4326",
            "-te", *BOUNDS, "-tr", "38.2185141426", "38.2185141426",
            "-r", "near", "-dstalpha", "-co", "COMPRESS=DEFLATE", rgb, warped)
        # Fail if any part of our excerpt is outside the source raster.
        alpha = json.loads(subprocess.check_output(["gdalinfo", "-json", "-stats", str(warped)]))["bands"][-1]
        if alpha.get("colorInterpretation") != "Alpha" or alpha.get("minimum") != 255:
            raise ValueError("Preview intersects missing source imagery")
        tiles_dir = work / "tiles"
        run("gdal2tiles.py", "--xyz", "-z", "7-12", "-w", "none",
            "--processes=2", "--exclude", warped, tiles_dir)
        pngs = sorted(p for p in tiles_dir.rglob("*.png") if
                      re.fullmatch(r"(7|8|9|10|11|12)/\d+/\d+\.png",
                                   p.relative_to(tiles_dir).as_posix()))
        if not pngs or sum(p.stat().st_size for p in pngs) > MAX_BYTES:
            raise ValueError("Chart pack missing or exceeds 100 MiB budget")
        if {p.relative_to(tiles_dir).parts[0] for p in pngs} != set(map(str, range(7, 13))):
            raise ValueError("Missing zoom levels")
        asset_dir = root / ASSET_ROOT
        target = asset_dir / "tiles"
        if target.exists():
            shutil.rmtree(target)
        paths = []
        for png in pngs:
            relative = png.relative_to(tiles_dir)
            dest = target / relative
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(png, dest)
            paths.append(dest.relative_to(root).as_posix())
        manifest = {"available": not bool(archive), "source": SOURCE if not archive else "synthetic-test-fixture", "effective": EFFECTIVE,
                    "expires": EXPIRES, "bounds": BOUNDS, "sourceSha256": digest,
                    "tiles": paths}
        (asset_dir / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
        pubspec = root / "pubspec.yaml"
        text = pubspec.read_text().split("# GENERATED CHART TILE DIRECTORIES")[0].rstrip()
        folders = sorted({str(Path(p).parent).replace("\\", "/") for p in paths})
        pubspec.write_text(text + "\n    # GENERATED CHART TILE DIRECTORIES\n" +
                           "".join(f"    - {d}/\n" for d in folders))
        print(f"Built {len(paths)} chart tiles, {sum(p.stat().st_size for p in pngs):,} bytes; source SHA256 {digest}")
        if review_dir:
            from chart_ground_review import review
            review(root, rgb, review_dir)

        if regional and not archive:
            make_extension(root, work, rgb, asset_dir, paths, digest)


def make_extension(root, work, rgb, asset_dir, paths, digest):
    # Reproject the full contiguous strip on the same west/north grid.
    # Include complete replacement tiles wherever the old eastern edge crosses a tile.
    expanded = (*BOUNDS[:2], -76.55, BOUNDS[3])
    warped = work / "extended.tif"
    run("gdalwarp", "-t_srs", "EPSG:3857", "-te_srs", "EPSG:4326",
        "-te", *expanded, "-tr", "38.2185141426", "38.2185141426",
        "-r", "near", "-dstalpha", "-co", "COMPRESS=DEFLATE", rgb, warped)
    # Fail if any part of our excerpt is outside the source raster.
    alpha = json.loads(subprocess.check_output(["gdalinfo", "-json", "-stats", str(warped)]))["bands"][-1]
    if alpha.get("colorInterpretation") != "Alpha" or alpha.get("minimum") != 255:
        raise ValueError("Preview intersects missing source imagery")
    tiles_dir = work / "extended"
    run("gdal2tiles.py", "--xyz", "-z", "7-12", "-w", "none",
        "--processes=2", "--exclude", warped, tiles_dir)
    pngs = sorted(p for p in tiles_dir.rglob("*.png") if
                  re.fullmatch(r"(7|8|9|10|11|12)/\d+/\d+\.png",
                               p.relative_to(tiles_dir).as_posix()))
    if not pngs or sum(p.stat().st_size for p in pngs) > MAX_BYTES:
        raise ValueError("Chart pack missing or exceeds 100 MiB budget")
    if {p.relative_to(tiles_dir).parts[0] for p in pngs} != set(map(str, range(7, 13))):
        raise ValueError("Missing zoom levels")
    entries = {}
    base = set(paths)
    with (root / 'NC-East.fapack').open('wb') as out:
        for png in pngs:
            rel = png.relative_to(tiles_dir).as_posix()
            z, x, _ = rel.split('/')
            if (int(x) + 1) * 360 / 2**int(z) - 180 < BOUNDS[2] - .001:
                if 'assets/charts/tiles/' + rel not in base:
                    raise ValueError("Unexpected gap in base pack")
                continue
            payload = png.read_bytes()
            entries[rel] = [len(payload), hashlib.sha256(payload).hexdigest()]
            out.write(payload)
        size = out.tell()
    if not entries or not size:
        raise ValueError('No extension')
    catalog = json.loads((root / 'assets/data/packs/NC.json').read_text())['waypoints']
    controls = {'KJNX', 'KPGV', 'KISO', 'KRWI', 'KEWN'}
    import math
    count = 0
    for row in catalog:
        lat, lon = row['lat'], row['lon']
        if not (BOUNDS[2] < lon < expanded[2] and expanded[1] < lat < expanded[3]):
            continue
        count += 1
        for z in range(7, 13):
            x = int((lon+180)/360 * 2**z)
            y = int((1-math.asinh(math.tan(math.radians(lat)))/math.pi)/2 * 2**z)
            if f'{z}/{x}/{y}.png' not in entries:
                raise ValueError('Missing extension tile ' + row['id'])
        if row['id'] in controls:
            controls.remove(row['id'])
    # Sample the same tile selection as the phone, including the old crop edge.
    from osgeo import gdal
    points = {w['id']: (w['lat'], w['lon']) for w in catalog}
    route = ['KRDU', 'KJNX', 'KPGV', 'KEWN']
    for z in range(7, 13):
        last = None
        for a, b in zip(route, route[1:]):
            lat0, lon0 = points[a]
            lat1, lon1 = points[b]
            for i in range(301):
                lat = lat0 + (lat1-lat0)*i/300
                lon = lon0 + (lon1-lon0)*i/300
                x = int((lon+180)/360 * 2**z * 256)
                y = int((1-math.asinh(math.tan(math.radians(lat)))/math.pi)/2 * 2**z * 256)
                key = f'{z}/{x//256}/{y//256}.png'
                if key != last:
                    path = (tiles_dir if key in entries else asset_dir/'tiles') / key
                    ds = gdal.Open(str(path))
                    if ds is None or ds.RasterCount not in (3,4):
                        raise ValueError('Missing route imagery: ' + key)
                    alpha = ds.GetRasterBand(4).ReadAsArray() if ds.RasterCount == 4 else None
                    last = key
                if alpha is not None and alpha[y%256, x%256] == 0:
                    raise ValueError('Transparent route sample: ' + key)
    print('Route imagery checks passed for KRDU-KJNX-KPGV-KEWN at zooms 7-12')
    if controls:
        raise ValueError(str(controls))
    (asset_dir / 'nc-east.json').write_text(json.dumps(dict(
        sourceSha256=digest, effective=EFFECTIVE, expires=EXPIRES, bounds=expanded,
        bytes=size, count=count, tiles=entries)))
    print(f'NC-East: {count} additional NC entries, {len(entries)} tiles, {size} bytes')


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", default=".")
    parser.add_argument("--archive", help="Local test archive; output is intentionally disabled in app")
    parser.add_argument("--review-dir", help="Generate real-chart ground review PNGs and JSON")
    parser.add_argument("--regional", action="store_true")
    args = parser.parse_args()
    build(args.root, args.archive, args.review_dir, args.regional)
