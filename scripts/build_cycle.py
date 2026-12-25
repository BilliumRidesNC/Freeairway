"""Produce a complete VFR edition from dated FAA archives, or fail closed."""
import datetime as dt
import hashlib
import json
from pathlib import Path
import os
import subprocess
import sys
import tempfile

UTC = dt.timezone.utc
ANCHOR = dt.datetime(2026, 12, 24, 9, 1, tzinfo=UTC)
STEP = dt.timedelta(days=56)

def edition(now):
    return ANCHOR + ((now-ANCHOR)//STEP)*STEP

def stamp(d):
    return d.strftime('%Y-%m-%dT%H:%M:%SZ')

def build(start):
    import build_charlotte_chart as base
    import regional_tiles as regional
    tag = start.strftime('vfr-%Y%m%d')
    if tag != os.environ['CHART_TAG']:
        raise ValueError('Cycle changed during build')
    base.EFFECTIVE = regional.EFFECTIVE = stamp(start)
    base.EXPIRES = regional.EXPIRES = stamp(start+STEP)
    base.SOURCE = regional.SOURCE = base.SOURCE.replace('12-24-2026', start.strftime('%m-%d-%Y'))
    hashes = {}
    with tempfile.TemporaryDirectory() as tmp:
        for name, old in regional.HASHES.items():
            archive = Path(tmp)/(name+'.zip')
            url = base.SOURCE.replace('Charlotte',name)
            subprocess.run(['curl','--proto','=https','--proto-redir','=https','-fsSL','--retry','3',
                            '--max-time','300',url,'-o',str(archive)], check=True)
            with archive.open('rb') as f:
                digest = hashlib.file_digest(f,'sha256').hexdigest()
            if (digest == old) != (start == ANCHOR):
                raise ValueError('Unchanged or unexpected baseline: '+name)
            hashes[name] = digest
        if len(set(hashes.values())) != 6:
            raise ValueError('Duplicate FAA archives')
        regional.HASHES = hashes
        base.build('.', review_dir='chart-ground-review', regional=True,
                   expected_digest=hashes['Charlotte'])
        # Capture the core before the extension audit overlays its boundary tiles.
        core = json.loads(Path('assets/charts/manifest.json').read_text())
        entries = {}
        with open('core.fapack','wb') as output:
            for path in core['tiles']:
                data = Path(path).read_bytes()
                entries[path.removeprefix('assets/charts/tiles/')] = [len(data), hashlib.sha256(data).hexdigest()]
                output.write(data)
            size = output.tell()
        regional.build(Path(tmp))
    doc = json.loads(Path('regions.json').read_text())
    east = json.loads(Path('nc-east.json').read_text())
    doc['tag'] = tag
    doc['core'] = dict(id='core',bytes=size,tiles=entries,bounds=base.BOUNDS)
    east.update(id='NC-East',name='NC East',bounds=[-78.55,35,-76.55,36.2])
    doc['regions'].insert(0,east)
    for item in [doc['core'],*doc['regions']]:
        with open(item['id']+'.fapack','rb') as f:
            for length,digest in item['tiles'].values():
                if hashlib.sha256(f.read(length)).hexdigest()!=digest:
                    raise ValueError(item['id'])
            if f.tell()!=item['bytes'] or f.read(1):
                raise ValueError('Size mismatch')
    raw=json.dumps(doc,separators=(',',':')).encode()
    Path('catalog.json').write_bytes(raw)
    Path('catalog.sha256').write_text(hashlib.sha256(raw).hexdigest())
    print('Verified complete edition', tag, len(raw), 'index bytes')

if __name__=='__main__':
    now=dt.datetime.now(UTC)
    if sys.argv[1]=='tag':
        print(edition(now).strftime('vfr-%Y%m%d'))
    else:
        build(edition(now))
