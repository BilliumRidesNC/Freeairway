"""Cycle-pinned static ground-test overlays. No inference of real-time activity."""
from collections import Counter, defaultdict
import csv
import gzip
import hashlib
import io
import json
import math
from pathlib import Path
import subprocess
import xml.etree.ElementTree as ET
from zipfile import ZipFile

from faa_chart_geometry import (SUA_MATCH, alaska_high, chart_index, download_chart,
                                reviewed_component, route_shapes, UNLINKED)
from osgeo import ogr, osr
from build_airspace_preview import limit, packed_rings, SHA256

ROOT = Path(__file__).resolve().parents[1]
PIN = ROOT / 'docs/iv4c2-lock.json'
SAA = {'MOA':'MOA', 'RA':'R', 'WA':'W', 'AA':'ALERT', 'PA':'P', 'NSA':'NSA'}
E_TYPES = {'E2':'Surface area', 'E3':'Class C extension', 'E4':'Class D/E extension',
           'E5':'Transition', 'E6':'En route', 'E7':'Offshore'}


def require(ok, msg):
    if not ok:
        raise ValueError(msg)


def pieces(g):
    if g.GetGeometryName() == 'POLYGON':
        if not g.IsEmpty():
            yield g
    elif g.GetGeometryName() in ('MULTIPOLYGON', 'GEOMETRYCOLLECTION'):
        for child in g:
            yield from pieces(child)


def polygon(points):
    ring = ogr.Geometry(ogr.wkbLinearRing)
    for x, y in points:
        ring.AddPoint_2D(x, y)
    ring.CloseRings()
    g = ogr.Geometry(ogr.wkbPolygon)
    g.AddGeometry(ring)
    return g


def shape(g, tolerance=0):
    # Keep shells paired with their own holes. Discard no source polygon.
    rings, overview, parts = [], [], []
    for p in pieces(g):
        require(p.IsValid() and p.GetArea() > 0, 'Invalid input geometry')
        def reduce(tol):
            q = p.SimplifyPreserveTopology(tol) if tol else p
            require(q.GetGeometryName() == 'POLYGON' and
                    q.GetGeometryCount() == p.GetGeometryCount(), 'Lost shell or hole')
            return packed_rings(q)
        parts.append(p.GetGeometryCount())
        rings.extend(reduce(tolerance))
        if tolerance:
            overview.extend(reduce(max(0.00004, tolerance)))
    require(parts, 'Empty geometry')
    return dict(type='Polygon64', parts=parts, rings=rings, overview=overview)


def record(key, kind, name, lower, upper, geom, note, hours='Published limits only',
           exclusion=False, definition=''):
    return dict(id=key, name=name, lower=lower, upper=upper, geometry=geom,
                hours=hours, remarks=note, exclusion=exclusion, definition=definition,
                **{'class':kind})


def e_limit(row, side):
    if side == 'UPPER' and row['UPPER_DESC'] == 'AA' and row['UPPER_VAL'] == '-9998':
        return 'To overlying controlled airspace • verify designation'
    return limit(row, side).replace(' FT SFC', ' FT AGL')


