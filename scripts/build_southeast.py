"""Generate the expanded catalog on top of an unchanged, verified legacy edition."""
import hashlib
import json
import sys
import tempfile
from pathlib import Path

import build_cycle as cycles
import build_pilot as pilot
import regional_tiles as rt


def digest(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def build(tag, target):
    doc = json.loads(Path('legacy.json').read_bytes())
    start = cycles.dt.datetime.fromisoformat(doc['effective'])
    if (cycles.edition(start) != start or start < cycles.ANCHOR or
            doc['expires'] != cycles.stamp(start + cycles.STEP) or
            tag != start.strftime('se218-%Y%m%d') or
            start != cycles.edition(cycles.dt.datetime.now(cycles.UTC))):
        raise ValueError('Wrong cycle')
    baseline = start == cycles.ANCHOR
    if not baseline and doc['tag'] != start.strftime('vfr-%Y%m%d'):
        raise ValueError('Unexpected base release')
    if set(doc['sources']) != set(rt.HASHES) or (baseline and doc['sources'] != rt.HASHES):
        raise ValueError('Unexpected FAA source list')
    rt.HASHES = doc['sources']
    rt.SOURCE = rt.SOURCE.replace('12-24-2026', start.strftime('%m-%d-%Y'))
    plan = json.loads(pilot.PLAN.read_text())
    pilot.validate(plan)
    existing = {p['id'] for p in doc['regions']}
    for item in plan['pilots']:
        if item['id'] in existing:
            raise ValueError('Duplicate region')
        with tempfile.TemporaryDirectory() as tmp:
            region = pilot.build(item, Path(tmp), target)
        region.pop('importOnly', None)
        region['release'] = tag
        doc['regions'].append(region)
    doc['southeast'] = tag
    catalog = target / 'catalog.json'
    raw = json.dumps(doc, separators=(',', ':')).encode()
    if len(raw) > 8388608:
        raise ValueError('Index exceeds client limit')
    catalog.write_bytes(raw)
    (target / 'catalog.sha256').write_text(digest(catalog))
    checks = [f'{digest(p)}  {p.name}\n' for p in sorted(target.iterdir()) if p.is_file()]
    (target / 'SHA256SUMS').write_text(''.join(checks))
    print('Verified', tag, digest(catalog), len(raw), 'bytes')


if __name__ == '__main__':
    build(sys.argv[1], Path('feed'))
