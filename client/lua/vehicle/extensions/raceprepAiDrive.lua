-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- AI driver aids (vehicle side, RacePrep add-on).
-- Assists layer between the AI brain and physics: each updateGFX it reads the
-- AI's raw input demands (input.lastInputs.ai) plus wheel/yaw state, reshapes
-- throttle/brake/per-wheel brakeTorque, and re-emits on its own source so the
-- AI's filtered values get replaced downstream. Configured per driver by the
-- career driverTypes layer; inactive (full passthrough) until configure() runs.
--
--   * pedal-steer blend ("string theory"): pedal authority decays with |steer|
--     — full throttle on a straight wheel, faded under lock; brake keeps a
--     trail floor so turn-in still rotates the car.
--   * TC: driven-wheel longitudinal slip above the threshold scales throttle
--     down; cfg.tcSlip is the "sport" knob (rookie ~0.10, sport ~0.25).
--   * ABS: a wheel's rolling speed far below vehicle speed means lock —
--     scale that wheel's brakeTorque (per-wheel pump, not global release).
--   * STC: desired yaw from the MEASURED road-wheel angle on a bicycle model
--     (r_des = v·δ/(L+K·v²), capped at μ·g/v), detected by yaw error AND
--     sideslip — oversteer -> throttle cut + outer-front brake, understeer ->
--     light trim + inner-rear brake (never stacked on a braking car).

local M = {}

local SRC = "raceprepAiDrive"
local cfg = nil                  -- nil = inactive passthrough
local sm = { thr = 1, brk = 1 }  -- smoothed caps so aids don't saw the pedals
local wheelbase = 3.0
local yawRate = function() return 0 end -- resolved in configure()
local aidsTbl            -- one reused _G.rpAids table (armed-only publish)
local lastWaEff          -- wheel angle rDes used this frame (measured or est)
local stcLatch=nil
local stcReleaseTimer=0
local stcPrevSlip,stcPrevOverErr,stcPrevUnderErr=nil,nil,nil
local brakeDecel=nil
local routeFn,routeIdx=nil,nil
local lawState={phase='idle',peakSteer=0}
local lawLastPos,lawLastSpeed=nil,nil
local lawCounts={}
-- The native brake remains a floor, so the law needs no pre-threshold brake
-- overlap. It only lifts throttle for the final quarter-second before the
-- computed point; approach brake remains exactly zero.
local BRAKE_APPROACH_RAMP_S=0
local BRAKE_APPROACH_LIFT_S=0.25
-- The rating envelope is an optimistic statics estimate. In the matched
-- r4bA1/C1b field, the ETK800's straight full-brake p90 was 9.71 m/s^2
-- against an 11.39 m/s^2 raw envelope; this is the least-capable model ratio
-- (0.85). Apply that global conservative scale without restoring the early
-- part-pedal ramp. Live threshold accuracy still requires the A/B run.
local BRAKE_LAW_DECEL_SCALE=0.85
local brakeDecelRaw=nil
-- v7 (round 6): the law braked late at curved braking zones because it
-- planned full-pedal straight-line decel while the pedal-steer blend took
-- 15-35 % of the pedal away (C1 Covet hairpin: planned 8.58, got 5.9 m/s^2).
--   * shape: each plan segment's decel = envelope x the brake cap the blend
--     will allow at the steer that segment's curvature needs (learned
--     steer-per-curvature), integrated back from the target;
--   * hold: once braking, a jittering planner distance cannot release the
--     brake until the margin clears BRAKE_HOLD_S;
--   * learned decel: achieved straight full-pedal decel replaces the global
--     0.85 scale per car (grip correction only).
local BRAKE_HOLD_S=0.3
local LEARN_MIN,LEARN_MAX=0.6,1.0
local brakeScale=BRAKE_LAW_DECEL_SCALE
local gripLib,gripState,gripFile,gripPrevSlip,gripSlideActive
local limitLib,limits,limitFile,limitSaved
local brakeObservation,limitElapsed,saveElapsed=nil,0,0
local wheelHistory={}
local absOwnership
local STEER_K_DEFAULT=15
-- v8 (round 8): the awareness rings are the traffic authority. Their front
-- cap reaches out to 4 s x this car's edge scale (0.85..1.25 by
-- carefulness; 1.07 = 4.28 s on the default dials) of time-to-contact
-- (bumper gap / closing speed, or / own speed when not closing). Beyond that
-- horizon the native brake is not a floor: in 27 % of round-8 C8 braking
-- rows native braked with the only car in the plan beyond 5 s, mostly early
-- for a route corner the law still had ~43 m of margin on (ETK800 full
-- pedal at 40 m/s with the lead 194 m ahead).
-- The native gap is centre-to-centre along the plan, so one car length is
-- taken off before the ring formula. Inside the horizon nothing changes.
-- v8.1: GE sends the car's ring scale (setRingScale); unset falls back to
-- the widest ring (5 s). "Beyond" is sticky with the rings' own hysteresis
-- factor: entered above horizon x hyst, left at or below the horizon.
local RING_FRONT_OUTER_S=4
local RING_SCALE_MIN,RING_SCALE_MAX=0.85,1.25
local RING_HYST_MIN,RING_HYST_MAX=1.05,1.15
local RING_HYST_DEFAULT=1.105
local ringScale=nil
local ringHyst=RING_HYST_DEFAULT
local function trafficHorizon() return RING_FRONT_OUTER_S*(ringScale or RING_SCALE_MAX) end
local TRAFFIC_CAR_LEN_M=5
local steerK=STEER_K_DEFAULT
local lawShape={}
function M.resetBrakeLawTelemetry() lawCounts={} end
local nativeAidState=nil

local function finite(x)
  return type(x)=='number' and x==x and x~=math.huge and x~=-math.huge
end

local function pedal(x)
  if not finite(x) then return 0 end
  return math.max(0,math.min(1,x))
end

local function resetBrakeLawPlan()
  lawState.phase='idle';lawState.peakSteer=0;lawState.trafficBeyond=nil
  routeFn=nil;routeIdx=nil
  lawLastPos,lawLastSpeed=nil,nil
end

local function publishBrakeLawPassthrough(reason)
  local rec=package.loaded.raceprepTelem
  if rec and rec.isArmed and rec.isArmed() then
    local a=aidsTbl
    if not a then a={} aidsTbl=a end
    rawset(_G,'rpAids',a)
    a.sThr,a.sBrk=1,1
    a.clip,a.prim='', ''
    a.stc,a.slipEff='',0
    a.slideCutCap,a.brakeAssistWheel,a.brakeAssistAmount=1,'',0
    a.escYawErr,a.escWheel,a.escAmount,a.tcTrim,a.escBraking=0,'',0,0,0
    a.moving,a.braking=false,false
    a.waEff=nil
    a.brakeLawPhase='passthrough'
    a.thrRiseEff,a.exitBlendOn=nil,0
    a.gearFloor2Curv,a.gearFloor2Phase=nil,nil
    a.brakeLawReason=reason
    a.brakeLawDistance,a.brakeLawRequired=nil,nil
    a.brakeLawMargin,a.brakeLawTargetSpeed,a.brakeLawDecel=nil,nil,nil
    a.brakeLawEnvelopeDecel=nil
    a.brakeLawBrake=nil
    a.brakeLawTargetKind,a.brakeLawSpeedMode='',''
    a.brakeLawTrafficDistance,a.brakeLawTrafficMinProjSpeed=nil,nil
    a.brakeLawTrafficTargetSpeed,a.brakeLawTrafficClosingSpeed=nil,nil
    a.brakeLawRouteSpeed,a.brakeLawRoadSpeedLimit=nil,nil
    lawCounts['passthrough:'..reason]=(lawCounts['passthrough:'..reason] or 0)+1
    a.brakeLawCounts=lawCounts
  elseif rawget(_G,'rpAids') then
    rawset(_G,'rpAids',nil)
  end
end

-- A hard relocation invalidates the cached native plan identity and brake
-- phase. Save the new pose as the baseline so the next tick reacquires the
-- live plan without treating the relocation as driving progress.
local function brakeLawPositionJump(dt,speed)
  local p=obj and obj.getPosition and obj:getPosition()
  if not p or not (finite(p.x) and finite(p.y) and finite(p.z)) then
    lawLastPos,lawLastSpeed=nil,nil
    return false
  end
  local jumped=false
  if lawLastPos then
    local dx,dy,dz=p.x-lawLastPos.x,p.y-lawLastPos.y,p.z-lawLastPos.z
    local moved=math.sqrt(dx*dx+dy*dy+dz*dz)
    local elapsed=finite(dt) and math.max(0,dt) or 0
    local speedNow=finite(speed) and math.abs(speed) or 0
    local expected=math.max(lawLastSpeed or 0,speedNow)*elapsed
    jumped=moved>math.max(12,expected+8)
    if jumped then
      lawState.phase='idle';lawState.peakSteer=0;lawState.trafficBeyond=nil
      routeFn=nil;routeIdx=nil
    end
  end
  lawLastPos={x=p.x,y=p.y,z=p.z}
  lawLastSpeed=finite(speed) and math.abs(speed) or 0
  return jumped
end

-- Ideal stopping distance for the supplied *per-car* longitudinal envelope.
-- No default is invented when the envelope or target is unavailable.
local function brakePoint(speed,target,decel)
  if not (finite(speed) and finite(target) and finite(decel))
      or speed<0 or target<0 or decel<=0 then return nil end
  return math.max(0,(speed*speed-target*target)/(2*decel))
end
M._brakePoint=brakePoint

local function effectiveBrakeDecel(decel,scale)
  if not finite(decel) or decel<=0 then return nil end
  return decel*(finite(scale) and scale or BRAKE_LAW_DECEL_SCALE)
end
M._effectiveBrakeDecel=effectiveBrakeDecel

-- One EMA step of the achieved/envelope braking ratio. Samples outside a
-- plausible band (airborne, kerb, sensor spike) are clipped, and the result
-- stays inside [LEARN_MIN, LEARN_MAX] so one bad stop cannot unhinge it.
local function learnBrakeScale(scale,sample,w)
  if not (finite(scale) and finite(sample) and finite(w)) then return scale end
  sample=math.max(0.5,math.min(1.1,sample))
  w=math.max(0,math.min(1,w))
  return math.max(LEARN_MIN,math.min(LEARN_MAX,scale+(sample-scale)*w))
end
M._learnBrakeScale=learnBrakeScale

-- Fraction of the full-pedal envelope the blend allows at |steer| a (the
-- same brkCap updateGFX applies; the law's straight 'brake' phase bypasses
-- it below 0.10).
local function shapeFraction(shape,a)
  if not shape or not shape.blend or a<0.10 then return 1 end
  local budget=math.max(0,1-a*(shape.share or 0.85))
  return math.max(shape.floor or 0.25,budget^(shape.pow or 0.7))
end
M._shapeFraction=shapeFraction

local function absCurv(node)
  local c=node and node.curvature
  return finite(c) and math.abs(c) or 0
end

-- The native module holds its plan as an upvalue. This is the same read-only
-- contract used by raceprepTelem; re-resolve after any ai swap or reset.
local function readPlan()
  local fn=ai and ai.updateGFX
  if type(fn)~='function' or not debug or not debug.getupvalue then return nil end
  if fn~=routeFn then routeFn=fn;routeIdx=nil end
  if not routeIdx then
    for i=1,2000 do
      local ok,name=pcall(debug.getupvalue,fn,i)
      if not ok or not name then break end
      if name=='currentRoute' then routeIdx=i;break end
    end
  end
  if not routeIdx then return nil end
  local ok,name,route=pcall(debug.getupvalue,fn,routeIdx)
  if not ok or name~='currentRoute' or type(route)~='table' then return nil end
  return type(route.plan)=='table' and route.plan or nil
end

-- Find a local minimum in the planner's forward speed profile, not a route
-- horizon or arbitrary curvature point. Distances are along plan segments.
-- The bounded scan is read-only; incomplete/invalid segments fail closed.
local function nextBrakeTarget(plan,speed,decel,shape,state)
  if type(plan)~='table' or not finite(speed) or not finite(decel) or decel<=0
      or not finite(plan.planCount) or plan.planCount<3 or plan.planCount>512
      or not finite(plan.egoXnormOnSeg) or plan.egoXnormOnSeg<0 or plan.egoXnormOnSeg>1
      or not plan[1] or not finite(plan[1].length) or plan[1].length<=0 or plan[1].length>75 then return nil end
  if finite(plan.stopSeg) and plan.stopSeg<=plan.planCount then return nil end
  -- Native traffic and GE racecraft speed limits retain authority.
  if plan.trafficMinProjSpeed~=math.huge and not finite(plan.trafficMinProjSpeed) then return nil,'traffic' end
  local trafficPresent=plan.trafficMinProjSpeed~=math.huge
  local trafficTarget=nil
  local trafficBeyond=false
  if state and not trafficPresent then state.trafficBeyond=nil end
  if trafficPresent then
    if not finite(plan.distances) or plan.distances<0
        or not finite(plan.trafficTargetSpeed) or plan.trafficTargetSpeed<0 then
      return nil,'traffic'
    end
    local closing=speed-plan.trafficMinProjSpeed
    local ttc=math.max(0,plan.distances-TRAFFIC_CAR_LEN_M)
      /((closing>0 and closing) or math.max(speed,1e-6))
    local horizon=trafficHorizon()
    local wasBeyond=state~=nil and state.trafficBeyond==true
    if wasBeyond then trafficBeyond=ttc>horizon
    else trafficBeyond=ttc>horizon*ringHyst end
    if state then state.trafficBeyond=trafficBeyond end
    -- Preserve the native target and gap as the lead-car contract. This
    -- candidate only adds an earlier request; updateGFX still takes the max
    -- with nativeBrake, and malformed lead data above still yields to stock.
    if plan.trafficTargetSpeed<speed then
      local required=brakePoint(speed,plan.trafficTargetSpeed,decel)
      if not required then return nil,'traffic' end
      trafficTarget={distance=plan.distances,target=plan.trafficTargetSpeed,
        required=required,margin=plan.distances-required,decel=decel,kind='traffic'}
    end
  end
  local distance=plan[1].length*(1-plan.egoXnormOnSeg)
  local first=distance
  -- Margin for a target at plan node idx. Without a shape it is the
  -- straight-line distance - brakePoint(). With one, the allowed speed is
  -- integrated back from the target over each segment's blend-limited
  -- decel and expressed as metres at the nominal decel, so phases and
  -- telemetry keep their meaning. Targets at/above the car's speed keep
  -- required=0 (round 5 lift fix).
  local function targetAt(idx,dist,target,cnode)
    local required=brakePoint(speed,target,decel)
    if not required then return nil end
    local margin=dist-required
    if shape and target<speed then
      local v2=target*target
      for j=idx-1,1,-1 do
        local len=j==1 and first or plan[j].length
        local a=math.min(1,(shape.k or STEER_K_DEFAULT)*math.max(absCurv(plan[j]),absCurv(plan[j+1])))
        if j==1 then a=math.max(a,shape.steer or 0) end
        v2=v2+2*decel*shapeFraction(shape,a)*len
      end
      margin=(v2-speed*speed)/(2*decel)
      required=math.max(0,dist-margin)
    end
    return {distance=dist,target=target,required=required,margin=margin,
      decel=decel,kind='route',curvature=absCurv(cnode)}
  end
  local best=nil
  local descending=nil
  local scanned=1
  for i=2,math.min(plan.planCount-1,128) do
    local prev,node,nxt=plan[i-1],plan[i],plan[i+1]
    -- Any malformed or over-long segment means the route between it and its
    -- neighbours is unverified — what it hides cannot be ruled out, so the
    -- whole scan fails closed rather than trusting nearer targets.
    if type(prev)~='table' or type(node)~='table' or type(nxt)~='table'
        or not finite(node.length) or node.length<=0 or node.length>75
        or not finite(prev.speed) or not finite(node.speed) or not finite(nxt.speed)
        or not finite(node.curvature) or node.speed<0 then return nil end
    local target=node.speed
    if target<=prev.speed and target<=nxt.speed
        and (target<prev.speed or target<nxt.speed) then
      local cand=targetAt(i,distance,target,node)
      if not cand then return nil end
      if not best or cand.margin<best.margin then best=cand end
    elseif target<prev.speed then
      -- If the scanned route ends mid-descent (>500 m or the node bound),
      -- its current low point is still a real planner speed constraint.
      descending=targetAt(i,distance,target,node)
      if not descending then return nil end
    else
      -- A rebound means the earlier descent was not the scan boundary.
      descending=nil
    end
    distance=distance+node.length
    scanned=i
    if distance>500 then break end
  end
  -- A declining plan endpoint has no following node with which to form a
  -- local minimum. It is still an actionable slowdown, including a stop.
  if scanned==plan.planCount-1 then
    local last=plan[plan.planCount]
    if type(last)~='table' or not finite(last.speed) or last.speed<0 then return nil end
    if last.speed<plan[scanned].speed then
      local cand=targetAt(plan.planCount,distance,last.speed,last)
      if not cand then return nil end
      if not best or cand.margin<best.margin then best=cand end
    end
  end
  if not best then best=descending end
  -- Native trafficTargetSpeed is the calculated cap; distances is the
  -- along-plan distance. Missing lead details must not imply a clear road.
  if trafficPresent then
    if trafficTarget then
      if not best or trafficTarget.margin<best.margin then best=trafficTarget end
    elseif best and not trafficBeyond and (plan.distances<best.distance
        or plan.trafficMinProjSpeed<best.target
        or plan.trafficTargetSpeed<=speed) then
      return nil,'traffic'
    end
  end
  if not best then return nil,'no-plan' end
  best.trafficBeyond=trafficPresent and trafficBeyond or nil
  if ai and (ai.speedMode=='limit' or ai.speedMode=='set') then
    if not finite(ai.routeSpeed) or ai.routeSpeed<=math.max(speed,best.target) then return nil,'cap' end
  elseif ai and ai.speedMode=='legal' then
    local limit=plan[1].roadSpeedLimit
    if not finite(limit) or limit<=math.max(speed,best.target) then return nil,'cap' end
  end
  return best