def class_e(path, offshore):
    ds = ogr.Open(f'/vsizip/{path.resolve()}/Shape_Files/Class_Airspace.shp')
    layer = ds.GetLayer()
    native = layer.GetSpatialRef().Clone()
    wgs = osr.SpatialReference()
    wgs.ImportFromEPSG(4326)
    for ref in (native, wgs):
        ref.SetAxisMappingStrategy(osr.OAMS_TRADITIONAL_GIS_ORDER)
    tx = osr.CoordinateTransformation(native, wgs)
    for f in layer:
        if f['CLASS'] != 'E':
            continue
        row = f.items()
        code = row['LOCAL_TYPE'].removeprefix('CLASS_')
        g = f.GetGeometryRef().Clone()
        require(g.Transform(tx) == 0, 'Class E transformation')
        # Normalize floating point overflow of 180 at the Aleutian seam.
        for p in pieces(g):
            for ring in p:
                if ring.GetEnvelope()[1] > 180 or ring.GetEnvelope()[0] < -180:
                    for i, (x, y, *_) in enumerate(ring.GetPoints()):
                        require(abs(x) <= 180.00000001, 'Seam overflow')
                        ring.SetPoint_2D(i, max(-180, min(180, x)), y)
        if not g.IsValid():
            fixed = g.MakeValid()
            require(f.GetFID() == 4025 and fixed.GetGeometryName() == 'POLYGON' and
                    fixed.GetGeometryCount() == 2 and abs(g.GetArea()-fixed.GetArea()) < 1e-9,
                    'Unexpected Class E topology')
            g = fixed
        if code == 'E7':
            offshore.append((f.GetFID(), row['NAME'], g.Clone()))
        hours = ' • '.join(str(row[k]) for k in ['WKHR_CODE','WKHR_RMK'] if row[k])
        obj = record('E-' + str(f.GetFID()), 'E', row['NAME'], e_limit(row,'LOWER'),
                     e_limit(row,'UPPER'), shape(g, 0.000001),
                     code + ' • ' + E_TYPES[code] + ' • Verify overlapping classes and hours',
                     hours or 'Unknown', row['EXCLUSION'] == '1')
        obj['sourceFields'] = {k:v for k,v in row.items() if k.startswith(('UPPER','LOWER','WKHR'))
                               or k in ('IDENT','LOCAL_TYPE','EXCLUSION')}
        yield obj


def local_projection(lon, lat):
    xy = osr.SpatialReference()
    xy.ImportFromProj4(f'+proj=aeqd +lon_0={lon} +lat_0={lat} +ellps=WGS84 +units=m')
    ll = osr.SpatialReference()
    ll.ImportFromEPSG(4326)
    ll.SetAxisMappingStrategy(osr.OAMS_TRADITIONAL_GIS_ORDER)
    return osr.CoordinateTransformation(xy, ll)


def arc(center, nm, start=0, end=360):
    # AIXM CRS84. Angle measured CCW from east. Preserve signed long sweeps.
    tx = local_projection(*center)
    n = math.ceil(abs(end-start) / 0.5)
    require(0 < n <= 720 and 0 < nm < 1000, 'Arc dimensions')
    r = nm * 1852
    angles = [math.radians(start+(end-start)*i/n) for i in range(n+1)]
    pts = [p[:2] for p in tx.TransformPoints([(r*math.cos(a),r*math.sin(a)) for a in angles])]
    if abs(end-start) == 360:
        pts[-1] = pts[0]
    return pts


def surface_geom(surface, anchor=False):
    require(surface.get('srsName').upper().endswith(':CRS84'), 'Unexpected coordinates')
    segments, lines = [], set()
    for part in surface.iter():
        if part.tag in ('LinearRing', 'LineStringSegment'):
            lines.add(len(segments))
            segments.append([tuple(map(float,p.text.split())) for p in part.iter('pos')])
        elif part.tag in ('CircleByCenterPoint','ArcByCenterPoint'):
            meters = {'NM':1852, 'MI':1609.344, 'FT':0.3048}[part.find('radius').get('uom')]
            angles = [] if part.tag.startswith('Circle') else [
                float(part.findtext(k)) for k in ('startAngle','endAngle')]
            segments.append(arc(tuple(map(float,part.findtext('.//pos').split())),
                              float(part.findtext('radius')) * meters / 1852, *angles))
    # Adjacent primitives have independent coordinate rounding. Use one
    # shared endpoint, mark wider discrepancies for mandatory manual review.
    points, uncertain = [], False
    for i, segment in enumerate(segments):
        d = math.dist(segment[-1], segments[(i+1) % len(segments)][0])
        require(d < .013, 'Unreviewed gap in special-use area')
        uncertain |= d > .0002
        if anchor:
            # Preserve the explicit AIXM line vertices at BOTH ends of an
            # adjoining arc. No artificial chord across a rounded junction.
            if i not in lines:
                start = 1 if (i-1) % len(segments) in lines else 0
                points.extend(segment[start:-1])
            else:
                points.extend(segment if (i+1) % len(segments) not in lines else segment[:-1])
        else:
            points.extend(segment[:-1] if d <= .0002 else segment)
    require(len(points) >= 3 and len(list(surface.iter('exterior'))) == 1 and
            surface.find('.//interior') is None, 'Unknown SUA surface')
    return polygon(points), uncertain


