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
