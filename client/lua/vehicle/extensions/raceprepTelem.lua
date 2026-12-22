-- raceprepTelem: Stage-0 per-car telemetry for the Ascension racing layer.
-- ~10 Hz ring buffer sampled in updateGFX; GE drains batches over the
-- queueGameEngineLua bridge. Inert unless start() is called — stock AI and
-- unrelated extensions see nothing.

local M = {}
local SRC = "rptelem"

local buf = nil          -- ring buffer of serialized sample lines
local cap = 1200         -- ~2 min at 10 Hz
local acc = 0
local simT = 0           -- physics time accumulated from dt (os.clock is CPU
local ktsCache, ktsT = nil, -1 -- cached KTS tyre readback + last sample time
                         -- time and lags badly; never use it for timing)
local rate = 0.1         -- 10 Hz default
local nativeReadback=false
local customRate = false
local wsCache = nil      -- per-wheel static data (name, pos, propulsed)
local st = nil           -- rolling state for detected-condition flags
local crIdx = nil        -- upvalue index of 'currentRoute' inside ai.updateGFX

-- Stock keeps the live plan in upvalues, not on the module table: the only
-- read is debug.getupvalue on ai.updateGFX (the real fn only while the AI
-- drives). Walk once, cache the index; currentRoute.plan carries the
-- planner's targetSpeed + originaltargetSpeed (geometry-only, before the
-- traffic clamp) and egoSeg/path index for progress.
local function planRead()
  if not (ai and ai.updateGFX) then return nil end
  if not crIdx then
    for i = 1, 2000 do
      local n = debug.getupvalue(ai.updateGFX, i)
      if not n then break end
      if n == 'currentRoute' then crIdx = i break end
    end
  end
  if not crIdx then return nil end
  -- getupvalue returns (name, value): keep the value, not the name
  local ok, _n, cr = pcall(debug.getupvalue, ai.updateGFX, crIdx)
  if not ok or type(cr) ~= 'table' then return nil end
  local pl = cr.plan
  if type(pl) ~= 'table' then return nil end
  local seg = pl.egoSeg
  local segNode = seg and pl[seg]
  local ahead = pl[math.max(2,(seg or 1)+1)] or segNode
  return {
    tSpd = pl.targetSpeed,
    gSpd = segNode and segNode.speed or nil,
    seg = seg,
    pathN = cr.path and #cr.path or nil,
    bankTheta = ahead and ahead.rpBankTheta,
    bankBRaw = ahead and ahead.rpBankBRaw,
    bankB = ahead and ahead.rpBankB,
  }
end