def sua_limit(volume, side):
    k = side+'Limit'
    val, unit, ref = volume.findtext(k), volume.find(k).get('uom'), volume.findtext(k+'Reference')
    bound = next((n.findtext('.//note') for n in volume.iter('Note')
                  if n.findtext('propertyName') == k), None)
    if val == 'GND' or (val == '0' and ref == 'SFC'):
        label = 'SFC'
    elif val == 'UNL':
        label = 'Unlimited'
    elif unit == 'FL' and ref == 'STD':
        label = 'FL'+val+' STD'
    elif unit == 'FT' and ref in ('SFC','MSL') and val.isdigit():
        label = str(int(val)) + ' FT ' + ('AGL' if ref == 'SFC' else 'MSL')
    else:
        label = f'Unresolved • {val} {unit} {ref or "datum unknown"}'
    return label + (' • '+bound.lower() if bound in ('INCLUSIVE','EXCLUSIVE') else '')


def saa(path, charts):
    checked = set()
    with ZipFile(path) as z:
        sub = z.read('SAA-AIXM_5_Schema/SaaSubscriberFile.zip')
    with ZipFile(io.BytesIO(sub)) as z:
        raw = z.read('Saa_Sub_File.zip')
    with ZipFile(io.BytesIO(raw)) as z:
        for filename in sorted(z.namelist()):
            root = ET.fromstring(z.read(filename))
            for tag in root.iter():
                tag.tag = tag.tag.split('}')[-1]
            spaces = {item.get('{http://www.opengis.net/gml/3.2}id'):item.find('.//AirspaceTimeSlice')
                      for item in root.iter('Airspace')}
            # R-4812 contains two additional definitions as referenced exclusions.
            (s,) = [v for v in spaces.values() if v.findtext('name')+'.xml' == filename]
            kind = SAA[s.findtext('.//suaType')]
            notes = [n.findtext('.//note') for n in s.iter('Note')
                     if n.findtext('propertyName') == 'legalDefinitionType']
            definition = ' '.join(' '.join(notes).split())
            require(definition, filename)
            modes = sorted({t.text for t in root.iter('workingHours')})
            hours = ' / '.join(modes).replace('TIMSH','Scheduled') or 'Hours unknown'
            for i, comp in enumerate(s.iter('AirspaceGeometryComponent')):
                key = s.findtext('designator') + '-' + str(i)
                op = comp.findtext('operation')
                require(op in ('BASE','UNION','SUBTR'), filename)
                v = comp.find('.//AirspaceVolume')
                dep = v.find('.//theAirspace')
                uncertain = False
                if dep is None:
                    g, uncertain = surface_geom(v.find('.//Surface'), SUA_MATCH.get(key) in (1079,1081))
                else:
                    ref = spaces[dep.get('{http://www.w3.org/1999/xlink}href')[1:]]
                    for j, c in enumerate(sorted(ref.iter('AirspaceGeometryComponent'),
                                                 key=lambda a:int(a.findtext('operationSequence')))):
                        x, ambiguous = surface_geom(c.find('.//Surface'))
                        uncertain |= ambiguous
                        if not x.IsValid():
                            x = x.MakeValid()
                        action = c.findtext('operation')
                        if j == 0:
                            require(action == 'BASE', 'Invalid referenced geometry')
                            g = x
                        else:
                            g = g.Union(x) if action == 'UNION' else g.Difference(x)
                caveat = 'Published only • Activity unknown'
                if not g.IsValid():
                    require(key in SUA_MATCH and SUA_MATCH[key] not in (1079,1081),
                            'Unexpected invalid chart component '+key)
                    # Comparison only. Never pack a repaired SUA ring.
                    g = g.MakeValid()
                    uncertain = True
                if uncertain or key in SUA_MATCH:
                    require(key in SUA_MATCH, 'New component mismatch '+key)
                    g, provenance = reviewed_component(charts, key, kind, s.findtext('name'), g)
                    checked.add(key)
                    caveat += ' • ' + provenance
                if kind == 'MOA':
                    caveat += ' • MOA alone does not establish a prohibition'
                if op == 'SUBTR':
                    caveat += ' • Exclusion subject to published conditions'
                yield record(f"S-{s.findtext('designator')}-{i}", kind, s.findtext('name'),
                             sua_limit(v, 'lower'), sua_limit(v,'upper'), shape(g),
                             caveat, hours, op=='SUBTR', definition)


    require(checked == set(SUA_MATCH), 'Missing reviewed component')


