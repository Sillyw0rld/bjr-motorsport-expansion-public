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
local rate = 0.1         -- 10 Hz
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
  return {
    tSpd = pl.targetSpeed,
    gSpd = segNode and segNode.speed or nil,
    seg = seg,
    pathN = cr.path and #cr.path or nil,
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

-- front road-wheel angle measured from node geometry (same method stock
-- esc.lua uses): acos of the planar angle between the wheel's node pair and
-- the car's right/forward axes, signed by the steering input direction.
-- Left-positive to match steering/yawR/sideslip (raceprepAiDrive uses the
-- same convention — verified live: si>0 = yawR>0 = left turn).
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
  acc = 0

  local vel = obj:getVelocity()
  local dir = obj:getDirectionVector()
  local vl = vel:dot(dir)                    -- longitudinal (signed)
  local sp = vel:length()
  local latx = vel.x - dir.x * vl
  local laty = vel.y - dir.y * vl
  local vlat = math.sqrt(latx*latx + laty*laty)
  if (dir.x*vel.y - dir.y*vel.x) < 0 then vlat = -vlat end -- sign: left +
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

  -- applied (post-aids) inputs: input.state carries the last filtered value
  -- the physics used; the aid layer's smoothed caps come via _G.rpAids.
  local ist = input.state or {}
  local function apval(ch)
    local c = ist[ch]
    return c and tonumber(c.val) or nil
  end
  local aids = _G.rpAids
  local thrA, brkA, steerA = apval("throttle"), apval("brake"), apval("steering")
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
    .. ',"slipEff":' .. (aids and fin(aids.slipEff or 0, "%.3f") or "null")
    .. ',"stc":' .. jsonString(aids and aids.stc or "")
    .. ',"tcSlip":' .. (aids and fin(aids.tcSlip, "%.3f") or "null")
    .. ',"absSlip":' .. (aids and fin(aids.absSlip, "%.3f") or "null")
    .. ',"tcLoadMin":' .. (aids and fin(aids.tcLoadMin, "%.3f") or "null")
    .. ',"minSpeed":' .. (aids and fin(aids.minSpeed, "%.2f") or "null")
    .. ',"stcErr":' .. (aids and fin(aids.stcErr, "%.3f") or "null")
    .. ',"stcSlip":' .. (aids and fin(aids.stcSlip, "%.3f") or "null")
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
    .. ',"w":[' .. wheelsCsv .. ']}'
  buf[#buf + 1] = row
  if #buf > cap then table.remove(buf, 1) end
end

M.start = function(opts)
  opts = opts or {}
  buf = {}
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
  return "telem on"
end

M.stop = function()
  local n = buf and #buf or 0
  buf = nil
  return n
end

-- armed = recording: other modules (raceprepAiDrive's _G.rpAids channel)
-- gate their publish work on this so an unarmed recorder costs nothing.
M.isArmed = function() return buf ~= nil end

-- drain: serialize buffered rows into a GE global via the bridge. Chunks if
-- needed so a single queueGameEngineLua call stays small.
M.drain = function()
  if not buf or #buf == 0 then return "empty" end
  local n = #buf
  for i = 1, n, 60 do
    local chunk = table.concat(buf, ",", i, math.min(i + 59, n))
    obj:queueGameEngineLua(
      string.format('__rpTelem=(__rpTelem or {}) __rpTelem[%s]='
        .. '(__rpTelem[%s] or "")..[=[%s,]=]',
        tostring(obj:getID()), tostring(obj:getID()), chunk))
  end
  buf = {}
  return n
end

M.updateGFX = function(dt)
  local ok, err = pcall(sample, dt)
  if not ok then buf = nil end -- fail closed
end

M.onInit = function() setExtensionUnloadMode(M, "manual") end

return M
