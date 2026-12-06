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
-- Convention is left-positive to match steering input, getYawAngularVelocity
-- and sideslip (verified live 2026-10-30: si>0 = yawR>0 = left turn, and
-- the opposite sign here made rDes anti-correlated with actual yaw).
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

local function updateGFX(dt)
  if not cfg then return end
  -- fail-closed: if the AI's own input channel is empty this frame (different
  -- source name, AI suspended, recovery/reset), emit nothing so the AI's
  -- values flow through untouched — a dead pedal is far worse than no aids.
  local li = input.lastInputs and input.lastInputs["ai"]
  if not li then
    resetStc()
    M.slipEff, M.stcState, M._tcOn = 0, nil, nil
    if rawget(_G, 'rpAids') then _G.rpAids = nil end
    return
  end
  local steer = aiIn('steering')
  local asteer = math.abs(steer)
  local v = obj:getVelocity():dot(obj:getDirectionVector())
  local av = math.abs(v)

  -- pedal-steer blend: budget shrinks as the wheel winds on
  local budget = cfg.blend and math.max(0, 1 - asteer * cfg.steerShare) or 1
  local thrCap = budget ^ cfg.throttlePow
  local brkCap = math.max(cfg.trailFloor, budget ^ cfg.brakePow)
  -- thrWhy = the aid whose cap is actually binding the throttle this frame
  -- (last reason to lower thrCap) — clip flags record every firing aid, but
  -- when TC and STC co-fire only one of them owns the pedal.
  local thrWhy = budget < 0.999 and 'blend' or nil

  local moving = av > cfg.minSpeed
  local braking = aiIn('brake') > 0.05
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
      if cfg.abs > 0 and braking and slip < -cfg.absSlip then
        w._rpBrakeScale = math.max(0, 1 - cfg.abs)
        clipFlags.abs=true
      end
    end
  end
  if cfg.tc > 0 then
    local slipEff = cfg.tcWorst and tcWorst
      or (tcWLoad > 0 and tcWSlip / tcWLoad or 0)
    M.slipEff = slipEff
    -- graduated cut, not bang-bang: excess slip is normalised by a wide
    -- band (tcBand) so the cap tapers 1 -> tcFloor across real slip range
    -- instead of hitting the floor just past threshold; a release
    -- hysteresis keeps it engaged until slip falls well below tcSlip so
    -- it doesn't chatter at the boundary.
    local engaged = M._tcOn
    if slipEff > cfg.tcSlip or
       (engaged and slipEff > cfg.tcSlip * cfg.tcRelease) then
      local over = math.max(0, slipEff - cfg.tcSlip)
                   / math.max(cfg.tcBand, 0.01)
      local cap = math.max(cfg.tcFloor, 1 - cfg.tc * over)
      if cap < thrCap then thrCap = cap; thrWhy = 'tc' end
      clipFlags.tc=true
      M._tcOn = true
    else
      M._tcOn = nil
    end
  end

  -- STC (stage-1a fix): desired yaw comes from the MEASURED road-wheel
  -- angle on a bicycle model, not the normalised steering input — the old
  -- (v/L)*input treated -1..1 as radians, ~10x too big, so the car read as
  -- understeering in almost every corner. Capped by grip: the tyres can't
  -- deliver more yaw than mu*g/v whatever the wheel asks. Detection is
  -- sign-symmetric (a left and right turn behave identically) and splits
  -- on the measured state, not the drivetrain.
  if cfg.stc > 0 and moving and asteer > 0.05 then
    local thrCapPre = thrCap
    local vel = obj:getVelocity()
    local dir = obj:getDirectionVector()
    local latx, laty = vel.x - dir.x * v, vel.y - dir.y * v
    local vlat = math.sqrt(latx * latx + laty * laty)
    if (dir.x * vel.y - dir.y * vel.x) < 0 then vlat = -vlat end
    local ss = math.atan2(vlat, av + 0.5)          -- body slip angle
    local yaw = yawRate()
    local rDes
    local wa = frontWheelAngle(dt)
    -- measured wheel angle when the read is good; otherwise the calibrated
    -- input->lock estimate (same bicycle form, wa = steer*waLock)
    local waEff = wa or (steer * waLock)
    lastWaEff = waEff
    rDes = (v * waEff) / (wheelbase + cfg.stcK * v * v)
    local capYaw = cfg.stcMu * 9.81 / av
    if rDes > capYaw then rDes = capYaw elseif rDes < -capYaw then rDes = -capYaw end
    local aDes, aYaw = math.abs(rDes), math.abs(yaw)
    local sameDir = rDes * yaw >= 0
    -- Trigger on a worsening error, then hold briefly and release with a
    -- lower threshold. A stable understeer residual is not a reason to keep
    -- trimming throttle forever when the planner has no remaining margin.
    local slipAbs = math.abs(ss)
    local overErr = sameDir and math.max(0, aYaw - aDes) or 0
    local underErr = not sameDir and (aDes + aYaw) or math.max(0, aDes - aYaw)
    local dtSafe = math.max(tonumber(dt) or 0, 1/120)
    local slipRate = stcPrevSlip and (slipAbs - stcPrevSlip) / dtSafe or 0
    local overRate = stcPrevOverErr and (overErr - stcPrevOverErr) / dtSafe or 0
    local underRate = stcPrevUnderErr and (underErr - stcPrevUnderErr) / dtSafe or 0
    local overEntry =
      (overErr > cfg.stcErr
        and (stcPrevOverErr == nil or stcPrevOverErr <= cfg.stcErr
          or overRate > cfg.stcTrend))
      or (slipAbs > cfg.stcSlip
        and (stcPrevSlip == nil or stcPrevSlip <= cfg.stcSlip
          or slipRate > cfg.stcSlipTrend))
    local underEntry = asteer > 0.2 and underErr > cfg.stcErr
      and (stcPrevUnderErr == nil or stcPrevUnderErr <= cfg.stcErr
        or underRate > cfg.stcTrend)
    stcPrevSlip,stcPrevOverErr,stcPrevUnderErr=slipAbs,overErr,underErr
    if overEntry then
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
    local over,under=stcLatch=='o',stcLatch=='u'
    if over or under then
      -- throttle trim: oversteer cuts hard (kill the slide), understeer
      -- trims lightly (weight forward restores front grip without stalling
      -- the rotation the car still needs)
      local trim = over and (1 - cfg.stc * 0.5) or (1 - cfg.stc * 0.25)
      local cap = math.max(cfg.stcFloor, trim)
      if cap < thrCap then thrCap = cap; thrWhy = over and 'stc-o' or 'stc-u' end
      M.stcState = over and 'o' or 'u'
      -- single-wheel brake pick: oversteer -> OUTER front pulls the nose
      -- back; understeer -> INNER rear pivots it in. Never stack a pick on
      -- top of a car already braking hard (ABS owns those wheels).
      local picked=false
      if not braking then
        -- inside is the RIGHT side when turning right (steer<0; verified
        -- live: steering input is left-positive)
        local insideRight = steer < 0
        -- over -> outer FRONT (wantRight=outside); under -> inner REAR
        -- (wantRight=inside): collapses to wantRight = over ~= insideRight
        local wantFront, wantRight = over, (over ~= insideRight)
        for _, w in pairs(wheels.wheelRotators or {}) do
          local n = (w.name or ''):sub(-2)
          if (n:sub(1, 1) == 'F') == wantFront and (n:sub(2, 2) == 'R') == wantRight then
            w._rpBrakeScale = math.min(w._rpBrakeScale or 1, 1 - cfg.stc * 0.5)
            picked=true
          end
        end
      end
      if thrCap < thrCapPre or picked then
        clipFlags[over and 'stc-o' or 'stc-u']=true
      end
    end
  else
    resetStc()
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
  sm.thr = sm.thr + (thrCap - sm.thr) * math.min(1, dt * cfg.response)
  sm.brk = sm.brk + (brkCap - sm.brk) * math.min(1, dt * cfg.response)
  M.sThr, M.sBrk = sm.thr, sm.brk
  -- package.loaded only: indexing extensions.<name> force-loads the module
  -- and logs "extension unavailable" every frame when it isn't shipped.
  local rec = package.loaded.raceprepTelem
  if rec and rec.isArmed and rec.isArmed() then
    local a = aidsTbl
    if not a then a = {} aidsTbl = a _G.rpAids = a end
    a.sThr, a.sBrk, a.clip, a.prim = sm.thr, sm.brk, clip, thrWhy
    a.stc, a.slipEff, a.waEff = M.stcState or '', M.slipEff or 0, lastWaEff
    a.tcSlip, a.absSlip = cfg.tcSlip, cfg.absSlip
    a.tcBand, a.tcRelease = cfg.tcBand, cfg.tcRelease
    a.tcLoadMin, a.minSpeed = cfg.tcLoadMin, cfg.minSpeed
    a.stcErr, a.stcSlip = cfg.stcErr, cfg.stcSlip
    a.stcRelease, a.stcReleaseTime = cfg.stcRelease, cfg.stcReleaseTime
    a.stcTrend, a.stcSlipTrend, a.stcReleaseTrend =
      cfg.stcTrend, cfg.stcSlipTrend, cfg.stcReleaseTrend
    a.moving, a.braking = av > cfg.minSpeed, braking
  else
    if rawget(_G, 'rpAids') then _G.rpAids = nil end
  end
  input.event("throttle", aiIn('throttle') * sm.thr, 2, nil, nil, nil, SRC)
  input.event("brake", aiIn('brake') * sm.brk, 2, nil, nil, nil, SRC)
