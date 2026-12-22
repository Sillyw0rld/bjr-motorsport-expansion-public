-- Vehicle-only braking calibration. Nothing here feeds PI or ratings.
local M = {}
local function valid(x)
  return type(x)=='number' and x==x and math.abs(x)<math.huge
end
local function clamp(x,lo,hi) return math.max(lo,math.min(x,hi)) end

function M.new(saved)
  local s=type(saved)=='table' and saved or {}
  local function get(k,lo,hi,default)
    return valid(s[k]) and clamp(s[k],lo,hi) or default
  end
  return {ratio=get('ratio',.30,1.0,.85),front=get('front',.04,.28,.18),
    rear=get('rear',.04,.28,.18),samples={},bins={front={},rear={}}}
end

function M.snapshot(s)
  return {ratio=s.ratio,front=s.front,rear=s.rear}
end

function M.path(model,config,parts,rotators,tyres)
  local pieces={}
  for slot,name in pairs(parts or {}) do
    pieces[#pieces+1]=tostring(slot)..'='..tostring(name)
  end
  for _,w in pairs(rotators or {}) do
    pieces[#pieces+1]=table.concat({tostring(w.name),tostring(w.initialBrakeTorque or w.brakeTorque),
      tostring(w.radius),tostring(w.brakeInputSplit),tostring(w.brakeSplitCoef)},':')
  end
  if #pieces==0 then return nil end
  table.sort(pieces)
  local hash=1
  for _,piece in ipairs(pieces) do
    for i=1,#piece do hash=(hash*131+piece:byte(i))%2147483647 end
    hash=(hash*131)%2147483647
  end
  local function safe(x) return tostring(x):gsub('[^%w_.%-]','_') end
  return string.format('/settings/ascension/carLimits/%s__%s__%08x__%s.json',
    safe(model),safe(config),hash,safe(tyres or 'off-auto-auto'))
end

function M.observe(s, decel, envelope, pedal, lat, dt)
  if not(valid(decel) and valid(envelope) and valid(pedal) and valid(lat) and valid(dt))
    or envelope<=0 or decel<.7 or pedal<.22 or dt<=0 then return end
  -- Brake already includes the steering blend. Correct for lateral use
  -- separately, with a floor to avoid amplifying near-limit corner noise.
  local lateral=math.abs(lat)/math.max(3,envelope*s.ratio)
  if lateral>=.92 then return end
  -- Body acceleration includes load transfer and banking, so apply a
  -- conservative fraction of the friction-ellipse correction.
  local available=math.sqrt(1-.55*lateral*lateral)
  -- Partial pedal is not a linear force sensor. Limit extrapolation
  -- from low pedal, and give those samples less influence.
  local sample=decel/(envelope*math.max(.92,pedal)*available)
  if sample<.18 or sample>1.7 then return end
  local values=s.samples
  if #values>=17 then table.remove(values,1) end
  values[#values+1]=sample
  if #values<5 then return end
  local sorted={}
  for i,x in ipairs(values) do sorted[i]=x end
  table.sort(sorted)
  local median=clamp(sorted[math.ceil(#sorted/2)],.30,1.0)
  s.ratio=s.ratio+(median-s.ratio)*math.min(.15,dt*pedal*pedal/1.2)
end

function M.observePeak(s,axle,slip,forceRatio)
  if not(valid(slip) and valid(forceRatio)) or slip<.025 or slip>.32
    or forceRatio<.10 or forceRatio>2.2 then return end
  local index=math.floor(slip/.02+.5)
  local bins=s.bins[axle]
  local bin=bins[index] or {n=0,value=0}
  bin.n=math.min(24,bin.n+1)
  bin.value=bin.value+(forceRatio-bin.value)/bin.n
  bins[index]=bin
  -- Require support on both sides of a sampled local maximum.
  local best,peak=nil,0
  for i=2,14 do
    local lo,mid,hi=bins[i-1],bins[i],bins[i+1]
    if lo and mid and hi and math.min(lo.n,mid.n,hi.n)>=4
      and mid.value>=lo.value and mid.value>=hi.value and mid.value>peak then
      best,peak=i*.02,mid.value
    end
  end
  if best then s[axle]=s[axle]+(best-s[axle])*.08 end
end

-- Called in GE. The vehicle VM can lack directory creation and rename
-- even when it can read the mounted profile files.
local directory='/settings/ascension/carLimits'
local saveFailures={}
function M.persist(id,path,ratio,front,rear)
  local function fail(reason)
    if not saveFailures[id] and log then
      saveFailures[id]=true
      log('E','AscensionAI','carLimits save failed reason='..reason..' veh='..tostring(id))
    end
    return false
  end
  if type(id)~='number' or id<0 or id%1~=0 then return false end
  if type(path)~='string' or not path:match('^/settings/ascension/carLimits/[%w_.%-]+%.json$') then
    return fail('path')
  end
  if not(valid(ratio) and valid(front) and valid(rear)) then return fail('snapshot') end
  if not(FS and FS.directoryCreate) then return fail('ge-directoryCreate') end
  if not jsonWriteFile then return fail('ge-jsonWriteFile') end
  if not(FS.directoryExists and FS:directoryExists(directory)) then
    local ok=pcall(FS.directoryCreate,FS,directory,true)
    if not ok or (FS.directoryExists and not FS:directoryExists(directory)) then return fail('mkdir') end
  end
  local current=M.snapshot(M.new({ratio=ratio,front=front,rear=rear}))
 local previous=jsonReadFile and jsonReadFile(path)
 if type(previous)=='table' then
  current.lateralGrip,current.lateralSamples=previous.lateralGrip,previous.lateralSamples
  current.stabilityVersion,current.stability=previous.stabilityVersion,previous.stability
 end
  local ok,written=pcall(jsonWriteFile,path,current,true,nil,path..'.'..id..'.tmp')
  if not ok or not written then return fail('write') end
  if log then log('I','AscensionAI',string.format('carLimits save %s ratio=%.3f absPeakF/R=%.3f/%.3f veh=%d',
    path,current.ratio,current.front,current.rear,id)) end
  local vehicle=be and be.getObjectByID and be:getObjectByID(id)
  if vehicle then
    vehicle:queueLuaCommand(string.format(
      "local e=package.loaded.raceprepAiDrive if e and e.carLimitsSaved then e.carLimitsSaved(%q,%.17g,%.17g,%.17g) end",
      path,current.ratio,current.front,current.rear))
  end
  return true
end

return M
