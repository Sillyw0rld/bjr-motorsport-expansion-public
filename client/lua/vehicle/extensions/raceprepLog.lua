-- Light race log — vehicle half (AI-RACING-PLAN Stage 0 "Release rule").
-- Loaded on ANY race vehicle (AI opponents and the player): samples a compact
-- row every ~5 m travelled — position/speed/throttle/brake/steer/gear — and
-- drains buffered rows to __rpLog[vehId] in GE (same bridge pattern as
-- raceprepTelem). No stock-AI internals: inputs come from input.state (the
-- post-filter applied values), never ai internals. GE writes files, prunes,
-- and owns the off setting; an unstarted car costs nothing.
local M={}
local buf,n=nil,0
local lastX,lastY=nil,nil
local accum=0
local SAMPLE_M=5
local MAXBUF=128

local function fin(v,f) return string.format(f or '%.3f',tonumber(v) or 0) end
local function apval(ch)
 local c=input.state and input.state[ch]
 return c and tonumber(c.val) or nil
end
local function row(s)
 if not buf then return end
 n=n+1
 buf[n]=s
 if n>=MAXBUF then M.drain() end
end
M.start=function(spec)
 spec=spec or {}
 if spec.enabled==false then buf=nil return 'off' end
 buf,n={},0
 accum=0;lastX,lastY=nil,nil
 row('{"t":"start","tag":'..(spec.tag and '"'..tostring(spec.tag)..'"' or 'null')
   ..',"car":"'..tostring(spec.car or '')..'"}')
 M.drain() -- push the start row at once: GE sees the arm land within seconds
 return 'on'
end
M.ev=function(name,detail)
 row('{"t":"ev","ev":"'..tostring(name)..'"'
   ..(detail and ',"d":'..fin(detail,'%.2f') or '')..'}')
end
M.lap=function(lapNo,lapTime)
 row('{"t":"lap","lap":'..fin(lapNo,'%d')..',"time":'..fin(lapTime,'%.2f')..'}')
end
M.stop=function()
 row('{"t":"end"}')
 M.drain()
 buf=nil
end
M.drain=function()
 if not buf or n==0 then return 'empty' end
 local m=n
 for i=1,m,60 do
  local chunk=table.concat(buf,'\n',i,math.min(i+59,m))
  local id=tostring(obj:getID())
  obj:queueGameEngineLua("local rows=rawget(_G,'__rpLog') or {};rawset(_G,'__rpLog',rows) "
    ..'rows['..id..']=(rows['..id..'] or "")..[=['..chunk..'\n]=]')
 end
 n=0
 return m
end
local function sample()
 local p=obj:getPosition()
 if lastX then
  local dx=p.x-lastX local dy=p.y-lastY
  accum=accum+math.sqrt(dx*dx+dy*dy)
 end
 lastX,lastY=p.x,p.y
 if accum<SAMPLE_M then return end
 accum=0
 local gv=electrics.values and electrics.values.gear
 row('{"t":"s","tt":'..fin(obj:getSimTime(),'%.2f')
  ..',"x":'..fin(p.x,'%.1f')..',"y":'..fin(p.y,'%.1f')
  ..',"v":'..fin(obj:getVelocity():length(),'%.2f')
  ..',"thr":'..(apval('throttle') and fin(apval('throttle')) or 'null')
  ..',"brk":'..(apval('brake') and fin(apval('brake')) or 'null')
  ..',"str":'..(apval('steering') and fin(apval('steering')) or 'null')
  ..',"g":'..(tonumber(gv) or '"'..tostring(gv or 'null')..'"')..'}')
end
M.updateGFX=function()
 if not buf then return end
 if not pcall(sample) then buf=nil end -- fail closed
end
-- vehicle resets/jbeam reloads auto-unload "temporary" extensions — the row
-- buffer lives in this module, so survival across those events is required.
M.onInit=function() setExtensionUnloadMode(M,'manual') end
return M