def table(archive, basename):
    with ZipFile(archive) as z:
        with io.TextIOWrapper(z.open(basename+'.csv'), encoding='latin1') as inp:
            for row in csv.DictReader(inp):
                require(row['EFF_DATE']=='2026/12/24', 'Airway cycle mismatch')
                yield row


def rect(w, s, e, n):
    return polygon([(w,s),(w,n),(e,n),(e,s)])


def shift(g, degrees):
    for p in pieces(g):
        for ring in p:
            for i,(x,y,*_) in enumerate(ring.GetPoints()):
                ring.SetPoint_2D(i,x+degrees,y)
    return g


def united(shapes):
    m = ogr.Geometry(ogr.wkbMultiPolygon)
    for g in shapes:
        for p in pieces(g):
            m.AddGeometry(p)
    require(m.GetGeometryCount()>0, 'Missing polygons')
    return m.UnionCascaded()


def review_window(a, b, projections):
    # Search only for chart gaps. These buffers must never be drawn. Reuse
    # local azimuthal equidistant frames for nearby segments.
    if abs(b[0]-a[0]) > 180:
        a,b = [(x+360 if x<0 else x,y) for x,y in (a,b)]
    key = tuple(round((x+y)/4)*2 for x,y in zip(a,b))
    if key not in projections:
        back = local_projection(*key)
        projections[key] = (back.GetInverse(), back)
    forward, back = projections[key]
    line = ogr.Geometry(ogr.wkbLineString)
    for point in (a,b):
        line.AddPoint_2D(*forward.TransformPoint(*point)[:2])
    g = line.Buffer(4 * 1852, 8)
    require(g.Transform(back)==0, 'Airway transform failed')
    west,east,_,_ = g.GetEnvelope()
    if east-west > 180:
        for ring in g:
            for i,(x,y,*_) in enumerate(ring.GetPoints()):
                if x < 0:
                    ring.SetPoint_2D(i,x+360,y)
        return united([g.Intersection(rect(0,0,180,85)),
                       shift(g.Intersection(rect(180,0,360,85)),-360)])
    return g


