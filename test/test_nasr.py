"""Regression tests for the FAA NASR importer; fixtures are synthetic."""
import csv
import tempfile
import unittest
from pathlib import Path
from scripts.update_nasr import (
    airport_display_type, load_runway_surfaces,
    airport_frequency, load_airports, load_airport_frequencies,
    load_longest_runways, read_cycle_csv, safe_float, safe_int,
)


class NasrTests(unittest.TestCase):
    cycle = "2026-11-26"

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def csv(self, name, rows):
        path = Path(self.tmp.name) / name
        with path.open("w", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=list(rows[0]))
            writer.writeheader()
            writer.writerows(rows)
        return path

    def test_runways_join_by_site_and_type(self):
        base = dict(EFF_DATE="2026/11/26", SITE_NO="12345.6", SITE_TYPE_CODE="A")
        path = self.csv("APT_RWY.csv", [
            dict(base, RWY_LEN="3000"),
            dict(base, RWY_LEN="5501"),
            dict(base, SITE_TYPE_CODE="H", RWY_LEN="60"),
        ])
        self.assertEqual(load_longest_runways(path, self.cycle),
                         {("12345.6", "A"): 5501, ("12345.6", "H"): 60})

    def test_frequency_join_uses_service_and_not_controller_id(self):
        base = dict(EFF_DATE="2026/11/26", SERVICED_FACILITY="ABC",
                    SERVICED_STATE="NC", SERVICED_COUNTRY="US",
                    SERVICED_SITE_TYPE="AIRPORT", FACILITY="OTHER",
                    FREQ_USE="CTAF", FREQ="122.8")
        path = self.csv("FRQ.csv", [
            base, dict(base, FREQ="122.800"),
            dict(base, FREQ="123.0"),
            dict(base, FREQ_USE="UNICOM", FREQ="122.95"),
            dict(base, FREQ_USE="APCH/P DEP/P", FREQ="126.6"),
            dict(base, SERVICED_STATE="SC", FREQ="122.7"),
            dict(base, SERVICED_SITE_TYPE="HELIPORT", FREQ="122.9"),
        ])
        frequencies = load_airport_frequencies(path, self.cycle)
        airport = dict(STATE_CODE="NC", ARPT_ID="ABC", ICAO_ID="KABC", SITE_TYPE_CODE="A")
        self.assertEqual(airport_frequency(airport, frequencies),
                         "CTAF 122.800/123.000 MHz; UNICOM 122.950 MHz")
        self.assertIsNone(airport_frequency(dict(airport, ARPT_ID="NONE"), frequencies))

    def test_airport_record_joins_runway_and_preserves_missing_frequency(self):
        row = dict(EFF_DATE="2026/11/26", SITE_NO="12345.6", SITE_TYPE_CODE="A",
                   ARPT_STATUS="O", STATE_CODE="NC", ARPT_ID="ABC", ICAO_ID="KABC",
                   LAT_DECIMAL="35", LONG_DECIMAL="-80", ARPT_NAME="TEST",
                   CITY="TEST CITY", ELEV="500")
        path = self.csv("APT_BASE.csv", [row, dict(row, ARPT_ID="DEF", ICAO_ID="KDEF",
                                               SITE_NO="67890", ARPT_STATUS="CP")])
        result = load_airports(path, {("12345.6", "A"): 5501}, {}, {"NC"}, self.cycle)
        self.assertEqual(len(result["NC"]), 1)
        self.assertEqual(result["NC"][0]["runway"], "5,501 ft (physical max)")
        self.assertIsNone(result["NC"][0]["freq"])

    def test_airport_elevation_preserves_fractional_feet(self):
        base = dict(EFF_DATE=self.cycle, SITE_NO="52345", SITE_TYPE_CODE="A",
                    ARPT_STATUS="O", STATE_CODE="NC", ICAO_ID="", LAT_DECIMAL="35",
                    LONG_DECIMAL="-80", ARPT_NAME="TEST", CITY="TEST CITY")
        values = ["925.5", "1026.2", "-21.8", "0", "500.0", "", "N/A", "NaN", "inf"]
        rows = [dict(base, ARPT_ID=str(i), ELEV=v) for i, v in enumerate(values)]
        data = load_airports(self.csv("APT_BASE.csv", rows), {}, {}, {"NC"}, self.cycle)
        self.assertEqual([w["elev"] for w in data["NC"]],
                         ["925.5 ft", "1,026.2 ft", "-21.8 ft", "0 ft", "500 ft",
                          None, None, None, None])

    def test_airport_display_classification(self):
        base = dict(SITE_NO="12345", SITE_TYPE_CODE="A", FACILITY_USE_CODE="PU",
                    OWNERSHIP_TYPE_CODE="PR")
        key = ("12345", "A")
        def classify(surfaces, **overrides):
            return airport_display_type(dict(base, **overrides), {key: surfaces})
        self.assertEqual(classify({"TURF", "ASPH"}), "publicPaved")
        self.assertEqual(classify({"DIRT", "TURF-GRVL"}), "publicUnpaved")
        self.assertEqual(classify({"TURF", ""}), "unknown")
        self.assertEqual(classify({"ASPH-TURF"}), "unknown")
        self.assertEqual(classify({"TRTD"}), "unknown")
        self.assertEqual(classify(set()), "unknown")
        self.assertEqual(classify({"ASPH"}, FACILITY_USE_CODE="PR"), "privateUse")
        self.assertEqual(classify({"ASPH"}, SITE_TYPE_CODE="H"), "heliport")
        self.assertEqual(classify({"WATER"}, SITE_TYPE_CODE="C"), "seaplane")
        self.assertEqual(classify({"ASPH"}, OWNERSHIP_TYPE_CODE="CG"), "military")
        self.assertEqual(classify({"ASPH"}, OWNERSHIP_TYPE_CODE="MA", JOINT_USE_FLAG="Y"), "publicPaved")
        self.assertEqual(classify({"ASPH"}, FACILITY_USE_CODE=""), "unknown")
        self.assertEqual(classify({"ASPH"}, SITE_TYPE_CODE="G"), "unknown")

    def test_all_runway_surfaces_join_by_site_and_type(self):
        base = dict(EFF_DATE="2026/11/26", SITE_NO="12345", SITE_TYPE_CODE="A")
        path = self.csv("APT_RWY.csv", [dict(base, SURFACE_TYPE_CODE="TURF"),
                                        dict(base, SURFACE_TYPE_CODE="ASPH"),
                                        dict(base, SITE_TYPE_CODE="H", SURFACE_TYPE_CODE="CONC")])
        self.assertEqual(load_runway_surfaces(path, self.cycle),
                         {("12345", "A"): {"TURF", "ASPH"}, ("12345", "H"): {"CONC"}})

    def test_mixed_cycles_rejected(self):
        path = self.csv("mixed.csv", [{"EFF_DATE": "2026/11/26", "VALUE": "1"},
                                     {"EFF_DATE": "2026/10/29", "VALUE": "2"}])
        with self.assertRaisesRegex(ValueError, "expected cycle"):
            list(read_cycle_csv(path, self.cycle, {"VALUE"}))

    def test_missing_schema_rejected(self):
        path = self.csv("bad.csv", [{"EFF_DATE": "2026/11/26", "WRONG": "1"}])
        with self.assertRaisesRegex(ValueError, "missing columns"):
            list(read_cycle_csv(path, self.cycle, {"RWY_LEN"}))

    def test_nonfinite_numbers_not_accepted(self):
        self.assertIsNone(safe_float("NaN"))
        self.assertIsNone(safe_int("Infinity"))
        self.assertIsNone(safe_int("1.5"))
        self.assertEqual(safe_int("5501.0"), 5501)


if __name__ == "__main__":
    unittest.main()
