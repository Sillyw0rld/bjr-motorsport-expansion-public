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
const vm={radarEnabled:false,radarPosition:'centre',radarOpacity:75,radarSize:175,radarHeight:65};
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
// a save from before 2.41.0 has no size or height: the new defaults apply
check(vm.radarSize===175&&vm.radarHeight===65,'old save: default size 175 % and height 65 %');
// saved size and height are kept, within their limits
s=store({'raceprep.radarDefaultOn':'1','raceprep.radar':'true','raceprep.radarDisplay':'{"position":"right","opacity":80,"size":120,"height":10}'});vm.loadRadarPrefs(s);
check(vm.radarSize===120&&vm.radarHeight===10,'saved size and height kept');
s=store({'raceprep.radarDefaultOn':'1','raceprep.radar':'true','raceprep.radarDisplay':'{"position":"right","opacity":80,"size":900,"height":-5}'});vm.loadRadarPrefs(s);
check(vm.radarSize===250&&vm.radarHeight===0,'size and height kept within 100-250 % and 0-85 %');
s=store({'raceprep.radarDefaultOn':'1','raceprep.radar':'true','raceprep.radarDisplay':'{"position":"right","opacity":80,"size":50,"height":99}'});vm.loadRadarPrefs(s);
check(vm.radarSize===100&&vm.radarHeight===85,'size at least 100 %, height at most 85 %');
console.log('ok');
"""
    out = subprocess.run(["node", "-e", script], capture_output=True, text=True)
    assert out.returncode == 0 and out.stdout.strip() == "ok", out.stderr or out.stdout


def test_radar_shows_cars_earlier_and_sits_higher():
    """Owner 2026-12-21: cars showed a bit late, and the radar was small and
    low on the screen."""
    js = (ROOT / "client/ui/modModules/raceprepBJR/raceprepBJR.js").read_text()
    start = js.index("const RacePrepRadarFrame=")
    end = js.index("mod.component('bjRacePrep'", start)
    style = js[js.index("    vm.radarStyle="):]
    style = style[:style.index("\n")]
    script = js[start:end] + r"""
const check=(c,msg)=>{if(!c)throw new Error(msg);};
// two 2 m x 4.5 m cars: the outlines are 4.92 m closer than the centres
const car=(y,gap)=>({centerX:0,centerY:y,centerZ:0,sizeX:2,sizeY:4.5,sizeZ:1.5,rotX:0,type:'vehicle',proximityDistance:gap});
const frame=objs=>RacePrepRadarFrame({playerVehicleId:1,objects:Object.assign({'1':car(0)},objs)});
const level=(y,gap)=>{const f=frame({'2':car(y,gap)});return f.cars.length?f.cars[0].level:0;};
check(level(4.92+18)===1,'18 m gap: shown (was hidden beyond 13 m)');
check(level(4.92+21)===0,'21 m gap: not shown');
check(level(4.92+6)===2,'6 m gap: amber (was white beyond 5 m)');
check(level(4.92+8)===1,'8 m gap: white');
check(level(4.92+0.5,1.0)===3,'almost touching: red');
const far=frame({'2':car(4.92+19.9)}).cars[0];
check(Math.abs(far.y)<=39&&Math.abs(far.y)>30,'a car at the edge of the range sits at the edge of the radar');
const side=frame({'2':Object.assign(car(0),{centerX:-17})}).cars[0];
check(side.x>30&&side.x<36&&side.y===0,'a car 17 m to the side sits inside the radar, scaled to the 20 m range');
const vm={radarSize:175,radarHeight:65,radarAlpha:()=>0.75};
""" + style + r"""
let st=vm.radarStyle();
check(st.width==='196px'&&st.bottom==='max(28px, calc(65% - 98px))'&&st.opacity===0.75,'default: 196 px wide, centre 65 % up the screen');
vm.radarSize=100;vm.radarHeight=0;st=vm.radarStyle();
check(st.width==='112px'&&st.bottom==='max(28px, calc(0% - 56px))','smallest and lowest: the original size and spot');
console.log('ok');
"""
    out = subprocess.run(["node", "-e", script], capture_output=True, text=True)
    assert out.returncode == 0 and out.stdout.strip() == "ok", out.stderr or out.stdout


if __name__ == "__main__":
    test_radar_switched_on_once_then_player_choice_kept()
    test_radar_shows_cars_earlier_and_sits_higher()
    print("PASS: proximity radar on once for everyone, then the player's choice; earlier, bigger and higher")