end
M._nextBrakeTarget=nextBrakeTarget

-- Blend brake demand only across the final 0.25 s before the full-brake
-- point. Outside this window approach brake is exactly zero.
local function approachBrakeRequest(target,speed)
  if not target or not finite(target.margin) or target.margin<=0 or not finite(speed)
      or not finite(target.target) or speed<=target.target then return 0 end
  local rampDistance=speed*BRAKE_APPROACH_RAMP_S
  if rampDistance<=0 or target.margin>=rampDistance then return 0 end
  return math.max(0,math.min(1,1-target.margin/rampDistance))
end

-- The target is recomputed every frame. Steering unwind is a proxy for apex
-- passage, not a measured apex; unknown plans immediately pass stock through.
local function stepLaw(plan,speed,steer,decel,state,shape)
  state=state or {phase='idle',peakSteer=0}
  if not finite(decel) or decel<=0 then state.phase='idle';state.peakSteer=0;return nil,'no-env' end
  local target,reason=nextBrakeTarget(plan,speed,decel,shape,state)
  if not target then state.phase='idle';state.peakSteer=0;return nil,reason or 'no-plan' end
  if target.kind=='traffic' then
    -- Traffic braking has no corner-exit phase: it must never add throttle
    -- against a lead-car cap. Native throttle flows when this request is zero.
    state.phase=target.margin<=0 and 'brake' or 'approach'
    state.peakSteer=0
    -- approachBrakeRequest returns zero at/beyond the threshold; traffic
    -- must take the same explicit full-brake branch as route targets.
    local brake=target.margin<=0 and 1 or approachBrakeRequest(target,speed)
    local lift=target.margin<=speed*BRAKE_APPROACH_LIFT_S
    return {phase=state.phase,throttle=(brake>0 or lift) and 0 or nil,
      brake=brake,target=target},'traffic'
  end
  local a=math.abs(steer or 0)
  -- A planner minimum at or above the current speed asks for no slowdown:
  -- brakePoint() is 0 there, so margin is just the distance to the dip and
  -- would otherwise lift (or, at 0 m, brake) a car that is accelerating
  -- past a minor dip. Round 5 lost ~10 s/lap to this on corner exits.
  local slowing=speed>target.target
  if state.phase=='brake' or state.phase=='trail' or state.phase=='turn' then
    state.peakSteer=math.max(state.peakSteer or 0,a)
    if speed<=target.target then
      if state.peakSteer>=0.10 and a<state.peakSteer-0.02 then state.phase='exit'
      else state.phase='turn';return {phase='turn',brake=0,target=target} end
    end
  end
  if state.phase=='exit' then
    if target.margin<=0 and speed>target.target then
      -- A second bend may bind before the previous one has unwound.
      state.phase='brake';state.peakSteer=0
    elseif slowing and target.margin>0 and target.margin<=speed*BRAKE_APPROACH_LIFT_S then
      -- Re-enter before the hard-brake point when the next target enters its
      -- short lift/handoff window; do not carry exit throttle into it.
      state.phase='approach';state.peakSteer=0
    else
      if a<0.04 then state.phase='idle';state.peakSteer=0 end
      return {phase='exit',throttle=1,brake=0,target=target}
    end
  end
  -- Hold: the planner's distance to a target jitters +-10-15 m frame to
  -- frame; a brake already on must not release on a small positive margin.
  local braking=state.phase=='brake' or state.phase=='trail'
  if slowing and (target.margin<=0 or (braking and target.margin<=speed*BRAKE_HOLD_S)) then
    -- Sticky trail: a steer passing through zero mid-corner (S-bend, or the
    -- wheel unwinding into the apex) must not unlock the straight-line
    -- full-pedal bypass; C1 Covet spun doing exactly that at 24 m/s.
    if a>=0.10 or state.phase=='trail' then state.phase='trail';state.peakSteer=math.max(state.peakSteer or 0,a)
    else state.phase='brake' end
    return {phase=state.phase,throttle=0,brake=1,target=target}
  end
  local approachBrake=approachBrakeRequest(target,speed)
  if approachBrake>0 then
    state.phase='approach';state.peakSteer=0
    return {phase='approach',throttle=0,brake=approachBrake,target=target}
  end
  state.phase='approach';state.peakSteer=0
  local lift=slowing and target.margin<=speed*BRAKE_APPROACH_LIFT_S
  return {phase='approach',throttle=lift and 0 or nil,brake=0,target=target}
end
M._stepLaw=stepLaw

-- Gear floor (dev flag gearFloor, default OFF): a learned apex-rpm ceiling
-- per corner type holds through the entry->apex window as a gearbox RANGE
-- clamp, and the gear at 'turn' entry is held to the window end. The
-- ceiling is speed-proportional: cfg.gearFloorMap stores the owner's max
-- observed apex rpm per m/s of apex speed (type->slope, learned where
-- n>=3), so cap = slope * vApex. A constant rpm cap cannot be
-- owner-faithful — within a type the owner legitimately runs higher rpm
-- at faster apex speeds — while the slope is the transferable driveline
-- demand. Types follow ascension-corner-types/1 apex-radius bands derived
-- from the route target's own curvature. The floor gear is the LOWEST gear
-- whose predicted apex engine rpm stays under the ceiling (rpm =
-- wheelAV_apex * gearRatio * drivetrain factor), so the same ceiling lands
-- on different gears for cars with different gearing. The drivetrain
-- factor k = engAV / wheelAV / gearRatio is measured live at the current
-- gear — it absorbs the final drive whether or not gearRatios already
-- include it.
--
-- Mechanism: the floor clamps the powertrain device's minGearIndex (and
-- maxGearIndex for the 'turn' hold) — device:setGearIndex() clamps every
-- caller, so the stock shiftLogic controller keeps full timing/slew/
-- lockup control and simply cannot select below the floor. Writing
-- device.gearIndex directly fights the controller's per-frame writes
-- (ratio ping-pong -> permanent shift-loss torque cut + spurious reverse
-- engagements — observed in-game as gear-locked crawling and U-turns).
-- Bounds are restored when the window closes, on configure, and whenever
-- the car is not in a forward gear (recovery space stays free).
-- Brake law and rings stay authoritative; with the flag off the
-- powertrain is never touched.
local RPM=30/math.pi
local RPM_HEADROOM=1.03
local gbDevice, engDevice, gearHold, gbBounds
local gearFloorWant, gearFloorType, gearFloorRpm, gearFloorDbg, gearFloorMin
local function gearFloorRestore()
  if gbDevice and gbBounds then
    gbDevice.minGearIndex=gbBounds.min
    gbDevice.maxGearIndex=gbBounds.max
  end
  gbBounds=nil;gearHold=nil
end
local function gearFloorTypeOf(curv)
  if not finite(curv) or curv<=1e-6 then return nil end
  local r=1/curv
  return r<=30 and 'hairpin' or r<=45 and 'slow' or r<=80 and 'medium'
    or r<=160 and 'fast' or 'kink'
end
local function propulsedWheel()
  local s,n,rw=0,0,nil
  for _, w in pairs(wheels.wheelRotators or {}) do
    if w and w.isPropulsed then
      s=s+math.abs(w.angularVelocity or 0);n=n+1
      rw=rw or (finite(w.radius) and w.radius>0 and w.radius or nil)
    end
  end
  return n>0 and s/n or nil,rw
end
local function gearFloorStep(law)
  gearFloorWant,gearFloorType,gearFloorRpm,gearFloorDbg,gearFloorMin=nil,nil,nil,nil,nil
  if not cfg.gearFloor then return end
  local phase=law and law.phase
  if not (law and law.target and law.target.kind=='route'
      and (phase=='approach' or phase=='brake' or phase=='trail' or phase=='turn')) then
    gearFloorRestore() return
  end
  local t=gearFloorTypeOf(law.target.curvature)
  gearFloorType=t
  local slope=t and cfg.gearFloorMap[t]
  if not (finite(slope) and slope>0) then gearFloorRestore()
    gearFloorDbg='noslope' return end
  local vApex=law.target.target
  if not (finite(vApex) and vApex>0) then gearFloorRestore()
    gearFloorDbg='novapex' return end
  gearFloorRpm=slope*vApex*RPM_HEADROOM
  if not gbDevice and powertrain.getDevicesByCategory then
    local l=powertrain.getDevicesByCategory('gearbox')
    gbDevice=l and l[1]
  end
  if not engDevice and powertrain.getDevicesByCategory then
    local l=powertrain.getDevicesByCategory('engine')
    engDevice=l and l[1]
  end
  local gb=gbDevice
  if not (gb and gb.gearRatios and finite(gb.minGearIndex)
      and finite(gb.maxGearIndex)) then
    gearFloorDbg='nogb:'..tostring(gb)..'/'..tostring(gb and gb.minGearIndex)
      ..'/'..tostring(gb and gb.maxGearIndex) return end
  local gi=gb.gearIndex
  -- only clamp while actually in a forward gear: neutral/reverse is
  -- recovery space the floor must never block.
  if not (finite(gi) and gi>=1) then gearFloorRestore()
    gearFloorDbg='gi:'..tostring(gi) return end
  local wAV,rw=propulsedWheel()
  if not (wAV and finite(rw) and rw>0) then
    gearFloorDbg='wheel:'..tostring(wAV)..'/'..tostring(rw) return end
  local eAV=engDevice and engDevice.outputAV1 or nil
  local k=(finite(eAV) and eAV>0 and wAV>0
    and gb.gearRatios[gi] and gb.gearRatios[gi]>0)
    and eAV/(wAV*gb.gearRatios[gi]) or 1
  local capAV=gearFloorRpm/RPM
  local wavApex=vApex/rw
  local floor,top=nil,0
  for g in pairs(gb.gearRatios) do
    if type(g)=='number' and g>top then top=g end
  end
  for g=1,top do
    local r=gb.gearRatios[g]
    if r and r>0 and wavApex*r*k<=capAV then floor=g break end
  end
  if not floor then gearFloorRestore()
    gearFloorDbg='nofloor:cap='..string.format('%.0f',capAV)
      ..' k='..string.format('%.2f',k)..' top='..top return end
  if not gbBounds then
    gbBounds={min=gb.minGearIndex,max=gb.maxGearIndex}
  end
  if phase=='turn' then
    -- full hold at the gear present on turn entry (never below floor):
    -- the window's spec is no shifts inside the corner proper.
    gearHold=gearHold or math.max(gi,floor)
    gb.minGearIndex=gearHold
    gb.maxGearIndex=gearHold
    gearFloorWant=gearHold
  else
    gearHold=nil
    gb.minGearIndex=math.max(gbBounds.min,floor)
    gb.maxGearIndex=gbBounds.max
    gearFloorWant=floor
  end
  gearFloorMin=floor
end
M._gearFloorStep=gearFloorStep
M._gearFloorTypeOf=gearFloorTypeOf
M._gearFloorDebug=function()
  return gbDevice,engDevice,gearHold,gearFloorWant,gearFloorType,gearFloorRpm,gearFloorMin
end

-- GE sends this car's awareness-ring edge scale and hysteresis factor
-- (awarenessRings.parameters). Independent of the envelope: setBrakeEnvelope
-- re-arms the law without touching it; release() clears it.
function M.setRingScale(scale,hyst)
  if not finite(scale) then return false end
  ringScale=math.max(RING_SCALE_MIN,math.min(RING_SCALE_MAX,scale))
  if finite(hyst) then ringHyst=math.max(RING_HYST_MIN,math.min(RING_HYST_MAX,hyst)) end
  return true
end
M._trafficHorizon=trafficHorizon

function M.setBrakeEnvelope(decel)
  brakeDecelRaw=finite(decel) and decel>0 and decel or nil
  brakeScale=(not cfg or cfg.brakeLearning~=false) and limits and limits.ratio or BRAKE_LAW_DECEL_SCALE
  brakeObservation=nil
  steerK=STEER_K_DEFAULT
  brakeDecel=effectiveBrakeDecel(brakeDecelRaw,brakeScale)
  resetBrakeLawPlan()
  return brakeDecel~=nil
end

local function resetStc()
  stcLatch=nil
  stcReleaseTimer=0
  lastWaEff=nil
  stcPrevSlip,stcPrevOverErr,stcPrevUnderErr=nil,nil,nil
end

local function aiIn(name)
  local li = input.lastInputs and input.lastInputs["ai"]
  return li and tonumber(li[name]) or 0
end

local function eachWheel(fn)
  for _, w in pairs(wheels.wheelRotators or {}) do
    if w then fn(w) end
  end
end

