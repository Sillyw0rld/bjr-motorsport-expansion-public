#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""The server's car list keeps trims with an engine size or gearbox in their name."""
import json
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import server_car_catalogue as C


class Names(unittest.TestCase):
    def test_names(self):
        for name in ('default', '13s_M', '2.0 Sport (M)', 'Covet Cup Car (10)', 'a' * 128):
            self.assertTrue(C.trim_name(name), name)
        for name in ('', '.', '..', '.a', 'a.', '2..0', 'a/b', 'a\\b', 'a\n', 'a"b', 'é', 'a' * 129):
            self.assertFalse(C.trim_name(name), name)

    def test_car_with_only_such_trims_is_listed(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'car.zip'
            with zipfile.ZipFile(path, 'w') as z:
                z.writestr('vehicles/yoru/info.json', json.dumps({'Name': 'Yoru', 'Brand': 'Test', 'Type': 'Car', 'default_pc': '1.8 Base FWD (A)'}))
                z.writestr('vehicles/yoru/yoru.jbeam', json.dumps({'yoru': {'slotType': 'main'}}))
                z.writestr('vehicles/yoru/1.8 Base FWD (A).pc', json.dumps({'parts': {'yoru_body': 'yoru_body'}}))
                z.writestr('vehicles/yoru/info_1.8 Base FWD (A).json', json.dumps({'Config Type': 'Factory'}))
            self.assertEqual(C._cars(path), [{'model': 'yoru', 'name': 'Test Yoru', 'config': '1.8 Base FWD (A)'}])


if __name__ == '__main__':
    unittest.main()