local function wheelsSetup()
  wsCache = {}
  for _, w in pairs(wheels.wheelRotators or {}) do
    wsCache[#wsCache + 1] = w
  end
end

-- every numeric emit goes through this: NaN/inf would write 'nan'/'inf'
-- literals into the JSON stream (or produce a value the GE json parser
-- rejects) and silently truncate the whole car's telemetry downstream.
local function fin(x, spec)
  x = tonumber(x)
  if not x or x ~= x or x == math.huge or x == -math.huge then return "null" end
  return string.format(spec or "%.4f", x)
end

local function jsonString(s)
  s = tostring(s or "")
  s = s:gsub("\\", "\\\\"):gsub('"', '\\"')
       :gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t")
  return '"' .. s .. '"'
end

local gearPending,gearReady,gearFrame,gearSeq={},{},0,0
local function vehicleTime()
  return obj.getSimTime and obj:getSimTime() or nil
end

function M.recordGearDecision(row,box)
  if not buf then return end
  gearSeq=gearSeq+1
  gearPending[#gearPending+1]={row=row,box=box,time=vehicleTime(),frame=gearFrame}
  row.seq=gearSeq
end

local function advanceGearDecisions()
  gearFrame=gearFrame+1
  if #gearPending==0 then return end
  local now=vehicleTime()
  local remaining=0
  for i=1,#gearPending do
    local p=gearPending[i]
    if (now and p.time and now>p.time) or gearFrame>p.frame+1 then
      p.row.nextGear=p.box.gearIndex
      p.row.decisionSimTime=p.time
      p.row.nextGearSimTime=now
      gearReady[#gearReady+1]=p.row
    else
      remaining=remaining+1
      gearPending[remaining]=p
    end
  end
  for i=#gearPending,remaining+1,-1 do gearPending[i]=nil end
end

local function gearDecisionJson()
  if #gearReady==0 then return '' end
  local rows={}
  for i,r in ipairs(gearReady) do
    rows[i]='{"seq":'..fin(r.seq)..',"mode":'..jsonString(r.mode)
      ..',"active":'..tostring(r.active)..',"traction":'..tostring(r.traction)
      ..',"ribbon":'..tostring(r.ribbon)..',"candidate":'..fin(r.candidate)
      ..',"fromGear":'..fin(r.fromGear)..',"engineRPM":'..fin(r.engineRPM)
      ..',"wheelRPM":'..fin(r.wheelRPM)..',"ratio":'..fin(r.ratio)
      ..',"predictedRPM":'..fin(r.predictedRPM)..',"ceiling":'..fin(r.ceiling)
      ..',"verdict":'..jsonString(r.verdict)..',"nextGear":'..fin(r.nextGear)
      ..',"decisionSimTime":'..fin(r.decisionSimTime,"%.6f")
      ..',"nextGearSimTime":'..fin(r.nextGearSimTime,"%.6f")..'}'
  end
  gearReady={}
  return ',"gf2Decisions":['..table.concat(rows,',')..']'
end

-- front road-wheel angle measured from node geometry (same method stock
-- esc.lua uses): acos of the planar angle between the wheel's node pair and
-- the car's right/forward axes, signed by the steering input direction.
-- Same sign as steering/yawR/sideslip (raceprepAiDrive uses it too):
-- positive = RIGHT turn (input.lua steering = right - left; V7 logs: in
-- 1431 of 1447 steady corner rows steer>0 loads the left wheels).
local function wheelAngle()
  local si = input.steering or 0
  local fw = nil
  for _, w in pairs(wheels.wheelRotators or {}) do
    local n = (w.name or ''):sub(-2)
    if n == 'FL' or n == 'FR' then
      local matchR = (n == 'FR')
      if (si < 0) == matchR then fw = w break end
    end
    fw = fw or (n:sub(1,1) == 'F' and w)
  end
  if not fw then return nil end
  local a = math.acos(math.max(-1, math.min(1,
    obj:nodeVecPlanarCosRightForward(fw.node1, fw.node2))))
  if a > 1.5708 then a = math.pi - a end
  a = a * ((si < 0) and -1 or 1)
  if a ~= a then return nil end -- NaN
  return a
end

local function sample(dt)
  if not buf then return end
  simT = simT + dt
  acc = acc + dt
  if acc < rate then return end
  -- Preserve the legacy cadence unless the caller requests a rate.
  -- Keep the fractional phase at the explicit rate, but emit at most
  -- one real physics sample per frame.
  acc = customRate and (acc % rate) or 0

  local vel = obj:getVelocity()
  local dir = obj:getDirectionVector()
  local vl = vel:dot(dir)                    -- longitudinal (signed)
  local sp = vel:length()
  local latx = vel.x - dir.x * vl
  local laty = vel.y - dir.y * vl
  local vlat = math.sqrt(latx*latx + laty*laty)
  if (dir.x*vel.y - dir.y*vel.x) < 0 then vlat = -vlat end -- sign: same as steer (+ = right)
  local sideslip = math.atan2(vlat, math.abs(vl) + 0.5)

  local yawR = obj.getYawAngularVelocity and obj:getYawAngularVelocity() or 0
  -- the aids module's plausibility-gated wheel angle beats our raw read —
  -- on Automation rigid-hub chassis ours parks at ~0 or ~90deg (the old
  -- rF -0.94 saturation). waEff is measured-or-calibrated by aiDrive.
  local aidsLive = _G.rpAids
  local wa = (aidsLive and aidsLive.waEff) or wheelAngle()
  local wb = M.wheelbase or 2.7

  -- both candidate desired-yaw models, for the stage-1a comparison:
  -- buggy = today's (v/L)*input_norm ; fixed = bicycle r=v*delta/(L+K*v^2)
  local li = input.lastInputs and input.lastInputs["ai"] or {}
  local steer = li.steering or input.steering or 0
  local rBuggy = (vl / wb) * steer
  local rFix = nil
  if wa then
    local K = M.understeerK or 0.0035
    rFix = (vl * wa) / (wb + K * vl * vl)
    local mu = M.mu or 0.95
    local cap = (mu * 9.81) / math.max(math.abs(vl), 0.5)
    rFix = math.max(-cap, math.min(cap, rFix))
  end

  local pr = planRead()

  -- ORDER kv-low: the live planner lookAheadKv on every row, read back
  -- from the real parameter table. A dial batch that fails to re-send
  -- the dev override shows up here as kvEff drifting mid-lap.
  local kvEff = nil
  if ai and ai.getParameters then
    local okP, pp = pcall(ai.getParameters)
    if okP and type(pp) == 'table' then kvEff = tonumber(pp.lookAheadKv) end
  end

  -- road normal under the car (same call stock uses): lateral component =
  -- cross-slope/banking, longitudinal = gradient. Local-frame decomposition
  -- needs the car's left/right axes — up·dir is the forward-projected grade,
  -- up·cross(dir,up) the lateral lean (positive = banked INTO the corner).
  local up = mapmgr and mapmgr.surfaceNormalBelow
    and mapmgr.surfaceNormalBelow(obj:getPosition()) or nil
  local grad, crossl = nil, nil
  if up then
    local rr = dir and vec3(-dir.y, dir.x, 0) or nil -- right axis (z-plane)
    grad = up:dot(dir)
    if rr then crossl = up:dot(rr) end
  end

  -- detected state from the FIXED model's yaw error + sideslip (the buggy
  -- model reports understeer almost everywhere — that's the stage-1a bug):
  -- oversteer = |actual| beyond |desired| or sideslip growing; understeer =
  -- actual short of desired while the front is asked to turn.
  local dstate = 'n'
  if rFix and math.abs(vl) > 3 and math.abs(steer) > 0.05 then
    local err = yawR - rFix
    local slip = math.abs(sideslip)
    if (math.abs(err) > 0.06 and math.abs(yawR) > math.abs(rFix) + 0.05)
        or slip > 0.14 then
      dstate = 'o'   -- oversteer
    elseif math.abs(err) > 0.06 and math.abs(yawR) < math.abs(rFix) - 0.05 then
      dstate = 'u'   -- understeer
    end
  end

  local p = obj:getPosition()
  local wheelsCsv = ''
  if wsCache then
    local parts = {}
    for i = 1, #wsCache do
      local w = wsCache[i]
      local ws = math.abs((w.angularVelocity or 0) * (w.radius or 0))
      local ref = math.abs(vl) + 0.5
      local slip = (ws - ref) / ref
      parts[#parts + 1] = jsonString(table.concat({
        tostring(w.name), fin(ws, "%.2f"), fin(slip, "%.3f"),
        fin(w.downForce or 0, "%.0f"), fin(w._rpBrakeScale or 1, "%.2f"),
        w.isPropulsed and "1" or "0",
      }, ":"))
    end
    wheelsCsv = table.concat(parts, ",")
  end

  -- tyre temperature / wear channel (Stage-2b D7): KTS tyreData read
  -- back through forzaRewindCaptureState at ~1 Hz (temps move slowly,
  -- the capture deep-clones so per-row reads would be wasteful).
  -- Emits per-wheel surface-average temp C and condition (wear 0..1)
  -- so a live-adjustment term has calibration data; null without KTS.
  if simT - ktsT >= 1 then
    ktsT = simT
    local e = rawget(extensions, 'luukstyrethermalsandwear')
    if e and type(e.forzaRewindCaptureState) == 'function' then
      local ok, st = pcall(e.forzaRewindCaptureState)
      if ok and type(st) == 'table' and type(st.tyreData) == 'table' then
        local t, c = {}, {}
        for i, td in pairs(st.tyreData) do
          local s = td.surface_temp or td.temp
          if type(s) == 'table' then
            t[tonumber(i)] = fin((s[1] + s[2] + s[3]) / 3, "%.1f")
          end
          if td.condition then c[tonumber(i)] = fin(td.condition, "%.3f") end
        end
        ktsCache = { t = t, c = c }
      else
        ktsCache = nil
      end
    else
      ktsCache = nil
    end
  end
  local function flatArr(a)
    local m = 0
    for k in pairs(a) do m = math.max(m, k) end
    local parts = {}
    for i = 1, m do parts[#parts + 1] = a[i] or "null" end
    return '[' .. table.concat(parts, ",") .. ']'
  end

  -- input.state.val is the selected PRE-FILTER event request (historical
  -- steerA therefore aliases steer on stock AI). input.steering is the
  -- actual FILTER_AI output; neither is a measured steering rack angle.
  local ist = input.state or {}
  local function apval(ch)
    local c = ist[ch]
    return c and tonumber(c.val) or nil
  end
  local aids = _G.rpAids
  local lawCounts = aids and aids.brakeLawCounts or {}
  local thrA, brkA, steerA = apval("throttle"), apval("brake"), apval("steering")
  local sensor = sensors or {}
  local ev = electrics.values
  local native =
    -- Native sensor values are m/s²; BeamNG AI uses -gy for forward acceleration.
    ',"gx":' .. fin(sensor.gx) .. ',"gy":' .. fin(sensor.gy)
    .. ',"gz":' .. fin(sensor.gz) .. ',"gx2":' .. fin(sensor.gx2)
    .. ',"gy2":' .. fin(sensor.gy2) .. ',"gz2":' .. fin(sensor.gz2)
    .. ',"gear":' .. (ev.gear ~= nil and jsonString(ev.gear) or "null")
    .. ',"gearIndex":' .. fin(ev.gearIndex) .. ',"rpm":' .. fin(ev.rpm)
  local slideFields = ''
    .. ',"slideCutCap":' .. (aids and fin(aids.slideCutCap or 1, "%.3f") or "null")
    .. ',"stcSeverity":' .. (aids and fin(aids.stcSeverity or 0, "%.3f") or "null")
    .. ',"stcYawSev":' .. (aids and fin(aids.stcYawSev or 0, "%.3f") or "null")
    .. ',"brakeAssistWheel":' .. jsonString(aids and aids.brakeAssistWheel or "")
    .. ',"brakeAssistAmount":' .. (aids and fin(aids.brakeAssistAmount or 0, "%.4f") or "null")
    .. ',"nativeEsc":' .. (aids and tostring(aids.nativeEsc == true) or "null")
  local raceEscFields =
    ',"escYawErr":' .. (aids and fin(aids.escYawErr or 0, "%.4f") or "null")
    .. ',"escWheel":' .. jsonString(aids and aids.escWheel or "")
    .. ',"escAmount":' .. (aids and fin(aids.escAmount or 0, "%.4f") or "null")
    .. ',"tcTarget":' .. (aids and fin(aids.tcSlip, "%.3f") or "null")
    .. ',"escBraking":' .. (aids and tostring(aids.escBraking or 0) or "null")
    .. ',"tcTrim":' .. (aids and fin(aids.tcTrim or 0, "%.4f") or "null")
  local steeringFields=',"steerFiltered":' .. (tonumber(input.steering) and fin(input.steering,"%.5f") or "null")
    .. ((aids and aids.steerDamp) and (',"steerDampDelta":'..fin(aids.steerDampDelta or 0,"%.5f")
      ..',"steerDampDesired":'..(aids.steerDampDesired and fin(aids.steerDampDesired,"%.5f") or "null")) or '')
  if aids and aids.countersteerDelta~=nil then
   steeringFields=steeringFields..',"countersteerDelta":'..fin(aids.countersteerDelta,"%.5f")
    ..',"countersteerRateBound":'..tostring(aids.countersteerRateBound==true)
  end
  local racecraftFields=''
  if aids and aids.racecraftConfigured then
   racecraftFields=',"racecraftActive":'..tostring(aids.racecraftAids==true)
    ..',"racecraftYawCap":'..fin(aids.racecraftYawCap or 1,"%.4f")
    ..',"racecraftFeedCap":'..fin(aids.racecraftFeedCap or 1,"%.4f")
    ..',"racecraftSlipMin":'..fin(aids.racecraftSlipMin or 0,"%.4f")
    ..',"racecraftSlipMax":'..fin(aids.racecraftSlipMax or 0,"%.4f")
  end
  if aids and aids.racecraftExitGuard==true then
   racecraftFields=racecraftFields..',"racecraftExitGuard":true'
    ..',"exitGuardTarget":'..fin(aids.exitGuardTarget,"%.5f")
    ..',"exitGuardRateCap":'..fin(aids.exitGuardRateCap,"%.5f")
    ..',"exitGuardUtilisation":'..fin(aids.exitGuardUtilisation,"%.5f")
  end
  steeringFields=steeringFields..racecraftFields
  local row =
    '{"t":' .. fin(simT, "%.2f") .. ',"pos":[' .. fin(p.x, "%.1f") .. ','
    .. fin(p.y, "%.1f") .. ',' .. fin(p.z, "%.1f") .. '],"v":' .. fin(vl, "%.2f")
    .. ',"spd":' .. fin(sp, "%.2f") .. ',"sideslip":' .. fin(sideslip)
    .. ',"steer":' .. fin(steer, "%.3f") .. ',"wa":' .. (wa and fin(wa) or "null")
    .. ',"yawR":' .. fin(yawR) .. ',"rB":' .. fin(rBuggy) .. ',"rF":'
    .. (rFix and fin(rFix) or "null") .. ',"ds":' .. jsonString(dstate) .. ','
    .. '"thr":' .. fin(li.throttle or 0, "%.3f") .. ',"brk":'
    .. fin(li.brake or 0, "%.3f") .. ',"sThr":'
    .. fin((aids and aids.sThr) or M.capThr or 1, "%.3f")
    .. ',"sBrk":' .. fin((aids and aids.sBrk) or M.capBrk or 1, "%.3f")
    .. ',"thrA":' .. (thrA and fin(thrA, "%.3f") or "null")
    .. ',"brkA":' .. (brkA and fin(brkA, "%.3f") or "null")
    .. ',"steerA":' .. (steerA and fin(steerA, "%.3f") or "null")
    .. steeringFields
    .. ',"slipEff":' .. (aids and fin(aids.slipEff or 0, "%.3f") or "null")
    .. slideFields .. raceEscFields
    .. ',"stc":' .. jsonString(aids and aids.stc or "")
    .. ',"brakeLawPhase":' .. jsonString(aids and aids.brakeLawPhase or "")
    .. ',"brakeLawReason":' .. jsonString(aids and aids.brakeLawReason or "")
    .. ',"brakeLawTargetKind":' .. jsonString(aids and aids.brakeLawTargetKind or "")
    .. ',"brakeLawTrafficDistance":'
    .. (aids and fin(aids.brakeLawTrafficDistance, "%.2f") or "null")
    .. ',"brakeLawTrafficMinProjSpeed":'
    .. (aids and fin(aids.brakeLawTrafficMinProjSpeed, "%.2f") or "null")
    .. ',"brakeLawTrafficTargetSpeed":'
    .. (aids and fin(aids.brakeLawTrafficTargetSpeed, "%.2f") or "null")
    .. ',"brakeLawTrafficClosingSpeed":'
    .. (aids and fin(aids.brakeLawTrafficClosingSpeed, "%.2f") or "null")
    .. ',"brakeLawSpeedMode":' .. jsonString(aids and aids.brakeLawSpeedMode or "")
    .. ',"brakeLawRouteSpeed":'
    .. (aids and fin(aids.brakeLawRouteSpeed, "%.2f") or "null")
    .. ',"brakeLawRoadSpeedLimit":'
    .. (aids and fin(aids.brakeLawRoadSpeedLimit, "%.2f") or "null")
    .. ',"brakeLawDistance":' .. (aids and aids.brakeLawDistance and fin(aids.brakeLawDistance, "%.2f") or "null")
    .. ',"brakeLawRequired":' .. (aids and aids.brakeLawRequired and fin(aids.brakeLawRequired, "%.2f") or "null")
    .. ',"brakeLawMargin":' .. (aids and aids.brakeLawMargin and fin(aids.brakeLawMargin, "%.2f") or "null")
    .. ',"brakeLawTargetSpeed":' .. (aids and aids.brakeLawTargetSpeed and fin(aids.brakeLawTargetSpeed, "%.2f") or "null")
    .. ',"brakeLawDecel":' .. (aids and aids.brakeLawDecel and fin(aids.brakeLawDecel, "%.2f") or "null")
    .. ',"brakeLawEnvelopeDecel":' .. (aids and aids.brakeLawEnvelopeDecel and fin(aids.brakeLawEnvelopeDecel, "%.2f") or "null")
    .. ',"brakeLawDecelScale":' .. (aids and aids.brakeLawDecelScale and fin(aids.brakeLawDecelScale, "%.3f") or "null")
    .. ',"brakeLawSteerK":' .. (aids and aids.brakeLawSteerK and fin(aids.brakeLawSteerK, "%.2f") or "null")
    .. ',"brakeLawOwnsApproach":' .. ((aids and type(aids.brakeLawOwnsApproach) == "boolean")
      and tostring(aids.brakeLawOwnsApproach) or "null")
    .. ',"brakeLawBrake":' .. (aids and aids.brakeLawBrake and fin(aids.brakeLawBrake, "%.3f") or "null")
    .. ',"brakeLawTrafficBeyond":' .. ((aids and type(aids.brakeLawTrafficBeyond) == "boolean")
      and tostring(aids.brakeLawTrafficBeyond) or "null")
    .. ',"brakeLawRingHorizon":' .. (aids and aids.brakeLawRingHorizon and fin(aids.brakeLawRingHorizon, "%.2f") or "null")
    .. ',"gearFloorCfg":' .. ((aids and type(aids.gearFloorCfg) == "boolean") and tostring(aids.gearFloorCfg) or "null")
    .. ',"gearFloorCurv":' .. (aids and aids.gearFloorCurv and fin(aids.gearFloorCurv, "%.5f") or "null")
    .. ',"gearFloorDbg":' .. jsonString(aids and aids.gearFloorDbg or "")
    .. ',"gearFloorWant":' .. (aids and aids.gearFloorWant and fin(aids.gearFloorWant, "%d") or "null")
    .. ',"gearFloorMin":' .. (aids and aids.gearFloorMin and fin(aids.gearFloorMin, "%d") or "null")
    .. ',"minGearIndex":' .. (aids and aids.gearFloorMinIdx and fin(aids.gearFloorMinIdx, "%d") or "null")
    .. ',"gearFloorType":' .. jsonString(aids and aids.gearFloorType or "")
    .. ',"gearFloorRpm":' .. (aids and aids.gearFloorRpm and fin(aids.gearFloorRpm, "%.0f") or "null")
    .. ',"brakeLawCounts":{' .. '"approach":' .. (lawCounts.approach or 0)
    .. ',"brake":' .. (lawCounts.brake or 0) .. ',"trail":' .. (lawCounts.trail or 0)
    .. ',"turn":' .. (lawCounts.turn or 0) .. ',"exit":' .. (lawCounts.exit or 0)
    .. ',"traffic":' .. (lawCounts['passthrough:traffic'] or 0)
    .. ',"cap":' .. (lawCounts['passthrough:cap'] or 0)
    .. ',"no-plan":' .. (lawCounts['passthrough:no-plan'] or 0)
    .. ',"no-env":' .. (lawCounts['passthrough:no-env'] or 0)
    .. ',"low-speed":' .. (lawCounts['passthrough:low-speed'] or 0)
    .. ',"native-brake":' .. (lawCounts['passthrough:native-brake'] or 0)
    .. ',"teleport":' .. (lawCounts['passthrough:teleport'] or 0)
    .. ',"reset":' .. (lawCounts['passthrough:reset'] or 0)
    .. ',"no-ai-input":' .. (lawCounts['passthrough:no-ai-input'] or 0) .. '}'
    .. ',"tcSlip":' .. (aids and fin(aids.slipEff, "%.3f") or "null")
    .. ',"absSlip":' .. (aids and fin(aids.absSlip, "%.3f") or "null")
    .. ',"tcLoadMin":' .. (aids and fin(aids.tcLoadMin, "%.3f") or "null")
    .. ',"minSpeed":' .. (aids and fin(aids.minSpeed, "%.2f") or "null")
    .. ',"stcErr":' .. (aids and fin(aids.stcErr, "%.3f") or "null")
    .. ',"stcSlip":' .. (aids and fin(aids.stcSlip, "%.3f") or "null")
    .. ',"stcMuEff":' .. (aids and fin(aids.stcMuEff, "%.3f") or "null")
    .. ',"stcGateEff":' .. (aids and fin(aids.stcGateEff, "%.4f") or "null")
    .. ',"stcOffEff":' .. (aids and fin(aids.stcOffEff, "%d") or "null")
    .. ',"stcRelease":' .. (aids and fin(aids.stcRelease, "%.3f") or "null")
    .. ',"stcReleaseTime":'
    .. (aids and fin(aids.stcReleaseTime, "%.3f") or "null")
    .. ',"stcTrend":' .. (aids and fin(aids.stcTrend, "%.3f") or "null")
    .. ',"stcSlipTrend":'
    .. (aids and fin(aids.stcSlipTrend, "%.3f") or "null")
    .. ',"stcReleaseTrend":'
    .. (aids and fin(aids.stcReleaseTrend, "%.3f") or "null")
    .. ',"aidMoving":'
    .. (aids and (aids.moving and "true" or "false") or "null")
    .. ',"aidBraking":'
    .. (aids and (aids.braking and "true" or "false") or "null")
    .. ',"tSpd":' .. (pr and fin(pr.tSpd or 0, "%.2f") or "null")
    .. ',"gSpd":' .. (pr and fin(pr.gSpd or 0, "%.2f") or "null")
    .. ',"seg":' .. (pr and fin(pr.seg, "%d") or "null")
    .. ',"kvEff":' .. (kvEff and fin(kvEff, "%.4f") or "null")
    .. ',"grad":' .. (grad and fin(grad) or "null")
    .. ',"xsl":' .. (crossl and fin(crossl) or "null")
    .. ',"tc":' .. jsonString((aids and aids.clip) or M.lastClip or "")
    .. ',"prim":' .. jsonString((aids and aids.prim) or "")
    .. ',"tcsA":' .. fin(tonumber(electrics.values.tcsActive)
           or (electrics.values.tcsActive and 1 or 0), "%d")
    .. ',"escA":' .. fin(tonumber(electrics.values.escActive)
           or (electrics.values.escActive and 1 or 0), "%d")
    .. ',"tyreT":' .. (ktsCache and flatArr(ktsCache.t) or "null")
    .. ',"tyreC":' .. (ktsCache and flatArr(ktsCache.c) or "null")
    .. ',"w":[' .. wheelsCsv .. ']'
  row = row .. native
    .. ',"thrRiseEff":' .. (aids and fin(aids.thrRiseEff, "%.3f") or "null")
    .. ',"exitBlendOn":' .. (aids and fin(aids.exitBlendOn, "%d") or "null")
    .. ',"gearFloor2Curv":' .. (aids and fin(aids.gearFloor2Curv, "%.5f") or "null")
    .. ',"gearFloor2Phase":' .. jsonString(aids and aids.gearFloor2Phase or "")
    .. ',"bankTheta":' .. (pr and fin(pr.bankTheta, "%.3f") or "null")
    .. ',"bankBRaw":' .. (pr and fin(pr.bankBRaw, "%.4f") or "null")
    .. ',"bankB":' .. (pr and fin(pr.bankB, "%.4f") or "null") .. gearDecisionJson() .. '}'
  local drive=package.loaded.raceprepAiDrive
  if drive and drive.racecraftDiagnostics==true then
   local observer=require('common/raceprep/racecraftDiagnostics')
   local devices=powertrain and powertrain.getDevices and powertrain.getDevices() or {}
   local ok,extra=pcall(function()
    local snapshot=observer.snapshot(wheels and wheels.wheels,devices,drive._diagnosticBrakes,aids)
    local c=snapshot and snapshot.controller
    if not nativeReadback and c and c.ageFrames==0 and c.nTSpd and c.nPidErr and c.nPidOut and c.nAggr and c.nLim~='unobserved' and log then
     local patch=package.loaded.raceprepAiPatch
     local modelOn=patch and patch.modelAppliedPedalEnabled and patch.modelAppliedPedalEnabled() or false
     log('I','AscensionAI',string.format('native throttle veh %s nTSpd=%.3f nLim=%s nPidErr=%.3f nPidOut=%.3f nAggr=%.3f',
      tostring(obj:getID()),c.nTSpd,c.nLim,c.nPidErr,c.nPidOut,c.nAggr)..' nativeModelAppliedPedal='..tostring(modelOn)..' drive='..tostring(drive.nativeModelAppliedPedal==true))
     nativeReadback=true
    end
    return jsonEncode(snapshot)
   end)
   row=row:sub(1,-2)..',"racecraftDiagnostics":'..(ok and extra or '{"error":"diagnostic-encode"}')..'}'
  end
  buf[#buf + 1] = row
  if #buf > cap then table.remove(buf, 1) end
end

M.start = function(opts)
  opts = opts or {}
  local drive=package.loaded.raceprepAiDrive
  if drive and drive.resetBrakeLawTelemetry then drive.resetBrakeLawTelemetry() end
  local hz = tonumber(opts.sampleHz)
  nativeReadback=false
  customRate = hz ~= nil and hz >= 1 and hz <= 60
  rate = customRate and 1 / hz or 0.1
  buf = {}
  gearPending,gearReady,gearFrame,gearSeq={},{},0,0
  acc = 0
  simT = 0
  wsCache = nil
  crIdx = nil
  wheelsSetup()
  -- wheelbase from wheel y-spread (same measure raceprepAiDrive uses)
  local lo, hi = 1e9, -1e9
  for _, w in pairs(wheels.wheelRotators or {}) do
    local y = w.pos and w.pos.y
    if y then lo, hi = math.min(lo, y), math.max(hi, y) end
  end
  M.wheelbase = opts.wheelbase or (hi > lo and hi - lo or 2.7)
  M.understeerK = opts.understeerK
  M.mu = opts.mu
  M.capThr, M.capBrk = 1, 1
  if log then
   local keys=drive and drive.regressionReadback and drive.regressionReadback()
   local kts=package.loaded['vehicle/extensions/ascensionAiKts'] or package.loaded.ascensionAiKts
    or (extensions and rawget(extensions,'ascensionAiKts'))
   log('I','AscensionAI','telem start veh '..tostring(obj and obj.getID and obj:getID() or '?')
    ..' slideDepthAids='..tostring(keys and keys.slideDepthAids)
    ..' brakeLearning='..tostring(keys and keys.brakeLearning)
    ..' aiKtsTyreType='..tostring(keys and keys.aiKtsTyreType)
    ..' ktsTypeApplied='..tostring(kts and kts.appliedTyreType)
    ..(drive and drive.racecraftDiagnostics==true and ' racecraftDiagnostics=true' or ''))
  end
  return "telem on"
end

M.stop = function()
  local n = buf and #buf or 0
  buf = nil
  gearPending,gearReady={},{}
  return n
end

-- armed = recording: other modules (raceprepAiDrive's _G.rpAids channel)
-- gate their publish work on this so an unarmed recorder costs nothing.
M.isArmed = function() return buf ~= nil end
M.elapsedTime = function() return buf and simT or nil end

-- drain: serialize buffered rows into a GE global via the bridge. Chunks if
-- needed so a single queueGameEngineLua call stays small.
M.drain = function()
  if not buf or #buf == 0 then return "empty" end
  local n = #buf
  for i = 1, n, 60 do
    local chunk = table.concat(buf, ",", i, math.min(i + 59, n))
    obj:queueGameEngineLua(
      string.format("local rows=rawget(_G,'__rpTelem') or {};rawset(_G,'__rpTelem',rows) "
        .. 'rows[%s]=(rows[%s] or "")..[=[%s,]=]',
        tostring(obj:getID()), tostring(obj:getID()), chunk))
  end
  buf = {}
  return n
end

M.updateGFX = function(dt)
  if buf then advanceGearDecisions() end
  local ok, err = pcall(sample, dt)
  if not ok then buf = nil end -- fail closed
end

M.onInit = function() setExtensionUnloadMode(M, "manual") end

return M
