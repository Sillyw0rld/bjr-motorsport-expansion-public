-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
local A=dofile('server/RacePrep/BJRApi.lua')
local h=A.pitHistory()
h.remember({sessionId='one',phaseIndex=2,lap=2,racer={id=1,racerKey='stable'}},true)
-- Reconnect: same racer key, different current player ID. Concurrent sessions
-- and later phases must not inherit this driver's qualifying pit laps.
local r={id=9,racerKey='stable',finished=true,totalMs=180000,laps={{lap=1,timeMs=61000,sectorsMs={30000,31000}},{lap=2,timeMs=58000,sectorsMs={28000,30000}},{lap=3,timeMs=59000,sectorsMs={29000,30000}}}}
local d={sessionId='one',phaseIndex=2,results={r}}
h.annotate(d);assert(#r.pitLaps==2)
local view=A.qualifyingView({{phase={name='Qualifying'},results={r}}})
assert(view.rows[1].best==61000,'pit lap and following lap cannot set the qualifying grid')
local converted=A.result(d)
assert(converted.rows[1].total==180000 and converted.rows[1].lapList[2].pit and converted.rows[1].lapList[3].invalid,'race total retained, laps flagged')
local Host=dofile('server/RacePrep/BJRHost.lua')
Host.results(converted,{trackLimits='off'})
assert(converted.rows[1].best.time==61000 and converted.rows[1].theoretical==61000,'pit laps never become fastest or theoretical sectors even with track limits off')
local nextPhase={sessionId='one',phaseIndex=3,results={{racerKey='stable'}}};h.annotate(nextPhase);assert(not nextPhase.results[1].pitLaps)
local concurrent={sessionId='two',phaseIndex=2,results={{racerKey='stable'}}};h.annotate(concurrent);assert(not concurrent.results[1].pitLaps)
-- Full-sync evidence covers an API/plugin restart or an entry missed before boot.
h.sync({{sessionId='one',phaseIndex=2,racers={{id=9,racerKey='stable',pitLaps={1,2,3}}}}})
h.annotate(d);assert(#r.pitLaps==3)
assert(A.qualifyingView({{phase={name='Qualifying'},results={r}}}).rows[1].best==nil,'all pit laps means no qualifying time')
h.sync({});local cleared={sessionId='one',phaseIndex=2,results={{racerKey='stable'}}};h.annotate(cleared);assert(not cleared.results[1].pitLaps,'ended sessions pruned')
h.remember({sessionId='one',phaseIndex=2,lap=1,racer={racerKey='stable'}},true);h.clear('one');h.annotate(cleared);assert(not cleared.results[1].pitLaps)
-- The actual BJR host boundary cedes grid fuel only in pit-enabled sessions.
package.path='client/lua/?.lua;'..package.path
local H=require('ge/extensions/raceprep/bjr/host')
beamjoy_raceRunner={session={settings={pits=true},state='COUNTDOWN'}};assert(H.pitFuelManaged())
beamjoy_raceRunner.session.settings.pits=false;assert(not H.pitFuelManaged())
-- KTS remains optional. Use only its exported snapshot/restore functions.
local k=dofile('client/lua/vehicle/extensions/raceprepKTS.lua')
extensions={};k.onBJPitServiceStart({repair=true,tyres=false});k.onBJPitServiceDone({repair=true,tyres=false})
local calls=0;local state={wear=.42,temperature=93}
local tyre={forzaRewindCaptureState=function()return {wear=state.wear,temperature=state.temperature}end,
 forzaRewindRestoreState=function(saved,context)assert(context.mode=='pitRepair');state=saved;calls=calls+1;return true end}
extensions.luukstyrethermalsandwear=tyre
k.onBJPitServiceStart({repair=true,tyres=false});state={wear=1,temperature=20};k.onReset();k.onBJPitServiceDone({repair=true,tyres=false})
assert(state.wear==.42 and state.temperature==93 and calls==1,'repair retains both wear and heat')
k.onBJPitServiceDone({repair=true,tyres=false});assert(calls==1,'completion cannot restore twice')
k.onBJPitServiceStart({repair=true,tyres=true});state={wear=1,temperature=20};k.onBJPitServiceDone({repair=true,tyres=true});assert(state.wear==1 and calls==1,'fresh tyres use normal KTS reset, no old-state restore')
k.onBJPitServiceStart({repair=true,tyres=false});k.onBJPitServiceDone({repair=false,tyres=false});assert(calls==1,'failed/cancelled work does not restore')
extensions.luukstyrethermalsandwear={};k.onBJPitServiceStart({repair=true,tyres=false});assert(k.status.pits:find('unavailable'))
print('PASS: public pit evidence, reconnect/phase isolation, pit-lap eligibility, native fuel authority and optional KTS repair/tyre split')
