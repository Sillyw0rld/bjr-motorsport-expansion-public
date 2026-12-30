-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Drive the server's async open callback. Only the creator may receive the
-- confirmed session and only after the rules were attached successfully.
local f=assert(io.open('server/RacePrep/RacePrep.lua'));local src=f:read('*a');f:close()
local open=assert(src:match('(function RacePrepPresetAction.-)\nMP.RegisterEvent'))
local callback,assign,confirmed,closed
local env={MP={GetPlayerName=function()return 'Creator'end,GetPlayers=function()return {[5]='Creator',[6]='Guest'}end,
 TriggerClientEvent=function(pid,event,p)
  if event=='RacePrepJoinGrid' then assert(pid==5);confirmed=p end
 end},Util={JsonEncode=function(v)return v end,JsonDecode=function()return {action='open',request=14,raceID='3'}end},
 RacePrepGetPresets=function()end,presetLobbyLabel=function()return 'Race'end,
 bjrApi={call=function(k,opts,fn)if k=='race.open' then assert(not opts.entrants);callback=fn else closed=k end end},
 features={presets={open=function(pid,p,start)assert(not p.request);start({raceID='3',preset={name='Sprint'},rules={},laps=5});return true end,
 assign=function()return assign end}}}
local chunk=assert(loadstring(open));setfenv(chunk,setmetatable(env,{__index=_G}));chunk()
env.RacePrepPresetAction(5,'{}');assert(not confirmed)
callback(true,{sessionId='s1'});assert(not confirmed and closed=='race.close')
env.features.presetRequests=nil;assign=true
env.RacePrepPresetAction(5,'{}');assert(not confirmed)
callback(true,{sessionId='s2'});assert(confirmed.session=='s2' and confirmed.request==14)
