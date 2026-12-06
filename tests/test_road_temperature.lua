-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Road Temperature (built in since 2.12.0): road-only feed, fixed temperature, shutdown
local sent={}
be={sendToMailbox=function(_,k,v) sent[#sent+1]={k,v} end}
core_environment={getTemperatureK=function() return 273.15+20 end,getTimeOfDay=function() return {time=0} end,
  getCloudCover=function() return 0 end,getPrecipitation=function() return 0 end}
log=function() end;jsonReadFile=function() return nil end;jsonWriteFile=function() end
local M=dofile('client/lua/ge/extensions/roadTemperature.lua')
M.onExtensionLoaded();M.onUpdate(0.1)
local st=M.get();assert(st and st.track>st.air,'noon clear: track hotter than air ('..st.track..')')
local function last(k) for i=#sent,1,-1 do if sent[i][1]==k then return sent[i][2] end end end
assert(last('ktsRoadTempC')==string.format('%.2f',st.track))
assert(not last('tyreWearMailboxEnvTemp'),'never overwrite stock ambient mailbox')
local n=#sent;M.onUpdate(0.4);assert(#sent==n)
M.onVehicleSpawned();M.onUpdate(0.01);assert(#sent==n+1)
M.setFixed(48,'test');M.onUpdate(0);assert(last('ktsRoadTempC')=='48.00')
M.onClientEndMission();assert(last('ktsRoadTempC')=='off' and M.get()==nil)
print('PASS: road-only feed, model/fixed values, spawn resend and shutdown')