-- front road-wheel angle measured from node geometry (same method stock
-- esc.lua uses): acos of the planar angle between the wheel's node pair and
-- the car's right/forward axes, signed by the steering input direction.
-- Same sign as steering input, getYawAngularVelocity and sideslip (verified
-- live 2026-10-30: the opposite sign here made rDes anti-correlated with
-- actual yaw). + is a RIGHT turn: in V7 telemetry (etk800, Hirochi 003)
-- steer>0 loads the LEFT wheels in 1431 of 1447 steady cornering rows and
-- the path rotates clockwise. (The 2026-10-30 note called + "left"; the
-- sign relation was right, the label was not.)
-- Automation rigid-hub wheels don't steer their node pair — the read parks
-- at ~0 or a fixed ~90deg — so the value is plausibility-gated and the rDes
-- path falls back to input*waLock. waLock self-calibrates on cars where the
-- read is good; on cars where it never is, the default stands.
local waTrust, waBadT, waLock = true, 0, 0.5
local function frontWheelAngle(dt)
  local si = input.steering or 0
  local fw = nil
  for _, w in pairs(wheels.wheelRotators or {}) do
    local n = (w.name or ''):sub(-2)
    if n == 'FL' or n == 'FR' then
      if (si < 0) == (n == 'FR') then fw = w break end
    end
    fw = fw or (n:sub(1, 1) == 'F' and w)
  end
  if not fw then return nil end
  local a = math.acos(math.max(-1, math.min(1,
    obj:nodeVecPlanarCosRightForward(fw.node1, fw.node2))))
  if a > 1.5708 then a = math.pi - a end
  if a ~= a then return nil end
  local asi = math.abs(si)
  -- implausible: beyond any real lock, or parked straight while the input
  -- is committed. Sustained for ~0.4s the pair is proven dead for good
  -- (geometry doesn't change mid-run) — trust drops and stays dropped.
  local bad = a > 0.7 or (asi > 0.35 and a < 0.02)
  waBadT = bad and waBadT + (dt or 0) or math.max(0, waBadT - 2 * (dt or 0))
  if waBadT > 0.4 then waTrust = false end
  if bad or not waTrust then return nil end
  if asi > 0.4 and a > 0.05 then
    waLock = math.max(0.15, math.min(0.9,
      waLock + (a / asi - waLock) * 0.02))
  end
  return a * ((si < 0) and -1 or 1)
end

local permit,gearPermit,recovering
local function stepGearPermit(curvature,plan,speed,throttle,clips)
  if not (permit and permit.hook) then return end
  local ev=electrics and electrics.values or {}
  gearPermit.step(permit,curvature,plan and gearPermit.onRibbon(plan,obj:getPosition()),
    speed,throttle>=0.95,gearPermit.traction(clips,ev),recovering)
end

function M.setGearPermitRecovery(on)
  recovering=on==true
  if recovering then M._steerDampRelease(true) end
  if recovering and permit then stepGearPermit(nil,nil,0,0) end
end

local exitSteer,exitSpeed,exitTime
local function resetExitBlend()
  exitSteer,exitSpeed,exitTime=nil,nil,0
end

local function exitBlendStep(dt,steer,speed,brake)
  local rising=exitSpeed~=nil and speed>exitSpeed
  if brake>0 or not exitSteer or steer>exitSteer+0.02 then
    exitTime,exitSteer=0,steer
  else
    exitTime=exitTime+dt
    exitSteer=math.min(exitSteer,steer)
  end
  exitSpeed=speed
  return exitTime>=0.15 and rising
end

local function riseResponse(cap,current,response,rise)
  return cap>current and rise or response
end
local assist, nativeEsc, aidsAnnounced
local function smoothRamp(value, start, finish)
  local t = math.max(0, math.min(1, (value-start)/(finish-start)))
  return t*t*(3-2*t)
end

function M._slideLimits(sideslip, wheelSlip, tcStart, tcBand)
  return 1-smoothRamp(math.abs(sideslip),0.30,0.70),
    1-smoothRamp(wheelSlip,tcStart+tcBand,tcStart+tcBand+0.55)
end

-- Yaw rate as a multiple of the grip yaw (stcMu*g/speed), as a 0..1 slide
-- severity. |yaw|*speed is the lateral acceleration the rotation would need
-- if the path followed it; past ~2.4 g no car here is cornering, the body is
-- rotating. A snap (the tail swinging back after a caught slide) has little
-- body slip: 5.3x on the etk800 (Hirochi 003, V7, |ss|<0.30). Clean laps in
-- 60+ logged stints (Vipere on every approved layout, etk800 on clean
-- layouts) peak at 2.2x (2.6x for two etk rows); etk snaps/spins run 4-7x.
local YAW_RATIO_START,YAW_RATIO_FULL=2.5,4.0
M.YAW_RATIO_START=YAW_RATIO_START
function M._yawSeverity(aYaw, capYaw)
  if not (finite(aYaw) and finite(capYaw)) or capYaw<=0 then return 0 end
  return smoothRamp(aYaw/capYaw, YAW_RATIO_START, YAW_RATIO_FULL)
end

local ESC_YAW_GAIN=2.04
local ESC_CAP=0.80
local raceEscAnnounced
local raceTcIntegral=0
local prevThrottle,prevBrake

function M._raceEsc(yaw,desired,slip,slipRate,gripYaw,underRate)
  local yawAbs,desiredAbs=math.abs(yaw),math.abs(desired)
  local slipAbs=math.abs(slip)
  local same=yaw*desired>=0
  local excess=yawAbs-desiredAbs
  local movingOut=slipAbs>=0.09 or (slipAbs>=0.025 and slipRate>0.02)
  local sameSlide=yaw*slip>0
  local snap=M._yawSeverity(yawAbs,gripYaw)
  if (same and movingOut and sameSlide and excess>0.075)
    or (not same and sameSlide and slipAbs>=0.09 and excess>0.075)
    or snap>0 or (slipAbs>0.30 and sameSlide) then
    local amount=math.max(0,excess-0.075)*ESC_YAW_GAIN
    amount=math.max(amount,snap*0.35,sameSlide and smoothRamp(slipAbs,0.30,0.70)*0.35 or 0)
    return 'o',yaw,math.min(ESC_CAP,amount)
  end
  local deficit=desiredAbs-yawAbs
  if same and deficit>0.16 and slipAbs>=0.045 and underRate>0.05 then
    return 'u',desired,math.min(0.16,(deficit-0.16)*0.5)
  end
  return nil,0,0
end

-- Off the brake the race ESC acts on its normal yaw-error trigger. Under
-- braking, trail-brake rotation is wanted: a bias on the already loaded
-- outer front only scrubs its lateral grip, so the car pushes, the AI
-- winds on lock and then snaps (V12 Vipere ATT 008 hairpin). Correct
-- under braking only a real oversteer slide, and never stack on a car
-- whose own ESC already works under braking.
local ESC_BRAKE_SLIP=0.20
M.ESC_BRAKE_SLIP=ESC_BRAKE_SLIP
function M._escBrakeAllowed(kind,requestedBrake,slip,yaw,hasNativeEsc)
  if requestedBrake<=0.05 then return true end
  if requestedBrake>=0.65 or hasNativeEsc or kind~='o' then return false end
  return math.abs(slip)>=ESC_BRAKE_SLIP and yaw*slip>0
end

function M._raceTc(slip,target,integral,dt,gain)
  local error=math.max(0,slip-target)
  if error<=0 then return 1,0 end
  integral=math.min(.30,integral+error*math.max(0,math.min(dt,.1))*.65)
  local trim=math.min(.80,gain*(1.6*error+integral))
  return 1-trim,integral
end

function M._smoothRelease(value,previous,dt,rate,maxTail)
  return previous and math.max(value,math.min(value+maxTail,previous-rate*math.max(0,dt))) or value
end

function M._nativeEsc(controllers)
  if not controllers or not controllers.getControllersByType then return false end
  local find=controllers.getControllersByType
  return next(find('esc') or {})~=nil
    or next(find('drivingDynamics/supervisors/yawControl') or {})~=nil
end

local RELAUNCH_SECONDS=0.85
local relaunchElapsed

function M.beginRecoveryRelaunch(n,x,y,z)
  M._steerDampRelease(true)
  relaunchElapsed=0
  local direction=obj:getDirectionVector()
  local dot=math.max(-1,math.min(1,direction.x*x+direction.y*y+direction.z*z))
  if log then log('I','AscensionAI',
    string.format('aiRecover veh %d n=%d heading_err=%.3f ramp=%.2f isAiVeh=1',
      obj:getID(),n,math.acos(dot),RELAUNCH_SECONDS)) end
end

function M._relaunchGain(elapsed)
  return math.max(0,math.min(1,elapsed/RELAUNCH_SECONDS))
end

function M._relaunchOutput(throttle,steer,dt)
  if relaunchElapsed then
    local gain=M._relaunchGain(relaunchElapsed)
    throttle=throttle*gain
    input.event("steering",steer*gain,"FILTER_AI",nil,nil,nil,SRC)
    relaunchElapsed=gain<1 and relaunchElapsed+math.max(0,dt) or nil
  end
  return throttle
end

-- Steering ownership is acquired only for an active AI and never over
-- another writer's whitelist. Native lastInputs.ai remains unmodified.
function M._steerDampPolicyIsOurs(policy)
 if policy~=M._steerDampPolicy then return false end
 for source,enabled in pairs(policy or {}) do
  if enabled and source~=SRC then return false end
 end
 return policy==nil or policy[SRC]==true
end

-- Use the native input smoother and its existing state. Only the
-- steering instance and only our selected AI event can get a higher rate.
function M._countersteerRestoreRate()
 local hook=M._countersteerRateHook
 if hook and rawget(hook.smoother,'getWithRateCapped')==hook.wrapper then
  rawset(hook.smoother,'getWithRateCapped',hook.prior)
 end
 M._countersteerRateHook=nil
end

function M._countersteerRaiseRate()
 local channel=input.state and input.state.steering
 local smoother=channel and channel.smootherPAD
 if type(smoother)~='table' or type(smoother.getWithRateCapped)~='function' then return end
 local hook=M._countersteerRateHook
 if hook then
  if smoother==hook.smoother then return end
  M._countersteerRestoreRate()
 end
 local original=smoother.getWithRateCapped
 hook={smoother=smoother,prior=rawget(smoother,'getWithRateCapped')}
 hook.wrapper=function(instance,sample,dt,rate)
  local policy=input.allowedInputSources and input.allowedInputSources.steering
  if cfg and cfg.racecraftCountersteer
   and ai and ai.isDriving and ai.isDriving()
   and input.state.steering==channel and channel.source==SRC and channel.filter=='FILTER_AI'
   and M._steerDampOwned and M._steerDampPolicyIsOurs(policy) and instance==smoother
   and finite(rate) and finite(dt) and dt>0 and type(instance.value)=='function' then
   local stockRate=rate
   rate=math.max(rate,1800/270)
   local binding=rate>stockRate and math.abs(sample-instance:value())>stockRate*dt
   if binding and not hook.binding and log then
    log('I','AscensionAI',string.format('countersteer rate veh %s stock=%.3f reflex=%.3f',
      tostring(obj:getID()),stockRate,rate))
   end
   hook.binding=binding
  end
  return original(instance,sample,dt,rate)
 end
 rawset(smoother,'getWithRateCapped',hook.wrapper)
 M._countersteerRateHook=hook
end

function M._steerDampRelease(restore)
 if M._countersteerRateHook then M._countersteerRestoreRate() end
 M._countersteerState=nil
 if M._steerDampOwned then
  local policy=input.allowedInputSources and input.allowedInputSources.steering
  if M._steerDampPolicyIsOurs(policy) then
   input.setAllowedInputSource('steering',nil)
   if restore and ai and ai.isDriving and ai.isDriving()
    and input.lastInputs and input.lastInputs.ai and finite(aiIn('steering')) then
    input.event('steering',aiIn('steering'),'FILTER_AI',nil,nil,nil,'ai')
   end
  end
 end
 M._steerDampOwned=nil;M._steerDampPolicy=nil
 M.steerDampDelta,M.steerDampDesired=0,nil
end

-- Legacy beta is positive to vehicle left. Body right = forward cross up.
function M._signedLateral(vel, dir, forward, bodyFrame)
 if bodyFrame and obj.getDirectionVectorUp then
  local up=obj:getDirectionVectorUp()
  if up then
   local x=dir.y*up.z-dir.z*up.y
   local y=dir.z*up.x-dir.x*up.z
   local z=dir.x*up.y-dir.y*up.x
   local length=math.sqrt(x*x+y*y+z*z)
   if finite(length) and length>1e-6 then
    return -(vel.x*x+vel.y*y+vel.z*z)/length
   end
  end
 end
 local x,y=vel.x-dir.x*forward,vel.y-dir.y*forward
 local lateral=math.sqrt(x*x+y*y)
 if dir.x*vel.y-dir.y*vel.x<0 then lateral=-lateral end
 return lateral
end

function M._countersteerOutput(dt,steer,v,vel,dir,reason)
 if not (finite(dt) and dt>0 and dt<=.2 and finite(steer) and finite(v) and v>3)
  or recovering or relaunchElapsed~=nil or reason=='teleport' or reason=='reset'
  or not (ai and ai.isDriving and ai.isDriving()) then
  M._steerDampRelease(true);return false
 end
 local policy=input.allowedInputSources and input.allowedInputSources.steering
 if (M._steerDampOwned and not M._steerDampPolicyIsOurs(policy))
  or (not M._steerDampOwned and policy~=nil) then
  M._steerDampRelease(false);return false
 end
 local lateral=M._signedLateral(vel,dir,v,cfg.bodyFrameSlip)
 local beta=math.atan2(lateral,v+.5)
 local demand=math.max(-1,math.min(1,steer))
 local desired=v*demand*waLock/(wheelbase+cfg.stcK*v*v)
 local yaw=yawRate()
 if not (finite(beta) and finite(yaw) and finite(desired)) then
  M._steerDampRelease(true);return false
 end
 local state=M._countersteerState or {}
 M._countersteerState=state
 local output,delta=M._countersteerReflex.step(state,dt,v,beta,yaw-desired,demand)
 if delta==0 then
  if M._countersteerRateHook then M._countersteerRestoreRate() end
  return false
 end
 if not M._steerDampOwned then
  input.setAllowedInputSource('steering',SRC,true)
  M._steerDampOwned=true
  M._steerDampPolicy=input.allowedInputSources and input.allowedInputSources.steering
 end
 M._countersteerRaiseRate()
 input.event('steering',output,'FILTER_AI',nil,nil,nil,SRC)
 M.steerDampDelta,M.steerDampDesired=0,nil
 return true,delta
end

function M._steerDampOutput(steer,speed,reason)
 M.steerDampDelta,M.steerDampDesired=0,nil
 if not (cfg and cfg.steerDamp) then return end
 if not(finite(steer) and finite(speed)) or recovering or relaunchElapsed~=nil or reason=='teleport' or reason=='reset'
  or speed<=10 or not (ai and ai.isDriving and ai.isDriving()) then
  M._steerDampRelease(true);return
 end
 local policy=input.allowedInputSources and input.allowedInputSources.steering
 if (M._steerDampOwned and not M._steerDampPolicyIsOurs(policy))
  or (not M._steerDampOwned and policy~=nil) then
  -- A competing owner changed policy; yield without clearing its state.
  M._steerDampOwned=nil;M._steerDampPolicy=nil;return
 end
 -- Reuse the existing measured-or-calibrated steering bicycle model. It
 -- expresses requested corner yaw without opposing total steady yaw.
 local desired=speed*(lastWaEff or steer*waLock)/(wheelbase+cfg.stcK*speed*speed)
 local capYaw=cfg.stcMu*9.81/speed
 desired=math.max(-capYaw,math.min(capYaw,desired))
 local delta=M._steerDamper.delta(speed,wheelbase,yawRate(),desired,cfg.stcMu,false)
 local native=math.max(-1,math.min(1,steer))
 local output=math.max(-1,math.min(1,native+delta))
 if output==native then
  M._steerDampRelease(true);M.steerDampDesired=desired;return
 end
 if not M._steerDampOwned then
  input.setAllowedInputSource('steering',SRC,true)
  M._steerDampOwned=true
  M._steerDampPolicy=input.allowedInputSources and input.allowedInputSources.steering
 end
 M.steerDampDelta,M.steerDampDesired=output-native,desired
 -- FILTER_AI is deliberately retained. Extensions run after input.updateGFX,
 -- so ownership protects this request for the next graphics/input step.
 input.event('steering',output,'FILTER_AI',nil,nil,nil,SRC)
end

local function clearBrakeAssist()
  if not assist then return end
  if assist.wheel.updateBrake==assist.hook then
    assist.wheel.updateBrake=assist.native
  end
  assist=nil
end

-- Corrective brake force at full severity, as a share of the wheel's
-- measured normal load. The 0.8 severity cap limits correction to 48%
-- of load, leaving sqrt(1-.48^2)=87.7% lateral force. This is an
-- observational 0.3 s onset calibration; see evidence/esc-tc-allcars.
-- The along-wheel lock guard and native ABS remain authoritative.
local ASSIST_LOAD=0.60
M.ASSIST_LOAD=ASSIST_LOAD
-- The axle endpoints move with the wheel carrier rather than tyre spin.
-- Their mean velocity includes suspension motion and yaw at that wheel.
-- Project onto the wheel's rolling direction, derived from its live axle.
function M._wheelGroundSpeed(w)
 if not(obj.getNodePosition and obj.getNodeVelocityVector and obj.getDirectionVectorUp) then return nil end
 local ok,speed=pcall(function()
  local p,q=obj:getNodePosition(w.node1),obj:getNodePosition(w.node2)
  local a,b=obj:getNodeVelocityVector(w.node1),obj:getNodeVelocityVector(w.node2)
  local up=obj:getDirectionVectorUp()
  local x,y,z=q.x-p.x,q.y-p.y,q.z-p.z
  local hx,hy,hz=y*up.z-z*up.y,z*up.x-x*up.z,x*up.y-y*up.x
  local len=math.sqrt(hx*hx+hy*hy+hz*hz)
  if len<1e-6 then return nil end
  return math.abs(((a.x+b.x)*hx+(a.y+b.y)*hy+(a.z+b.z)*hz)/(2*len))
 end)
 return ok and finite(speed) and speed or nil
end

function M._tcLateralTarget(target,ay,mu)
 local use=math.min(1,math.abs(ay)/math.max(.01,mu*9.81))
 return math.max(.01,target*math.sqrt(math.max(0,1-use*use)))
end

function M._growthCut(slip,rate,yaw)
 if math.abs(slip)<.09 or yaw*slip<=0 or rate<=0 then return 1 end
 return 1-math.min(.65,rate*.3)
end

function M._observeAssist(w,value,guard,severity,base)
 if M.racecraftDiagnostics then
  M._diagnosticBrakes=M._diagnosticBrakes or {}
  local r=M._diagnosticBrakes[w] or {};M._diagnosticBrakes[w]=r
  r.requested=severity;r.base=base;r.request=value;r.guard=guard
  r.frame=M._diagnosticObserver.frame()
  r.nativeTorque,r.addedTorque,r.outputTorque,r.callbackTorque,r.callbackInput,r.outputGuard,r.deliveryMode=nil,nil,nil,nil,nil,nil,nil
 end
 return value
end
function M._observeBrakeOutput(w,bias,torque,...)
 local row=M._diagnosticBrakes and M._diagnosticBrakes[w]
 if row then
  row.callbackTorque=torque
  if bias==nil then
   row.nativeTorque=nil;row.addedTorque=nil;row.outputTorque=torque
   row.callbackInput=math.max(row.base or 0,row.request or 0)
   row.deliveryMode='combined-pedal';row.outputGuard='native-pedal-mix'
  else
   row.nativeTorque=torque;row.addedTorque=bias;row.outputTorque=bias>0 and torque+bias or torque
   row.callbackInput=row.base;row.deliveryMode='additive-bias'
   row.outputGuard=not finite(torque) and 'invalid-native-torque' or w.absActive and 'native-abs'
    or bias>0 and 'bias-added' or (row.request or 0)<=0 and 'request-blocked'
    or 'native-headroom'
  end
 end
 return torque,...
end
function M._assistRequest(w, base, severity, speed,groundSpeed)
 local reference=speed
 if cfg and cfg.escGuardV2 then
  reference=groundSpeed or M._wheelGroundSpeed(w) or speed
 end
  if base>=0.65 then return M._observeAssist(w,0,'base-brake',severity,base)end
  if w.absActive then return M._observeAssist(w,0,'abs',severity,base)end
  if w.isBroken then return M._observeAssist(w,0,'broken',severity,base)end
  if not finite(w.wheelSpeed) then return M._observeAssist(w,0,'missing-wheel-speed',severity,base)end
  if math.abs(w.wheelSpeed)<0.94*reference then return M._observeAssist(w,0,'rolling-speed',severity,base)end
  if not finite(w.downForce) or w.downForce<150 then return M._observeAssist(w,0,'wheel-load',severity,base)end
  if not finite(w.brakeTorque) or w.brakeTorque<=0 then return M._observeAssist(w,0,'brake-capacity',severity,base)end
  if not finite(severity) or severity<=0 then return M._observeAssist(w,0,'no-request',severity,base)end
  local r=w.dynamicRadius or w.radius
  if not finite(r) or r<=0 then return M._observeAssist(w,0,'wheel-radius',severity,base)end
  -- Longitudinal force = severity * ASSIST_LOAD * normal load, as brake input.
  -- The original wheel callback still applies its slip/ABS controller.
  local load=finite(w.downForceRaw) and math.min(w.downForce,w.downForceRaw) or w.downForce
  return M._observeAssist(w,math.min(1,math.min(severity,1)*ASSIST_LOAD*math.max(0,load)*r/w.brakeTorque),'eligible',severity,base)
end

function M._racecraftClear()
 if not M._racecraftHooks then M._racecraftPrimary=nil;return end
 for w,r in pairs(M._racecraftHooks or {}) do
  if w.updateBrake==r.hook then w.updateBrake=r.native end
 end
 M._racecraftHooks=nil;M._racecraftPrimary=nil
end
function M._racecraftBrakes(requests,speed)
 M._racecraftHooks=M._racecraftHooks or {}
 for w,r in pairs(M._racecraftHooks)do
  if not requests[w] or requests[w]<=0 or w.updateBrake~=r.hook then
   if M.racecraftDiagnostics then M._observeAssist(w,0,'no-current-request',0,nil)end
   if w.updateBrake==r.hook then w.updateBrake=r.native end
   M._racecraftHooks[w]=nil
  end
 end
 M._racecraftPrimary=nil
 for w,amount in pairs(requests)do
  if amount>0 and type(w.updateBrake)=='function' then
   local r=M._racecraftHooks[w]
   if not r then
    r={native=w.updateBrake,applied=0};M._racecraftHooks[w]=r
    r.hook=function(w,base,...)
     local request=M._assistRequest(w,base,r.amount,r.speed)
     local torque=r.native(w,base,...)
     local bias=finite(torque) and not w.absActive and math.max(0,math.min(request*w.brakeTorque,w.brakeTorque-torque)) or 0
     if M.nativeModelAppliedPedal and bias>0 then M._modelWheelBraked=true end
     r.applied=bias>0 and bias/w.brakeTorque or 0;r.braking=base>.05 and bias>0
     if M.racecraftDiagnostics then M._observeBrakeOutput(w,bias,torque)end
     return bias>0 and torque+bias or torque
    end
    w.updateBrake=r.hook
   end
   r.amount,r.speed=amount,speed
   if not M._racecraftPrimary or r.applied>M._racecraftPrimary.applied then
    r.wheel=w;M._racecraftPrimary=r
   end
  end
 end
end
function M._racecraftStep(dt,v,vel,dir,plan,law,brake,throttle,reason)
 local lateral=M._signedLateral(vel,dir,v,cfg.bodyFrameSlip)
 local slip=math.atan2(lateral,math.abs(v)+.5)
 local yaw=yawRate();local outer=M._correctiveWheel(wheels.wheelRotators or {},true,math.abs(yaw)>.05 and yaw or slip)
 local inputs={}
 for _,w in pairs(wheels.wheelRotators or {})do
  inputs[#inputs+1]={id=w,driven=w.isPropulsed,broken=w.isBroken,load=w.downForce or 0,
   speed=math.abs(w.wheelSpeed or ((w.angularVelocity or 0)*(w.radius or 0))),
   x=w.pos and w.pos.x,y=w.pos and w.pos.y,ground=M._wheelGroundSpeed(w)}
 end
 local target=cfg.tcSlip
 if cfg.tcLateral then local sn=rawget(_G,'sensors');target=M._tcLateralTarget(target,sn and (sn.gx2 or sn.gx) or 0,cfg.stcMu)end
 local sn=cfg.racecraftExitGuard and rawget(_G,'sensors')
 local lateralAccel=sn and (sn.gx2 or sn.gx)
 return M._racecraftLib.step(M._racecraftState,{dt=dt,speed=v,lateral=lateral,yaw=yaw,bodySlip=slip,
  wheels=inputs,outerFront=outer,innerRear=M._correctiveWheel(wheels.wheelRotators or {},false,lastWaEff or aiIn('steering')),
  wheelbase=wheelbase,frontAngle=lastWaEff,target=target,worst=cfg.tcWorst,loadMin=cfg.tcLoadMin,
  exitGuard=cfg.racecraftExitGuard,baseTarget=cfg.racecraftExitGuard and cfg.tcSlip or nil,lateralAccel=finite(lateralAccel) and lateralAccel or nil,
  throttle=throttle,brake=brake,bodyThreshold=cfg.stcSlip,yawThreshold=cfg.stcErr,mu=cfg.stcMu,
  curvature=plan and math.max(absCurv(plan[1]),absCurv(plan[2])),phase=law and law.phase,
  clear=plan and plan.trafficMinProjSpeed==math.huge,previousThrottle=prevThrottle,
  blocked=recovering or relaunchElapsed~=nil or reason=='teleport'})
end

local function applyBrakeAssist(wheel, severity, speed)
  if assist and (assist.wheel~=wheel or wheel.updateBrake~=assist.hook) then clearBrakeAssist() end
  if not wheel or type(wheel.updateBrake)~='function' then return end
  if not assist then
    local state={wheel=wheel,native=wheel.updateBrake}
    state.hook=function(w,base,...)
      local extra=M._assistRequest(w,base,state.severity,state.speed)
      if base<=0.05 then
        if M.nativeModelAppliedPedal and extra>base then M._modelWheelBraked=true end
        state.applied=extra
        state.braking=false
        if M.racecraftDiagnostics then return M._observeBrakeOutput(w,nil,state.native(w,math.max(base,extra),...))end
        return state.native(w,math.max(base,extra),...)
      end
      -- Let the native callback deliver the law pedal first, including
      -- any ABS pressure relief. Add a bounded bias only if the wheel
      -- still has headroom and ABS did not intervene on this call.
      local torque=state.native(w,base,...)
      local bias=finite(torque) and not w.absActive and extra>0
        and math.max(0,math.min(extra*w.brakeTorque,w.brakeTorque-torque)) or 0
      if M.nativeModelAppliedPedal and bias>0 then M._modelWheelBraked=true end
      state.applied=bias>0 and bias/w.brakeTorque or 0
      state.braking=bias>0
      if M.racecraftDiagnostics then M._observeBrakeOutput(w,bias,torque)end
      return bias>0 and torque+bias or torque
    end
    assist=state
    wheel.updateBrake=state.hook
  end
  assist.severity,assist.speed=severity,speed
end

-- turn: + = right, as BeamNG input steering (input.lua: steering =
-- right - left) and the yaw rate in this module. Oversteer brakes the OUTER
-- front of that turn (left for a right turn), understeer the INNER rear.
function M._correctiveWheel(rotators, over, turn)
  local wantRight=over==(turn<0)
  local name=(over and 'F' or 'R')..(wantRight and 'R' or 'L')
  local cx,cy,count=0,0,0
  for _,w in pairs(rotators) do
    if (w.name or ''):sub(-2)==name and not w.isBroken then return w end
    local p=w.pos
    if p and finite(p.x) and finite(p.y) then cx,cy,count=cx+p.x,cy+p.y,count+1 end
  end
  if count<3 then return nil end
  cx,cy=cx/count,cy/count
  local best,score=nil,0
  for _,w in pairs(rotators) do
    local p=w.pos
    if p and finite(p.x) and finite(p.y) and not w.isBroken then
      local side=(cx-p.x)*(wantRight and 1 or -1)
      local axle=(cy-p.y)*(over and 1 or -1)
      if side>0.05 and axle>0.05 and side*axle>score then best,score=w,side*axle end
    end
  end
  return best
end

local function nativeGripBasis()
 local ok,mu=pcall(function() return obj:getStaticFrictionCoef() end)
 return ok and finite(mu) and mu>.01 and mu or nil
end
local function gripNotify()
 if cfg.gripStable or not(cfg and cfg.gripLearning and gripState) then return end
 local basis=nativeGripBasis()
 local fcm=basis and gripLib.fcm(gripState.lat,basis) or nil
 if log then log('I','AscensionAI',string.format('gripLearn veh %s n=%d lat=%.4f fcm=%s src=%s',
  tostring(obj.getID and obj:getID() or '?'),#gripState.samples,gripState.lat,
  fcm and string.format('%.4f',fcm) or 'unavailable',gripState.src)) end
 if obj.queueGameEngineLua and obj.getID then
  local id=obj:getID()
  if fcm then
   obj:queueGameEngineLua(string.format("local m=require('ge/extensions/raceprep/career/racing') if m._weekend and m._weekend.gripLearned then m._weekend.gripLearned(%d,%.17g,%.17g,%d) end",id,gripState.lat,fcm,#gripState.samples))
  end
  if gripFile and #gripState.samples>0 then
   local values={}
   for i,v in ipairs(gripState.samples) do values[i]=string.format('%.17g',v) end
   obj:queueGameEngineLua(string.format("require('common/raceprep/carGripLimits').persist(%d,%q,{lateralGrip=%.17g,lateralSamples={%s}})",id,gripFile,gripState.lat,table.concat(values,',')))
  end
 end
end
local function initGrip(saved)
 if not(cfg and cfg.gripLearning) then return end
 gripLib=gripLib or require('common/raceprep/carGripLimits')
 if not gripState or gripFile~=limitFile then
  local basis=nativeGripBasis()
  local params=ai and ai.getParameters and ai.getParameters()
  local fcm=params and tonumber(params.staticFrictionCoefMult)
  gripState=gripLib.new(saved or (jsonReadFile and limitFile and jsonReadFile(limitFile)),
   basis and fcm and basis*fcm or cfg.stcMu)
  gripFile=limitFile
 end
 gripPrevSlip=nil;gripSlideActive=nil
 gripNotify()
end
function M._stabilityNotify()
 local t=M._stability;if not t then return end
 local s=t.state;local basis=nativeGripBasis()
 if not (basis and s.spawnBasis) then return end
 t.reportedRatio=cfg.brakeShare and s.ratio or brakeScale
 t.reportedLat=cfg.stcMu
 if obj.queueGameEngineLua and obj.getID then
  obj:queueGameEngineLua(string.format("local m=require('ge/extensions/raceprep/career/racing') if m.stabilityLearned then m.stabilityLearned(%d,%.17g,%.17g,%.17g,%d,%d,%d,%q,%.17g,%.17g,%.17g,%.17g,%q) end",
   obj:getID(),s.exitSlip,t.reportedRatio,t.reportedLat,s.nExit,s.nBrake,s.nGrip,s.src,basis,s.brakeMedian,s.fraction,s.spawnBasis,t.file or ''))
  if t.file and s.nExit+s.nBrake+s.nGrip>0 then
   obj:queueGameEngineLua(string.format("require('common/raceprep/carStability').persist(%d,%q,{stabilityVersion=3,stability={fraction=%.17g,exitSlip=%.17g,ratio=%.17g,brakeMedian=%.17g,brakeAnchor=%.17g,nExit=%d,nBrake=%d,nGrip=%d}})",
    obj:getID(),t.file,s.fraction,s.exitSlip,s.ratio,s.brakeMedian,s.brakeAnchor,s.nExit,s.nBrake,s.nGrip))
  end
 end
end
function M.stabilityReadback()
 local t=M._stability;if not t then return nil end
 local basis=nativeGripBasis()
 return {fraction=t.state.fraction,fcm=t.state.fraction*(cfg.stabilityBand or 1),
  aggression=t.state.fraction*(cfg.stabilityBand or 1),mu=cfg.stcMu,basis=basis,
  spawnBasis=t.state.spawnBasis,brakeRatio=t.state.ratio,wear=t.lib.wear(t.state,basis),
  nGrip=t.state.nGrip}
end
function M._stabilityPause()
 local t=M._stability;if not t then return end
 t.previousSpeed=nil
 t.lib.observe(t.state,{dt=.1,speed=0,slip=0,lat=0,blocked=true},cfg)
end
function M._stabilityInit()
 if not (cfg.exitSlip or cfg.brakeShare or cfg.gripStable) then M._stability=nil;return end
 local basis=nativeGripBasis()
 if not M._stability or M._stability.file~=limitFile then
  local lib=require('common/raceprep/carStability')
  local saved=limitFile and jsonReadFile and jsonReadFile(limitFile)
  local band=cfg.stabilityBand or 1
  local params=ai and ai.getParameters and ai.getParameters()
  local planner=params and tonumber(params.staticFrictionCoefMult)
  local seed=cfg.stabilitySeed or (planner and planner/band)
  local origin=cfg.stabilitySpawnFile==limitFile and cfg.stabilitySpawnBasis or basis
  local state=lib.new(saved,seed,origin)
  if not state then
   if log then log('W','AscensionAI','stability waiting for planner seed') end
   M._stability=nil;return
  end
  M._stability={lib=lib,state=state,file=limitFile,baseMu=cfg.stcMu}
 end
 local t=M._stability
 if cfg.gripStable and t.state.nGrip>0 and basis then cfg.stcMu=t.lib.mu(t.state,basis) end
 M._stabilityNotify()
end
-- Absolute g is derived for the current contact only; it is never stored.
function M._stabilitySync()
 local t=M._stability;if not t then return end
 local basis=nativeGripBasis()
 if not basis then return end
 if not t.state.spawnBasis then t.state.spawnBasis=basis end
 if cfg.gripStable and t.state.nGrip>0 then cfg.stcMu=t.lib.mu(t.state,basis) end
end
function M._stabilityDecel(lat)
 local t=M._stability
 if not (cfg.brakeShare and t) then return brakeDecel end
 t.brakeDecel=t.lib.decel(t.state,brakeDecelRaw,lat,cfg.stcMu,nativeGripBasis())
 -- The stopping-distance solver requires a positive divisor at saturation.
 return t.brakeDecel and math.max(.001,t.brakeDecel) or nil
end
function M._stabilityExitCap(dt,ss,yaw,speed,brake,throttle,blocked)
 local t=M._stability
 if not (t and cfg.exitSlip) or math.abs(aiIn('steering') or 0)>=1 or blocked or speed<=8 or brake>.05 or throttle<=0 or yaw*ss<=0 then return 1 end
 local previous=t.state.previousSlip
 local rate=previous and (math.abs(ss)-previous)/math.max(dt,1/120) or 0
 return t.lib.exitCap(t.state,ss,rate)
end
function M._stabilityStep(dt,plan,ss,yaw,speed,brake,throttle,blocked,dirty,oversteer)
 local t=M._stability;if not t then return 1 end
 if aiIn('throttle')==nil then M._stabilityPause();return 1 end
 local sn=rawget(_G,'sensors');local ay=sn and (sn.gx2 or sn.gx)
 if not finite(ay) then t.state.corner=nil;t.previousSpeed=nil;return 1 end
 local ev=electrics and electrics.values or {}
 local lock,absActive=false,ev.absActive==true or ev.absActive==1
 for _,w in pairs(wheels.wheelRotators or {}) do
  absActive=absActive or w.absActive or (w._rpBrakeScale or 1)<1
  local r=w.dynamicRadius or w.radius
  if not w.isBroken and (w.downForce or 0)>150 and finite(r) and finite(w.angularVelocity) and speed>8 and math.abs(w.angularVelocity*r)<speed*.8 then lock=true end
 end
 local p=plan and plan[1]
 local demand=p and finite(p.speed) and p.speed*p.speed*absCurv(p)/9.81 or 0
 -- Native plans can omit p1.speed. Wheel-requested yaw and measured load
 -- keep ordinary near-limit corners observable without a fabricated plan.
 demand=math.max(demand,math.abs(ay)/9.81,speed*speed*math.abs(lastWaEff or 0)/(wheelbase+cfg.stcK*speed*speed)/9.81)
 local decel=t.previousSpeed and finite(dt) and dt>0 and (t.previousSpeed-speed)/dt or nil
 t.previousSpeed=speed
 local dir=obj:getDirectionVector();if decel then decel=decel-9.81*(dir.z or 0) end
 local prev=t.state.previousSlip
 local rate=prev and (math.abs(ss)-prev)/math.max(dt,1/120) or 0
 local changed=t.lib.observe(t.state,{dt=dt,slip=ss,lat=math.abs(ay)/9.81,speed=speed,
  demand=demand,brake=brake,throttle=throttle,decel=decel,envelope=brakeDecelRaw,
  dirty=dirty,oversteer=oversteer,blocked=blocked,lock=lock,absActive=absActive,rearSlide=yaw*ss>0,mu=cfg.stcMu,basis=nativeGripBasis()},cfg)
 M._stabilitySync()
 if changed or t.reportedRatio~=(cfg.brakeShare and t.state.ratio or brakeScale)
  or (not cfg.gripStable and t.reportedLat~=cfg.stcMu) then M._stabilityNotify() end
 if cfg.exitSlip and not blocked and speed>8 and brake<=.05 and throttle>0 and yaw*ss>0 then
  return t.lib.exitCap(t.state,ss,rate)
 end
 return 1
end

function M._updateGrip(dt,plan,slip,yaw,dirty,escKind,blocked)
 if cfg.gripStable or not(cfg.gripLearning and gripState and aiIn('throttle')~=nil) then return end
 if blocked then gripState.corner=nil;gripPrevSlip=nil;gripSlideActive=nil;return end
 local p=plan and plan[1]
 local demand=p and finite(p.speed) and p.speed*p.speed*absCurv(p)/9.81 or 0
 local sn=rawget(_G,'sensors')
 local ay=sn and (sn.gx2 or sn.gx)
 if not finite(ay) then gripState.corner=nil;return end
 local absSlip=math.abs(slip)
 local rate=gripPrevSlip and (absSlip-gripPrevSlip)/math.max(dt,1/120) or 0
 gripPrevSlip=absSlip
 if absSlip<.06 or yaw*slip<=0 then gripSlideActive=false end
 local triggered=escKind=='o' and absSlip>=.09 and rate>0 and yaw*slip>0
 local onset=triggered and not gripSlideActive
 if triggered then gripSlideActive=true end
 local velocity=obj:getVelocity()
 if math.sqrt(velocity.x^2+velocity.y^2+velocity.z^2)<=8 then gripState.corner=nil;return end
 local before=gripState.observations or 0
 gripLib.observe(gripState,demand,math.abs(ay)/9.81,dt,onset,dirty)
 if #gripState.samples>0 then cfg.stcMu=gripState.lat end
 if (gripState.observations or 0)~=before then gripNotify() end
end

local limitSaveFailure
local function saveLimits()
  if (cfg and cfg.brakeLearning==false) or not(limitFile and limits) then return end
  local current=limitLib.snapshot(limits)
  if limitSaved and math.abs(current.ratio-limitSaved.ratio)<.01
    and math.abs(current.front-limitSaved.front)<.006 and math.abs(current.rear-limitSaved.rear)<.006 then return end
  if not limitSaved and current.ratio==.85 and current.front==.18 and current.rear==.18 then return end

  local function fail(reason)
    if not limitSaveFailure and log then
      limitSaveFailure=true
      log('E','AscensionAI','carLimits save failed reason='..reason..' path='..limitFile)
    end
  end
  if not(obj and obj.getID and obj.queueGameEngineLua) then return fail('ve-queueGameEngineLua') end
  local command=string.format("require('common/raceprep/carBrakeLimits').persist(%d,%q,%.17g,%.17g,%.17g)",
    obj:getID(),limitFile,current.ratio,current.front,current.rear)
  local ok,result=pcall(obj.queueGameEngineLua,obj,command)
  if not ok or result==false then fail('ve-queue') end
end

function M.carLimitsSaved(path,ratio,front,rear)
  if path==limitFile then limitSaved={ratio=ratio,front=front,rear=rear} end
end

local function tyreLimitKey()
  local name='luukstyrethermalsandwear'
  local kts=extensions and extensions.isExtensionLoaded and extensions.isExtensionLoaded(name) and extensions[name]
  local traffic=kts and kts._trafficSimulation
  if not(traffic and traffic.shouldRun and traffic.shouldRun()) then return 'off-auto-auto' end
  local mode=kts.getThermalSimulationPaused and kts.getThermalSimulationPaused() and 'paused' or 'live'
  local profile=kts.getTyreProfilePreset and kts.getTyreProfilePreset() or 'auto'
  if profile=='auto' and kts._physicalThermal and kts._physicalThermal.getAdvancedProfileKey then
    profile=kts._physicalThermal.getAdvancedProfileKey() or profile
  end
  local slick=kts.getSlickCompoundPreset and kts.getSlickCompoundPreset() or 'auto'
  return table.concat({mode,tostring(profile),tostring(slick)},'-')
end

local limitTyres,tyrePoll= nil,0
local function loadLimits()
  local vehicle=rawget(_G,'v')
  if not(vehicle and vehicle.data) then return end
  local config=vehicle.config or {}
  local model=config.model or tostring(vehicle.data.vehicleDirectory or ''):match('vehicles/([^/]+)')
  local variant=tostring(config.partConfigFilename or 'default'):match('([^/]+)$')
  if not model then return end
  limitLib=limitLib or require('common/raceprep/carBrakeLimits')
  limitTyres=tyreLimitKey()
  local file=limitLib.path(model,variant,vehicle.data.activeParts,wheels.wheelRotators,limitTyres)
  if not file or file==limitFile then return end
  saveLimits()
  local saved=jsonReadFile and jsonReadFile(file)
  limitFile=file
  if cfg and cfg.brakeLearning==false then limits=nil else limits=limitLib.new(saved) end
  if cfg and cfg.gripLearning then initGrip(saved) end
  if cfg and M._stabilityInit then M._stabilityInit() end
  limitSaved=limits and type(saved)=='table' and limitLib.snapshot(limits) or nil
  brakeObservation=nil;wheelHistory={}
  brakeScale=limits and limits.ratio or BRAKE_LAW_DECEL_SCALE
  brakeDecel=effectiveBrakeDecel(brakeDecelRaw,brakeScale)
  if log then log('I','AscensionAI',string.format('carLimits veh %s/%s source=%s ratio=%.3f absPeakF/R=%.3f/%.3f path=%s',
    model,variant,limitSaved and 'stored' or 'default',brakeScale,limits and limits.front or .18,limits and limits.rear or .18,limitFile)) end
end

function M.refreshBrakeTyreKey()
  if cfg and tyreLimitKey()~=limitTyres then loadLimits() end
end

local function axleOf(w)
  local name=(w.name or ''):sub(-2,-2)
  if name=='F' then return 'front' end
  if name=='R' then return 'rear' end
  local pos=w.pos
  return pos and pos.y<0 and 'front' or 'rear'
end

local function updateLimits(dt,speed,dir,pedal,throttle)
  if not (limits and finite(dt) and dt>0) then return end
  saveElapsed=saveElapsed+dt
  tyrePoll=tyrePoll+dt
  if tyrePoll>=1 then tyrePoll=0;M.refreshBrakeTyreKey() end
  if saveElapsed>=5 then saveElapsed=0;saveLimits() end
  limitElapsed=limitElapsed+dt
  if limitElapsed<.08 then return end
  dt,limitElapsed=limitElapsed,0
  local prior=brakeObservation
  brakeObservation={speed=speed,pedal=pedal}
  local sensor=rawget(_G,'sensors')
  local lat=sensor and sensor.gx
  if not(prior and speed>8 and throttle<.12 and prior.pedal>=.22 and pedal>=.22
    and math.abs(prior.pedal-pedal)<.25 and finite(lat) and dt<.25) then
    wheelHistory={}
    return
  end
  local decel=(prior.speed-speed)/dt-9.81*(dir.z or 0)
  if not cfg.brakeShare then limitLib.observe(limits,decel,brakeDecelRaw,(pedal+prior.pedal)*.5,lat,dt) end
  brakeScale=limits.ratio
  brakeDecel=effectiveBrakeDecel(brakeDecelRaw,brakeScale)
  for _,w in pairs(wheels.wheelRotators or {}) do
    local av,previous=w.angularVelocity,wheelHistory[w]
    wheelHistory[w]=av
    local load=w.downForce
    local radius=w.dynamicRadius or w.radius
    local applied=w.coreData and w.coreData.brakeTorqueApplied
    if math.abs(lat)<3 and not w.isBroken and finite(av) and finite(previous) and finite(w.inertia)
      and finite(load) and load>250 and finite(radius) and radius>0 and finite(applied)
      and finite(w.wheelDir) and finite(w.propulsionTorque) then
      -- Wheel moment balance in the rolling direction. Convert the estimated
      -- longitudinal contact torque into force per unit normal load.
      local force=(math.abs(applied)-(w.frictionTorque or 0)
        +w.wheelDir*(w.inertia*(av-previous)/dt-w.propulsionTorque))/radius
      limitLib.observePeak(limits,axleOf(w),1-math.abs(av*radius)/speed,force/load)
    end
  end
end

-- The off arm restores the pre-a9c19355 on-track EMA; it neither reads
-- learned brake values nor writes the per-configuration brake calibration.
function M._brakeLearningMode()
 local on=cfg.brakeLearning
 if not on then
  limits=nil;limitSaved=nil
  brakeScale=BRAKE_LAW_DECEL_SCALE
 elseif M._brakeLearningEnabled==false and limitFile then
  local saved=jsonReadFile and jsonReadFile(limitFile)
  limits=limitLib.new(saved);limitSaved=type(saved)=='table' and limitLib.snapshot(limits) or nil
  brakeScale=limits.ratio
 end
 M._brakeLearningEnabled=on;M._legacyBrake=nil
 brakeDecel=effectiveBrakeDecel(brakeDecelRaw,brakeScale)
end
function M._legacyBrakeLearn(dt,speed,dir,law,steer)
 if law and law.phase=='brake' and steer<.10 and math.abs(speed)>10
  and finite(dt) and dt>0 and finite(brakeDecelRaw) then
  local st=M._legacyBrake or {time=0};M._legacyBrake=st;st.time=st.time+dt
  if st.speed and st.time>.15 then
   local achieved=-(speed-st.speed)/dt-9.81*(dir.z or 0)
   brakeScale=learnBrakeScale(brakeScale,achieved/brakeDecelRaw,dt)
   brakeDecel=effectiveBrakeDecel(brakeDecelRaw,brakeScale)
  end
  st.speed=speed
 else M._legacyBrake=nil end
end
function M.regressionReadback()
 return cfg and {slideDepthAids=cfg.slideDepthAids,brakeLearning=cfg.brakeLearning,
  aiKtsTyreType=cfg.aiKtsTyreType,brakeScale=brakeScale}
end

-- Capture primitives only: device tables have cycles and full JBeam data.
-- GE owns the per-stint latch, so a repaired/reloaded VM cannot spam dumps.
function M._recoveryFaultProbe()
 if M._faultDumped or not (obj and obj.queueGameEngineLua) then return end
 local ev=electrics and electrics.values or {}
 local rpm=ev.rpm
 local sn=sensors or {}
 local impact=math.max(math.abs(sn.gx2 or sn.gx or 0),math.abs(sn.gy2 or sn.gy or 0),math.abs(sn.gz2 or sn.gz or 0))
 local bad=type(rpm)=='number' and (rpm~=rpm or math.abs(rpm)==math.huge or rpm>20000)
 local engines=powertrain and powertrain.getDevicesByCategory and powertrain.getDevicesByCategory('engine') or {}
 for _,engine in pairs(engines) do
  local av=engine.outputAV1
  if type(av)=='number' and (av~=av or math.abs(av)==math.huge or av*RPM>20000) then bad=true end
 end
 if not bad and impact<100 then return end -- acceleration in m/s^2 (~10g)
 M._faultDumped=true
 local parts={'recoveryPowertrain veh '..tostring(obj:getID()),'reason='..(bad and 'rpm' or 'impact'),'rpm='..tostring(rpm),'impact='..tostring(impact)}
 for name,d in pairs(powertrain and powertrain.getDevices and powertrain.getDevices() or {}) do
  local fields={}
  for _,k in ipairs({'type','outputAV1','inputAV','outputAV2','gearIndex','clutchRatio','isBroken','isDisabled','damage','deformDamage','friction','dynamicFriction'}) do
   local v=d[k]
   if type(v)=='number' or type(v)=='boolean' or type(v)=='string' then fields[#fields+1]=k..'='..tostring(v) end
  end
  parts[#parts+1]=tostring(name)..'{'..table.concat(fields,',')..'}'
 end
 parts[#parts+1]='damage='..tostring(beamstate and beamstate.damage)
 local line=table.concat(parts,' ')
 obj:queueGameEngineLua("local m=require('ge/extensions/raceprep/career/racing') if m.recoveryPowertrainFault then m.recoveryPowertrainFault("..obj:getID()..','..string.format('%q',line)..','..tostring(M._faultEpoch or 0)..') end')
end

-- Native AI runs before input.updateGFX, then vehicle extensions run.
-- Match the processed pedal to the cut from its writer one tick earlier.
function M._modelInputProcessed()
  local selected=input.state and input.state.throttle
  M._modelPedal=nil
  if selected and selected.source==SRC and M._modelCut~=nil and
      finite(input.throttle) and input.throttle>=0 and input.throttle<=1 and input.brake==0 then
    -- Two absolute pedal percentage points: tolerate small blend/smoothing
    -- differences while excluding material intervention, independent of car.
    if M._modelCut<=0.02+1e-12 then M._modelPedal=input.throttle end
  end
  M._modelCut=nil
end
function M.takeModelPedal()
  local pedal=M._modelPedal
  local wheelBraked=M._modelWheelBraked
  M._modelPedal,M._modelWheelBraked=nil,nil
  if not wheelBraked then return pedal end
end

-- Armed only by Ascension after a rival takes its own flag. Stop mode
-- retains native steering but can coast at high speed on a long run-out.
function M.beginFinishBrake()
  if cfg then M._finishBrake=true end
end

local function updateGFX(dt)
  if not cfg then return end
  if M.nativeModelAppliedPedal then M._modelInputProcessed() end
  M._recoveryFaultProbe()
  M._stabilitySync()
  -- fail-closed: if the AI's own input channel is empty this frame (different
  -- source name, AI suspended, recovery/reset), emit nothing so the AI's
  -- values flow through untouched — a dead pedal is far worse than no aids.
  local li = input.lastInputs and input.lastInputs["ai"]
  if M._finishBrake and not (li and not recovering and ai and ai.mode=='stop'
      and playerInfo and playerInfo.anyPlayerSeated==false
      and obj.getGhostEnabled and obj:getGhostEnabled()) then
    M._finishBrake=nil
  end
  if not li then
    M._steerDampRelease(false)
    M._racecraftClear()
    if M._racecraftLib then M._racecraftState=M._racecraftLib.new() end
    M._stabilityPause()
    M.passthroughNoPlan=false
    resetExitBlend()
    stepGearPermit(nil,nil,0,0)
    resetStc()
    clearBrakeAssist()
    raceTcIntegral,prevThrottle,prevBrake=0,nil,nil
    brakeObservation=nil;wheelHistory={};M._legacyBrake=nil
    M.slipEff, M.stcState, M._tcOn = 0, nil, nil
    resetBrakeLawPlan()
    publishBrakeLawPassthrough('no-ai-input')
    return
  end
  local steer = aiIn('steering')
  local asteer = math.abs(steer)
  local vel,dir=obj:getVelocity(),obj:getDirectionVector()
  local v = vel:dot(dir)
  local av = math.abs(v)
  local law,lawReason,lawPlan,kap
  if brakeLawPositionJump(dt,v) then lawReason='teleport'
  elseif v>3 then
    lawPlan=readPlan()
    local sh=lawShape
    sh.blend,sh.share,sh.pow,sh.floor=cfg.blend,cfg.steerShare,cfg.brakePow,cfg.trailFloor
    sh.k,sh.steer=steerK,asteer
    if cfg.brakeShare then
     local sn=rawget(_G,'sensors');local ay=sn and (sn.gx2 or sn.gx)
     law,lawReason=stepLaw(lawPlan,v,steer,M._stabilityDecel(finite(ay) and math.abs(ay)/9.81 or 0),lawState,sh)
    else law,lawReason=stepLaw(lawPlan,v,steer,brakeDecel,lawState,sh) end
    -- learn steer per curvature where the car is actually cornering
    local p1,p2=lawPlan and lawPlan[1],lawPlan and lawPlan[2]
    kap=lawPlan and math.max(absCurv(p1),absCurv(p2)) or 0
    if v>8 and kap>0.004 and asteer>0.05 and finite(dt) and dt>0 then
      steerK=math.max(1,math.min(200,steerK+(asteer/kap-steerK)*math.min(1,dt/2)))
    end
  else lawReason='low-speed' end
  if law and not lawReason then lawReason=law.target.kind or 'route' end
  M.passthroughNoPlan=lawReason=='no-plan'
  if v<=3 then lawState.phase='idle';lawState.peakSteer=0;lawState.trafficBeyond=nil end
  local nativeThrottle=pedal(aiIn('throttle'))
  local nativeBrake=pedal(aiIn('brake'))
  local lawBrake=law and pedal(law.brake or 0) or 0
  -- Approach ownership: before a route brake point on a straight wheel,
  -- the native's early part-pedal ramp is the law's job (it braked 52 % of
  -- round-6 braking rows at a 0.62 pedal). The floor stays everywhere else:
  -- traffic inside the ring horizon, caps, no plan, turn/exit, a turned
  -- wheel, or a car already over its lateral grip budget where it is now.
  -- v8: traffic beyond the ring horizon (target.trafficBeyond) no longer
  -- keeps the floor; guards widened 0.10 -> 0.13 steer, 0.5 -> 0.55 lateral.
  local p1=lawPlan and lawPlan[1]
  local lawOwnsApproach=not M._finishBrake and law~=nil and law.phase=='approach' and lawBrake<=0
    and law.target and law.target.margin>0
    and (law.target.kind=='route' or law.target.trafficBeyond==true)
    and lawPlan and (lawPlan.trafficMinProjSpeed==math.huge or law.target.trafficBeyond==true)
    and asteer<0.13 and finite(brakeDecelRaw)
    and v*v*math.max(absCurv(p1),absCurv(lawPlan[2]))<0.55*brakeDecelRaw
  if lawOwnsApproach then nativeBrake=0 end
  local yieldedToNativeBrake=law~=nil and nativeBrake>0 and lawBrake<=0
  local requestedThrottle=law and law.throttle or nativeThrottle
  if yieldedToNativeBrake then requestedThrottle=nativeThrottle end
  local requestedBrake=math.max(nativeBrake,lawBrake)
  if M._finishBrake and v>1 then
    -- Apply the normal steering and slip limits to the extra request.
    -- Hand the last metre per second back to the native parking logic.
    requestedThrottle=0
    requestedBrake=math.max(requestedBrake,0.45)
  end

  -- pedal-steer blend: budget shrinks as the wheel winds on
  local budget = cfg.blend and math.max(0, 1 - asteer * cfg.steerShare) or 1
  -- Keep the brake budget above unchanged. Only throttle needs room to
  -- drive away while the native AI unwinds full steering lock.
  local throttleBudget=budget
  if cfg.blend and cfg.blendLowSpeedGate then
    local gate=math.max(0,math.min(1,(av-3)/3))
    throttleBudget=math.max(0,1-math.min(1,asteer)*cfg.steerShare*gate)
  end
  local exitBlendOn=false
  if cfg.exitBlend then
    if lawReason=='teleport' or v<=3 then resetExitBlend()
    else exitBlendOn=exitBlendStep(dt,asteer,v,requestedBrake) end
  end
  local thrCap = (cfg.capByDrive and 1 or throttleBudget) ^ ((exitBlendOn or (law and law.phase=='exit'))
    and math.min(cfg.throttlePow,0.35) or cfg.throttlePow)
  local brkCap = math.max(cfg.trailFloor, budget ^ cfg.brakePow)
  -- thrWhy = the aid whose cap is actually binding the throttle this frame
  -- (last reason to lower thrCap) — clip flags record every firing aid, but
  -- when TC and STC co-fire only one of them owns the pedal.
  local thrWhy = not cfg.capByDrive and throttleBudget < 0.999 and 'blend' or nil

  local slideCap,tcTrim,escYawErr=1,0,0
  local escKind
  local brakeWheel,brakeSeverity
  local stcSeverity,stcYawSev=0,0
  local moving = av > cfg.minSpeed
  -- STC gates on path speed: a car 60 deg sideways at 20 m/s has ~10 m/s
  -- forward speed and still needs the aid (V7 etk800 lost it at v=5).
  local speed = math.sqrt(vel.x*vel.x + vel.y*vel.y + vel.z*vel.z)
  local stcMoving = speed > cfg.minSpeed and v > 0
  local braking = requestedBrake > 0.05
  local ev=electrics and electrics.values
  local factoryAbs=ev and (ev.hasABS==true or ev.hasABS==1) or false
  local ownership=factoryAbs and 'factory' or 'ascension'
  if cfg.abs>0 and log and ownership~=absOwnership then
    log('I','AscensionAI','abs veh '..tostring(obj.getID and obj:getID() or '?')..
      ' factoryAbs='..(factoryAbs and 'yes' or 'no')..' ourAbs='..(factoryAbs and 'standby' or 'on'))
    absOwnership=ownership
  end
  M.slipEff, M.stcState = 0, nil
  if cfg.tc <= 0 then M._tcOn = nil end
  -- TC + per-wheel ABS in one wheel pass. TC evidence is collected first,
  -- applied after: slip is load-weighted for drivers that use the envelope
  -- (aggressive/experienced) or the worst wheel for conservative ones
  -- (rookie/passive, cfg.tcWorst); wheels carrying ~no load are ignored —
  -- an unloaded wheel spins freely and says nothing about real grip.
  local tcWSlip, tcWLoad, tcWorst = 0, 0, 0
  local maxLoad = 0
  local clipFlags = {}
  if budget < 0.999 then clipFlags.blend=true end
  if cfg.tc > 0 and moving then
    for _, w in pairs(wheels.wheelRotators or {}) do
      local l = w.downForce or 0
      if l > maxLoad then maxLoad = l end
    end
  end
  for _, w in pairs(wheels.wheelRotators or {}) do
    w._rpBrakeScale = 1
    if moving then
      local ws = math.abs((w.angularVelocity or 0) * (w.radius or 0))
      local slip = (ws - av) / av
      if cfg.tc > 0 and w.isPropulsed
          and (w.downForce or 0) >= maxLoad * cfg.tcLoadMin then
        local l = w.downForce or 1
        tcWSlip = tcWSlip + slip * l
        tcWLoad = tcWLoad + l
        if slip > tcWorst then tcWorst = slip end
      end
      local peak=limits and limits[axleOf(w)] or cfg.absSlip
      if cfg.abs > 0 and braking and not factoryAbs and not w.absActive and slip < -peak then
        w._rpBrakeScale = math.max(0, 1 - cfg.abs)
        clipFlags.abs=true
      end
    end
  end
  local tcTarget=cfg.tcSlip
  if cfg.slideDepthAids and cfg.tcLateral then
    local sn=rawget(_G,'sensors')
    local ay=sn and (sn.gx2 or sn.gx) or 0
    tcTarget=M._tcLateralTarget(tcTarget,finite(ay) and ay or 0,cfg.stcMu)
  end
  if cfg.tc > 0 and not (cfg.racecraftAids and not nativeEsc) then
    local slipEff = cfg.tcWorst and tcWorst
      or (tcWLoad > 0 and tcWSlip / tcWLoad or 0)
    M.slipEff = slipEff
    if v>0 and tcWLoad>0 and requestedThrottle>0 and not recovering and lawReason~='teleport' then
      local cap
      if cfg.slideDepthAids then
       cap,raceTcIntegral=M._raceTc(slipEff,tcTarget,raceTcIntegral,dt,cfg.tc)
      else
       raceTcIntegral=0
       local engaged=slipEff>cfg.tcSlip or (M._tcOn and slipEff>cfg.tcSlip*cfg.tcRelease)
       local over=math.max(0,slipEff-cfg.tcSlip)/math.max(cfg.tcBand,.01)
       cap=engaged and math.max(cfg.tcFloor,1-cfg.tc*over) or 1
      end
      tcTrim=1-cap
      if cap<thrCap then thrCap=cap;thrWhy='tc' end
      if tcTrim>0 then clipFlags.tc=true;M._tcOn=true else M._tcOn=nil end
    else raceTcIntegral=0;M._tcOn=nil end
  end

  -- STC (stage-1a fix): desired yaw comes from the MEASURED road-wheel
  -- angle on a bicycle model, not the normalised steering input — the old
  -- (v/L)*input treated -1..1 as radians, ~10x too big, so the car read as
  -- understeering in almost every corner. Capped by grip: the tyres can't
  -- deliver more yaw than mu*g/v whatever the wheel asks. Detection is
  -- sign-symmetric (a left and right turn behave identically) and splits
  -- on the measured state, not the drivetrain.
  local ss,yaw,capYaw=0,0,0
  if cfg.stc>0 and not cfg.stcOff and stcMoving then
    local vlat=M._signedLateral(vel,dir,v,cfg.bodyFrameSlip)
    ss = math.atan2(vlat, av + 0.5)
    yaw = yawRate()
    capYaw = cfg.stcMu * 9.81 / speed
  end
  -- a car rotating far faster than grip allows is oversteering whatever the
  -- wheel says (the snap passes through straight steering); same start as
  -- the yaw severity, so hard clean cornering never opens the block on yaw
  local yawBeyondGrip = capYaw>0 and math.abs(yaw) > YAW_RATIO_START*capYaw
  if cfg.stc>0 and not cfg.stcOff and stcMoving
      and ((cfg.slideDepthAids and (asteer>0.05 or math.abs(ss)>=0.025 or yawBeyondGrip))
       or (not cfg.slideDepthAids and moving and asteer>0.05)) then
    local rDes
    local wa = frontWheelAngle(dt)
    -- measured wheel angle when the read is good; otherwise the calibrated
    -- input->lock estimate (same bicycle form, wa = steer*waLock)
    local waEff = wa or (steer * waLock)
    lastWaEff = waEff
    rDes = (v * waEff) / (wheelbase + cfg.stcK * v * v)
    if rDes > capYaw then rDes = capYaw elseif rDes < -capYaw then rDes = -capYaw end
    local aDes, aYaw = math.abs(rDes), math.abs(yaw)
    local sameDir = rDes * yaw >= 0
    -- Trigger on a worsening error, then hold briefly and release with a
    -- lower threshold. A stable understeer residual is not a reason to keep
    -- trimming throttle forever when the planner has no remaining margin.
    local slipAbs = math.abs(ss)
    local deepCut=cfg.slideDepthAids and M._slideLimits(slipAbs,0,cfg.tcSlip,cfg.tcBand) or 1
    -- Yaw against the wheel and faster than it asks, in a real slide, is
    -- countersteer in an oversteer, not understeer (stock esc.lua flips the
    -- desired sign the same way). Without the slide it is an S-bend: the
    -- wheel has turned, the yaw lags (Vipere, Hirochi 005, |ss| 0.10) and
    -- keeps the old reading, as does a small opposite yaw (a flick).
    local counter = cfg.slideDepthAids and not sameDir and aYaw > aDes
      and (slipAbs > cfg.stcSlip or yawBeyondGrip)
    local overErr = (sameDir or counter) and math.max(0, aYaw - aDes) or 0
    local underErr = counter and 0
      or (not sameDir and (aDes + aYaw) or math.max(0, aDes - aYaw))
    local slipSev = 1 - deepCut
    local yawSev = cfg.slideDepthAids and overErr>0 and M._yawSeverity(aYaw, capYaw) or 0
    local severity = math.max(slipSev, yawSev)
    stcSeverity,stcYawSev=severity,yawSev
    local dtSafe = math.max(tonumber(dt) or 0, 1/120)
    local slipRate = stcPrevSlip and (slipAbs - stcPrevSlip) / dtSafe or 0
    if cfg.slideDepthAids and cfg.tcLateral then
      slideCap=M._growthCut(ss,slipRate,yaw)
      if slideCap<thrCap then thrCap=slideCap;thrWhy='stc-o' end
    end
    local overRate = stcPrevOverErr and (overErr - stcPrevOverErr) / dtSafe or 0
    local underRate = stcPrevUnderErr and (underErr - stcPrevUnderErr) / dtSafe or 0
    local overEntry =
      (overErr > cfg.stcErr
        and (cfg.stcYawGateSlip == nil or slipAbs > cfg.stcYawGateSlip)
        and (stcPrevOverErr == nil or stcPrevOverErr <= cfg.stcErr
          or overRate > cfg.stcTrend))
      or (slipAbs > cfg.stcSlip
        and (stcPrevSlip == nil or stcPrevSlip <= cfg.stcSlip
          or slipRate > cfg.stcSlipTrend))
    local underEntry = asteer > 0.2 and underErr > cfg.stcErr
      and (stcPrevUnderErr == nil or stcPrevUnderErr <= cfg.stcErr
        or underRate > cfg.stcTrend)
    stcPrevSlip,stcPrevOverErr,stcPrevUnderErr=slipAbs,overErr,underErr
    if overEntry or severity>0 then
      stcLatch='o';stcReleaseTimer=0
    elseif underEntry then
      stcLatch='u';stcReleaseTimer=0
    elseif stcLatch then
      local release=false
      if stcLatch=='o' then
        local settled=slipRate<=cfg.stcReleaseTrend
          and overRate<=cfg.stcReleaseTrend
          and slipAbs<cfg.stcSlip*1.5 and overErr<cfg.stcErr*1.5
        local belowRelease=slipAbs<=cfg.stcSlip*cfg.stcRelease
          and overErr<=cfg.stcErr*cfg.stcRelease
        release=settled or belowRelease
      else
        release=underErr<=cfg.stcErr*cfg.stcRelease
          or underRate<=cfg.stcReleaseTrend
      end
      if release then stcReleaseTimer=stcReleaseTimer+dtSafe
      else stcReleaseTimer=0 end
      if stcReleaseTimer>=cfg.stcReleaseTime then
        stcLatch=nil;stcReleaseTimer=0
      end
    end
    escYawErr=yaw-rDes
    local turn,amount
    if cfg.slideDepthAids then
     escKind,turn,amount=M._raceEsc(yaw,rDes,ss,slipRate,capYaw,underRate)
    else
     amount=0;escKind=stcLatch;turn=yaw
     if escKind then
      local cap=math.max(cfg.stcFloor,1-cfg.stc*(escKind=='o' and .5 or .25))
      if cap<thrCap then thrCap=cap;thrWhy='stc-'..escKind end
      if not braking then
       local wheel=M._correctiveWheel(wheels.wheelRotators or {},escKind=='o',steer)
       if wheel then wheel._rpBrakeScale=math.min(wheel._rpBrakeScale or 1,1-cfg.stc*.5) end
      end
     end
    end
    M.stcState=escKind or stcLatch
    if M.stcState then clipFlags['stc-'..M.stcState]=true end
    if amount>0 and M._escBrakeAllowed(escKind,requestedBrake,ss,yaw,nativeEsc)
      and not recovering and lawReason~='teleport' then
      brakeWheel=M._correctiveWheel(wheels.wheelRotators or {},escKind=='o',turn)
      brakeSeverity=amount
    end
    if cfg.escEarly and not recovering and lawReason~='teleport' then
      local early=M._entryStability.earlyEsc(yaw,rDes,ss,slipRate,capYaw,requestedBrake,nativeEsc)
      if early>0 and early>(brakeSeverity or 0) then
        brakeWheel=M._correctiveWheel(wheels.wheelRotators or {},true,yaw)
        brakeSeverity=early
      end
    end
  else
    resetStc()
  end

  if cfg.capByDrive then
    local desired=v*(lastWaEff or steer*waLock)/(wheelbase+cfg.stcK*v*v)
    desired=math.max(-capYaw,math.min(capYaw,desired))
    local driveBudget=M._entryStability.throttleBudget(throttleBudget,
      M._entryStability.rearDrive(wheels.wheelRotators),ss,yaw,desired,speed,
      recovering or lawReason=='teleport' or not stcMoving or cfg.stcOff or cfg.stc<=0,steer)
    local driveCap=driveBudget^((exitBlendOn or (law and law.phase=='exit'))
      and math.min(cfg.throttlePow,.35) or cfg.throttlePow)
    if driveCap<thrCap then thrCap=driveCap;thrWhy='blend' end
    clipFlags.blend=driveBudget<.999 or nil
  end

  -- apply per-wheel brakeTorque scales (restored to initial when clean so a
  -- stale scale can never linger after the aid releases)
  if cfg.abs > 0 or cfg.stc > 0 then
    for _, w in pairs(wheels.wheelRotators or {}) do
      if w.brakeTorque and w.initialBrakeTorque then
        w.brakeTorque = w.initialBrakeTorque * (w._rpBrakeScale or 1)
      end
    end
  end

  M._racecraftResult=nil
  if cfg.racecraftAids and not nativeEsc then
   local rc=M._racecraftStep(dt,v,vel,dir,lawPlan,law,requestedBrake,requestedThrottle,lawReason)
   M._racecraftResult=rc;M.slipEff=rc.slip;tcTrim=1-rc.engineCap
   local cap=math.min(rc.engineCap,rc.yawCap,rc.feedCap)
   if cap<thrCap then thrCap=cap;thrWhy=rc.yawCap<=rc.engineCap and 'stc-o' or 'tc' end
   if tcTrim>0 then clipFlags.tc=true end
   if rc.body>0 then clipFlags['stc-o']=true;M.stcState='o';escKind='o' end
   if brakeWheel then rc.brakes[brakeWheel]=math.max(rc.brakes[brakeWheel] or 0,brakeSeverity or 0)end
   for w,amount in pairs(rc.brakes)do if amount>0 then brakeWheel=w;break end end
  end

  M._updateGrip(dt,lawPlan,ss,yaw,recovering or lawReason=='teleport' or brakeWheel~=nil or M.stcState=='o' or tcTrim>.001,escKind,recovering or lawReason=='teleport')
  if M._stability then
   local cap=M._stabilityExitCap(dt,ss,yaw,speed,requestedBrake,requestedThrottle,recovering or lawReason=='teleport')
   if cap<thrCap then thrCap=cap;thrWhy='exitSlip' end
  end
  if M._racecraftResult then
   clearBrakeAssist();M._racecraftBrakes(M._racecraftResult.brakes,av)
  else M._racecraftClear();applyBrakeAssist(brakeWheel,brakeSeverity,av)end

  local clips={}
  for _,name in ipairs({'abs','tc','stc-o','stc-u','blend'}) do
    if clipFlags[name] then clips[#clips+1]=name end
  end
  local clip=table.concat(clips,'+')

  -- smooth caps then re-emit on our source (replaces the AI's filtered
  -- values). Caps + clip reason published for telemetry (_G so other
  -- extensions don't need a handle on this module) — but ONLY while the
  -- dev recorder is armed: one reused table filled in place, nil the rest
  -- of the time so released code never pays for the recorder's channel.
  local thrRiseEff=riseResponse(thrCap,sm.thr,cfg.response,cfg.thrRiseResponse)
  if (tcTrim>0 or (M._racecraftResult and M._racecraftResult.yawCap<1)) and thrCap<sm.thr then thrRiseEff=math.max(thrRiseEff,20) end
  sm.thr = sm.thr + (thrCap - sm.thr) * math.min(1, dt * thrRiseEff)
  sm.brk = sm.brk + (brkCap - sm.brk) * math.min(1, dt * cfg.response)
  if law and law.phase=='brake' then sm.brk=1 end
  local outputBrake=math.max(nativeBrake,requestedBrake * sm.brk)
  if M._finishBrake or lawReason=='teleport' or recovering or math.abs(ss)>.20 then brakeObservation=nil;wheelHistory={};M._legacyBrake=nil
  elseif cfg.brakeLearning then updateLimits(dt,v,dir,outputBrake,requestedThrottle*sm.thr)
  else M._legacyBrakeLearn(dt,v,dir,law,asteer) end
  if M._stability then
   -- Calibration observes the emitted pedal, after the steering blend and
   -- native floor. A near-full request may have delivered only half pedal.
   M._stabilityStep(dt,lawPlan,ss,yaw,speed,outputBrake,requestedThrottle*sm.thr,
    M._finishBrake or recovering or lawReason=='teleport',brakeWheel~=nil or M.stcState=='o' or tcTrim>.001 or (ev and (ev.escActive==true or ev.escActive==1 or ev.tcsActive==true or ev.tcsActive==1)),escKind=='o')
  end
  M.sThr, M.sBrk = sm.thr, sm.brk
  gearFloorStep(law)
  stepGearPermit(lawPlan and kap,lawPlan,v,nativeThrottle,clipFlags)
  -- package.loaded only: indexing extensions.<name> force-loads the module
  -- and logs "extension unavailable" every frame when it isn't shipped.
  local countersteering,countersteerDelta
  if cfg.racecraftCountersteer then
    countersteering,countersteerDelta=M._countersteerOutput(dt,steer,v,vel,dir,lawReason)
  end
  if not countersteering then
    if cfg.racecraftCountersteer and not cfg.steerDamp and M._steerDampOwned then
      local history=M._countersteerState
      M._steerDampRelease(true)
      M._countersteerState=history
    end
    local history=M._countersteerState
    M._steerDampOutput(steer,v,lawReason)
    if cfg.racecraftCountersteer then M._countersteerState=history end
  end
  local rec = package.loaded.raceprepTelem
  if rec and rec.isArmed and rec.isArmed() then
    local a = aidsTbl
    if not a then a = {} aidsTbl = a end
    rawset(_G,'rpAids',a)
    a.steerDamp,a.steerDampDelta,a.steerDampDesired=cfg.steerDamp,M.steerDampDelta,M.steerDampDesired
    a.countersteerDelta=cfg.racecraftCountersteer and (countersteerDelta or 0) or nil
    local reflexRate=M._countersteerRateHook
    a.countersteerRateBound=cfg.racecraftCountersteer and (reflexRate and reflexRate.binding==true or false)
    a.sThr, a.sBrk, a.clip, a.prim = sm.thr, sm.brk, clip, thrWhy
    a.slideCutCap=slideCap
    a.escYawErr,a.tcTrim=escYawErr,tcTrim
    a.escWheel=assist and (assist.wheel.name or '') or ''
    a.escAmount=assist and (assist.applied or 0) or 0
    a.racecraftConfigured=cfg.racecraftAids
    a.racecraftAids=M._racecraftResult~=nil
    if M._racecraftResult then
     local p=M._racecraftPrimary
     a.escAmount=p and p.applied or 0;a.escWheel=p and p.wheel.name or ''
     a.racecraftYawCap=M._racecraftResult.yawCap;a.racecraftFeedCap=M._racecraftResult.feedCap
     a.racecraftSlipMin,a.racecraftSlipMax=M._racecraftResult.slipMin,M._racecraftResult.slipMax
    end
    a.escBraking=assist and assist.braking and 1 or 0
    a.stcSeverity, a.stcYawSev = stcSeverity, stcYawSev
    a.brakeAssistWheel=assist and (assist.wheel.name or '') or ''
    a.brakeAssistAmount=assist and (assist.applied or 0) or 0
    if M._racecraftResult then
     local p=M._racecraftPrimary
     a.brakeAssistWheel=p and p.wheel.name or '';a.brakeAssistAmount=p and p.applied or 0
     a.escBraking=p and p.braking and 1 or 0
    end
    a.nativeEsc=nativeEsc
    a.stc, a.slipEff, a.waEff = M.stcState or '', M.slipEff or 0, lastWaEff
    a.tcSlip, a.absSlip = tcTarget, cfg.absSlip
    a.racecraftExitGuard=nil;a.exitGuardTarget=nil;a.exitGuardRateCap=nil;a.exitGuardUtilisation=nil
    local guard=M._racecraftResult and M._racecraftResult.exitGuard
    if guard then
     a.tcSlip=guard.target;a.racecraftExitGuard=true;a.exitGuardTarget=guard.target
     a.exitGuardRateCap=guard.rateCap;a.exitGuardUtilisation=guard.utilisation
    end
    a.tcBand, a.tcRelease = cfg.tcBand, cfg.tcRelease
    a.tcLoadMin, a.minSpeed = cfg.tcLoadMin, cfg.minSpeed
    a.stcErr, a.stcSlip = cfg.stcErr, cfg.stcSlip
    -- stc-sideslip dev keys: the values the module is actually running
    -- with (stcGateEff 0 = no gate)
    a.stcMuEff, a.stcGateEff = cfg.stcMu, cfg.stcYawGateSlip or 0
    a.stcOffEff = cfg.stcOff and 1 or 0
    a.stcRelease, a.stcReleaseTime = cfg.stcRelease, cfg.stcReleaseTime
    a.stcTrend, a.stcSlipTrend, a.stcReleaseTrend =
      cfg.stcTrend, cfg.stcSlipTrend, cfg.stcReleaseTrend
    a.moving, a.braking = av > cfg.minSpeed, braking
    local phase=law and law.phase or 'passthrough'
    local reason=lawReason or ''
    if yieldedToNativeBrake then phase='passthrough';reason='native-brake' end
    a.brakeLawPhase = phase
    a.brakeLawReason = reason
    a.brakeLawTargetKind = law and law.target and law.target.kind or ''
    a.brakeLawTrafficDistance = lawPlan and finite(lawPlan.distances)
      and lawPlan.distances or nil
    a.brakeLawTrafficMinProjSpeed = lawPlan and finite(lawPlan.trafficMinProjSpeed)
      and lawPlan.trafficMinProjSpeed or nil
    a.brakeLawTrafficTargetSpeed = lawPlan and finite(lawPlan.trafficTargetSpeed)
      and lawPlan.trafficTargetSpeed or nil
    a.brakeLawTrafficClosingSpeed = lawPlan and finite(lawPlan.trafficMinProjSpeed)
      and v-lawPlan.trafficMinProjSpeed or nil
    a.brakeLawSpeedMode = ai and ai.speedMode or ''
    a.brakeLawRouteSpeed = ai and finite(ai.routeSpeed) and ai.routeSpeed or nil
    local firstPlanNode = lawPlan and lawPlan[1]
    a.brakeLawRoadSpeedLimit = firstPlanNode and finite(firstPlanNode.roadSpeedLimit)
      and firstPlanNode.roadSpeedLimit or nil
    local key=phase=='passthrough' and ('passthrough:'..(reason~='' and reason or 'no-plan')) or phase
    lawCounts[key]=(lawCounts[key] or 0)+1
    a.brakeLawCounts=lawCounts
    a.brakeLawDistance = law and law.target.distance or nil
    a.brakeLawRequired = law and law.target.required or nil
    a.brakeLawMargin = law and law.target.margin or nil
    a.brakeLawTargetSpeed = law and law.target.target or nil
    a.brakeLawDecel = law and law.target.decel or nil
    a.brakeLawEnvelopeDecel = brakeDecelRaw
    a.brakeLawDecelScale = cfg.brakeShare and M._stability and M._stability.state.ratio or brakeScale
    a.brakeLawSteerK = steerK
    a.brakeLawOwnsApproach = lawOwnsApproach or false
    a.brakeLawTrafficBeyond = law and law.target and law.target.trafficBeyond or false
    a.brakeLawRingHorizon = trafficHorizon()
    a.gearFloorCfg = cfg.gearFloor
    a.gearFloorCurv = law and law.target and law.target.curvature or nil
    a.gearFloor2Curv = permit and permit.curvature or nil
    a.thrRiseEff = thrRiseEff
    a.exitBlendOn = exitBlendOn and 1 or 0
    a.gearFloor2Phase = permit and (permit.corner and 'corner' or (permit.hook and 'straight' or 'off')) or nil
    a.gearFloorWant = gearFloorWant
    a.gearFloorMin = gearFloorMin
    a.gearFloorMinIdx = gbDevice and gbDevice.minGearIndex or nil
    a.gearFloorType = gearFloorType
    a.gearFloorRpm = gearFloorRpm
    a.gearFloorDbg = gearFloorDbg
    a.brakeLawBrake = law and pedal(law.brake or 0) or nil
  else
    if rawget(_G, 'rpAids') then rawset(_G, 'rpAids', nil) end
  end
  local outputThrottle=requestedThrottle*sm.thr
  local clear=lawPlan and lawPlan.trafficMinProjSpeed==math.huge
  if escKind=='o' and math.abs(ss)<0.15 and asteer>0.05 and clear and not recovering and lawReason~='teleport' then
    -- Shape only falling native requests. A commanded law lift, firm
    -- braking, TC intervention or traffic bypasses throttle smoothing.
    if (not law or law.throttle==nil) and outputBrake<=0.05 and tcTrim==0 then
      outputThrottle=M._smoothRelease(outputThrottle,prevThrottle,dt,7,0.08)
    end
    if lawBrake<=0 and prevBrake and prevBrake<0.30 then
      outputBrake=M._smoothRelease(outputBrake,prevBrake,dt,9,0.04)
    end
  end
  if M._racecraftResult then
   outputThrottle=math.min(outputThrottle,requestedThrottle*M._racecraftResult.feedCap)
   local guard=M._racecraftResult.exitGuard
   if guard then outputThrottle=math.min(outputThrottle,requestedThrottle*guard.rateCap)end
  end
  outputThrottle=M._relaunchOutput(outputThrottle,steer,dt)
  if M.nativeModelAppliedPedal then M._modelCut=math.max(nativeThrottle,requestedThrottle)-outputThrottle end
  prevThrottle,prevBrake=outputThrottle,outputBrake
  input.event("throttle", outputThrottle, 2, nil, nil, nil, SRC)
  input.event("brake", outputBrake, 2, nil, nil, nil, SRC)
end

-- Re-assert only replacements that actually armed. If yaw is unavailable,
-- native stability controls must stay enabled as the remaining safety net.
function M.reassertNativeAids()
  if not cfg or not ai or not ai.setParameters then return end
  local off = {}
  if cfg.tc > 0 then off.throttleTcs = 'off' end
  if cfg.stc > 0 then
    off.oversteerThrottleControl = 'off'
    off.understeerThrottleControl = 'off'
  end
  if next(off) then pcall(ai.setParameters, off) end
end

M.configure = function(c)
  M._finishBrake=nil
  M._modelCut,M._modelPedal,M._modelWheelBraked=nil,nil,nil
  M.nativeModelAppliedPedal=c and c.nativeModelAppliedPedal==true or nil
  M.racecraftDiagnostics=c and c.racecraftDiagnostics==true or nil
  M._diagnosticBrakes=nil
  if M.racecraftDiagnostics then M._diagnosticObserver=require('common/raceprep/racecraftDiagnostics');M._diagnosticObserver.enable(true)
  else local observer=package.loaded['common/raceprep/racecraftDiagnostics'];if observer then observer.enable(false)end end
  M._steerDampRelease(true)
  if c and c.racecraftCountersteer==true then M._countersteerReflex=require('common/raceprep/countersteerReflex') end
  if c and c.steerDamp==true then M._steerDamper=require('common/raceprep/steerDamper') end
  M._racecraftClear()
  if c and c.racecraftAids==true then
   M._racecraftLib=require('common/raceprep/racecraftAids');M._racecraftState=M._racecraftLib.new()
  end
  if c and (c.escEarly==true or c.capByDrive==true) then
    M._entryStability=require('common/raceprep/entryStability')
  end
  c = c or {}
  if M._faultEpoch~=c.recoveryFaultEpoch then
    M._faultEpoch=c.recoveryFaultEpoch;M._faultDumped=nil
  end
  raceTcIntegral,prevThrottle,prevBrake=0,nil,nil
  clearBrakeAssist()
  nativeEsc=M._nativeEsc(rawget(_G,'controller'))
  loadLimits()
  M.passthroughNoPlan=false
  cfg = {
    slideDepthAids = c.slideDepthAids ~= false,
    brakeLearning = c.brakeLearning ~= false,
    aiKtsTyreType = c.aiKtsTyreType ~= false,
    racecraftAids = c.racecraftAids == true,
    bodyFrameSlip = c.bodyFrameSlip == true or nil,
    racecraftCountersteer = c.racecraftCountersteer == true or nil,
    racecraftExitGuard = c.racecraftExitGuard == true or nil,
    gripLearning = c.gripLearning == true,
    steerDamp = c.steerDamp == true,
    escEarly = c.escEarly == true,
    capByDrive = c.capByDrive == true,
    exitSlip = c.exitSlip == true,
    brakeShare = c.brakeShare == true,
    gripStable = c.gripStable == true,
    stabilitySeed = c.stabilitySeed,
    stabilityBand = c.stabilityBand,
    stabilitySpawnBasis = c.stabilitySpawnBasis,
    stabilitySpawnFile = c.stabilitySpawnFile,
    recoveryRepair = c.recoveryRepair ~= false,
    recoveryLocalJoin = c.recoveryLocalJoin ~= false,
    recoveryStableKey = c.recoveryStableKey ~= false,
    blend = c.blend ~= false,
    blendLowSpeedGate = c.blendLowSpeedGate ~= false,
    escGuardV2 = c.escGuardV2 ~= false,
    tcLateral = c.tcLateral ~= false,
    steerShare = c.steerShare or 0.85,
    throttlePow = c.throttlePow or 1.6,
    brakePow = c.brakePow or 0.7,
    trailFloor = c.trailFloor or 0.25,
    tc = finite(c.tc) and c.tc>0 and c.tc or 0.8, tcSlip = c.tcSlip or 0.12, tcFloor = c.tcFloor or 0.45,
    tcBand = c.tcBand or 0.35, tcRelease = c.tcRelease or 0.75,
    tcWorst = c.tcWorst or false, tcLoadMin = c.tcLoadMin or 0.3,
    abs = finite(c.abs) and c.abs>0 and c.abs or 0.8, absSlip = 0.18,
    stc = finite(c.stc) and c.stc>0 and c.stc or 0.8, stcErr = c.stcErr or 0.15, stcFloor = c.stcFloor or 0.5,
    stcK = c.stcK or 0.0035, stcMu = c.stcMu or 0.95, stcSlip = c.stcSlip or 0.14,
    -- stc-sideslip dev keys (ORDER stc-sideslip): stcOff disables the whole
    -- STC block below (the stc=0 -> 0.8 fallback above is unchanged);
    -- stcYawGateSlip, when set, gates the yaw-error oversteer entry on
    -- slipAbs > gate — the sideslip path and understeer are unchanged.
    stcOff = c.stcOff == true,
    stcYawGateSlip = finite(c.stcYawGateSlip) and c.stcYawGateSlip or nil,
    stcRelease = c.stcRelease or 0.65, stcReleaseTime = c.stcReleaseTime or 0.20,
    stcTrend = c.stcTrend or 0.08, stcSlipTrend = c.stcSlipTrend or 0.05,
    stcReleaseTrend = c.stcReleaseTrend or 0.02,
    minSpeed = c.minSpeed or 6,
    response = c.response or 6,
    thrRiseResponse = finite(c.thrRiseResponse) and c.thrRiseResponse>0 and c.thrRiseResponse or nil,
    exitBlend = c.exitBlend==true,
    -- gearFloor: dev flag, default OFF. Map = learned owner-max apex rpm
    -- per m/s of apex speed per corner type (n>=3; ATT/Vipere baseline
    -- hairpin->411, slow->314). Types with no learned ceiling apply nothing.
    gearFloor = c.gearFloor == true and c.gearFloor2 ~= true,
    gearFloorMap = type(c.gearFloorMap) == 'table' and c.gearFloorMap
      or {hairpin = 411, slow = 314},
  }
  M._brakeLearningMode()
  initGrip()
  M._stabilityInit()
  M._stabilityPause()
  if not cfg.gripStable and cfg.gripLearning and gripState and #gripState.samples>0 then cfg.stcMu=gripState.lat end
  -- wheelbase from wheel y-spread (vehicle-local frame, y = longitudinal)
  local lo, hi = 1e9, -1e9
  for _, w in pairs(wheels.wheelRotators or {}) do
    local y = w.pos and w.pos.y
    if y then lo, hi = math.min(lo, y), math.max(hi, y) end
  end
  if hi > lo then wheelbase = hi - lo end
  -- yaw rate accessor varies across builds; without one there is no reliable
  -- stability reference, so STC stays off rather than guessing.
  if obj.getYawAngularVelocity then
    yawRate = function() return obj:getYawAngularVelocity() end
  else
    cfg.stc = 0
  end
  input.setAllowedInputSource("throttle", SRC, true)
  input.setAllowedInputSource("brake", SRC, true)
  sm.thr, sm.brk = 1, 1
  resetExitBlend()
  gearFloorRestore()
  if permit then gearPermit.restore(permit);permit=nil end
  if c.gearFloor2==true or c.gearFloor2Margin~=nil then
    gearPermit=gearPermit or require('common/raceprep/gearPermit')
    local box,engine,lookupReason=gearPermit.resolve(powertrain)
    local reason
    local controllers=rawget(_G,'controller')
    permit,reason=gearPermit.install(controllers and controllers.mainController,box,engine,
      c.gearFloor2Margin,c.gearFloor2==true)
    reason=lookupReason or reason
    if log then
      log('I','AscensionAI',string.format('gearFloor2 veh %s %s margin=%.3f ceiling=%s peak=%s floor=%s gears=%d',
        tostring(obj:getID()),reason or 'on',permit.margin,tostring(permit.ceiling),
        tostring(permit.peak),tostring(permit.lug),permit.count))
    end
  end
  gearFloorWant,gearFloorType,gearFloorRpm,gearFloorMin=nil,nil,nil,nil
  resetBrakeLawPlan()
  waTrust, waBadT, waLock = true, 0, 0.5
  resetStc()
  -- one owner per job: where our layer supplies the intervention, kill the
  -- stock pedal aid that would otherwise double up (stock
  -- oversteerThrottleControl/throttleTcs cost 35-66 % of unused-grip exit
  -- time in A's measurement). Preserve the outgoing values so race teardown
  -- can restore them instead of leaving the vehicle's native aids altered.
  if ai and ai.setParameters then
    if (not nativeAidState or nativeAidState.owner~=ai) and ai.getParameters then
      local ok,p=pcall(ai.getParameters)
      if ok and type(p)=='table' then
        nativeAidState={owner=ai,values={}}
        for _,k in ipairs({'throttleTcs','oversteerThrottleControl','understeerThrottleControl'}) do
          if p[k]~=nil then nativeAidState.values[k]=p[k] end
        end
      end
    end
    M.reassertNativeAids()
  end
  if log and not aidsAnnounced then
    local vehicle=rawget(_G,'v')
    local config=vehicle and vehicle.config or {}
    local directory=vehicle and vehicle.data and vehicle.data.vehicleDirectory or ''
    local model=config.model or directory:match('vehicles/([^/]+)') or 'unknown'
    local variant=tostring(config.partConfigFilename or 'default'):match('([^/]+)$') or 'default'
    log('I','AscensionAI','aids veh '..tostring(model)..'/'..variant..' nativeEsc='..(nativeEsc and 'yes' or 'no')..
      ' slideCut='..(cfg.slideDepthAids and 'on' or 'off')..' brakeAssist='..(cfg.slideDepthAids and 'on' or 'off'))
    aidsAnnounced=true
  end
  if log and not raceEscAnnounced then
    log('I','AscensionAI',string.format('raceEsc veh %s on=%d yawGain=%.2f cap=%.2f assistLoad=%.2f tcTarget=%.3f escGuardV2=%s tcLateral=%s',
      tostring(obj.getID and obj:getID() or '?'),cfg.slideDepthAids and 1 or 0,ESC_YAW_GAIN,ESC_CAP,ASSIST_LOAD,cfg.tcSlip,tostring(cfg.escGuardV2),tostring(cfg.tcLateral)))
    raceEscAnnounced=true
  end
  return "aids on"
end

M.ensureConfigured = function(c)
  if not cfg then return M.configure(c) end
  return 'already configured'
end

M.release = function()
  M._finishBrake=nil
  M._modelCut,M._modelPedal,M._modelWheelBraked,M.nativeModelAppliedPedal=nil,nil,nil,nil
  M.racecraftDiagnostics=nil;M._diagnosticBrakes=nil
  local observer=package.loaded['common/raceprep/racecraftDiagnostics'];if observer then observer.enable(false)end
  M._steerDampRelease(true)
  M._racecraftClear()
  if cfg then
    saveLimits()
    brakeObservation=nil;wheelHistory={};absOwnership=nil
    cfg = nil
    relaunchElapsed=nil
    clearBrakeAssist()
    M.passthroughNoPlan=false
    resetExitBlend()
    if permit then gearPermit.restore(permit);permit=nil end
    recovering=false
    brakeDecel=nil
    brakeDecelRaw=nil
    gearFloorRestore()
    gbDevice,engDevice,gearFloorWant,gearFloorType,gearFloorMin=nil,nil,nil,nil,nil
    ringScale=nil;ringHyst=RING_HYST_DEFAULT
    resetBrakeLawPlan()
    if nativeAidState and ai==nativeAidState.owner and ai.setParameters
       and next(nativeAidState.values) then pcall(ai.setParameters,nativeAidState.values) end
    nativeAidState=nil
    resetStc()
    if rawget(_G, 'rpAids') then rawset(_G, 'rpAids', nil) end
    M.sThr, M.sBrk = 1, 1
    for _, w in pairs(wheels.wheelRotators or {}) do
      if w.initialBrakeTorque then w.brakeTorque = w.initialBrakeTorque end
      w._rpBrakeScale = nil
    end
    input.setAllowedInputSource("throttle", nil)
    input.setAllowedInputSource("brake", nil)
    aidsTbl = nil
    input.event("throttle", aiIn('throttle'), 2, nil, nil, nil, "local")
    input.event("brake", aiIn('brake'), 2, nil, nil, nil, "local")
  end
  return "aids off"
end

M.isActive = function() return cfg ~= nil end
M.version = 4
function M.exitPaceReadback()
  return cfg and {racecraftCountersteer=cfg.racecraftCountersteer,racecraftExitGuard=cfg.racecraftExitGuard,racecraftAids=cfg.racecraftAids,steerDamp=cfg.steerDamp,escEarly=cfg.escEarly,capByDrive=cfg.capByDrive,exitSlip=cfg.exitSlip,brakeShare=cfg.brakeShare,gripStable=cfg.gripStable,recoveryLocalJoin=cfg.recoveryLocalJoin,recoveryStableKey=cfg.recoveryStableKey,recoveryRepair=cfg.recoveryRepair,escGuardV2=cfg.escGuardV2,tcLateral=cfg.tcLateral,blendLowSpeedGate=cfg.blendLowSpeedGate,thrRiseResponse=cfg.thrRiseResponse,exitBlend=cfg.exitBlend,stcYawGateSlip=cfg.stcYawGateSlip}
end
-- Explicit after-reset readback: configure's once-per-VM announcement
-- may already have fired on a physics-only reset that retains this VM.
function M.recoveryReadback()
 return cfg and {slideDepthAids=cfg.slideDepthAids,abs=cfg.abs,tc=cfg.tc,stc=cfg.stc,yawGain=ESC_YAW_GAIN,
  cap=ESC_CAP,assistLoad=ASSIST_LOAD,tcTarget=cfg.tcSlip}
end
M.updateGFX = updateGFX
M.onExtensionUnloaded=function() M._steerDampRelease(true);M._racecraftClear() end
M.onReset = function()
  M._finishBrake=nil
  M._steerDampRelease(true)
  M._racecraftClear()
  if M._racecraftLib then M._racecraftState=M._racecraftLib.new() end
  M._stabilityPause()
  M._legacyBrake=nil
  relaunchElapsed=nil
  raceTcIntegral,prevThrottle,prevBrake=0,nil,nil
  clearBrakeAssist()
  resetStc()
  resetBrakeLawPlan()
  resetExitBlend()
  stepGearPermit(nil,nil,0,0)
  gearFloorRestore()
  gearFloorWant,gearFloorType,gearFloorMin=nil,nil,nil
  M.passthroughNoPlan=false
  publishBrakeLawPassthrough('reset')
end -- keep configuration, drop stale trends and plan identity

return M
