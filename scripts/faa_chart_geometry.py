"""FAA AIS Enroute features for the pinned 24 Dec 2026 chart edition."""
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from osgeo import ogr


def check(condition, message):
    if not condition:
        raise ValueError(message)


def download_chart(spec, destination):
    """Hash the ordered GeoJSON features, independent of transport/page headers."""
    url, count = spec['url'], spec['records']
    size = 1000 if '{offset}' in url else count
    with TemporaryDirectory() as temp:
        def page(offset):
            path = Path(temp) / str(offset)
            subprocess.run(['curl', '-fsSL', '--retry', '3', '--max-time', '180',
                            '-o', str(path), url.format(offset=offset)], check=True)
            return offset, path
        with ThreadPoolExecutor(4) as pool, destination.open('wb') as out:
            seen = set()
            for offset, path in pool.map(page, range(0, count, size)):
                data = json.loads(path.read_bytes())
                features = data['features']
                check(len(features) == min(size, count-offset), 'Truncated FAA page')
                for f in features:
                    check(f['id'] == f['properties']['OBJECTID'] and f['id'] not in seen,
                          'Invalid or duplicate FAA chart identifier')
                    seen.add(f['id'])
                    out.write(json.dumps(f, sort_keys=True, separators=(',', ':'),
                                         allow_nan=False).encode() + b'\n')


def read_features(path):
    with path.open() as src:
        for line in src:
            f = json.loads(line)
            yield f['properties'], f['geometry']


def geom(obj):
    g = ogr.CreateGeometryFromJson(json.dumps(obj))
    check(g is not None and not g.IsEmpty(), 'Missing chart geometry')
    return g


# AIXM components matched to FAA AIS OBJECTIDs. Never assign a combined chart
# outline to an individual subarea, shelf or conditional exclusion.
SUA_MATCH = {
    'A381-0':1079, 'A381-1':1079, 'A381-2':1079, 'A381-3':1079,
    'A440-0':8, 'A562A-0':1081, 'A632D-0':16, 'MBUFFALO-1':800,
    'MBUFFALO-6':801, 'MDELTA3-0':96, 'MDELTA4-0':97, 'NHONOLULU-0':6,
    'MLAUGHLN2-0':1296, 'MMAXWELL1-0':181, 'MPECOSS-0':212, 'NPINEBLUFF-0':9,
    'R2906-0':406, 'R2907B-0':1257, 'R3005D-0':435, 'R4804B-0':502,
    'R4813A-0':511, 'R4813B-0':512, 'R5701-1':585, 'R6312-0':1065,
    'R6312-1':1067, 'R6312-2':1066, 'MRANDOLP2A-0':234,
    'MRANDOLP2B-0':235, 'MTOMBSTONA-0':269,
}


def chart_index(paths):
    wanted = set(SUA_MATCH.values()) | {230, 233}
    return {(layer, p['OBJECTID']): (p, geom(obj))
            for layer in ('Boundary_Airspace', 'Special_Use_Airspace')
            for p, obj in read_features(paths[layer]) if p['OBJECTID'] in wanted}


def reviewed_component(index, key, kind, name, original):
    oid = SUA_MATCH[key]
    layer = 'Boundary_Airspace' if kind == 'NSA' else 'Special_Use_Airspace'
    p, candidate = index[layer, oid]
    check(p['TYPE_CODE'] == ('A' if kind == 'ALERT' else kind) and
          name.replace(' NSA,', ',').startswith(p['NAME'].strip()) and
          candidate.IsValid(), 'Mismatched chart identity '+key)
    overlap = original.Intersection(candidate).GetArea()
    check(overlap >= .98 * original.GetArea(), 'Check lateral match '+key)
    if oid in (1079, 1081):
        # Both chart outlines include airspace conditionally excluded in AIXM.
        check(original.IsValid() and original.Within(candidate.Buffer(.001)),
              'AIXM detail outside chart envelope '+key)
        return original, 'AIXM component within FAA chart envelope • Verify surface exclusions'
    check(overlap >= .98 * candidate.GetArea(), 'Chart is not one component '+key)
    # R-6312 highway strip is excluded from the SFC footprint but included
    # above 1000 AGL. Use only the horizontal footprint of the chart exclusion.
    check((str(p['EXCLUSION']) == '1') == (key == 'R6312-1'), 'Check chart exclusion '+key)
    return candidate, 'FAA chart outline • AIXM altitude and conditions'


