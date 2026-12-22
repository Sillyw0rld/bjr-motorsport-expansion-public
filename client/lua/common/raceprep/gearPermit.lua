-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
local M={}
local rpmPerAV=30/math.pi
local hysteresisRPM=250
local supported={automaticGearbox=true,dctGearbox=true,manualGearbox=true,sequentialGearbox=true}
local curvatureEnter,curvatureExit=0.020,0.014

local function positive(n)
 return type(n)=='number' and n>0 and n<math.huge
end

function M.band(data,limit,margin)
 if not positive(limit) or type(data)~='table' then return end
 local curves=data.curves or {}
 local curve=curves[data.finalCurveName] or curves[1]
 if not curve then return end
 local power=curve.power
 local torque=curve.torque
 local samples=power or torque
 if type(samples)~='table' then return end
 local peak,peakPower=nil,0
 for rpm,value in pairs(samples) do
  if positive(rpm) and rpm<=limit and positive(value) then
   local p=power and value or value*rpm
   if p>peakPower or (p==peakPower and rpm<peak) then peak,peakPower=rpm,p end
  end
 end
 if not peak then return end
 local lug=peak
 for rpm,value in pairs(samples) do
  if positive(rpm) and rpm<lug and positive(value)
    and (power and value or value*rpm)>=0.6*peakPower then lug=rpm end
 end
 local ceiling=math.min(limit-hysteresisRPM,peak*margin)
 if ceiling<=lug then return end
 return ceiling,lug,peak
end

function M.margin(value)
 if type(value)~='number' or value~=value then return .90 end
 return math.max(.70,math.min(1,value))
end

-- A blocked boundary needs an extra 250 RPM of clearance before it opens.
-- Each decision is local to the requested pair, including native skip shifts.
function M.allow(blocked,from,to,rpm,ratios,ceiling,lug,v,wot,traction,eligible)
 if type(from)~='number' or type(to)~='number' or to>=from or to<1 then return true end
 if not eligible or traction or v<12 or not positive(rpm)
    or (wot and rpm<lug) or not positive(ratios[from]) or not positive(ratios[to]) then
  blocked[from]=nil
  return true
 end
 local predicted=rpm*ratios[to]/ratios[from]
 local limit=ceiling-(blocked[from] and hysteresisRPM or 0)
 blocked[from]=predicted>limit or nil
 return not blocked[from],predicted
end

local function upvalue(fn,name)
 if type(fn)~='function' or not debug or not debug.getupvalue then return end
 for i=1,64 do
  local key,value=debug.getupvalue(fn,i)
  if not key then return end
  if key==name then return value end
 end
end

local function gearCount(device)
 if not device or not supported[device.type] or type(device.gearRatios)~='table' then return 0 end
 local n=0
 while positive(device.gearRatios[n+1]) do n=n+1 end
 return n
end

-- Follow the gearbox's actual input through clutches, converters and
-- shafts. A broken chain can only fall back to one unambiguous engine.
function M.resolve(powertrain)
 if not powertrain or not powertrain.getDevicesByCategory then return end
 local boxes=powertrain.getDevicesByCategory('gearbox') or {}
 local get=powertrain.getDevice
 local box=#boxes==1 and boxes[1] or (#boxes>1 and get and get('gearbox'))
 if not box then return nil,nil,#boxes>1 and 'powertrain' or 'n/a (no gears)' end
 local cvt=box.type=='cvtGearbox'
 if not cvt and gearCount(box)<2 then return box,nil,'n/a (no gears)' end
 local seen={}
 local device=box
 for _=1,32 do
  local name=device.inputName
  if not get or type(name)~='string' or name=='dummy' or seen[name] then break end
  seen[name]=true
  device=get(name)
  if not device then break end
  if device.type=='electricMotor' then return box,nil,'n/a (electric drive)' end
  if type(device.getTorqueData)=='function' then return box,device end
 end
 local engines=powertrain.getDevicesByCategory('engine') or {}
 if #engines==1 then
  local engine=engines[1]
  if engine.type=='electricMotor' then return box,nil,'n/a (electric drive)' end
  if type(engine.getTorqueData)=='function' then return box,engine end
 end
 return box,nil,'powertrain'
end

local function revLimit(engine)
 local limit=engine.maxRPM or (engine.maxAV and engine.maxAV*rpmPerAV)
 local rev=engine.revLimiterRPM or (engine.revLimiterAV and engine.revLimiterAV*rpmPerAV)
 if positive(rev) and positive(limit) then return math.min(rev,limit) end
 return positive(rev) and rev or limit
end

local function refresh(s)
 local engine=s.engine
 local limit=revLimit(engine)
 local live=engine.torqueData
 if s.limit==limit and s.torqueData==live and s.getter==engine.getTorqueData
    and s.torqueMap==engine.torqueCurve and s.initialized then return end
 s.limit,s.torqueData,s.getter,s.torqueMap,s.initialized=
  limit,live,engine.getTorqueData,engine.torqueCurve,true
 local ok,data=pcall(engine.getTorqueData,engine)
 s.ceiling,s.lug,s.peak=M.band(ok and data or live,limit,s.margin)
 s.blocked={}
end

local function restore(s)
 if s.shared and s.shared.selectShiftPoints==s.hook then s.shared.selectShiftPoints=s.original end
 if s.ratioHook and s.gearbox.setGearRatio==s.ratioHook then
  s.gearbox.setGearRatio=s.originalRatio
 end
 s.active=false
 s.blocked={}
end
M.restore=restore

