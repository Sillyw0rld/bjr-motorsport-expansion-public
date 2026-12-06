-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
package.path='client/lua/?.lua;'..package.path
-- Spawn vehicle lag (2026-10-17): building selector tiles compiled each
-- rated config's jbeam on every getModel call. Now never during tile
-- building: resolved once per config in the background, then cached.
local function clone(t) local out={} for k,v in pairs(t) do out[k]=type(v)=='table' and clone(v) or v end return out end
deepcopy=clone
serialize=function() return "{}" end
local identity=require('ge/extensions/raceprep/ratingIdentity')
local parts={['/main']='car_body',['/main/engine']='engine_x'}
local key=identity.key('m','c',parts)
local loads=0
package.loaded['jbeam/loader']={loadJbeamOnlyConfig=function() loads=loads+1;return {partsTree={chosenPartName='car_body',children={engine={chosenPartName='engine_x',children={}}}}} end}
jsonReadFile=function(path)
 if path:find('ratings%-seed') then return {entries={},constants={}} end
 if path:find('%.pc$') then return {parts={}} end
 return nil
end
readFile=function() return '{}' end
local decoded={full={entries={[key]={model='m',config='c',pi=600,class='B',source='computed',nativeEngineScales={mainEngine=.8},enginePotential=identity.hash({enginePotential='2.33.0:'..require('ge/extensions/raceprep/bjr/setupLibrary').signature(require('common/raceprep/engineSelection').settings())}),parts=parts}},constants={},vehicles={}}}
jsonDecode=function(s) return decoded[s] or {models={}} end
identity.flatten=function() return parts end -- the stub tree flattens to these parts
local model={model={key='m',default_pc='c',Name='Model M'},configs={c={key='c',model_key='m',Name='Config C'}}}
core_vehicles={getModel=function() return model end}
local R=dofile('client/lua/ge/extensions/raceprepRatings.lua')
R.onRatings('full')
assert(pcall(R.decorateSelector))
for _=1,50 do core_vehicles.getModel('m') end
assert(loads==0,'no jbeam compile while the selector builds tiles (was once per getModel call)')
assert(R.resolvePending()==1,'the config waits in the background queue once')
assert(R.resolveNext()==true and loads==1)
core_vehicles.getModel('m')
assert(model.configs.c.Name:find('%[B 600%]'),'label appears once resolved: '..model.configs.c.Name)
for _=1,50 do core_vehicles.getModel('m') end
assert(loads==1 and R.resolvePending()==0,'cached: never compiled again')
print('PASS: selector tiles never compile jbeam; each config resolved once in the background')

