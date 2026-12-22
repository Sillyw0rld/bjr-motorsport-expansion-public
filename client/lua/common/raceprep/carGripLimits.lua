-- Track observations, keyed exactly like braking calibration. No PI inputs.
local M={}
local function valid(x) return type(x)=='number' and x==x and x>0 and x<3 end
local function median(values)
 local t={};for i,v in ipairs(values) do t[i]=v end
 table.sort(t);return t[math.ceil(#t/2)]
end
function M.new(saved,initial)
 saved=type(saved)=='table' and saved or {}
 local samples={}
 for _,v in ipairs(saved.lateralSamples or {}) do
  if valid(v) then samples[#samples+1]=v;if #samples>17 then table.remove(samples,1) end end
 end
 return {lat=valid(saved.lateralGrip) and saved.lateralGrip or initial or 1.15,
  samples=samples,src=valid(saved.lateralGrip) and 'file' or 'new'}
end
function M.snapshot(s) return {lateralGrip=s.lat,lateralSamples=s.samples} end
function M.sample(s,held,slide)
 if not valid(held) then return false end
 s.observations=(s.observations or 0)+1
 local value
 if slide then
  value=held
  -- An onset is an observed upper bound. Old clean lower-bound probes
  -- must not vote the estimate back above it immediately.
  for i,v in ipairs(s.samples) do s.samples[i]=math.min(v,held) end
 else value=math.max(s.lat,held+.02) end
 if #s.samples>=17 then table.remove(s.samples,1) end
 s.samples[#s.samples+1]=value
 local nextValue=median(s.samples)
 if slide then nextValue=math.min(nextValue,held,s.lat) end
 local changed=math.abs(nextValue-s.lat)>1e-6
 s.lat=nextValue
 return changed
end
function M.observe(s,demand,held,dt,slide,dirty)
 if not(type(demand)=='number' and demand==demand and demand>=0 and demand<10 and type(held)=='number' and held==held and held>=0 and held<3 and type(dt)=='number' and dt>0 and dt<=.25) then s.corner=nil;return false end
 local qualified=demand>=.9*s.lat and held>.35
 if slide and qualified then
  local c=s.corner
  s.corner={dirty=true,time=0,sum=0,recent={}}
  -- A crash, restore or unloaded entry is not a tyre-limit measurement.
  -- Observe one onset after sustained demand, using the recent supported
  -- lateral load so the first spinning frame cannot erase it.
  if c and not c.dirty and c.time>=.3 and #c.recent>=3 then
   return M.sample(s,math.max(held,median(c.recent)),true)
  end
  return false
 end
 if qualified then
  local c=s.corner or {time=0,sum=0,recent={}};s.corner=c
  c.recent[#c.recent+1]=held
  if #c.recent>5 then table.remove(c.recent,1) end
  c.time=c.time+dt;c.sum=c.sum+held*dt;c.dirty=c.dirty or dirty
  return false
 end
 local c=s.corner;s.corner=nil
 if c and c.time>=.5 and not c.dirty then return M.sample(s,c.sum/c.time,false) end
 return false
end
function M.fcm(lat,scale) return math.min(1.5,lat/(scale or 1)) end

function M.persist(id,path,snapshot)
 if type(id)~='number' or type(path)~='string' or not path:match('^/settings/ascension/carLimits/[%w_.%-]+%.json$') then return false end
 if not(snapshot and valid(snapshot.lateralGrip)) then return false end
 if not(FS and FS.directoryCreate and jsonWriteFile) then return false end
 FS:directoryCreate('/settings/ascension/carLimits',true)
 local current=jsonReadFile and jsonReadFile(path) or {}
 if type(current)~='table' then current={} end
 local clean=M.snapshot(M.new(snapshot,snapshot.lateralGrip))
 current.lateralGrip,current.lateralSamples=clean.lateralGrip,clean.lateralSamples
 local ok,written=pcall(jsonWriteFile,path,current,true,nil,path..'.'..id..'.grip.tmp')
 return ok and written~=false and written~=nil
end
return M
