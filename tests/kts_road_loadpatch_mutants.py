#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""Run focused mutations against the stock KTS load patch."""
import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('mutation_runner', ROOT / 'tools/mutate.py')
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
FILE = 'client/lua/vehicle/extensions/auto/raceprepKtsRoadLoad.lua'
TEST = ['tests/test_kts_road_loadpatch.lua']
runner.MUTANTS = [
    ('kts-solo-bridge-not-loaded', 'client/lua/ge/extensions/roadTemperature.lua',
     """vehicle:queueLuaCommand('extensions.load("raceprepKTS")')""",
     '-- skip solo bridge activation', ['tests/test_kts_singleplayer.lua']),
    ('kts-solo-rubber-direct-stock-call', 'client/lua/ge/extensions/raceprep/rubberLine.lua',
     "local e=extensions.raceprepKTS if e and e.setRubberGrip then e.setRubberGrip({'..table.concat(rows",
     "local e=extensions.luukstyrethermalsandwear if e and e.setRubberGrip then e.setRubberGrip({'..table.concat(rows",
     ['tests/test_kts_singleplayer.lua']),

    ('kts-patch-no-hash-gate', FILE, 'local patch=versions[hash]',
     'local _,patch=next(versions)', TEST),
    ('kts-patch-ambient-follows-road', FILE,
     'replacement="    ENV_TEMP = ambientC',
     '''replacement="    ENV_TEMP = rawget(_G, 'rpKtsModeledRoadC') or ambientC''', TEST),
    ('kts-patch-allows-duplicate-anchors', FILE,
     'not first or source:find(patch.anchor,first+1,true)', 'not first', TEST),
]

if __name__ == '__main__':
    raise SystemExit(runner.main())
