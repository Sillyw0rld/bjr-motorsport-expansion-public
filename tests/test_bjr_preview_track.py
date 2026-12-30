# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""The sample track must be complete enough to unlock Track settings."""
import json
import unittest
from pathlib import Path


class PreviewTrack(unittest.TestCase):
    def test_sample_has_rubber_controls(self):
        fixture = Path(__file__).parent / 'fixtures/bjr-ui.json'
        rubber = json.loads(fixture.read_text())['control']['track']['rubber']
        self.assertEqual([rubber.get(k) for k in ('marbleSize', 'marbleSizeFar', 'opacity')],
                         [5, 12, 100])


if __name__ == '__main__':
    unittest.main()