def alaska_high(index, name, inverse):
    oid = {'Control 1487H':230, 'Woody Island High':233}[name]
    p, g = index['Boundary_Airspace', oid]
    check(p['NAME'] == name.upper() and p['LOCAL_TYPE'] == 'CLASS_A_OFFSHORE'
          and p['CLASS'] == 'A' and p['LOWER_VAL'] == 18000 and p['LOWER_CODE'] == 'MSL'
          and p['UPPER_VAL'] == 450 and p['UPPER_CODE'] == 'STD' and p['UPPER_DESC'] == 'TI'
          and g.IsValid(), 'Wrong Alaska chart feature')
    # Do not move either endpoint to force the two chart arcs to meet.
    points = g.GetGeometryRef(0).GetPoints()
    near = [pt for pt in points if -147.26 < pt[0] < -147.16 and 59.07 < pt[1] < 59.13]
    check(len(near) >= 10 and all(abs((x*x+y*y)**.5 / 1852 - 149.5) < .02
          for x,y,_ in inverse.TransformPoints(near)), 'Check Anchorage arc against TED')
    return g


# Reviewed geometric crosswalk for missing relationship keys. These outlines
# are screening references, never asserted to be legal airway limits.
UNLINKED = {1523:'T369', 3437:'T797', 3116:'V102', 4370:'V2', 2932:'V231'}


def route_shapes(paths, routes):
    links = {}
    for r, _ in read_features(paths['ATS_Route']):
        if r['LEVEL_'] != 'L':
            continue
        for cls, field in [(1,'RTPORT_ID'), (2,'ENRINFO_ID')]:
            key = (cls, r[field])
            if key[1]:
                check(links.setdefault(key, r['IDENT']) == r['IDENT'], 'Ambiguous ATS link')
    groups = defaultdict(list)
    for r, obj in read_features(paths['Route_Airspace']):
        oid = r['OBJECTID']
        ident = links.get((r['REF_CLASS'],r['REF_ID']))
        if oid in UNLINKED:
            check(ident is None, 'Recheck chart crosswalk')
            ident = UNLINKED[oid]
        if not ident:
            continue
        g = geom(obj)
        west, east, south, north = g.GetEnvelope()
        region = 'H' if west < -150 and south < 31 else (
            'A' if west < -131 or west > 160 or south > 50 else 'C')
        if (ident, region) not in routes:
            continue
        check(r['CLASS']=='E' and r['LOCAL_TYPE'] in ('CORRIDOR','FLARE'),
              'Unexpected airway feature')
        if oid == 5139:
            check(ident=='V9' and r['LOCAL_TYPE']=='FLARE' and south < -55,
                  'Recheck V9 flare')
            continue  # Erroneous vertex in the southern hemisphere, never draw.
        check(south > 15 and north < 83, 'Unexpected route extent')
        if not g.IsValid():
            fixed = g.MakeValid()
            check(abs(fixed.GetArea()-g.GetArea()) < 1e-8, 'Airway topology changed '+str(oid))
            g = fixed
        if region == 'C' and (north > 50 or east > -65):
            # Do not extend the search into Canada beyond the app's windows.
            g = g.Intersection(ogr.CreateGeometryFromWkt(
                'POLYGON ((-131 23,-65 23,-65 50,-131 50,-131 23))'))
        groups[ident,region].append((oid, r['LOCAL_TYPE'], g))
    check(groups.keys() == routes.keys(), 'Missing airway reference')
    return groups
