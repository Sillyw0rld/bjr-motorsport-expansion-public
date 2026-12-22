-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Opt-in per-car track observations. No model, venue, PI or rating inputs.
local M={VERSION=3}
local function finite(x) return type(x)=='number' and x==x and math.abs(x)<math.huge end
local function positive(x) return finite(x) and x>0 end
local function median(values)
 local sorted={};for i,v in ipairs(values) do sorted[i]=v end
 table.sort(sorted);return sorted[math.ceil(#sorted/2)]
end
M.median=median
local function append(t,v,n) t[#t+1]=v;if #t>n then table.remove(t,1) end end
function M.new(saved,seed,spawnBasis)
 local valid=type(saved)=='table' and saved.stabilityVersion==M.VERSION and type(saved.stability)=='table' and positive(saved.stability.fraction)
 local d=valid and saved.stability or {}
 local function value(k,default) return positive(d[k]) and d[k] or default end
 if not valid and not positive(seed) then return nil end
 return {fraction=value('fraction',seed),spawnBasis=positive(spawnBasis) and spawnBasis or nil,exitSlip=value('exitSlip',.12),ratio=value('ratio',.85),
  brakeMedian=value('brakeMedian',.85),brakeAnchor=value('brakeAnchor',.85),nExit=finite(d.nExit) and math.max(0,math.floor(d.nExit)) or 0,nBrake=finite(d.nBrake) and math.max(0,math.floor(d.nBrake)) or 0,nGrip=finite(d.nGrip) and math.max(0,math.floor(d.nGrip)) or 0,
  src=valid and 'file' or 'new',brakeSamples={}}
end
function M.snapshot(s)
 return {stabilityVersion=M.VERSION,stability={fraction=s.fraction,exitSlip=s.exitSlip,ratio=s.ratio,
  brakeMedian=s.brakeMedian,brakeAnchor=s.brakeAnchor,nExit=s.nExit,nBrake=s.nBrake,nGrip=s.nGrip}}
end
function M.exitCap(s,slip,rate)
 if not(finite(slip) and finite(rate)) or rate<=0 then return 1 end
 local excess=math.max(0,math.abs(slip)-s.exitSlip)
 if excess==0 then return 1 end
 -- A proportional easing, never a zero-throttle cutoff. Release immediately
 -- when growth stops; native TC/ESC retain ownership of their own limits.
 return 1/(1+6*excess+.5*rate)
end
function M.mu(s,basis)
 return positive(basis) and s.fraction*basis or nil
end
function M.wear(s,basis)
 return positive(basis) and positive(s.spawnBasis) and basis/s.spawnBasis or nil
end
function M.decel(s,envelope,lat,mu,basis)
 mu=mu or M.mu(s,basis)
 local wear=M.wear(s,basis)
 if not wear then return nil end
 if not(positive(envelope) and finite(lat) and positive(mu)) then return nil end
 return s.ratio*envelope*wear*math.sqrt(math.max(0,1-(lat/mu)^2))
end
function M.brakeSlide(s)
 -- Refit against the last supported stopping measurement. Replaying the
 -- same failed stop is not fresh evidence for compounding toward zero.
 s.ratio=math.min(s.ratio,s.brakeAnchor*.85);s.nBrake=s.nBrake+1;s.brakeSamples={};s.stop=nil
end
function M.cleanStop(s,values)
 local measured=median(values)
 s.brakeMedian=measured -- deliberately uncapped; no 1.000 ceiling
 append(s.brakeSamples,measured,17)
 local target=median(s.brakeSamples)
 s.brakeAnchor=math.min(target,math.max(s.brakeAnchor,s.ratio))
 if target>s.ratio then s.ratio=s.ratio+math.min(.005,target-s.ratio)
 else s.ratio=s.ratio+(target-s.ratio)*.25 end
 s.nBrake=s.nBrake+1
end
function M.cleanCorner(s,values)
 local held=median(values)
 -- Stable observations are lower-bound evidence, never peak-g probes.
 if held>s.fraction then s.fraction=s.fraction+math.min(.005,held-s.fraction) end
 s.nGrip=s.nGrip+1
end
function M.observe(s,o,keys)
 local before=string.format('%.9f|%.9f|%.9f|%d|%d|%d',s.exitSlip,s.ratio,s.fraction,s.nExit,s.nBrake,s.nGrip)
 if not(finite(o.dt) and o.dt>0 and o.dt<=.25 and finite(o.slip) and finite(o.lat) and finite(o.speed)) or o.blocked or o.speed<=8 then
  s.corner=nil;s.exit=nil;s.stop=nil;s.recent=nil;s.previousSlip=nil;s.brakeActive=nil;s.sliding=nil
  return false
 end
 local slip=math.abs(o.slip)
 local rate=s.previousSlip and (slip-s.previousSlip)/o.dt or 0;s.previousSlip=slip
 local growing=rate>.02 and slip>s.exitSlip
 local onset=(growing or o.oversteer) and not s.sliding
 if growing or o.oversteer then s.sliding=true elseif slip<s.exitSlip*.6 then s.sliding=nil end
 -- Retain supported load BEFORE evaluating today's onset. A slide frame's
 -- centrifugal/sensor spike is never allowed to become its own limit.
 local basis=positive(o.basis) and o.basis or nil
 local mu=M.mu(s,basis)
 if keys.gripStable and mu then
  if onset and s.recent and #s.recent>=3 and s.corner and not s.corner.dirty and s.corner.time>=.3 then
   s.fraction=math.min(s.fraction,median(s.recent));s.nGrip=s.nGrip+1
  end
  local clean=slip<s.exitSlip and not o.dirty and not o.oversteer
  local demand=o.demand or math.abs(o.lat)
  local qualified=demand>=.9*mu
  if qualified then
   local c=s.corner or {time=0,values={}};s.corner=c
   c.dirty=c.dirty or not clean;c.time=c.time+o.dt
   append(c.values,math.abs(o.lat)/basis,120)
  else
   local c=s.corner;s.corner=nil
   if c and c.time>=.3 and #c.values>=3 and not c.dirty and clean then M.cleanCorner(s,c.values) end
  end
  if clean and qualified and math.abs(o.lat)>=.9*mu then s.recent=s.recent or {};append(s.recent,math.abs(o.lat)/basis,5)
  elseif not s.sliding then s.recent=nil end
 end
 if keys.exitSlip then
  if (o.brake or 0)<=.05 and (o.throttle or 0)>.1 and math.abs(o.lat)>.15 then
   local e=s.exit or {time=0,peak=0};s.exit=e;e.time=e.time+o.dt
   e.dirty=e.dirty or o.dirty or growing or o.oversteer
   e.peak=math.max(e.peak,slip)
  else
   local e=s.exit;s.exit=nil
   if e and e.time>=.3 and not e.dirty and e.peak>0 then
    if e.peak>s.exitSlip then s.exitSlip=s.exitSlip+math.min(.002,e.peak-s.exitSlip) end
    s.nExit=s.nExit+1
   end
  end
 end
 local wear=M.wear(s,basis)
 if keys.brakeShare and wear then
  local braking=(o.brake or 0)>.2
  local slide=braking and ((growing and o.rearSlide~=false) or (o.lock and not o.absActive))
  if slide and not s.brakeActive then M.brakeSlide(s);s.brakeActive=true end
  if not braking or slip<s.exitSlip*.6 and not o.lock then s.brakeActive=nil end
  local clean=(o.brake or 0)>=.9 and (o.throttle or 0)<.12 and math.abs(o.lat)<.15*(o.mu or mu)
   and slip<s.exitSlip and not o.dirty and not o.lock and not s.brakeActive
   and positive(o.envelope) and finite(o.decel) and o.decel>.7
  if clean then
   local stop=s.stop or {time=0,values={}};s.stop=stop;stop.time=stop.time+o.dt
   append(stop.values,o.decel/(o.envelope*wear),120)
  else
   local stop=s.stop;s.stop=nil
   if stop and stop.time>=.25 and #stop.values>=3 and not slide then M.cleanStop(s,stop.values) end
  end
 end
 return before~=string.format('%.9f|%.9f|%.9f|%d|%d|%d',s.exitSlip,s.ratio,s.fraction,s.nExit,s.nBrake,s.nGrip)
end
function M.persist(id,path,snapshot)
 if type(id)~='number' or type(path)~='string' or not path:match('^/settings/ascension/carLimits/[%w_.%-]+%.json$') then return false end
 if not(snapshot and snapshot.stabilityVersion==M.VERSION and type(snapshot.stability)=='table') then return false end
 local d=snapshot.stability
 for _,k in ipairs({'fraction','exitSlip','ratio','brakeMedian'}) do if not positive(d[k]) then return false end end
 for _,k in ipairs({'nExit','nBrake','nGrip'}) do if not(finite(d[k]) and d[k]>=0 and d[k]%1==0) then return false end end
 if not(FS and FS.directoryCreate and jsonWriteFile) then return false end
 FS:directoryCreate('/settings/ascension/carLimits',true)
 local current=jsonReadFile and jsonReadFile(path) or {};if type(current)~='table' then current={} end
 local clean=M.snapshot(M.new(snapshot))
 current.stabilityVersion,current.stability=clean.stabilityVersion,clean.stability
 local ok,written=pcall(jsonWriteFile,path,current,true,nil,path..'.'..id..'.stability.tmp')
 return ok and written~=nil and written~=false
end
return M