end

M.configure = function(c)
  c = c or {}
  cfg = {
    blend = c.blend ~= false,
    steerShare = c.steerShare or 0.85,
    throttlePow = c.throttlePow or 1.6,
    brakePow = c.brakePow or 0.7,
    trailFloor = c.trailFloor or 0.25,
    tc = c.tc or 0, tcSlip = c.tcSlip or 0.12, tcFloor = c.tcFloor or 0.45,
    tcBand = c.tcBand or 0.35, tcRelease = c.tcRelease or 0.75,
    tcWorst = c.tcWorst or false, tcLoadMin = c.tcLoadMin or 0.3,
    abs = c.abs or 0, absSlip = c.absSlip or 0.18,
    stc = c.stc or 0, stcErr = c.stcErr or 0.15, stcFloor = c.stcFloor or 0.5,
    stcK = c.stcK or 0.0035, stcMu = c.stcMu or 0.95, stcSlip = c.stcSlip or 0.14,
    stcRelease = c.stcRelease or 0.65, stcReleaseTime = c.stcReleaseTime or 0.20,
    stcTrend = c.stcTrend or 0.08, stcSlipTrend = c.stcSlipTrend or 0.05,
    stcReleaseTrend = c.stcReleaseTrend or 0.02,
    minSpeed = c.minSpeed or 6,
    response = c.response or 6,
  }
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
  waTrust, waBadT, waLock = true, 0, 0.5
  resetStc()
  -- one owner per job: where our layer supplies the intervention, kill the
  -- stock pedal aid that would otherwise double up (stock
  -- oversteerThrottleControl/throttleTcs cost 35-66 % of unused-grip exit
  -- time in A's measurement). Gated on stockOff so calibration's
  -- ours-vs-stock comparison arms keep control of the stock switches.
  if c.stockOff and ai and ai.setParameters then
    local off = {}
    if cfg.tc > 0 then off.throttleTcs = "off" end
    if cfg.stc > 0 then
      off.oversteerThrottleControl = "off"
      off.understeerThrottleControl = "off"
    end
    if next(off) then pcall(ai.setParameters, off) end
  end
  return "aids on"
end

M.release = function()
  if cfg then
    cfg = nil
    resetStc()
    if rawget(_G, 'rpAids') then _G.rpAids = nil end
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
M.version = 3
M.updateGFX = updateGFX
M.onReset = function() resetStc() end -- keep configuration, drop stale trends

return M
