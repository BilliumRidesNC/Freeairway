import gzip
import json
import tempfile
import unittest
import zipfile
from pathlib import Path

from scripts.build_aircraft_registry import build


class RegistryTest(unittest.TestCase):
    def test_allowlist_exact_join_and_ambiguity(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            archive = root / "registry.zip"
            with zipfile.ZipFile(archive, "w") as z:
                z.writestr("ACFTREF.txt", "\ufeffCODE,MFR,MODEL\n1000001,TEST CO,MODEL X\n")
                z.writestr("ENGINE.txt", "\ufeffCODE,MFR,MODEL\n10001,ENGINE CO,ENGINE X\n")
                z.writestr("MASTER.txt", "\ufeffN-NUMBER,SERIAL NUMBER,MFR MDL CODE,ENG MFR MDL,YEAR MFR,STATUS CODE,NAME,STREET\n"
                           "123AB,S1,1000001,10001,2001,V,PRIVATE NAME,PRIVATE STREET\n"
                           "123AC,S2,1000001,,0000,V,PRIVATE NAME,PRIVATE STREET\n"
                           "123AD,S3,1000001,10001,2001,R,PRIVATE NAME,PRIVATE STREET\n"
                           "123AE,S4,9999999,10001,2001,V,PRIVATE NAME,PRIVATE STREET\n"
                           "123AF,S5,1000001,10001,2001,V,PRIVATE NAME,PRIVATE STREET\n"
                           "123AF,S6,1000001,10001,2001,V,PRIVATE NAME,PRIVATE STREET\n")
            self.assertEqual(build(archive, root, minimum=1), 2)
            raw = gzip.decompress((root / "aircraft_registry_1.json.gz").read_bytes())
            self.assertNotIn(b"PRIVATE", raw)
            records = json.loads(raw)["records"]
            self.assertEqual(records["N123AB"], ["TEST CO", "MODEL X", "S1", "2001", "ENGINE CO", "ENGINE X", "1000001"])
            self.assertEqual(records["N123AC"][3:6], ["", "", ""])
            self.assertEqual(set(records), {"N123AB", "N123AC"})
            manifest = json.loads((root / "aircraft_registry_manifest.json").read_text())
            self.assertEqual(manifest["recordCount"], 2)
            self.assertEqual(manifest["shards"]["aircraft_registry_1.json.gz"]["records"], 2)
            with self.assertRaises(ValueError):
                build(archive, root)
