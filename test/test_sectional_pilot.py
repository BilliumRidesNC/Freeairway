import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
import build_pilot as pilot


class PilotTest(unittest.TestCase):
    def setUp(self):
        self.plan = json.loads(pilot.PLAN.read_text())

    def test_inventory(self):
        pilot.validate(self.plan)
        self.assertIn('Anchorage', self.plan['products'])
        self.assertIn('Hawaiian Islands', self.plan['multiPart'])

    def test_reject_unreviewed(self):
        for change in [dict(source='Seattle'), dict(source='Jacksonville', bounds=[-84.8,28.2,-81,30.6]), dict(id='georgia'),
                       dict(bounds=[-88, 35, -84, 36]),
                       dict(bounds=[-85.6, 35.5, -85, 36])]:
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.plan['pilots'][0].update(change)
                pilot.validate(self.plan)
            self.setUp()