def airways(inputs):
    index = defaultdict(list)
    for family in ('NAV','FIX'):
        for r in table(inputs[family],family+'_BASE'):
            index[(r[family+'_ID'],family)].append(r)

    def resolve(r):
        t = r['FROM_PT_TYPE'].strip()
        family = 'FIX' if t in ('RP','WP','CN') else 'NAV'
        matches = index[(r['FROM_POINT'],family)]
        for k in ('STATE_CODE','ICAO_REGION_CODE'):
            matches = [p for p in matches if p.get(k)==r[k]] or matches
        matches = [p for p in matches if p.get('NAV_TYPE')==t] or matches
        if len(matches)==1 and matches[0]['LONG_DECIMAL']:
            return tuple(float(matches[0][d+'_DECIMAL']) for d in ('LONG','LAT'))
        require('BORDER' in r['FROM_POINT'], 'Ambiguous airway fix '+r['FROM_POINT'])
        return None

    routes = defaultdict(list)
    for r in table(inputs['AWY'],'AWY_SEG_ALT'):
        if r['REGULATORY']=='Y' and r['AWY_ID'][0] in 'VTGR':
            routes[(r['AWY_ID'],r['AWY_LOCATION'])].append(r)
    groups = route_shapes(inputs, routes)
    projections = {}
    total = Counter()
    for (ident,area), rows in routes.items():
        charts = groups[ident,area]
        ids = sorted(i for i,_,_ in charts)
        g = united(p for _,_,p in charts)
        require(g.IsValid(), 'Invalid chart union '+ident)
        guard, border = [], []
        def contains(pt):
            p = ogr.Geometry(ogr.wkbPoint)
            p.AddPoint_2D(*pt)
            return g.Intersects(p)
        for r,t in zip(rows,rows[1:]):
            require(t['FROM_POINT']==r['TO_POINT'], 'Broken airway sequence')
            if r['AWY_SEG_GAP_FLAG']!='N':
                total['gap'] += 1
                continue
            a,b = resolve(r),resolve(t)
            if a is None or b is None:
                # No synthetic line to a national border. Use the chart
                # polygon, retain the unresolved sequence for review.
                pt = a or b
                if pt is None:
                    status = 'two border labels'
                elif contains(pt):
                    status = 'named fix in chart'
                else:
                    status = 'check endpoint'
                    guard.append(review_window(pt,pt,projections))
                total[status] += 1
                border.append([r['POINT_SEQ'],status])
                continue
            total['named'] += 1
            if not (contains(a) and contains(b)):
                guard.append(review_window(a,b,projections))
                total['guard'] += 1
        note = 'FAA enroute chart • Check width, altitude, exceptions and international limits'
        if border:
            note += ' • Border links require review. No inferred endpoints.'
        if set(ids).intersection(UNLINKED):
            note += ' • Includes a geometry-based match'
        if ident=='V9':
            note += ' • Invalid chart flare omitted'
        key = f'AW-{area}-{ident}'
        row = record(key, 'AWY', ident+' • chart reference',
                     'Normally 1200 FT AGL', 'Normally below 18000 FT MSL',
                     shape(g), note)
        row['chartIds'] = ids
        row['borderReview'] = border
        yield row
        total['corridors'] += sum(kind=='CORRIDOR' for _,kind,_ in charts)
        total['flares'] += sum(kind=='FLARE' for _,kind,_ in charts)
        if guard:
            total['reviews'] += 1
            yield record('REF-'+key,'RULE',ident+' • review airway limits',
                         'Verify FAA limits','Verify FAA limits',shape(united(guard)),
                         'Chart and route data differ • Search window only, no boundary inferred')
    print('Regulatory airway audit', dict(total),flush=True)
    require(total['gap']==144 and total['named']==12232 and
            sum(total[k] for k in ('named fix in chart','two border labels','check endpoint'))==66,
            'Re-audit airway gaps')


def chains(layer, regions):
    # Assemble NOAA territorial sea segments by matching published endpoints.
    def lines(g):
        if g.GetGeometryName() == 'LINESTRING':
            yield [tuple(round(x,5) for x in p) for p in g.GetPoints()]
        else:
            for p in g:
                yield from lines(p)
    layer.ResetReading()
    todo = [line for f in layer if f['TS'] and f['REGION'] in regions
            for line in lines(f.GetGeometryRef())]
    while todo:
        a = todo.pop()
        while a[0] != a[-1]:
            for i,b in enumerate(todo):
                if a[-1]==b[0]: a.extend(b[1:])
                elif a[-1]==b[-1]: a.extend(b[-2::-1])
                elif a[0]==b[-1]: a=b[:-1]+a
                elif a[0]==b[0]: a=b[:0:-1]+a
                else: continue
                todo.pop(i)
                break
            else:
                break
        yield a


