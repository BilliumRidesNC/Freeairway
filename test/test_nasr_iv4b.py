"""IV-4B importer regressions. Synthetic input, no network."""
import csv
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from scripts.update_nasr import (airport_display_type, airport_frequency, load_airports,
                                 load_airport_frequencies, load_navaids)


class FacilityDataTest(unittest.TestCase):
    cycle = "2026-12-24"

    def setUp(self):
        root = TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.root = Path(root.name)

    def table(self, name, rows):
        path = self.root / name
        with path.open("w", newline="") as f:
            writer = csv.DictWriter(f, ["EFF_DATE", *rows[0]])
            writer.writeheader()
            writer.writerows(dict(EFF_DATE=self.cycle, **row) for row in rows)
        return path

    def test_nonpublic_and_restricted_are_distinct(self):
        base = dict(NAV_ID="ZZZ", NAME="TEST", CITY="TEST", STATE_CODE="NV",
                    LAT_DECIMAL="38", LONG_DECIMAL="-116", NAV_TYPE="VORTAC",
                    NAV_STATUS="OPERATIONAL RESTRICTED", FREQ="113", PUBLIC_USE_FLAG="N",
                    RESTRICTION_FLAG="")
        rows = [base, dict(base, NAV_ID="YYY", PUBLIC_USE_FLAG="Y", RESTRICTION_FLAG="Y"),
                dict(base, NAV_ID="XXX", NAV_STATUS="SHUTDOWN")]
        points = load_navaids(self.table("nav", rows), {"NV"}, self.cycle)["NV"]
        self.assertEqual([(p["id"], p["publicUse"], p["navStatus"], p["restrictionFlag"])
                          for p in points], [("ZZZ", "N", "OPERATIONAL RESTRICTED", ""),
                                              ("YYY", "Y", "OPERATIONAL RESTRICTED", "Y")])

    def test_out_of_range_service_is_flagged_without_relabeling(self):
        base = dict(SERVICED_STATE="AL", SERVICED_FACILITY="ABC", SERVICED_COUNTRY="US",
                    SERVICED_SITE_TYPE="AIRPORT", FREQ_USE="CTAF", FREQ="34.5")
        radio = load_airport_frequencies(self.table("frq", [
            base, dict(base, FREQ_USE="UNICOM", FREQ="122.8")]), self.cycle)
        row = dict(STATE_CODE="AL", ARPT_ID="ABC", ICAO_ID="PABC", SITE_TYPE_CODE="A",
                   SITE_NO="1", ARPT_STATUS="O", LAT_DECIMAL="32", LONG_DECIMAL="-85",
                   ARPT_NAME="TEST", CITY="CITY", ELEV="42.5", FACILITY_USE_CODE="PU",
                   OWNERSHIP_TYPE_CODE="PU", JOINT_USE_FLAG="")
        self.assertEqual(airport_frequency(row, radio), "UNICOM 122.800 MHz")
        data = load_airports(self.table("apt", [row]), {}, radio, {"AL"}, self.cycle,
                             {("1", "A"): {"ASPH", "TURF"}})["AL"][0]
        self.assertEqual(data["faaId"], "ABC")
        self.assertEqual(data["surfaces"], ["ASPH", "TURF"])
        self.assertEqual(data["omittedServices"], ["CTAF"])

    def test_partial_paving_alone_does_not_imply_paved_runway(self):
        row = dict(SITE_NO="1", SITE_TYPE_CODE="A", FACILITY_USE_CODE="PU",
                   OWNERSHIP_TYPE_CODE="PU", JOINT_USE_FLAG="")
        for value in ("PEM", "ASPH-TURF", "ASPH-TRTD", "CONC-TRTD"):
            self.assertEqual(airport_display_type(row, {("1", "A"): {value}}), "unknown")
