"""Fail the Android build on missing, altered or internally inconsistent assets."""
from datetime import datetime, timedelta, timezone
import base64
from collections import Counter
import gzip
import hashlib
import json
import re
from pathlib import Path
import sys
import zipfile


def require(ok, what):
    if not ok:
        raise ValueError(what)


def check_dates(cycle, air, chart, now):
    start = datetime.strptime(cycle, '%Y-%m-%d').replace(tzinfo=timezone.utc)
    require(start.strftime('%Y-%m-%d') == cycle, 'Malformed cycle')
    # Date-only NASR metadata cannot resolve the exact transition hour.
    require(now >= start + timedelta(days=1), 'Waypoint cycle future or transitioning')
    end = start + timedelta(days=28)
    require(now < end, 'Waypoint cycle expired')
    for label, item in [('Airspace', air), ('Sectional', chart)]:
        a, b = (datetime.fromisoformat(item[k]) for k in ('effective', 'expires'))
        require(a.tzinfo and b.tzinfo and a <= now < b, label + ' outside validity')
        end = min(end, b)
    return end.isoformat()


def check_airspace(air):
    lock = json.loads((Path(__file__).resolve().parents[1] /
                      'docs/phase211-regional-lock.json').read_text())
    extended = json.loads((Path(__file__).resolve().parents[1] /
                           'docs/iv4c2-lock.json').read_text())
    expected = dict(classCounts=extended['counts'], exclusions=extended['exclusions'],
                    bcdVertices=lock['nationalAirspace']['vertices'],
                    sources={k:v['sha256'] for k,v in extended['sources'].items()})
    require(air.get('available') is True and air.get('schema') == 3 and
            air.get('bounds') == [-180, -85, 180, 85] and
            air.get('sourceSha256') == lock['sha256']['airspace'] and
            air.get('effective') == lock['cycle'] + 'T09:01:00Z' and
            air.get('expires') == '2027-01-21T09:01:00Z' and
            all(air.get(k) == v for k, v in expected.items()), 'Wrong national airspace edition')
    rows = air['features']
    require(Counter(r['class'] for r in rows) == expected['classCounts'] and
            len({r['id'] for r in rows if r['id']}) == len(rows) and
            sum(r['exclusion'] is True for r in rows) == expected['exclusions'],
            'Airspace incomplete')
    sua = [r for r in rows if r['class'] in ('MOA','R','W','P','ALERT','NSA')]
    require(len({r['name'] for r in sua}) == 1240 and
            sum(r['exclusion'] is True for r in sua) == 233 and
            all(r.get('definition') and r.get('hours') for r in sua), 'Special-use coverage incomplete')
    require(Counter(r['sourceFields']['LOCAL_TYPE'] for r in rows if r['id'].startswith('E-')
                    and not r['id'].startswith('E-HIGH-')) ==
            {'CLASS_E2':511, 'CLASS_E3':69, 'CLASS_E4':272, 'CLASS_E5':3342,
             'CLASS_E6':66, 'CLASS_E7':78}, 'Class E coverage incomplete')
    references = [r for r in rows if r['class']=='AWY']
    chart_ids = [oid for r in references for oid in r.get('chartIds',[])]
    border = [(r['id'],seq,flag) for r in references for seq,flag in r.get('borderReview',[])]
    require(all(r.get('chartIds') for r in references) and
            len(chart_ids)==len(set(chart_ids))==3450 and 5139 not in chart_ids and
            len({(key,seq) for key,seq,_ in border})==66 and
            Counter(flag for _,_,flag in border)==
            {'named fix in chart':54,'two border labels':10,'check endpoint':2},
            'Incomplete or invalid airway chart sources')
    for name in ('Control 1487H','Woody Island High'):
        require({(r['id'],r['class']) for r in rows if r['id'] in ('A-'+name,'REF-'+name)}==
                {('A-'+name,'A'),('REF-'+name,'RULE')},'Missing Alaska boundary or caution')
    vertices = 0
    for row in rows:
        geom = row['geometry']
        require(geom['type'] == 'Polygon64' and
                len(geom['rings']) > 0 and
                len(geom['overview']) in (0, len(geom['rings'])) and
                all(n > 0 for n in geom.get('parts', [1])) and
                sum(geom.get('parts', [len(geom['rings'])])) == len(geom['rings']), 'Missing airspace rings')
        for key in ('rings', 'overview'):
            for encoded in geom[key]:
                raw = base64.b64decode(encoded, validate=True)
                require(len(raw) >= 64 and len(raw) % 16 == 0 and raw[:16] == raw[-16:],
                        'Truncated or open airspace ring')
                if key == 'rings' and row['class'] in ('B','C','D'):
                    vertices += len(raw) // 16
    require(vertices == expected['bcdVertices'], 'Wrong airspace vertex count')


