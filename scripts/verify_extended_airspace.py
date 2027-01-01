"""Compare the expanded pack with pinned FAA sources and exhaustive GEOS intersections."""
import base64
from collections import Counter
import gzip
import io
import json
import math
from pathlib import Path
import struct
import sys
import xml.etree.ElementTree as ET
from zipfile import ZipFile

from osgeo import ogr, osr
from extended_airspace import ROOT, fetch_inputs, require, table
from faa_chart_geometry import SUA_MATCH

FIXTURE = ROOT / 'test/fixtures/iv4c2-routes.json'


def polygons(geometry):
    rings = iter(geometry['rings'])
    for n in geometry.get('parts', [len(geometry['rings'])]):
        p = ogr.Geometry(ogr.wkbPolygon)
        for _ in range(n):
            ring = ogr.Geometry(ogr.wkbLinearRing)
            raw = base64.b64decode(next(rings), validate=True)
            for x,y in struct.iter_unpack('<dd', raw):
                ring.AddPoint_2D(x,y)
            p.AddGeometry(ring)
        require(p.IsValid(), 'Invalid packed polygon')
        yield p
    require(next(rings,None) is None, 'Extra ring')


def source_sua(path):
    with ZipFile(path) as z:
        a = z.read('SAA-AIXM_5_Schema/SaaSubscriberFile.zip')
    with ZipFile(io.BytesIO(a)) as z:
        b = z.read('Saa_Sub_File.zip')
    rows = {}
    with ZipFile(io.BytesIO(b)) as z:
        for filename in z.namelist():
            doc = ET.fromstring(z.read(filename))
            for s in doc.iterfind('.//{*}AirspaceTimeSlice'):
                name = s.findtext('{*}name')
                if name+'.xml' != filename:
                    continue
                kind = {'RA':'R','PA':'P','WA':'W','AA':'ALERT'}.get(
                    s.findtext('.//{*}suaType'),s.findtext('.//{*}suaType'))
                for i,component in enumerate(s.findall('.//{*}AirspaceGeometryComponent')):
                    key = 'S-'+s.findtext('{*}designator')+'-'+str(i)
                    rows[key] = (name,kind,component.findtext('{*}operation')=='SUBTR')
    require(len(rows)==1535, 'Wrong SUA component count')
    return rows


def chart_rows(inputs, name):
    with inputs[name].open() as source:
        for line in source:
            f = json.loads(line)
            yield f['id'], f


def chart_geometry(f):
    return ogr.CreateGeometryFromJson(json.dumps(f['geometry']))


def audit_chart_pack(inputs, mapped):
    # Check the packed boundaries against raw features, not a second call to
    # the pack generator. The five detailed polygons have a larger parent.
    boundaries = dict(chart_rows(inputs, 'Boundary_Airspace'))
    special = dict(chart_rows(inputs, 'Special_Use_Airspace'))
    for key, oid in [('A-Control 1487H',230), ('A-Woody Island High',233)]:
        src = chart_geometry(boundaries[oid])
        require(mapped[key][1].Equals(src), key+' chart vertices')
    for key, oid in SUA_MATCH.items():
        expected = chart_geometry((boundaries if key.startswith('N') else special)[oid])
        actual = mapped['S-'+key][1]
        if oid in (1079,1081):
            require(actual.Within(expected.Buffer(.001)) and actual.GetArea()<expected.GetArea(),key)
        else:
            require(actual.Equals(expected), key+' chart vertices')

    raw = dict(chart_rows(inputs,'Route_Airspace'))
    links = {}
    for _, f in chart_rows(inputs,'ATS_Route'):
        r = f['properties']
        if r['LEVEL_']=='L':
            links[1,r['RTPORT_ID']] = r['IDENT']
            links[2,r['ENRINFO_ID']] = r['IDENT']
    manual = {1523:'T369',3437:'T797',3116:'V102',4370:'V2',2932:'V231'}
    borders = {('AW-'+r['AWY_LOCATION']+'-'+r['AWY_ID'],r['POINT_SEQ'])
               for r in table(inputs['AWY'],'AWY_SEG_ALT') if r['REGULATORY']=='Y'
               and r['AWY_ID'][0] in 'VTGR' and r['AWY_SEG_GAP_FLAG']=='N'
               and r['TO_POINT'] and 'BORDER' in r['FROM_POINT']+r['TO_POINT']}
    require(len(borders)==66, 'Border sequence count')
    clip = ogr.CreateGeometryFromWkt('POLYGON ((-131 23,-65 23,-65 50,-131 50,-131 23))')
    seen, kinds, statuses = set(), Counter(), Counter()
    for key,(row,g) in mapped.items():
        if not key.startswith('AW-'):
            continue
        for seq,status in row['borderReview']:
            borders.remove((key,seq))
            statuses[status]+=1
        for oid in row['chartIds']:
            require(oid not in seen and oid != 5139, 'Reused or quarantined chart ID')
            seen.add(oid)
            f = raw[oid]
            r = f['properties']
            kinds[r['LOCAL_TYPE']]+=1
            require(links.get((r['REF_CLASS'],r['REF_ID']),manual.get(oid))==key.split('-')[2],key)
            shape = chart_geometry(f)
            if not shape.IsValid():
                shape = shape.MakeValid()
            if key.startswith('AW-C-'):
                shape = shape.Intersection(clip)
            require(shape.Difference(g).GetArea()<1e-8, key+' lost chart area')
    require(kinds=={'CORRIDOR':2801,'FLARE':649} and not borders and
            statuses=={'named fix in chart':54,'two border labels':10,'check endpoint':2},
            'Chart coverage changed')
    print('Checked two Alaska polygons, 29 components, 3450 airway shapes and 66 border records')


