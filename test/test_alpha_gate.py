import gzip
import json
from pathlib import Path
import unittest
from datetime import datetime
from scripts.verify_alpha_apk import check_airspace, check_dates
from scripts.check_test_run import check


class AlphaGate(unittest.TestCase):
    def test_regional_pack_cannot_pass_national_gate(self):
        with self.assertRaisesRegex(ValueError, 'Wrong national'):
            check_airspace(dict(schema=1, available=True, classCounts={'B': 1}, features=[{}]))

    def test_national_asset_if_generated(self):
        path = Path('assets/data/airspace_preview.json.gz')
        if not path.exists():
            self.skipTest('Requires generated airspace')
        with gzip.open(path) as stream:
            air = json.load(stream)
        check_airspace(air)
        with self.assertRaisesRegex(ValueError, 'incomplete'):
            check_airspace(dict(air, features=air['features'][:-1]))
        airway = next(r for r in air['features'] if r['class']=='AWY')
        oid = airway['chartIds'][0]
        airway['chartIds'][0] = 5139
        with self.assertRaisesRegex(ValueError, 'airway chart'):
            check_airspace(air)
        airway['chartIds'][0] = oid
        air['features'][0]['geometry']['rings'][0] = ''
        with self.assertRaisesRegex(ValueError, 'Truncated'):
            check_airspace(air)

    def test_window(self):
        air = dict(effective='2026-12-24T09:01:00Z', expires='2027-01-21T09:01:00Z')
        chart = dict(air, expires='2027-02-18T09:01:00Z')

        def run(now, a=air, c=chart):
            return check_dates('2026-12-24', a, c, datetime.fromisoformat(now))

        start = '2026-12-25T00:00:00Z'
        self.assertEqual(run(start), '2027-01-21T00:00:00+00:00')
        for moment in ['2026-12-23T00:00:00Z', '2026-12-24T23:59:59Z', '2027-01-21T00:00:00Z']:
            with self.assertRaises(ValueError):
                run(moment)
        for bad in [dict(air, expires=start), dict(air, effective='2026-12-26T00:00:00Z'),
                    dict(air, expires='2027-02-01')]:
            with self.assertRaises(ValueError):
                run(start, a=bad)
            with self.assertRaises(ValueError):
                run(start, c=bad)

    def test_run(self):
        ok = dict(type='testDone', result='success', testID=1)
        done = dict(type='done', success=True)
        self.assertEqual(check(["\n", "tool notice", json.dumps(ok), json.dumps(done)]), 1)
        self.assertEqual(check(map(json.dumps, [ok, done])), 1)
        for case in [[ok], [done], [ok, dict(ok, skipped=True), done],
                     [ok, dict(ok, result='error'), done], [ok, dict(done, success=False)]]:
            with self.assertRaises(ValueError):
                check(map(json.dumps, case))
