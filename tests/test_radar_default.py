# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""BJR:ME proximity radar: on once for everyone (owner 2026-12-05), then the
player's own choice sticks."""
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def test_radar_switched_on_once_then_player_choice_kept():
    js = (ROOT / "client/ui/modModules/raceprepBJR/raceprepBJR.js").read_text()
    start = js.index("    vm.loadRadarPrefs=")
    end = js.index("    try{vm.loadRadarPrefs(localStorage);}catch(_){}", start)
    script = r"""
const vm={radarEnabled:false,radarPosition:'centre',radarOpacity:75};
const store=init=>{const m=Object.assign({},init);return {m,getItem:k=>k in m?m[k]:null,setItem:(k,v)=>{m[k]=String(v);}};};
""" + js[start:end] + r"""
const check=(c,msg)=>{if(!c)throw new Error(msg);};
// new player: on, centre
let s=store({});vm.loadRadarPrefs(s);
check(vm.radarEnabled===true&&vm.radarPosition==='centre'&&s.m['raceprep.radarDefaultOn']==='1','new player: radar on, centre');
// player whose window saved "off" before this version: switched on once
s=store({'raceprep.radar':'false'});vm.radarEnabled=false;vm.loadRadarPrefs(s);
check(vm.radarEnabled===true&&s.m['raceprep.radar']==='true','old saved off: switched on once');
// after the switch, turning it off sticks
s.m['raceprep.radar']='false';vm.loadRadarPrefs(s);
check(vm.radarEnabled===false,'player turned it off afterwards: stays off');
// a saved position and brightness are kept
s=store({'raceprep.radarDefaultOn':'1','raceprep.radar':'true','raceprep.radarDisplay':'{"position":"left","opacity":60}'});vm.loadRadarPrefs(s);
check(vm.radarEnabled===true&&vm.radarPosition==='left'&&vm.radarOpacity===60,'saved display kept');
console.log('ok');
"""
    out = subprocess.run(["node", "-e", script], capture_output=True, text=True)
    assert out.returncode == 0 and out.stdout.strip() == "ok", out.stderr or out.stdout


if __name__ == "__main__":
    test_radar_switched_on_once_then_player_choice_kept()
    print("PASS: proximity radar on once for everyone, then the player's choice")
