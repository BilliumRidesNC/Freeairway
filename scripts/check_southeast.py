"""Verify public direct downloads against the pinned catalog before packaging."""
from pathlib import Path
import hashlib
import json
import subprocess
import sys

path = Path('assets/charts/regions.json')
doc = json.loads(path.read_bytes())
prefix = sys.argv[1]
if not prefix.endswith('/' + doc['southeast']):
    raise ValueError('Wrong release')
plan = json.loads(Path('scripts/sectionals.json').read_text())
entries = {e['id']: e for e in doc['regions'] if 'release' in e}
if set(entries) != {p['id'] for p in plan['pilots']}:
    raise ValueError('Incomplete index')
for p in plan['pilots']:
    item = entries[p['id']]
    if item['release'] != doc['southeast'] or any(item[k] != p[k] for k in p):
        raise ValueError('Region metadata mismatch')
    target = Path(p['id'] + '.fapack')
    subprocess.run(['curl','--retry','3','--max-time','300','-fsSL',
                    prefix + '/' + target.name, '-o', str(target)], check=True)
    with target.open('rb') as f:
        for length, expected in item['tiles'].values():
            data = f.read(length)
            if len(data) != length or hashlib.sha256(data).hexdigest() != expected:
                raise ValueError('Bad tile')
        if f.tell() != item['bytes'] or f.read(1):
            raise ValueError('Bad size')
    print('Verified public pack', target, item['bytes'])
    if p['id'] != 'tennessee':
        target.unlink()