def verify(folder, cases):
    ogr.UseExceptions()
    inputs = fetch_inputs(folder, folder/'air.zip',cache=folder)
    special = source_sua(inputs['saa'])
    ds = ogr.Open(f"/vsizip/{inputs['air'].resolve()}/Shape_Files/Class_Airspace.shp")
    layer = ds.GetLayer()
    native = layer.GetSpatialRef().Clone()
    geo, merc = osr.SpatialReference(), osr.SpatialReference()
    geo.ImportFromEPSG(4326)
    merc.ImportFromEPSG(3857)
    for ref in (native,geo,merc):
        ref.SetAxisMappingStrategy(osr.OAMS_TRADITIONAL_GIS_ORDER)
    tx = osr.CoordinateTransformation(native,geo)
    project = osr.CoordinateTransformation(geo,merc)
    legs = []
    for case in cases:
        line = ogr.Geometry(ogr.wkbLineString)
        for lat,lon in (case['start'],case['end']):
            line.AddPoint_2D(*project.TransformPoint(lon,lat)[:2])
        lines = [line]
        if abs(case['start'][1]-case['end'][1])>180:
            line.SetPoint_2D(0,line.GetX(0)-2*math.pi*6378137,line.GetY(0))
            mirror = ogr.Geometry(ogr.wkbLineString)
            for i in range(2):
                mirror.AddPoint_2D(line.GetX(i)+2*math.pi*6378137,line.GetY(i))
            lines.append(mirror)
        legs.append(lines)

    hits = [set() for _ in legs]
    counts = Counter()
    mapped = {}
    with gzip.open(ROOT/'assets/data/airspace_preview.json.gz','rt') as f:
        next(f)
        for line in f:
            if line.startswith(']}'):
                break
            row = json.loads(line.rstrip(',\n'))
            key = row['id']
            shapes = list(polygons(row['geometry']))
            if (key.startswith('AW-') or key in ('A-Control 1487H','A-Woody Island High')
                    or (key.startswith('S-') and key[2:] in SUA_MATCH)):
                group = ogr.Geometry(ogr.wkbMultiPolygon)
                for poly in shapes:
                    group.AddGeometry(poly)
                mapped[key] = row, group if len(shapes)>1 else shapes[0].Clone()
            if key.startswith('S-'):
                require(special.pop(key)==(row['name'],row['class'],row['exclusion']),key)
            if key.isdigit() or (key.startswith('E-') and key[2:].isdigit()):
                # Use the native full-resolution FAA shapes for every B/C/D/E record.
                src = layer.GetFeature(int(key.split('-')[-1]))
                require(row['class']==src['CLASS'] and row['name']==src['NAME'].strip(),key)
                require(all(src[k]==v for k,v in row['sourceFields'].items()),key)
                geom = src.GetGeometryRef().Clone()
                geom.Transform(tx)
                if key=='E-4025':
                    geom = geom.MakeValid()
                counts[src['CLASS']] += 1
                if row['class']=='E':
                    require(abs(sum(p.GetArea() for p in shapes)-geom.GetArea()) <=
                            0.000002*geom.Boundary().Length(),key)
                shapes = [geom]
            for p in shapes:
                p.Transform(project)
                for i,segments in enumerate(legs):
                    if any(p.Intersects(seg) for seg in segments):
                        hits[i].add(key)
    audit_chart_pack(inputs, mapped)
    require(not special and counts==dict(B=369,C=340,D=578,E=4338),'Missing published shapes')
    for case,ids in zip(cases,hits):
        require(sorted(ids)==sorted(case['ids']),str(case['start'])+' route mismatch')
    print('Verified FAA class records',counts,'and 1535 special-use components')
    print('Independent EPSG:3857 intersection counts',list(map(len,hits)))


if __name__=='__main__':
    verify(Path(sys.argv[1]),json.loads(FIXTURE.read_text()))
