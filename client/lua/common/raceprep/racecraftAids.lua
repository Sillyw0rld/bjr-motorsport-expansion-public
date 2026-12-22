-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Independent Racecraft control equations. No engine controller dependency.
local M={}
local function finite(x)return type(x)=='number' and x==x and math.abs(x)<math.huge end
local function clamp(v,a,b)return math.max(a,math.min(b,v))end
function M.new()return {slip={},integral=0,priorError=0}end
function M.reference(speed,lateral,yaw,x,y,ground)
 if type(ground)=='number' and ground==ground and ground>=0 and ground<math.huge then return ground end
 if type(x)~='number' or type(y)~='number' then return math.abs(speed) end
 -- Vehicle x is left, y aft: outer wheels have a larger path radius.
 return math.sqrt((speed+yaw*x)^2+(lateral-yaw*y)^2)
end
function M.slip(wheelSpeed,reference)
 if not(finite(wheelSpeed) and finite(reference)) or reference<0 then return 0 end
 return clamp((math.abs(wheelSpeed)-reference)/(reference+2),0,.5)
end
-- Exit-guard observations have no per-car policy. Use the larger of the
-- accelerometer and yaw kinematics: either may lag during a quick rotation.
function M.exitUtilisation(p)
 if not finite(p.mu) or p.mu<=0 then return 0 end
 local lateral=finite(p.lateralAccel) and math.abs(p.lateralAccel) or 0
 local turning=finite(p.yaw) and math.abs(p.yaw*p.speed) or 0
 return clamp(math.max(lateral,turning)/(p.mu*9.81),0,1)
end
function M.exitTarget(target,utilisation)
 return math.max(.01,target*math.sqrt(math.max(0,1-utilisation*utilisation)))
end
local function exitResponse(s,p,dt,utilisation)
 local body=math.abs(p.bodySlip or 0);local yaw=math.abs(p.yaw or 0)
 local rate=s.exitBody and dt>0 and (body-s.exitBody)/dt or 0
 local acceleration=s.exitYaw and dt>0 and (yaw-s.exitYaw)/dt or 0
 s.exitBody,s.exitYaw=body,yaw
 local parts=p.exitGuardParts or {}
 local slow=clamp((22-p.speed)/8,0,1)
 local cap,feed=1,1
 -- A short prediction only while slip is growing. No cut for a small,
 -- stable slide, even when the car is cornering at its grip limit.
 if parts.rate~=false and p.speed>3 and slow>0 and body>.03 and rate>.08 and (p.throttle or 0)>0 then
  local predicted=body+rate*.25+math.max(0,acceleration)*.04
  cap=1-slow*clamp((predicted-.12)/.18,0,1)
 end
 -- Phase=approach is also used during low-speed, unbraked launches. Permit
 -- that observed case on a tight, clear plan; never turn a traffic/braking
 -- approach into an exit. High utilisation alone also occurs on clean exits:
 -- qualify with the start of a growing slide, below the legacy body onset.
 -- Restrict pedal RISE, not steady clean throttle.
 local tight=finite(p.curvature) and p.curvature>.01
 local phase=p.phase=='exit' or (p.phase=='approach' and tight)
 if parts.feed~=false and p.speed>3 and slow>0 and phase and p.clear==true
  and body>.03 and rate>.08 and (p.brake or 0)<=.05 and utilisation>.7
  and finite(p.previousThrottle) and (p.throttle or 0)>0 then
  local reserve=math.sqrt(math.max(0,1-utilisation*utilisation))
  local rise=2*(1-slow)+slow*(.25+1.75*reserve)
  local limit=math.min(p.throttle,p.previousThrottle+dt*rise)
  feed=clamp(limit/p.throttle,0,1)
 end
 return {target=p.target,utilisation=utilisation,bodyRate=rate,yawAcceleration=acceleration,rateCap=cap,feedCap=feed}
