-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
package.path='client/lua/?.lua;'..package.path
jsonReadFile=function(path) return path:find('upgrade%-parts') and {parts={},stocks={}} or {models={}} end
readFile=function() return '{}' end
jsonDecode=function() return {models={}} end
local defs={
 {'etki_flywheel','stock_flywheel','Flywheel',true},
 {'car_engine','engine_stock','Engine',true},
 {'car_transmission','gear_stock','Transmission',true},
 {'car_differential_R','diff_open','Rear differential',true},
 {'car_spring_F','spring_stock','Front springs',true},
 {'car_brake_F','brake_stock','Front brakes',true},
 {'car_wheel_F','wheel_stock','Front wheels',true},
 {'tire_F_16x7','tire_stock','Front tyres',true},
 {'car_wing_R','','Rear wing',false},
 {'vivace_speedlimit','vivace_speedlimit_250','Speed Limiter',true},
 {'car_abs','','ABS controller',false},
 {'car_swing_arm_R','arm_stock','Rear suspension arm',true},
}
local choices={etki_flywheel={'stock_flywheel','sport_flywheel'},car_engine={'engine_stock','engine_v8'},car_transmission={'gear_stock','gear_race'},
 car_differential_R={'diff_open','diff_lsd'},car_spring_F={'spring_stock','spring_race'},
 car_brake_F={'brake_stock','brake_race'},car_wheel_F={'wheel_stock','wheel_wide'},
 tire_F_16x7={'tire_stock','tire_race'},car_wing_R={'wing_sport','wing_race'},
 vivace_speedlimit={'vivace_speedlimit_250','vivace_speedlimit_off'},
 car_abs={'abs_factory'},car_swing_arm_R={'arm_stock','arm_heavy'}}
local tree={chosenPartName='car',children={}}
local slots={}
for _,def in ipairs(defs) do
 slots[#slots+1]={name=def[1],default=def[2],description=def[3],coreSlot=def[4]}
 tree.children[def[1]]={id=def[1],chosenPartName=def[2],children={}}
end
local d={config={model='native_car',partsTree=tree,vars={['$tirepressure_F']=27,['$lsdpreload_R']=60}},
 vdata={model='native_car',powertrain={{type='combustionEngine'}},activePartsData={car={slots2=slots}}}}
core_vehicle_manager={getVehicleData=function() return d end}
local applied,restored
extensions={core_vehicle_partmgmt={setPartsTreeConfig=function(t) applied=t end,setConfigVars=function(v) restored=v end}}
local U=require('ge/extensions/raceprep/upgrades')
local rows=U.list(1,function(slot) return choices[slot.name] or {} end)
local bySlot={} for _,row in ipairs(rows) do bySlot[row.slot]=row end
for _,slot in ipairs({'car_engine','car_transmission','car_differential_R','car_spring_F','car_brake_F','car_wheel_F','tire_F_16x7','car_wing_R'}) do
 assert(bySlot[slot] and #bySlot[slot].options>=2,'Missing factory choices: '..slot)
end
assert(bySlot.etki_flywheel.group=='engine','Flywheel belongs under Engine')
assert(bySlot.car_wheel_F.group=='tyres' and bySlot.tire_F_16x7.group=='tyres')
local limiter=bySlot.vivace_speedlimit
assert(limiter and limiter.group=='engine','Missing native factory speed limiter in Engine')
assert(#limiter.options==2 and limiter.current=='vivace_speedlimit_250')
local offered={}
for _,o in ipairs(limiter.options) do offered[o.name]=true end
assert(offered.vivace_speedlimit_off and offered.vivace_speedlimit_250 and not offered[''],'Use compatible parts for the core limiter slot')
assert(bySlot.car_wing_R.group=='aero' and bySlot.car_wing_R.options[1].name=='','Real wing slot supports None')
assert(not bySlot.car_swing_arm_R or bySlot.car_swing_arm_R.group~='aero','Swing arm is not a wing')
assert(not bySlot.car_abs,'No new ABS upgrade category is invented')
assert(U.apply(1,bySlot.car_differential_R,'diff_lsd',{pi=350,class='C'}))
assert(applied.children.car_differential_R.chosenPartName=='diff_lsd')
d.config.partsTree=applied
assert(U.undo(1) and applied.children.car_differential_R.chosenPartName=='diff_open')
assert(restored['$lsdpreload_R']==60 and restored['$tirepressure_F']==27,'Undo retains previous native tuning')
local allowed,reason=U.allowed('drivetrain',{parts={drivetrain='stock'}},false,true)
assert(not allowed and reason:find('Factory parts only'),'Rules still prevent non-factory configurations')
local rules=require('ge/extensions/raceprep/partsRules')
extensions.core_vehicle_manager=core_vehicle_manager
d.config.partsTree=applied
assert(rules.groupOf('MOD_FLYWHEEL_V8',true)=='engine')
d.config.partsTree=U.changedTree(applied,{'etki_flywheel'},'sport_flywheel')
assert(rules.violation(1,{parts={engine='stock'}}),'Changed flywheel must obey engine rules')
assert(not rules.violation(1,{parts={tyres='stock'}}),'Tyre rules must ignore flywheels')
d.config.partsTree=applied
d.config.partsTree.children.car_wing_R.chosenPartName='wing_race'
assert(rules.violation(1,{aero=false}),'Native factory wing changes obey stock-aero race rules')
assert(rules.groupOf('car_wing_R')==nil,'Automation/default grouping path stays unchanged')
assert(rules.groupOf('vivace_speedlimit',false)==nil,'Leave Automation slots unchanged')
assert(rules.groupOf('car_speedlimit_light',true)==nil,'Do not expose ancillary slots')
assert(not rules.violation(1,{parts={engine='stock'}}))
assert(U.apply(1,limiter,'vivace_speedlimit_off',{pi=704,class='S'}))
d.config.partsTree=applied
assert(applied.children.vivace_speedlimit.chosenPartName=='vivace_speedlimit_off')
assert(rules.factoryPart(1,'vivace_speedlimit')=='vivace_speedlimit_250')
assert(rules.violation(1,{parts={engine='stock'}}),'Factory engine restrictions include the changed speed limiter')
assert(U.undo(1))
d.config.partsTree=applied
assert(applied.children.vivace_speedlimit.chosenPartName=='vivace_speedlimit_250')
assert(not rules.violation(1,{parts={engine='stock'}}))
-- EVs use the same real chassis/brake/tyre compatibility path.
d.vdata.powertrain={{type='electricMotor'}}
local ev=U.list(1,function(slot) return choices[slot.name] or {} end)
assert(#ev>=8,'Native EV retains factory parts')
print('PASS: real native factory engine/driveline/suspension/brakes/wheels/tyres/aero, optional None, Undo/settings and rules; no ABS invention')
