-- SPDX-License-Identifier: AGPL-3.0-or-later
-- GE-side statics collection lifecycle: errors, stale replies, timeouts and
-- resets must produce a bounded status — never an endless silent "collecting".
package.path='client/lua/?.lua;'..package.path
local function clone(t) local out={} for k,v in pairs(t) do out[k]=type(v)=='table' and clone(v) or v end return out end
deepcopy=clone
tableMergeRecursive=function(a,b) for k,x in pairs(b) do a[k]=x end return a end
local logs={}
log=function(level,cat,msg) logs[#logs+1]=tostring(level)..':'..tostring(msg) end
serialize=function(t) return '{}' end
jsonReadFile=function(path)
 if path:find('ratings%-seed') then
  -- minimal live constants: performance only needs params (cornering/braking/accel)
  return {entries={},constants={rawRevision='test',
   params={cornering={1.0,0.95,0.35,1.0},braking={1.15,0.9},accel={0.92,0.6,1.05}}}}
 end
end
readFile=function(path)
 local f=io.open('client'..path) or io.open('.'..path)
 if not f then return nil end local s=f:read('*a') f:close() return s
end
local cmds={}
local veh={JBeam='hawk_viviv_si',queueLuaCommand=function(self,s) cmds[#cmds+1]=s end}
local function lastToken() return cmds[#cmds] and cmds[#cmds]:match(',%s*"(.-)"%)%s*$') end
getObjectByID=function() return veh end
core_vehicles={getConfig=function() return {Drivetrain='AWD'} end}
local vd={model='hawk_viviv_si',activeParts={}}
local data={vdata=vd,config={partsTree={},partConfigFilename='vehicles/hawk_viviv_si/rp_c1.pc',vars={}}}
local dataOk=true
core_vehicle_manager={getVehicleData=function() return dataOk and data or nil end}
extensions={}
TriggerServerEvent=nil
local ownState={}
-- module dependency stubs: the stats lifecycle under test never reaches these
package.loaded['ge/extensions/raceprep/platform']={get=function() return nil end,isBJR=function() return false end}
package.loaded['ge/extensions/raceprep/frontend']={isCareer=function() return true end,
 host=function() return {own=function(id) return ownState[id]~=false end,saveContext=function() return 'p','path' end,ready=function() return true end} end}
package.loaded['ge/extensions/raceprep/net']={on=function() end,send=function() end}
package.loaded['ge/extensions/raceprep/upgrades']={catalog={parts={},stocks={}}}
package.loaded['ge/extensions/raceprep/ratingShadow']={build=function() return {shadow=true} end}
package.loaded['ge/extensions/raceprep/nativeEnginePotential']={reference=function() return nil end}
package.loaded['ge/extensions/raceprep/nativeAero']={lookup=function() return nil end}
package.loaded['common/raceprep/engineSelection']={info=function() return nil end,settings=function() return {} end}
package.loaded['jbeam/loader']={loadJbeam=function(id) return {vdata={model='hawk_viviv_si',activeParts={},wheels={},powertrain={}}} end}
local R=dofile('client/lua/ge/extensions/raceprepRatings.lua')
local function pumps(n,dt) for _=1,n do R.onUpdate(dt or 1) end end

-- 1) request queued, reply error -> status + recorded failure, no retry
R.getStats(5)
assert(#cmds==1,'statics request queued to the vehicle VM')
R.onStatic(5,lastToken(),{error='Empty camso torque curve for mainEngine: unsupported throttle-map convention'})
assert(R.statuses[5] and R.statuses[5]:find('Statics'),'failure sets a bounded status: '..tostring(R.statuses[5]))
local found=false for _,l in ipairs(logs) do if l:find('camso torque curve') then found=true end end
assert(found,'the actual error text reaches the log')
assert(not R.getStats(5),'failed revision returns nil, not a new request')
assert(#cmds==1,'no re-request while the revision is unchanged')

-- 2) same error on a NEW vehicle revision retries naturally (parts/config change)
vd={model='hawk_viviv_si',activeParts={}}
data.vdata=vd
R.getStats(5)
assert(#cmds==2,'a changed revision re-requests collection')
R.onStatic(5,lastToken(),{error='boom2'})
assert(#cmds==2,'second failure also bounds the queue')

-- 3) successful reply after a failure: fresh revision -> real statics land
vd={model='hawk_viviv_si',activeParts={}}
data.vdata=vd
R.getStats(5);assert(#cmds==3)
local st={mass=1400,comY=-0.4,
 wheels={{name='FL',y=1.3,radius=.32,tireWidth=.245,noLoadCoef=1.4,brakeTorque=4200},
  {name='FR',y=1.3,radius=.32,tireWidth=.245,noLoadCoef=1.4,brakeTorque=4200},
  {name='RL',y=-1.4,radius=.32,tireWidth=.245,noLoadCoef=1.4,brakeTorque=4200},
  {name='RR',y=-1.4,radius=.32,tireWidth=.245,noLoadCoef=1.4,brakeTorque=4200}},
 engines={{name='mainEngine',type='camsoEngine',maxRPM=10400,maxPowerRPM=8000,
  torque={{0,0},{800,190},{3000,320},{6000,300},{10400,210}}},
  {name='frontMotor',type='electricMotor',maxRPM=19314,maxPowerRPM=7000,
   torque={{0,111},{7000,110},{19314,13}}}},
 gearboxes={{name='gearbox',forward={3.9,2.6,1.9,1.4,1.1,0.9},type='manualGearbox'}},
 finalDrives={{name='frontDiff',ratio=3.9}},drive='AWD',drive_,shift={highShiftUpRPM=9500},
 aero={vehicleArea=2.0},engineKind={kind='unknown',supported=false}}
R.onStatic(5,lastToken(),st)
assert(R.getCarData(5),'successful statics are cached for consumers')
local vals=R.getStats(5)
assert(type(vals)=='table','performance values published after success')
assert(#cmds==3,'no further requests once statics exist')

-- 4) stale reply (car changed mid-collection) is rejected and re-collected
vd={model='hawk_viviv_si',activeParts={}}
data.vdata=vd
R.getStats(6);assert(#cmds==4)
vd={model='hawk_viviv_si',activeParts={'rp_tyre_x'}} -- rebuild during the flight
data.vdata=vd
R.onStatic(6,lastToken(),{error='late failure'})
assert(not R.statuses[6] or not tostring(R.statuses[6]):find('late failure'),'stale reply does not set status')
R.getStats(6)
assert(#cmds==5,'new revision re-requests instead of accepting the stale reply')

-- 5) evaluation failure (bad statics shape) -> bounded status, not a loop
vd={model='hawk_viviv_si',activeParts={}}
data.vdata=vd
R.getStats(7);assert(#cmds==6)
R.onStatic(7,lastToken(),{mass=1400,wheels={},engines={}}) -- buildCar: no wheels
assert(R.statuses[7] and R.statuses[7]:find('evaluation'),'evaluation failure sets status: '..tostring(R.statuses[7]))
R.getStats(7)
assert(#cmds==6,'evaluation failure does not retry forever')

-- 6) unanswered requests time out and stop re-queuing
R.getStats(8);assert(#cmds==7)
for i=1,14 do pumps(30,0.2) R.getStats(8) end
assert(#cmds<=19 and R.statuses[8] and R.statuses[8]:find('timed out'),
 'unanswered requests bound at ~60 s: '..tostring(#cmds)..' cmds, status '..tostring(R.statuses[8]))
local before=#cmds
for i=1,10 do pumps(30,0.2) R.getStats(8) end
assert(#cmds==before,'after timeout the revision stays tombstoned')

-- 7) respawn clears every record for the id (lifecycle reset)
R.onVehicleSpawned(8)
assert(R.statuses[8]==nil,'respawn clears the failure status')
R.getStats(8)
assert(#cmds==before+1,'respawned vehicle re-collects fresh')

-- 8) pending->collect: vehicle data arriving late (A's Automation spawn shape)
-- retries for a bounded window instead of silently dropping the car forever
local gateLogs=#logs
dataOk=false
R.onVehicleSpawned(9)
pumps(6,0.5) -- pending fires repeatedly while getVehicleData is still nil
assert(R.vehicles[9]==nil,'identity-less vehicle is not tracked yet')
assert(#cmds==before+1,'no veh command while data is pending')
dataOk=true -- vdata lands a second later, as for a heavy Automation compile
pumps(6,0.5)
assert(R.vehicles[9]~=nil,'collect recovers once vehicle data exists')
local dispatched=false
for i=before+2,#cmds do if cmds[i]:find('raceprepRating%.collect') then dispatched=true end end
assert(dispatched,'rating collect reaches the vehicle VM once data resolves')
dataOk=true

-- 9) persistent non-local vehicle: bounded retries end in an explicit status
ownState[10]=false
R.onVehicleSpawned(10)
pumps(90,0.5) -- ~45 s of frames: give-up deadline is 30 s
assert(R.statuses[10] and tostring(R.statuses[10]):find('not a local vehicle'),
 'persistent non-local vehicle ends in an explicit status: '..tostring(R.statuses[10]))
R.getStats(10)
assert(tostring(R.statuses[10]):find('local'),'statics gate reports the same cause')
ownState[10]=nil
print('statics collector: error surfacing, revision retries, stale rejection, evaluation failure, timeout bound, lifecycle reset and spawn-lag recovery passed')