def verify(apk, root=None):
    prefix = 'assets/flutter_assets/assets/'
    names = apk.namelist()
    require(len(names) == len(set(names)), 'Duplicate APK paths')
    files = set(names)

    def read(path):
        name = prefix + path
        require(name in files, 'Missing ' + path)
        data = apk.read(name)
        if root is not None:
            require(data == (root / path).read_bytes(), 'Packaging mismatch ' + path)
        return data

    def doc(path):
        return json.loads(read(path))

    chart = doc('charts/manifest.json')
    require(chart.get('available') is True, 'Core chart unavailable')
    tiles = chart['tiles']
    require(len(tiles) == len(set(tiles)) and
            {t.split('/')[3] for t in tiles} == set('7 8 9 10 11 12'.split()), 'Core zooms')
    for tile in tiles:
        require(tile.startswith('assets/charts/tiles/') and '..' not in tile and
                read(tile[7:]).startswith(b'\x89PNG\r\n\x1a\n'), 'Invalid tile ' + tile)
    east = doc('charts/nc-east.json')
    regions = doc('charts/regions.json')
    for index in (east, regions):
        for key in ('effective', 'expires'):
            require(chart[key] == index[key], 'Chart cycle mismatch')
    require(east['tiles'] and len({r['id'] for r in regions['regions'] if r['tiles']}) == 14,
            'Regional indexes incomplete')
    air = json.loads(gzip.decompress(read('data/airspace_preview.json.gz')))
    check_airspace(air)
    catalog = doc('data/manifest.json')
    require(len(catalog['packs']) == len({p['state'] for p in catalog['packs']}) == 51,
            'Expected all 51 packs')
    ids = {}
    stations = {}
    for p in catalog['packs']:
        pack = doc('data/' + p['file'])
        require(pack['cycle'] == catalog['cycle'] and pack['state'] == p['state']
                and len(pack['waypoints']) == p['count'] == pack['count'] > 0, p['file'])
        for row in pack['waypoints']:
            require(row['id'] not in ids, 'Duplicate waypoint')
            ids[row['id']] = p['state']
            station = row.get('wxStationId') or row['id']
            if not row['isVor'] and re.fullmatch(r'[A-Z]{4}', station):
                stations.setdefault(station, [row['lat'], row['lon']])
    require(stations == catalog.get('weatherStations') and {'KBDN','KRDM'} <= stations.keys(),
            'Weather index mismatch')
    require(ids == catalog['stateById'], 'Waypoint index mismatch')
    registry = doc('data/aircraft_registry_manifest.json')
    require(len(registry['shards']) == 9, 'Registry incomplete')
    for name, shard in registry['shards'].items():
        require(hashlib.sha256(read('data/' + name)).hexdigest() == shard['sha256'], name)
    cutoff = check_dates(catalog['cycle'], air, chart, datetime.now(timezone.utc))
    return dict(firstCutoff=cutoff, weatherStations=len(stations), waypoints=len(ids), cycle=catalog['cycle'], chartTiles=len(tiles),
                chartExpires=chart['expires'], airspaceFeatures=len(air['features']),
                airspaceExpires=air['expires'], registryDate=registry['sourceDate'])


if __name__ == '__main__':
    path = Path(sys.argv[1])
    with zipfile.ZipFile(path) as apk:
        report = verify(apk, Path('assets') if '--compare' in sys.argv else None)
    with path.open('rb') as stream:
        report['sha256'] = hashlib.file_digest(stream, 'sha256').hexdigest()
    print(json.dumps(report, indent=2))
