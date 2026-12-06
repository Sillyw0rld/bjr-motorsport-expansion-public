-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Runtime integration for unmodified KTS through its public surface only: tyre
-- type presets (Race Prep's KTS sync), temperature-route status and,
-- for the rubbered line, a wrapper around KTS's public
-- grip-write route (_gripRefresh.applyWheel). Never writes a ZIP or settings file.
-- Ascension tyre wear joins the same write as a third factor (KTS raw x rubber
-- x wear) inside KTS's existing clamp. Factor 1 when unset: BJR:ME output is
-- byte-for-byte identical.
local M={status={}}
local target,grips,attached=nil,{},nil
local wear=1
local gripBinding
local function finite(v,lo,hi) v=tonumber(v);return v and v==v and v>=lo and v<=hi and v end
local function get(name)
 if extensions then
  local e=rawget(extensions,name)
  if e==nil and extensions.isExtensionLoaded and extensions.isExtensionLoaded(name) then e=extensions[name] end
  if e~=nil then return e end
 end
 return rawget(_G,name)
end
local function restore()
 local roadLoader=get('raceprepKtsRoadLoad')
 if roadLoader and roadLoader.setRoadTemperature then roadLoader.setRoadTemperature(nil) end
 if attached then
  if attached.setRoadTemperatureC then attached.setRoadTemperatureC(nil) end
  if attached.setRubberGrip then attached.setRubberGrip({}) end
 end
 if gripBinding and gripBinding.route.applyWheel==gripBinding.wrapper then
  gripBinding.route.applyWheel=gripBinding.original
  for id,raw in pairs(gripBinding.route.applied or {}) do gripBinding.original(id,raw) end
 end
 gripBinding,attached=nil,nil;grips={};M.status={};wear=1
end
-- an Ascension wear scale left on the tread nodes must lift once KTS owns
-- wheel grip through either route.
local function liftWearNodes()
 local T=rawget(_G,'_ASCTYRE')
 if type(T)=='table' and type(T.base)=='table' and obj and obj.setNodeFrictionSlidingCoefs then
  for cid,e in pairs(T.base) do obj:setNodeFrictionSlidingCoefs(cid,e[1],e[2]) end
  _ASCTYRE=nil
 end
end
local function attach(e)
 local keep,keepW=grips,wear;restore();grips=keep;wear=keepW;attached=e
 if not e then M.status.reason='KTS is not loaded';return end
 -- Our patched KTS (~/Projects/kts-automation-fix) detects Automation tyres
 -- itself, takes track temperature from the ktsRoadTempC mailbox (fed by the
 -- Road Temperature mod) and exposes setRubberGrip: no runtime hooks needed.
 if e.setRubberGrip and not e.setRoadTemperatureC then
  M.status.automation='patched KTS';M.status.temperature='ktsRoadTempC mailbox';M.status.grip='public API'
  liftWearNodes()
  return
 end
 -- Stock KTS uses the shared runtime load patch to keep road and air
 -- separate. Unknown versions stay on their native temperature.
 M.status.automation='tyre type via KTS preset'
 local roadLoader=get('raceprepKtsRoadLoad')
 if e.setRoadTemperatureC then M.status.temperature='public API'
 elseif roadLoader and roadLoader.isActive and roadLoader.isActive() then M.status.temperature='stock KTS road-only load patch' end
 if e.setRubberGrip then M.status.grip='public API'
 elseif type(e._gripRefresh)=='table' and type(e._gripRefresh.applyWheel)=='function' and type(e._gripRefresh.applied)=='table' then
  local route=e._gripRefresh;local original=route.applyWheel
  local wrapper=function(id,value)
   local raw=finite(value,.02,2) or 1
   local ok=original(id,math.max(.02,math.min(2,raw*(grips[tonumber(id)] or 1)*wear)))
   if ok then route.applied[tonumber(id)]=raw end -- keep interpolation unmultiplied
   return ok
  end
  gripBinding={route=route,original=original,wrapper=wrapper};route.applyWheel=wrapper
  M.status.grip='guarded KTS grip-write hook'
  liftWearNodes()
 end
end
M.setRoadTemperature=function(value)
 target=finite(value,-50,90)
 local e=get('luukstyrethermalsandwear');if e~=attached or (gripBinding and (e._gripRefresh~=gripBinding.route or e._gripRefresh.applyWheel~=gripBinding.wrapper)) then attach(e) end
 if not e then return false end
 if e.setRoadTemperatureC then
  e.setRoadTemperatureC(target)
 else
  local roadLoader=get('raceprepKtsRoadLoad')
  if roadLoader and roadLoader.setRoadTemperature and roadLoader.setRoadTemperature(target) then
   M.status.temperature='stock KTS road-only load patch'
  end
 end
 return M.status.temperature~=nil
end
M.setRubberGrip=function(values)
 local e=get('luukstyrethermalsandwear');if e~=attached or (gripBinding and (e._gripRefresh~=gripBinding.route or e._gripRefresh.applyWheel~=gripBinding.wrapper)) then attach(e) end
 -- rubberWrote records OUR last issued write (wheel count + sim clock):
 -- detached/failed writes clear it so stale success can't be reported,
 -- and an empty reset write legitimately reports 0 wheels.
 if not e then M.status.rubberWrote=nil return false end
 if type(values)~='table' then M.status.rubberWrote=nil return false end
 local n=0 for _ in pairs(values) do n=n+1 end
 if e.setRubberGrip then
  grips={}
  local scaled={}
  for id,v in pairs(values) do
   grips[id]=v;scaled[id]=type(v)=='number' and v*wear or v
  end
  e.setRubberGrip(scaled);M.status.rubberWrote={n=n,t=os.clock()} return true
 end
 if not gripBinding then M.status.rubberWrote=nil return false end
 if next(values)==nil then grips={}
 else for id,value in pairs(values) do
  id=finite(id,0,100);value=finite(value,.5,1.2)
  if id and id==math.floor(id) and value then grips[id]=value end
 end end
 for id,raw in pairs(gripBinding.route.applied) do gripBinding.wrapper(id,raw) end
 M.status.rubberWrote={n=n,t=os.clock()}
 return true
end
-- Ascension fitted-set wear factor (1 = unset/fresh). Composes inside the
-- same clamped write as KTS raw x rubber; applied to every wheel.
M.setTyreWear=function(value)
 if not attached then M.updateGFX() end
 value=finite(value,.5,1.2) or 1
 if value==wear then return true end
 wear=value
 if attached then
  if gripBinding then
   for id,raw in pairs(gripBinding.route.applied) do gripBinding.wrapper(id,raw) end
  elseif attached.setRubberGrip and next(grips)~=nil then
   local scaled={}
   for id,v in pairs(grips) do scaled[id]=type(v)=='number' and v*wear or v end
   attached.setRubberGrip(scaled)
  end
 end
 return true
end
-- true while KTS owns wheel grip through a writable route: node-friction
-- writes from tyres.lua must stop or the two effects stack blindly.
M.ktsActive=function()
 return gripBinding~=nil or (attached~=nil and attached.setRubberGrip~=nil)
end
M.updateGFX=function()
 local e=get('luukstyrethermalsandwear');if e~=attached or (gripBinding and (e._gripRefresh~=gripBinding.route or e._gripRefresh.applyWheel~=gripBinding.wrapper)) then attach(e) end
end
-- BJR's experimental repair-only reset must not give a free fresh KTS set.
-- Use KTS's exported snapshot API; no private upvalues or third-party file edits.
local pitState
M.onBJPitServiceStart=function(work)
 pitState=nil
 if type(work)~='table' or work.repair~=true or work.tyres==true then return end
 local e=get('luukstyrethermalsandwear')
 if not e then return end
 if type(e.forzaRewindCaptureState)~='function' or type(e.forzaRewindRestoreState)~='function' then
  M.status.pits='KTS has no tyre-state API; repair-only wear preservation unavailable'
  return
 end
 local ok,state=pcall(e.forzaRewindCaptureState)
 if ok and type(state)=='table' then pitState=state end
end
M.onBJPitServiceDone=function(work)
 local saved=pitState;pitState=nil
 if not saved or type(work)~='table' or work.repair~=true or work.tyres==true then return end
 local e=get('luukstyrethermalsandwear')
 if e and type(e.forzaRewindRestoreState)=='function' then
  local ok,result=pcall(e.forzaRewindRestoreState,saved,{mode='pitRepair'})
  M.status.pits=ok and result~=false and 'Repair kept fitted tyre state' or 'KTS tyre-state restore failed'
 end
end
M.onExtensionUnloaded=restore
M.onReset=function() if attached then M.setRoadTemperature(target) end end
return M