def rule_areas(inputs):
    states = ogr.Open('/vsizip/'+str(inputs['states'].resolve()))
    sea = ogr.Open('/vsizip/'+str(inputs['sea'].resolve()))
    shore = sea.GetLayer()
    for region, coasts in [('US', {'Atlantic Coast and Gulf of Mexico','Pacific Coast'}),
                            ('AK', {'Alaska'})]:
        land = states.GetLayer()
        land.ResetReading()
        mainland = united(f.GetGeometryRef().Clone() for f in land
                          if int(f['STATEFP'])<57 and f['STUSPS']!='HI'
                          and (f['STUSPS']=='AK') == (region=='AK'))
        outer = max(pieces(mainland),key=lambda p:p.GetArea()).GetGeometryRef(0).GetPoints()
        islands, open_lines = [], []
        for line in chains(shore,coasts):
            if line[0]==line[-1] or abs(line[0][0])==180:
                islands.append(polygon(line))
            else:
                open_lines.append(line)
        if region=='AK':
            # Two small seams at the maritime boundary in the Bering Strait.
            x,y,z = sorted(open_lines,key=lambda a:a[0][1])
            require(math.dist(x[0],y[0])<.002 and math.dist(y[-1],z[0])<.002,'Alaska seam')
            open_lines = [x[::-1]+y+z]
        require(len(open_lines)==(1 if region=='AK' else 2), 'Coastline changed')
        # Replace each coastal stretch with the corresponding TS chain.
        # State boundaries and short joins are approximate near international borders.
        for line in open_lines:
            i,j = (min(range(len(outer)),key=lambda k:math.dist(outer[k],p))
                   for p in (line[0],line[-1]))
            if i>j:
                line.reverse()
                i,j = j,i
            choices = [polygon(outer[:i]+line+outer[j:]),
                       polygon(line+outer[j:i-1:-1])]
            outer = max(choices,key=lambda g:g.GetArea()).GetGeometryRef(0).GetPoints()
        geometry = united([p.MakeValid() for p in islands+[polygon(outer)]])
        if region=='AK':
            # Peninsula carve-out. Keep western mainland (e.g. Nome) separate.
            # Screen the uncertain peninsula/Aleutian sector as a separate item.
            west = geometry.Intersection(rect(-180,48,-160,58))
            east = geometry.Intersection(rect(160,48,180,58))
            exception = united([west,east])
            geometry = geometry.Difference(exception)
            yield 'AKX', exception
        yield region, geometry
    # §2003 Norton Sound follows the territorial coast. Unlike Norton
    # Sound Low it has no shortcut at 164°W. Follow the actual NOAA chain.
    coast = z[::-1]+y[::-1]+x
    start = next(i for i in range(1,len(coast)) if coast[i-1][1]>=68>coast[i][1])
    end = min(range(len(coast)),key=lambda i:math.dist(coast[i],(-160,56+42/60+59/3600)))
    require(end>start and abs(coast[end][0]+160)<0.01,'Check Norton Sound seam')
    ns = polygon([(-168-58/60-23/3600,68)] + coast[start:end] +
                 [(-160,56+42/60+59/3600),(-160,58+6/60+57/3600),
                  (-161-46/60-8/3600,57+45/60+57/3600),
                  (-168-8/3600,59+59/60+57/3600),(-175,62+35/60),
                  (-168-58/60-23/3600,65)])
    yield 'NORTON', ns.MakeValid()
    yield 'HI',united(polygon(line).MakeValid() for line in chains(shore,{'Hawaiian Islands'}))


