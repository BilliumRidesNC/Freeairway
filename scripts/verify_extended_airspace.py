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
from extended_airspace import ROOT, fetch_inputs, require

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
    with gzip.open(ROOT/'assets/data/airspace_preview.json.gz','rt') as f:
        next(f)
        for line in f:
            if line.startswith(']}'):
                break
            row = json.loads(line.rstrip(',\n'))
            key = row['id']
            shapes = list(polygons(row['geometry']))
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
    require(not special and counts==dict(B=369,C=340,D=578,E=4338),'Missing published shapes')
    for case,ids in zip(cases,hits):
        require(sorted(ids)==sorted(case['ids']),str(case['start'])+' route mismatch')
    print('Verified FAA class records',counts,'and 1535 special-use components')
    print('Independent EPSG:3857 intersection counts',list(map(len,hits)))


if __name__=='__main__':
    verify(Path(sys.argv[1]),json.loads(FIXTURE.read_text()))
