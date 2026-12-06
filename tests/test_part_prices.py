# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""information.value injection for generated upgrade parts (part tier × car value)."""
import json
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))
import part_prices

TABLE = part_prices.load_table()


class Resolve(unittest.TestCase):
    def test_catalogue_rows_win(self):
        parts = {'rp_tyre_x_front_race_soft_p20': {'kind': 'tyre', 'compound': 'race_soft'},
                 'rp_brake_x_front_race': {'kind': 'brake', 'level': 'race'},
                 'rp_body_x_race': {'kind': 'body', 'stage': 'race'},
                 'rp_aero_x_street': {'kind': 'aero', 'kit': 'street'}}
        self.assertEqual(part_prices.resolve('rp_tyre_x_front_race_soft_p20', parts, {}),
                         ('tyre', 'race_soft'))
        self.assertEqual(part_prices.resolve('rp_brake_x_front_race', parts, {}),
                         ('brake', 'race'))
        self.assertEqual(part_prices.resolve('rp_body_x_race', parts, {}),
                         ('body', 'race'))
        self.assertEqual(part_prices.resolve('rp_aero_x_street', parts, {}),
                         ('aero', 'street'))

    def test_name_rules(self):
        self.assertEqual(part_prices.resolve('rp_swap_abc_engine', {}, {'rp_swap_abc_engine': {}}),
                         ('swap', 'default'))
        self.assertEqual(part_prices.resolve('rp_swap_abc_Camso_Intake_x', {}, {}),
                         ('swapPart', 'default'))
        self.assertEqual(part_prices.resolve('rp_engine_x_hub', {}, {}),
                         ('engineHub', 'default'))
        self.assertEqual(part_prices.resolve('rp_engine_x_cam_race', {}, {}),
                         ('engine', 'race'))
        self.assertEqual(part_prices.resolve('rp_engine_x_induction_turbo_race', {}, {}),
                         ('induction', 'race'))
        self.assertEqual(part_prices.resolve('rp_engine_x_gadget', {}, {}),
                         ('engine', 'default'))
        self.assertEqual(part_prices.resolve('rp_dt_x_transfercase_awd', {}, {}),
                         ('drivetrain', 'default'))
        self.assertEqual(part_prices.resolve('rp_native_x_holder', {}, {}),
                         ('bodyHolder', 'default'))
        self.assertEqual(part_prices.resolve('whatever', {}, {}), ('default', 'default'))

    def test_price_formula(self):
        # tier × car value, rounded, never below minValue
        self.assertEqual(part_prices.price('brake', 'race', 10000, TABLE), 800)
        self.assertEqual(part_prices.price('tyre', 'stock', 10000, TABLE), 100)
        self.assertEqual(part_prices.price('brake', 'unknown-tier', 10000, TABLE), 500)
        self.assertEqual(part_prices.price('bodyHolder', 'default', 10000, TABLE),
                         max(TABLE['minValue'], 20))
        self.assertEqual(part_prices.price('mystery', 'x', 10000, TABLE), 200)
        self.assertEqual(part_prices.price('tyre', 'stock', 100, TABLE), TABLE['minValue'])


class Scan(unittest.TestCase):
    def test_finds_information_when_not_first_key(self):
        text = ('{"rp_x_one": {\n  "slotType": "s",\n  "information": {"name": "one"}},\n'
                ' "rp_x_two": {"information": {"name": "two", "value": 7}}}')
        found = dict(part_prices.scan_parts(text))
        self.assertEqual(set(found), {'rp_x_one', 'rp_x_two'})
        for name, pos in found.items():
            self.assertEqual(text[pos], '{')

    def test_skips_strings_with_braces(self):
        text = '{"rp_x_one": {"information": {"name": "a{b}c"}}}'
        found = part_prices.scan_parts(text)
        self.assertEqual(len(found), 1)


class Apply(unittest.TestCase):
    def make_tree(self, tmp):
        root = Path(tmp)
        folder = root / 'vehicles' / 'economy' / 'raceprep'
        folder.mkdir(parents=True)
        (folder / 'rp_test.jbeam').write_text(
            '{"rp_brake_x_sport": {"information": {"name": "Sport"}},\n'
            ' "rp_brake_x_race": {"information": {"name": "Race", "value": 999}}}')
        (root / 'lua/ge/extensions/raceprep').mkdir(parents=True)
        (root / 'lua/common/raceprep').mkdir(parents=True)
        (root / 'lua/ge/extensions/raceprep/upgrade-parts.json').write_text(json.dumps({
            'parts': {'rp_brake_x_sport': {'kind': 'brake', 'level': 'sport'},
                      'rp_brake_x_race': {'kind': 'brake', 'level': 'race'}}}))
        (root / 'lua/common/raceprep/engine-parts.json').write_text('{"swaps": {}}')
        return root

    def test_apply_injects_and_keeps(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self.make_tree(tmp)
            counts = part_prices.apply(root, {'economy': 10000}, TABLE)
            self.assertEqual(counts, {'parts': 2, 'injected': 1, 'kept': 1})
            text = (root / 'vehicles/economy/raceprep/rp_test.jbeam').read_text()
            self.assertIn('"information": {"value":500,"name": "Sport"}', text)
            self.assertIn('"value": 999', text)
            # idempotent: nothing re-priced
            counts = part_prices.apply(root, {'economy': 10000}, TABLE)
            self.assertEqual(counts['injected'], 0)

    def test_default_car_value(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self.make_tree(tmp)
            part_prices.apply(root, {}, TABLE)
            text = (root / 'vehicles/economy/raceprep/rp_test.jbeam').read_text()
            self.assertIn('"value":%d' % (TABLE['defaultCarValue'] * 0.05), text)


class Frozen(unittest.TestCase):
    def test_frozen_generator_finds_the_table(self):
        # 2.39.2: the frozen generator keeps data under _internal/tools; the table
        # used to be looked up next to the module (_internal/) and startup failed
        import subprocess
        with tempfile.TemporaryDirectory() as tmp:
            tools = Path(tmp) / 'tools'
            tools.mkdir()
            (tools / 'part_prices.json').write_text((ROOT / 'tools/part_prices.json').read_text())
            code = ('import sys; sys.frozen = True; sys._MEIPASS = sys.argv[1]; '
                    'sys.path.insert(0, sys.argv[2]); import part_prices; '
                    'print(part_prices.TABLE_PATH); part_prices.load_table()')
            out = subprocess.run([sys.executable, '-I', '-c', code, tmp, str(ROOT / 'tools')],
                                 capture_output=True, text=True)
            self.assertEqual(out.returncode, 0, out.stderr)
            self.assertEqual(Path(out.stdout.strip()), tools / 'part_prices.json')


if __name__ == '__main__':
    unittest.main()