def high_areas(inputs, offshore, charts):
    # Sections 2001, 2002 and 6001. Keep the general high-altitude rules
    # separate from E2-E7 and from offshore designations under section 2003.
    areas = dict(rule_areas(inputs))
    for region,name in [('US','Contiguous US and DC'),('AK','Alaska')]:
        outline = shape(areas[region],0.00025)
        note = 'Approximate state and territorial limits • Verify borders'
        if region == 'AK':
            note += ' • Excludes below 1500 FT AGL and Alaska Peninsula west of 160°W'
        yield record('A-'+region, 'A',name, '18000 FT MSL','FL600 inclusive',outline,note)
        yield record('E-HIGH-'+region,'E',name+' • general high Class E',
                     '14500 FT MSL to below 18000 FT MSL','Separate band above FL600',
                     outline,note+' • Below 1500 FT AGL excluded unless otherwise designated')
    yield record('AK-EXCEPTION','RULE','Alaska Peninsula and Aleutian review',
                 'Check terrain and exact location','Check offshore designations',
                 shape(areas['AKX'],0.00025),
                 'Peninsula west of 160°W excluded from general A and high E rules. Verify Control 1234H separately.')
    # Hawaiian Islands High vertices from JO 7400.11M §2003. The 12 NM
    # nearshore area is excluded. Do not assign mainland Class A to Hawaii.
    dms = """244317 1551547 241745 1541500 234650 1532158 230127 1523440
    222039 1515307 213252 1512759 204149 1510109 194147 1503011 191322 1515246
    190832 1542900 180632 1554242 174818 1560405 171014 1564821 171014 1574524
    171328 1581504 174521 1593220 180309 1601611 182428 1604851 192454 1622301
    193929 1624158 200700 1631800 210904 1635452 221220 1635452 231530 1635118
    241008 1631559 250324 1623859 254034 1614128 260618 1603754 260841 1583719"""
    values = [int(x[:-4])+int(x[-4:-2])/60+int(x[-2:])/3600 for x in dms.split()]
    hi = polygon([(-lon,lat) for lat,lon in zip(values[::2],values[1::2])])
    yield record('A-HI','A','Hawaiian Islands High','18000 FT MSL','FL600 inclusive',
                 shape(hi.Difference(areas['HI']),0.00004),'Offshore only • Excludes waters within 12 NM and islands')
    san_juan = polygon(arc((-66-5/60-53/3600,18+27/60+25/3600),100))
    yield record('A-PR','A','San Juan High','18000 FT MSL','FL600 inclusive',
                 shape(san_juan),
                 '100 NM from Fernando Luis Ribas Dominicci Airport • §2003')
    # Check the apparent datum conflict rather than silently choosing a
    # different center, radius, start vertex, or matching a VOT by city.
    (ted,) = [r for r in table(inputs['NAV'],'NAV_BASE')
              if r['NAV_ID']=='TED' and r['NAV_TYPE']=='VOR/DME']
    inverse = local_projection(float(ted['LONG_DECIMAL']),float(ted['LAT_DECIMAL'])).GetInverse()
    x,y,_ = inverse.TransformPoint(-147-16/60-6/3600,59+8/60+34/3600)
    require(146.11 < math.hypot(x,y)/1852 < 146.13, 'Recheck the §2003 TED arc discrepancy')
    # Crosswalk §2003 with §6007 for this issue only. The Low records
    # supply lateral geometry, never the upper/lower limits of a High area.
    groups = defaultdict(list)
    for fid,name,g in offshore:
        if name in ('ATLANTIC LOW','EAST COAST LOW','SOUTH FLORIDA LOW','SAN JUAN LOW'):
            groups['Atlantic High'].append(g)
        elif name.startswith('CONTROL ') and not name.startswith('CONTROL 114'):
            if name=='CONTROL 1234L' and fid not in (4534,5033):
                continue  # Only the two 2000 AGL pieces match §2003.
            groups[name[:-1].title()+'H'].append(g)
        elif name in ('PACIFIC LOW','NORTON SOUND LOW','WOODY ISLAND LOW','GULF OF AMERICA LOW'):
            groups[name[:-3].title()+'High'].append(g)
    require(len(groups)==19, 'Check offshore designations')
    for name,group in sorted(groups.items()):
        ceiling = 'FL600' if name in ('Atlantic High','Pacific High','Control 1485H',
                                       'Gulf Of America High') else 'FL450'
        note = 'JO 7400.11M §2003 • Verify offshore, FIR and radial limits'
        g = united(group)
        lower = '18000 FT MSL'
        if name=='Gulf Of America High':
            yield record('A-GULF-UPPER','A',name+' • upper band','FL280','FL600 inclusive',
                         shape(g,0.00004),note)
            g = g.Intersection(rect(-100,26,-80,35))
            ceiling = 'FL280'
            note += ' • Approximate lower band north of 26°N'
        if name=='Norton Sound High':
            g = areas['NORTON'].Difference(areas['AK'])
            note += ' • NOAA 12 NM coast and §2003 vertices'
        if name=='Atlantic High':
            # Join the published FIR sectors and retain only the part of
            # San Juan Low outside the San Juan High 100 NM circle.
            g = g.Difference(san_juan)
            note += ' • Approximate FIR joins, verify exceptions'
        if name in ('Woody Island High','Control 1487H'):
            actual = alaska_high(charts, name, inverse)
            note = 'FAA chart polygon • Published start differs from 149.5 NM TED arc. Verify §2003.'
            yield record('A-'+name, 'A',name,lower,'FL450 inclusive',shape(actual),note)
            # Guard the written vertex, both chart endpoints, and the narrow
            # seam to the last shared vertex. Never draw this search envelope.
            guard = polygon([(-148.93,58.32),(-148.93,58.35),(-147.26,59.17),
                             (-147.17,59.17),(-147.17,59.06)])
            yield record('REF-'+name,'RULE',name+' • disputed join',lower,'FL450 • verify',
                         shape(guard),note)
        else:
            yield record('A-'+name,'A',name,lower,ceiling+' inclusive',shape(g,0.00004),note)