-- F3: spawning a car whose rating is already known publishes it without
-- running synchronous loadJbeam or raceprepRating.collect; onStatic only
-- bumps catalogRevision when entries actually change.
do
 local fullLoads,queuedCmds,published=0,{},{}
 package.loaded['jbeam/loader'].loadJbeam=function() fullLoads=fullLoads+1;return {vdata={nodes={},wheels={},powertrain={}}} end
 local bundle={vdata={model='m',activeParts=parts},config={partConfigFilename='vehicles/m/c.pc'}}
 core_vehicle_manager={getVehicleData=function(id)return bundle end}
 getObjectByID=function(id) return {getID=function() return id end,queueLuaCommand=function(_,cmd) queuedCmds[#queuedCmds+1]=cmd end} end
 MPVehicleGE={getVehicleByGameID=function(id) return {isLocal=true,serverVehicleString='1-'..id,ownerID=1} end}
 jsonEncode=function(t) return t end
 TriggerServerEvent=function(ev,payload) published[#published+1]={ev=ev,payload=payload} end
 package.loaded['ge/extensions/raceprep/net']={send=TriggerServerEvent}
 require('common/raceprep/engineSelection').catalog().nativeEngines={engine_x={native=true}}
 R.onVehicleSpawned(10)
 local revBefore=R.catalogRevision
 assert(R.getLiveCarData(10)==nil and #queuedCmds==0,'native live power waits until cached scaling is queued')
 R.onUpdate(1.5)
 assert(R.getLiveCarData(10)==nil)
 local token=queuedCmds[#queuedCmds]:match('snapshot%(%"([^%"]+)%"%)')
 assert(token,'snapshot is queued after applying the cached scale')
 R.onLiveSnapshot(10,token,{hp=999})
 assert(R.getLiveCarData(10).hp==999)
 assert(fullLoads==0,'known rating: no synchronous loadJbeam on spawn')
 local scaled=false;for _,cmd in ipairs(queuedCmds)do if cmd:find('applyNativeScales',1,true)then scaled=true end end;assert(scaled,'known native rating reapplies its canonical scale without collecting again')
 for _,cmd in ipairs(queuedCmds) do assert(not cmd:find('raceprepRating%.collect'),'known rating: no collect command on spawn') end
 assert(#published==1 and published[1].ev=='RacePrepComputedRating' and published[1].payload.key and published[1].payload.parts==nil,'known rating published immediately (short report by key)')
 R.onStatic(10,'stale-token',{mass=1200})
 assert(R.catalogRevision==revBefore,'catalogRevision not bumped when entries do not change')
 print('PASS: spawning a known car publishes its rating without loadJbeam/collect; catalogRevision guarded')
end

-- 2026-10-18 zlib warnings: a rating the server never confirms (e.g. a tuning
-- share that comes back as a slightly different float) re-sent the full parts
-- list every 5 s. An identical report now goes out at most once a minute.
do
 local published={}
 TriggerServerEvent=function(ev,payload) if ev=='RacePrepComputedRating' then published[#published+1]=payload end end
 AddEventHandler=function() end
 BJI={CLIENT_READY=true}
 for _=1,11 do R.onUpdate(5.1) end -- 56 s, server never confirms
 assert(#published<=1,'unconfirmed rating re-sent '..#published..' times in 56 s (limit: once a minute)')
 for _=1,2 do R.onUpdate(5.1) end -- past 60 s
 assert(#published<=2,'at most one more report after a minute')
 print('PASS: unconfirmed rating reports limited to one a minute (no 5 s parts-list resend)')
end

-- Walking creates a BeamNG vehicle object. Neither spawn nor direct UI
-- statics should send the avatar into the engine normalizer.
do
 local normal=core_vehicle_manager.getVehicleData(10)
 local avatar={vdata={model='unicycle',activeParts={drive='electricServo'}},config={vars={}}}
 local data={[10]=normal,[20]=avatar}
 local queued,physical,reported={},{},{}
 core_vehicle_manager.getVehicleData=function(id) return data[id] end
 for _,id in ipairs{10,20,21,22} do
  physical[id]={JBeam=id==20 and 'unicycle' or nil,
   getID=function() return id end,
   queueLuaCommand=function(_,cmd)
    queued[id]=queued[id] or {}
    table.insert(queued[id],cmd)
   end}
 end
 physical[21].JBeam='unicycle' -- object identity present before compiled data
 getObjectByID=function(id) return physical[id] end
 getAllVehicles=function() return {physical[20],physical[21]} end
 log=function(_,_,message) reported[#reported+1]=message end
 R.onVehicleSpawned(20)
 R.onVehicleSpawned(21)
 R.onVehicleSpawned(22) -- identity still pending
 R.onExtensionLoaded()
 data[22]=avatar
 assert(R.getStats(20)==nil and R.getCarData(20)==nil and R.getLiveCarData(20)==nil)
 assert(select(2,R.getVehicle(20))==nil)
 R.onUpdate(2)
 assert(R.getStats(21)==nil and R.getLiveCarData(21)==nil)
 for _,id in ipairs{20,21,22} do
  assert(not queued[id] and not R.statuses[id] and not R.vehicles[id],
      'walking avatar must not queue or publish a status')
 end
 assert(#reported==0,'skip must be silent')
 R.onVehicleSpawned(10)
 R.onUpdate(2)
 assert(queued[10] and #queued[10]>0 and R.getVehicle(10).pi==600,
     'the same collector still processes real-car spawns')
 print('PASS: walking avatar skipped at spawn, late identity, extension load and direct queries')
end
