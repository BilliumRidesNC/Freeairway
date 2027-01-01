import json
import gzip
from pathlib import Path
import sys
import tempfile
import unittest
import zipfile
from osgeo import ogr, osr
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from build_airspace_preview import build, limit, REQUIRED

class AirspaceImporterTest(unittest.TestCase):
    def test_altitude_codes_are_not_guessed(self):
        self.assertEqual(limit({"LOWER_VAL":"0","LOWER_CODE":"SFC"}, "LOWER"), "SFC")
        self.assertEqual(limit({"UPPER_VAL":"5000","UPPER_UOM":"FT","UPPER_CODE":"MSL","UPPER_DESC":"TNI"}, "UPPER"),
                         "5000 FT MSL • exclusive")
        self.assertIn("Unresolved", limit({"LOWER_VAL":"-9998"}, "LOWER"))
        self.assertEqual(limit({"UPPER_CODE":"BYNOTAM"}, "UPPER"), "By NOTAM")

    def test_synthetic_polygon_and_hole_and_disabled_output(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            target = root / "Class_Airspace.shp"
            ds = ogr.GetDriverByName("ESRI Shapefile").CreateDataSource(str(target))
            crs = osr.SpatialReference()
            crs.ImportFromEPSG(4269)
            layer = ds.CreateLayer("Class_Airspace", crs, ogr.wkbPolygon)
            for name in sorted(REQUIRED):
                layer.CreateField(ogr.FieldDefn(name, ogr.OFTString))
            for cls in ("B", "E"):
                feat = ogr.Feature(layer.GetLayerDefn())
                for k, v in {"CLASS":cls, "NAME":"Fixture", "TYPE_CODE":"CLASS",
                    "LOWER_VAL":"0", "LOWER_CODE":"SFC", "UPPER_VAL":"5000",
                    "UPPER_UOM":"FT","UPPER_CODE":"MSL","EXCLUSION":"0"}.items():
                    feat.SetField(k,v)
                feat.SetGeometry(ogr.CreateGeometryFromWkt(
                    "POLYGON ((-81 35,-81 36,-80 36,-80 35,-81 35),"
                    "(-80.8 35.2,-80.2 35.2,-80.2 35.8,-80.8 35.8,-80.8 35.2))"))
                layer.CreateFeature(feat)
            feat = None
            layer = None
            ds = None
            archive = root / "fixture.zip"
            with zipfile.ZipFile(archive,"w") as z:
                for f in root.glob("Class_Airspace.*"):
                    z.write(f,f.name)
            out = root / "preview.json"
            build(archive, out, pinned=False)
            data = json.loads(out.read_text())
            compressed = root / "preview.json.gz"
            build(archive, compressed, pinned=False)
            self.assertEqual(json.loads(gzip.decompress(compressed.read_bytes())), data)
            self.assertFalse(data["available"])
            self.assertEqual(data["classCounts"], {"B":1})
            self.assertEqual(len(data["features"][0]["geometry"]["coordinates"]),2)
            with self.assertRaises(ValueError):
                build(archive,out,pinned=True)


class ExtendedAirspaceTest(unittest.TestCase):
    def test_airspace_datum_and_qualifier(self):
        from xml.etree.ElementTree import fromstring
        from extended_airspace import sua_limit, e_limit
        for unit, ref, value, expected in [
                ('FT','SFC','GND','SFC'), ('FT','SFC','1200','1200 FT AGL'),
                ('FT','MSL','1200','1200 FT MSL'), ('FL','STD','180','FL180 STD')]:
            node = fromstring(f'<v><lowerLimit uom="{unit}">{value}</lowerLimit>'
                              f'<lowerLimitReference>{ref}</lowerLimitReference></v>')
            self.assertEqual(sua_limit(node, 'lower'), expected)
        node = fromstring('<v><lowerLimit uom="FL">050</lowerLimit></v>')
        self.assertIn('Unresolved',sua_limit(node,'lower'))
        self.assertIn('overlying', e_limit({'UPPER_DESC':'AA','UPPER_VAL':'-9998'},'UPPER'))

    def test_signed_arc_and_circle(self):
        from extended_airspace import arc
        start, *_, end = arc((-80,35), 3, 0, 90)
        self.assertGreater(start[0], -80)
        self.assertAlmostEqual(end[0],-80,places=5)
        self.assertGreater(end[1],35)
        # Preserve the long signed arc and close a circle exactly.
        self.assertGreater(len(arc((-80,35),3,275,-15)),500)
        circle = arc((-80,35),3)
        self.assertEqual(circle[0],circle[-1])

    def test_airway_crossing_does_not_span_the_world(self):
        from extended_airspace import corridor, pieces
        geoms=list(pieces(corridor((179.8,52),(-179.8,52),{})))
        self.assertEqual(len(geoms),2)
        for g in geoms:
            west,east,_,_=g.GetEnvelope()
            self.assertLess(east-west,1)
