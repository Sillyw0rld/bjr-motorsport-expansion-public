#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""Bake career prices into the shipped native upgrade parts (client/native).

Native parts are generated once and shipped ready-made; pricing needs each
stock car's value, read from the BeamNG install's vehicle zips (median of the
config Values in each vehicles/<model>/info_*.json). Run when the price table
or the native parts change:

    python3 -I tools/price_native_parts.py --vehicles <BeamNG>/content/vehicles
"""
import argparse
import json
import statistics
import sys
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import part_prices  # noqa: E402

ROOT = HERE.parent
NATIVE = ROOT / 'client/native'
NATIVE_PARTS = ROOT / 'client/lua/ge/extensions/raceprep/native-parts.json'


def native_car_values(vehicles_dir):
    """model -> median config Value across the stock zip's info_*.json files."""
    values = {}
    for zpath in sorted(Path(vehicles_dir).glob('*.zip')):
        model = zpath.stem
        try:
            archive = zipfile.ZipFile(zpath)
        except zipfile.BadZipFile:
            continue
        found = []
        for member in archive.namelist():
            if (member.startswith('vehicles/%s/info_' % model)
                    and member.endswith('.json')):
                try:
                    info = json.loads(archive.read(member))
                    value = float(info.get('Value') or 0)
                except (ValueError, TypeError, KeyError):
                    continue
                if value > 0:
                    found.append(value)
        if found:
            values[model] = statistics.median(found)
    return values


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--vehicles', type=Path, required=True,
                        help='BeamNG content/vehicles folder (the stock car zips)')
    parser.add_argument('--prices', type=Path, help='price table (default tools/part_prices.json)')
    args = parser.parse_args()
    table = part_prices.load_table(args.prices)
    car_values = native_car_values(args.vehicles)
    print(f'{len(car_values)} stock vehicles valued')
    parts = json.loads(NATIVE_PARTS.read_text()).get('parts') or {}
    counts = part_prices.apply(NATIVE, car_values, table, parts=parts, swaps={})
    print(f"native part prices: {counts['injected']} valued, {counts['kept']} kept "
          f"({counts['parts']} parts)")


if __name__ == '__main__':
    main()