end
function M.step(s,p)
 local out={engineCap=1,yawCap=1,feedCap=1,brakes={},slip=0,slipMin=0,slipMax=0,body=0}
 if p.native or p.blocked or not finite(p.speed) or p.speed<0 then s.slip={};s.integral=0;s.priorError=0;s.previousBody=nil;s.engineCap=nil;s.exitBody=nil;s.exitYaw=nil;return out end
 local dt=clamp(finite(p.dt) and p.dt or 0,0,.1);local blend=1-math.exp(-dt/.08)
 local maxLoad=0
 for _,w in ipairs(p.wheels)do if w.driven then maxLoad=math.max(maxLoad,w.load or 0)end end
 local sum,weight,highest,lowest=0,0,0,.5
 local driven={}
 for _,w in ipairs(p.wheels)do
  if w.driven and not w.broken and finite(w.speed) and finite(w.load) and w.load>=math.max(150,maxLoad*(p.loadMin or .3)) then
   local ref=M.reference(p.speed,p.lateral or 0,p.yaw or 0,w.x,w.y,w.ground)
   local raw=M.slip(w.speed,ref)
   local old=s.slip[w.id];local slip=old and old+(raw-old)*blend or raw
   s.slip[w.id]=slip;sum=sum+slip*w.load;weight=weight+w.load
   highest=math.max(highest,slip);lowest=math.min(lowest,slip)
   driven[#driven+1]={id=w.id,slip=slip}
  end
 end
 local observed=p.worst and highest or weight>0 and sum/weight or 0
 out.slip=observed;out.slipMax=highest;out.slipMin=#driven>0 and lowest or 0
 local target=p.target or .12
 local utilisation
 if p.exitGuard==true then
  utilisation=M.exitUtilisation(p)
  if not p.exitGuardParts or p.exitGuardParts.budget~=false then target=M.exitTarget(p.baseTarget or target,utilisation)end
 end
 local error=math.max(0,observed-target)
 if error>0 and weight>0 and (p.throttle or 0)>0 then
  local derivative=dt>0 and math.max(0,(error-s.priorError)/dt) or 0
  local raw=2.5*error+.8*s.integral+.05*derivative
  -- Anti-windup: never accumulate further while output is saturated.
  if raw<1 then s.integral=clamp(s.integral+error*dt,0,1.25)end
  out.engineCap=1-clamp(2.5*error+.8*s.integral+.05*derivative,0,1)
 else s.integral=s.integral*math.exp(-dt*12)end
 if s.engineCap and out.engineCap>s.engineCap then out.engineCap=math.min(out.engineCap,s.engineCap+dt*8)end
 s.engineCap=out.engineCap
 s.priorError=error
 -- Diff-assist only: no braking of equal wheel overspeed or at road speed.
 local spread=highest-lowest
 if p.speed<10 and spread>.20 then
  local split=clamp((spread-.20)/.20,0,1)
  for _,w in ipairs(driven)do
   if w.slip>.10 then out.brakes[w.id]=clamp((w.slip-.10)*3*split,0,.7)end
  end
 end
 local body=math.abs(p.bodySlip or 0)
 local rate=s.previousBody and dt>0 and (body-s.previousBody)/dt or 0;s.previousBody=body
 local onset=clamp((p.bodyThreshold or .14)*.7,.08,.12)
 if body>onset then
  local severity=clamp((body-onset)/.25+math.max(0,rate)*.4,0,1)
  out.body=severity;out.yawCap=1-severity
  if p.speed>3 and (p.brake or 0)<.65 and p.outerFront then
   out.brakes[p.outerFront]=math.max(out.brakes[p.outerFront] or 0,severity*.7)
  end
 end
 -- A yaw-rate overshoot also owns engine authority, not only a wheel
 -- pulse. Threshold follows the driver's existing yaw tolerance, with
 -- .4rad/s as the nominal baseline.
 if p.speed>3 and p.mu and p.mu>0 then
  local desired=p.frontAngle and p.wheelbase and p.speed*p.frontAngle/(p.wheelbase+.0035*p.speed*p.speed) or 0
  local cap=p.mu*9.81/p.speed;desired=clamp(desired,-cap,cap)
  local excess=math.abs(p.yaw or 0)-math.abs(desired)
  local trigger=math.max(.25,(p.yawThreshold or .15)*(.4/.15))
  if excess>trigger then
   local severity=clamp((excess-trigger)/(2*trigger),0,1)
   out.yawCap=math.min(out.yawCap,1-severity)
   if (p.brake or 0)<.65 and p.outerFront then out.brakes[p.outerFront]=math.max(out.brakes[p.outerFront] or 0,severity*.7)end
  end
 end
 -- Front-axle slip detects ploughing before the body swings. Brake the
 -- inner rear to help the requested turn, not an outer front already busy
 -- supplying lateral force. Ordinary bicycle residuals stay below .15rad.
 if p.frontAngle and p.wheelbase and p.speed>3 and body<.3 then
  local actual=math.atan2((p.lateral or 0)+(p.yaw or 0)*p.wheelbase*.5,p.speed)
  local front=math.abs(actual-p.frontAngle)
  local desired=p.speed*p.frontAngle/(p.wheelbase+.0035*p.speed*p.speed)
  if front>.15 and (p.yaw or 0)*desired>=0 and math.abs(p.yaw or 0)<.8*math.abs(desired) then
   local severity=clamp((front-.15)/.3,0,.5)
   out.yawCap=math.min(out.yawCap,1-severity)
   if (p.brake or 0)<.65 and p.innerRear then
    out.brakes[p.innerRear]=math.max(out.brakes[p.innerRear] or 0,severity*.4)
   end
  end
 end
 -- At most .10 pedal of small feed-forward restriction; driver plan owns
 -- timing/traffic and learned mu owns lateral utilisation. No extra brake.
 if p.phase=='exit' and p.clear and p.curvature and p.curvature>0 and p.mu and p.mu>0 and p.previousThrottle then
  local utilisation=clamp(p.speed*p.speed*p.curvature/(p.mu*9.81),0,1)
  if utilisation>.7 and (p.throttle or 0)>0 then
   local limit=p.previousThrottle+dt*(2-.8*utilisation)
   limit=math.max(p.throttle-.10,math.min(p.throttle,limit))
   out.feedCap=limit/p.throttle
  end
 end
 if p.exitGuard==true then
  out.exitGuard=exitResponse(s,p,dt,utilisation)
  out.exitGuard.target=target
  out.engineCap=math.min(out.engineCap,out.exitGuard.rateCap)
  out.feedCap=math.min(out.feedCap,out.exitGuard.feedCap)
 end
 return out
end
return M
