import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from scripts.build_national import STATES, SAMPLES, index_catalog


class NationalTest(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.lock = {"cycle": "test", "counts": {}}
        self.manifest = self.root / "manifest.json"
        self.packs = []
        for state in STATES:
            code = SAMPLES.get(state, "TEST" + state)
            rows = [{"id": code, "isVor": False, "lat": 44, "lon": -121}, {"id": "NAV" + state, "isVor": True}]
            self.packs.append(dict(state=state, file=state, count=2, airports=1, navaids=1))
            (self.root / state).write_text(json.dumps(dict(state=state, cycle="test", count=2, waypoints=rows)))
        self.save()

    def save(self):
        self.manifest.write_text(json.dumps(dict(cycle="test", packs=self.packs)))

    def test_index(self):
        index_catalog(self.root, self.lock)
        index = json.loads(self.manifest.read_text())["stateById"]
        wx = json.loads(self.manifest.read_text())["weatherStations"]
        self.assertEqual(wx["PHNL"], [44, -121])
        self.assertNotIn("NAVAK", wx)
        self.assertEqual(len(index), 102)
        self.assertEqual(index["PHNL"], "HI")
        self.assertEqual(index["NAVAK"], "AK")

    def test_alias_can_share_navaid_id_without_replacing_it(self):
        path = self.root / "AK"
        data = json.loads(path.read_text())
        data["waypoints"][0]["faaId"] = "NAVHI"
        path.write_text(json.dumps(data))
        index_catalog(self.root, self.lock)
        manifest = json.loads(self.manifest.read_text())
        self.assertEqual(manifest["airportByLocalId"]["NAVHI"], "PANC")
        self.assertEqual(manifest["stateById"]["NAVHI"], "HI")
        self.assertEqual(manifest["stateById"]["PANC"], "AK")

    def test_duplicate_airport_alias_rejected(self):
        for state in ("AK", "HI"):
            path = self.root / state
            data = json.loads(path.read_text())
            data["waypoints"][0]["faaId"] = "AAA"
            path.write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, "airport identifier"):
            index_catalog(self.root, self.lock)

    def test_missing_state(self):
        self.packs.pop()
        self.save()
        with self.assertRaisesRegex(ValueError, "50 states"):
            index_catalog(self.root, self.lock)

    def test_collision(self):
        path = self.root / "WY"
        path.write_text(path.read_text().replace("NAVWY", "PHNL"))
        with self.assertRaisesRegex(ValueError, "ambiguous"):
            index_catalog(self.root, self.lock)

    def test_bad_cycle(self):
        path = self.root / "TX"
        path.write_text(path.read_text().replace('"test"', '"old"'))
        with self.assertRaisesRegex(ValueError, "metadata"):
            index_catalog(self.root, self.lock)