def fetch_inputs(folder, archive, nav=None, cache=None):
    lock = json.loads(PIN.read_text())
    paths = {'air':archive}
    if nav:
        paths['NAV']=nav
    for key, spec in lock['sources'].items():
        if key not in paths:
            if cache:
                paths[key] = Path(cache)/spec['file']
            else:
                paths[key] = folder/spec['file']
                if 'records' in spec:
                    download_chart(spec, paths[key])
                else:
                    subprocess.run(['curl','--fail','--location','--retry','3','--max-time','240',
                                '--output',str(paths[key]),spec['url']],check=True)
        with paths[key].open('rb') as stream:
            require(hashlib.file_digest(stream,'sha256').hexdigest()==spec['sha256'],key+' changed')
    return paths


def extend(output, paths):
    lock = json.loads(PIN.read_text())
    offshore = []
    def rows():
        with gzip.open(output, 'rt') as f:
            next(f)
            for line in f:
                if line.startswith(']}'):
                    break
                yield json.loads(line.rstrip(',\n'))
        yield from class_e(paths['air'],offshore)
        charts = chart_index(paths)
        yield from saa(paths['saa'], charts)
        yield from high_areas(paths,offshore,charts)
        yield from airways(paths)

    with gzip.open(output,'rt') as src:
        header = json.loads(next(src)+']}')
    require(header['schema']==2 and header['sourceSha256']==SHA256, 'Missing B/C/D baseline')
    header.pop('features')
    header.update(schema=3, classCounts=lock['counts'], exclusions=lock['exclusions'],
                  sources={k:v['sha256'] for k,v in lock['sources'].items()})
    header['bcdVertices']=header.pop('vertices')
    temp = output.with_suffix('.tmp')
    counts, ids, exclusions = Counter(), set(), 0
    with temp.open('wb') as stream, gzip.GzipFile(filename='',fileobj=stream,mode='wb',
                                                   compresslevel=5,mtime=0) as out:
        out.write(json.dumps(header)[:-1].encode()+b',"features":[\n')
        for row in rows():
            if ids:
                out.write(b',\n')
            require(row['id'] and row['id'] not in ids, 'Duplicate '+row['id'])
            ids.add(row['id'])
            counts[row['class']]+=1
            exclusions += row['exclusion']
            out.write(json.dumps(row,separators=(',',':'),allow_nan=False).encode())
        out.write(b'\n]}\n')
    print('Expanded inventory', counts, exclusions, temp.stat().st_size, flush=True)
    require(counts==lock['counts'] and exclusions==lock['exclusions'], 'Unexpected inventory')
    require(temp.stat().st_size <= 144*1024*1024, 'Airspace size budget')
    temp.replace(output)
