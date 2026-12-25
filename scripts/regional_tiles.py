"""Ground-test only. Crop chart margins before tiling and audit catalog coverage."""
import hashlib, json, math, os, subprocess, tempfile, zipfile, shutil
from pathlib import Path
from osgeo import gdal
from build_charlotte_chart import EFFECTIVE, EXPIRES, SOURCE, BOUNDS

gdal.UseExceptions()
HASHES = {
  "Atlanta": "803d1a9365303ff658dc9c16d8c7acbb74b3228ab0ab016b9d8c150853d04d5d",
  "Cincinnati": "a95ccbfeba099a2e29e67ff0b230cc3346b7d58c6cd690b166e15f700de1eaa1",
  "Jacksonville": "2ecbc08eeae604d4d364618491c0e57fef4b3eea02f881a5c791ff56731662c0",
  "Washington": "3e040aba74fe2a764f955028019f25e04ff4103aca39bab529d92b57ad251af5",
  "Charlotte": "73f54ad52fe7900e4e7443d1f1514e242e9fe02da1aa895a4fd93075c672b6f9",
  "New_Orleans": "b33cc96e466e852ec34be80559f230fd7aef8f23f9b82d122381344ea0bd9dc5"
}
PACKS = [["mountains","Western Carolinas",[-84.25,34.7,-81.05,36.65]],["piedmont","Northern NC & southern Virginia",[-81.15,36.12,-75.3,37.25]],["coast","Outer Banks & coastal NC",[-78.65,33.75,-75.3,36.2]],["carolina","South Carolina & Sandhills",[-83.45,32.05,-78.45,35.25]],["georgia","Atlanta & northern Georgia",[-85.65,32.55,-81.05,35.15]],["south","South Georgia & Savannah",[-85.2,30.55,-80.75,32.8]],["valley","Shenandoah & southwest Virginia",[-83.45,36.3,-78.2,39.55]],["capital","Eastern Virginia & DC",[-78.5,36.45,-75.25,39.55]]]
# Overlap inside the inspected chart faces, away from marginal notes.
CUTS = {
  'New_Orleans': (-85.8,30.4,-84.8,32.10),
  'Jacksonville': (-84.88,30.4,-80.55,32.10),
  'Atlanta': (-85.8,32.04,-81.45,36.14),
  'Charlotte': (-81.55,32.04,-75.15,36.14),
  'Cincinnati': (-84.5,36.08,-78.35,39.7),
  'Washington': (-78.45,36.08,-75.15,39.7),
}
def run(*args):
    subprocess.run(list(map(str,args)),check=True)

def face(name, bounds, tmp):
    archive = tmp / (name+'.zip')
    run('curl','-fsSL','--retry','3','--max-time','300','-o',archive,SOURCE.replace('Charlotte',name))
    with archive.open('rb') as f:
        assert hashlib.file_digest(f,'sha256').hexdigest() == HASHES[name], name
    with zipfile.ZipFile(archive) as z:
        tif, = [n for n in z.namelist() if n.lower().endswith('.tif')]
        with z.open(tif) as inp, (tmp/'source.tif').open('wb') as out:
            shutil.copyfileobj(inp,out)
    run('gdal_translate','-q','-expand','rgb','-of','VRT',tmp/'source.tif',tmp/'rgb.vrt')
    dest=tmp/(name+'.tif')
    run('gdalwarp','-q','-t_srs','EPSG:3857','-te_srs','EPSG:4326','-te',*bounds,
        '-tr',38.2185141426,38.2185141426,'-tap','-r','near','-dstalpha',
        '-co','TILED=YES','-co','COMPRESS=DEFLATE',tmp/'rgb.vrt',dest)
    band=gdal.Open(str(dest))
    assert band.GetRasterBand(4).ComputeRasterMinMax(False)[0]==255, name
    print('Checked face',name,flush=True)
    return str(dest)

def inside(p,b):
    return b[0]<p[0]<b[2] and b[1]<p[1]<b[3]

