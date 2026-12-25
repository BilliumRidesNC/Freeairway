"""Build one reviewed chart window at a time without changing the cycle feed."""
import hashlib
import json
from pathlib import Path
import tempfile

import regional_tiles as rt

ROOT = Path(__file__).resolve().parents[1]
PLAN = ROOT / 'scripts' / 'sectionals.json'


# Reviewed subwindows only. Keep the Jacksonville inset outside all packs.
EXPANDED_CUTS = {
    'Atlanta': (-87.85, 32.06, -81.45, 36.14),
    'Cincinnati': (-84.9, 36.025, -82.95, 38.6),
    'New_Orleans': (-87.85, 30.12, -84.82, 32.09),
    'Jacksonville': (-84.86, 28.12, -80.45, 30.7),
}


def validate(plan):
    names = plan['products']
    if len(names) != 53 or len(set(names)) != len(names):
        raise ValueError('Review FAA product inventory')
    if not set(rt.CUTS) <= {n.replace(' ', '_') for n in names}:
        raise ValueError('Unknown source')
    seams = [p[2] for p in rt.PACKS]
    used = {'core', 'NC-East', *(p[0] for p in rt.PACKS)}
    for item in plan['pilots']:
        source = item['source']
        if source not in rt.HASHES or source not in rt.CUTS:
            raise ValueError('Unpinned or unreviewed chart')
        if item['id'] in used or not item['id'].isascii() or not item['id'].isalpha():
            raise ValueError('Duplicate or invalid pack id')
        used.add(item['id'])
        w, s, e, n = item['bounds']
        left, bottom, right, top = EXPANDED_CUTS.get(source, rt.CUTS[source])
        if source == 'Jacksonville' and w < -83.35 and s < 29.45:
            raise ValueError('Jacksonville inset')
        if not (left <= w < e <= right and bottom <= s < n <= top):
            raise ValueError('Outside reviewed chart face')
        if not any(min(e, b[2]) > max(w, b[0]) and min(n, b[3]) > max(s, b[1])
                   for b in seams):
            raise ValueError('Pack needs a seam with existing coverage')
        seams.append(item['bounds'])


def build(item, tmp, out):
    ident = item['id']
    bounds = item['bounds']
    w, s, e, n = bounds
    source = item['source']
    tif = rt.face(source, bounds, tmp)
    tiles = tmp / 'xyz'
    rt.run('gdal2tiles.py', '-q', '--xyz', '-z', '7-12', '-w', 'none',
           '--processes=2', '--exclude', tif, tiles)
    # Sample the interior, including the overlap with adjacent packs.
    points = {f'{x}-{y}': (w + (e-w)*x/50, s + (n-s)*y/50)
              for x in range(1, 50) for y in range(1, 50)}
    local = {p['id']: (p['lon'], p['lat']) for p in json.loads(
        (ROOT / 'assets/data/packs/GA.json').read_text())['waypoints']
        if rt.inside((p['lon'], p['lat']), bounds)}
    rt.audit(tiles, {**points, **local})
    index = {}
    target = out / (ident + '.fapack')
    with target.open('wb') as f:
        for path in sorted(tiles.glob('*/*/*.png')):
            data = path.read_bytes()
            if not 0 < len(data) <= 1048576:
                raise ValueError('Bad tile size')
            index[path.relative_to(tiles).as_posix()] = [len(data), hashlib.sha256(data).hexdigest()]
            f.write(data)
        size = f.tell()
    if not 0 < size <= 350 * 1024**2:
        raise ValueError('Pack size out of range')
    with target.open('rb') as f:
        for length, digest in index.values():
            if hashlib.sha256(f.read(length)).hexdigest() != digest:
                raise ValueError('Pack verification failed')
        if f.read(1):
            raise ValueError('Trailing data')
    print(ident, len(index), 'tiles', size, 'bytes', len(points), 'grid points per zoom')
    return dict(item, count=len(local), bytes=size, tiles=index, importOnly=True)


def main():
    plan = json.loads(PLAN.read_text())
    validate(plan)
    path = ROOT / 'assets/charts/regions.json'
    doc = json.loads(path.read_text())
    if (doc['effective'], doc['expires']) != (rt.EFFECTIVE, rt.EXPIRES):
        raise ValueError('Different chart editions')
    for item in plan['pilots']:
        source = item['source']
        if doc['sources'][source] != rt.HASHES[source]:
            raise ValueError('Chart source mismatch')
        if any(p['id'] == item['id'] for p in doc['regions']):
            raise ValueError('Already included')
        with tempfile.TemporaryDirectory() as tmp:
            doc['regions'].append(build(item, Path(tmp), ROOT))
    # Only the validation APK gets this extra index. No release files change.
    path.write_text(json.dumps(doc, separators=(',', ':')))


if __name__ == '__main__':
    main()