local function traceDecision(s,logic,index,predicted,verdict)
 local rec=package.loaded.raceprepTelem
 if not (rec and rec.recordGearDecision and rec.isArmed and rec.isArmed()) then return end
 local box=s.gearbox
 local ratios=box.gearRatios
 local from,to=ratios[index],ratios[index-1]
 local current=ratios[box.gearIndex]
 local rpm=(s.engine.outputAV1 or 0)*rpmPerAV
 rec.recordGearDecision({
  mode=logic.getGearName and logic.getGearName(),
  active=s.active==true,traction=s.traction==true,ribbon=s.ribbon==true,
  candidate=index,fromGear=box.gearIndex,
  engineRPM=rpm,
  wheelRPM=type(box.outputAV1)=='number' and positive(from) and box.outputAV1*from*rpmPerAV or nil,
  ratio=positive(from) and positive(to) and to/from or nil,
  predictedRPM=predicted or (positive(current) and positive(to) and rpm*to/current or nil),
  ceiling=s.ceiling,verdict=verdict,
 },box)
end

function M.install(main,gearbox,engine,margin,enabled)
 local s={gearbox=gearbox,engine=engine,margin=M.margin(margin),blocked={},count=gearCount(gearbox)}
 local cvt=gearbox and gearbox.type=='cvtGearbox'
 if not cvt and s.count<2 then return s,'n/a (no gears)' end
 if not engine or engine.type=='electricMotor'
    or type(engine.getTorqueData)~='function' then return s,'powertrain' end
 refresh(s)
 if not s.ceiling then return s,'torque-curve' end
 if enabled==false then return s,'off' end
 if cvt then
  if type(gearbox.setGearRatio)~='function' then return s,'shift-hook' end
  s.originalRatio=gearbox.setGearRatio
  s.ratioHook=function(device,ratio,...)
   local current=gearbox.gearRatio
   if s.active and positive(ratio) and positive(current) and ratio>current then
    refresh(s)
    local rpm=(engine.outputAV1 or 0)*rpmPerAV
    if s.ceiling and positive(rpm) and not (s.wot and rpm<s.lug) then
     ratio=math.min(ratio,math.max(current,current*s.ceiling/rpm))
    end
   end
   return s.originalRatio(device,ratio,...)
  end
  gearbox.setGearRatio=s.ratioHook
  return s
 end
 local shared=main and upvalue(main.init,'sharedFunctions')
 local logic=main and upvalue(main.setGearboxMode,'controlLogicModule')
 if type(shared)~='table' or type(shared.selectShiftPoints)~='function' or type(logic)~='table'
    or type(logic.shiftBehavior)~='table' then return s,'shift-hook' end
 local native=package.loaded['controller/vehicleController/shiftLogic/'..gearbox.type]
 if logic~=native then return s,'shift-controller' end
 s.shared,s.original=shared,shared.selectShiftPoints
 s.hook=function(index)
  s.original(index)
  if type(index)~='number' or index<=1 or index>gearbox.gearIndex then return end
  if not s.active then traceDecision(s,logic,index,nil,'inactive') return end
  refresh(s)
  if not s.ceiling then traceDecision(s,logic,index,nil,'no-ceiling') return end
  local ratios=gearbox.gearRatios
  local currentRatio=ratios[gearbox.gearIndex]
  local liveRPM=(engine.outputAV1 or 0)*rpmPerAV
  if not positive(currentRatio) or not positive(ratios[index]) then
   traceDecision(s,logic,index,nil,'no-ratio') return
  end
  local rpm=liveRPM*ratios[index]/currentRatio
  local allow,predicted=M.allow(s.blocked,index,index-1,rpm,ratios,s.ceiling,s.lug,s.speed,s.wot,
    s.traction or (s.wot and liveRPM<s.lug),true)
  traceDecision(s,logic,index,predicted,allow and 'allow' or 'block')
  if allow then return end
  -- Native arithmetic recomputes this threshold per candidate. The
  -- arcade manual/sequential loops also have an independent idle trigger.
  logic.shiftBehavior.shiftDownAV=0
  if (gearbox.type=='manualGearbox' or gearbox.type=='sequentialGearbox')
     and logic.shiftPreventionData then
   logic.shiftPreventionData.wheelSlipShiftDown=false
  end
 end
 shared.selectShiftPoints=s.hook
 return s
end

function M.step(s,curvature,ribbon,speed,wot,traction,recovery)
 s.curvature=curvature
 s.ribbon=ribbon
 local threshold=s.corner and curvatureExit or curvatureEnter
 s.corner=not recovery and ribbon and positive(curvature) and curvature>=threshold
 local active=s.corner and not traction and speed>=12
 if not active and s.active then s.blocked={} end
 s.active,s.speed,s.wot,s.traction=active,speed,wot,traction
end

function M.traction(clips,ev)
 return (clips and (clips.tc or clips.abs)) or ev.absActive==true
  or ev.absActive==1 or ev.tcsActive==true or ev.tcsActive==1
end

function M.onRibbon(plan,pos)
 local i=plan and plan.egoSeg or 1
 local a,b=plan and plan[i],plan and plan[i+1]
 if not a or not b or not pos then return false end
 local p,q=a.posOrig or a.pos,b.posOrig or b.pos
 if not p or not q or not positive(a.halfWidth) or not positive(b.halfWidth) then return false end
 local dx,dy=q.x-p.x,q.y-p.y
 local x,y=pos.x-p.x,pos.y-p.y
 local lengthSq=dx*dx+dy*dy
 if lengthSq<1e-6 then return false end
 local along=math.max(0,math.min(1,(x*dx+y*dy)/lengthSq))
 local offX,offY=x-along*dx,y-along*dy
 local width=a.halfWidth+along*(b.halfWidth-a.halfWidth)
 return offX*offX+offY*offY<=width*width
end

return M