def audit(tiles, points):
    for z in range(7,13):
        groups={}
        for ident,(lon,lat) in points.items():
            x=int((lon+180)/360*2**z*256)
            y=int((1-math.asinh(math.tan(math.radians(lat)))/math.pi)/2*2**z*256)
            groups.setdefault(f'{z}/{x//256}/{y//256}.png',[]).append((ident,x%256,y%256))
        for key, samples in groups.items():
            ds=gdal.Open(str(tiles/key))
            assert ds.RasterCount in (3,4)
            if ds.RasterCount==4:
                alpha=ds.GetRasterBand(4).ReadAsArray()
                for ident,x,y in samples:
                    assert alpha[y,x]>0,(ident,key)

def build(tmp):
    rows={w['id']:(w['lon'],w['lat']) for st in ['NC','SC','GA','VA','DC']
          for w in json.loads(Path(f'assets/data/packs/{st}.json').read_text())['waypoints']}
    assert len(rows)==1646
    samples={}
    for route in ['KATL KCLT KGSO KIAD','KSAV KCHS KRDU KORF','KAVL KHBI KRDU KEWN','KDCA KRIC KCLT KATL']:
        ids=route.split()
        for a,b in zip(ids,ids[1:]):
            for i in range(501):
                samples[f'{a}-{b}-{i}']=tuple(x+(y-x)*i/500 for x,y in zip(rows[a],rows[b]))
    checked=set()
    faces=[face(k,b,tmp) for k,b in CUTS.items()]
    run('gdalbuildvrt','-q',tmp/'map.vrt',*faces)
    regions=[]
    for ident,name,b in PACKS:
        dest=tmp/'region.tif'
        run('gdalwarp','-q','-overwrite','-te_srs','EPSG:4326','-te',*b,'-tr',38.2185141426,38.2185141426,
            '-r','near','-dstalpha','-co','TILED=YES',tmp/'map.vrt',dest)
        ds=gdal.Open(str(dest))
        assert ds.RasterCount==4 and ds.GetRasterBand(4).ComputeRasterMinMax(False)[0]==255,ident
        ds=None
        tiles=tmp/'xyz'
        run('gdal2tiles.py','-q','--xyz','-z','7-12','-w','none','--processes=3','--exclude',dest,tiles)
        local={k:v for k,v in rows.items() if inside(v,b)}
        points={**local,**{k:v for k,v in samples.items() if inside(v,b)}}
        audit(tiles,points)
        checked.update(points)
        entries={}
        with open(ident+'.fapack','wb') as out:
            for png in sorted(tiles.glob('*/*/*.png')):
                data=png.read_bytes()
                entries[png.relative_to(tiles).as_posix()]=[len(data),hashlib.sha256(data).hexdigest()]
                out.write(data)
            size=out.tell()
        assert 0<size<350*1024**2
        print('REGION',ident,len(local),size,flush=True)
        regions.append(dict(id=ident,name=name,bounds=b,bytes=size,count=len(local),tiles=entries))
        shutil.rmtree(tiles)
    # Verify the base and NC East files actually generated by this run.
    base=Path('assets/charts/tiles')
    east=json.loads(Path('assets/charts/nc-east.json').read_text())
    with open('NC-East.fapack','rb') as inp:
        for key,(length,digest) in east['tiles'].items():
            data=inp.read(length)
            assert hashlib.sha256(data).hexdigest()==digest
            path=base/key
            path.parent.mkdir(exist_ok=True,parents=True)
            path.write_bytes(data)
    central={k:v for k,v in {**rows,**samples}.items() if inside(v,east['bounds'])}
    audit(base,central)
    checked.update(central)
    missing=set(rows).union(samples)-checked
    assert not missing,sorted(missing)[:25]
    print('COVERAGE',len(rows),len(samples),flush=True)
    doc=dict(tag='charts-'+os.environ['GITHUB_SHA'],effective=EFFECTIVE,expires=EXPIRES,
             sources=HASHES,regions=regions)
    for filename,content in [('regions.json',doc),('nc-east.json',east)]:
        payload=json.dumps(content,separators=(',',':')).encode()
        Path(filename).write_bytes(payload)
        print('INDEX',filename,hashlib.sha256(payload).hexdigest(),flush=True)

if __name__=='__main__':
    with tempfile.TemporaryDirectory() as directory:
        build(Path(directory))
