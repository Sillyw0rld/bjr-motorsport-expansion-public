# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""Execute the actual HUD visibility predicates without a game/browser process."""
import re
import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

class PitHud(unittest.TestCase):
    @unittest.skipUnless(shutil.which('node'), 'Node unavailable')
    def test_native_pit_controls_stay_visible(self):
        source = (ROOT / 'client/ui/modModules/raceprepBJR/raceprepBJR.js').read_text()
        predicates = '\n'.join(re.search(r'vm\.' + name + r'=.*?;', source).group(0)
                               for name in ('raceHudShown', 'sessionHudShown', 'syncNativeHUD'))
        script = """
const assert=require('assert');
let hidden=false;
const document={body:{classList:{toggle:(name,value)=>{hidden=value;}}}};
const vm={open:false,driving:{active:true},hud:{active:true,self:{}},hudVisible:true,towerVisible:true};
""" + predicates + """
vm.syncNativeHUD();assert(hidden && vm.raceHudShown());
vm.hud.pits=true;vm.syncNativeHUD();assert(!hidden && !vm.raceHudShown());
vm.driving.practice={id:'practice'};assert(!vm.sessionHudShown());
vm.hud=null;vm.syncNativeHUD();assert(!hidden && vm.sessionHudShown());
vm.open=true;assert(!vm.raceHudShown() && !vm.sessionHudShown());
"""
        subprocess.run(['node', '-e', script], check=True)

if __name__ == '__main__':
    unittest.main()
