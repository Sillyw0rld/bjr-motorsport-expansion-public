-- Runtime ai.lua patcher (owner decision 2026-11-04: racecraft personality
-- WITHOUT modifying or shipping BeamNG's ai.lua). For Ascension race AI
-- cars only, while our race is armed:
--   1. read the INSTALLED lua/vehicle/ai.lua source in this vehicle VM;
--   2. apply exact-once anchor patches (constant -> parameters dial);
--   3. load the patched source as an UNREGISTERED module (package.loaded
--      is untouched) and rebind this car's global `ai` to it.
-- Fail-closed everywhere: any anchor missing or not unique, any read /
-- load / init error -> no swap, log the stage/anchor, stock AI continues.
-- We ship only the anchors and replacement snippets below — never the
-- game file. If another mod replaced ai.lua, anchors mismatch -> stock.
local M={}

-- Anchors are literal byte-for-byte snippets of the 0.40.x ai.lua; each
-- must occur exactly once. Replacements are constant->parameter swaps
-- only: `parameters.X or <stock constant>` so defaults preserve stock
-- behaviour exactly. `paramDefaults` also exposes the keys on the
-- parameters table so ai.getParameters() shows the live dials.
local PATCHES={
 {name='paramDefaults',
  find='    staticFrictionCoefMult = 0.95,',
  repl='    staticFrictionCoefMult = 0.95,\n    race_time_gap = 0.3,\n    race_catchAgg = 1,\n    race_brakeAgg = 0,\n    raceTTC = 3,\n    overtakeWidthMult = 1.2,\n    raceLatOff = 0,'},
 {name='raceTimeGap',
  find='local ego2PlDist = ego2PlDist_0 - ego.speed * ego.race_time_gap',
  repl='local ego2PlDist = ego2PlDist_0 - ego.speed * (parameters.race_time_gap or ego.race_time_gap)'},
 {name='raceCatchBrakeAgg',
  find='local gain = (ego2PlDist > 0 and ego.race_catchAgg or ego.race_brakeAgg) * abs(ego2PlDist) + 1',
  repl='local gain = (ego2PlDist > 0 and (parameters.race_catchAgg or ego.race_catchAgg) or (parameters.race_brakeAgg or ego.race_brakeAgg)) * abs(ego2PlDist) + 1'},
 {name='raceTTC',
  find='if TTC < 3 and abs(plan.trafficMinProjSpeed) < 5 then',
  repl='if TTC < (parameters.raceTTC or 3) and abs(plan.trafficMinProjSpeed) < 5 then'},
 {name='overtakeWidth',
  find='local latdisp = (1.2 * ego.width) or 3',
  repl='local latdisp = ((parameters.overtakeWidthMult or 1.2) * ego.width) or 3'},
 -- WO-18/WO-19 raceLatOff (RACECRAFT-MECHANISMS E2): a metres bias on
 -- every newly-built plan node's lateral coordinate — the racecraft
 -- lateral-offset dial. WO-19: the bias must move lateralXnorm itself,
 -- not just pos — stock rebuilds pos FROM lateralXnorm downstream
 -- (avoidance :1078, side displacement :2726) so a pos-only shift was
 -- silently lost. Clamped like stock offsetPlan: the node stays inside
 -- halfWidth minus half the ego width (laneLim bounds additionally when
 -- driveInLane is on). raceLatOff==0 leaves lateralXnorm untouched —
 -- byte-identical stock line.
 {name='raceLatOff',
  find='newNode.pos:setAddScaled(newNode.posOrig, newNode.normal, newNode.lateralXnorm)',
  repl='newNode.lateralXnorm = (parameters.raceLatOff or 0) ~= 0 and clamp(newNode.lateralXnorm + parameters.raceLatOff, max(-(newNode.halfWidth - ego.width * 0.5), opt.driveInLaneFlag and newNode.laneLimLeft or -math.huge), min(newNode.halfWidth - ego.width * 0.5, opt.driveInLaneFlag and newNode.laneLimRight or math.huge)) or newNode.lateralXnorm\n  newNode.pos:setAddScaled(newNode.posOrig, newNode.normal, newNode.lateralXnorm)'},
 -- B2 (GE WO 75c1b8bf + amendment 99ad3845): the race following law.
 -- NOTE: installed ai.lua is CRLF — every find stays on ONE line.
 -- The law itself lives in M._raceTarget (our module): the write line
 -- gets a single-line injection that shadows targetSpeed through the
 -- hook, so the stock formula still runs unconditionally upstream and
 -- neutral terms reproduce stock exactly. __rpRaceTarget nil (stock
 -- install) -> `or targetSpeed` keeps the stock value. The re-emitted
 -- write line keeps the probeTraffic anchor alive (PATCHES run before
 -- PROBES). targetSpeed stays SQUARED (sqrt at the tail like stock).
 {name='raceLawTarget',
  find='            plan.trafficTargetSpeed = min(targetSpeed, plan.trafficTargetSpeed)',
  repl='            local targetSpeed = (__rpRaceTarget and __rpRaceTarget(targetSpeed, v, ego, ego2PlDist_0, velProjOnSeg, n1, plan, g, aggression)) or targetSpeed\n'
   ..'            plan.trafficTargetSpeed = min(targetSpeed, plan.trafficTargetSpeed)'},
 -- B2 lane union: the OBB-overlap test gates which cars enter the
 -- traffic-law loop at all. Our law wants the in-lane car ahead even
 -- when it sits outside the narrow segment OBB (the amendment gate:
 -- same-heading dot > 0.95 AND lateral offset < w, inside the segment
 -- longitudinally). Stock path untouched when the law is off. The gate
 -- itself lives in M._inLane — B3: side plans (plan.offset set) bind on
 -- OBB only, so a car in MY lane never blocks a clear planL/planR.
 {name='raceLawLane',
  find='        if overlapsOBB_OBB(v.posMiddle, v.vx, v.vy, v.vz, segC, segVx, segVy, segVz) then',
  repl='        if overlapsOBB_OBB(v.posMiddle, v.vx, v.vy, v.vz, segC, segVx, segVy, segVz) or (__rpInLane and __rpInLane(v, ego, n1, n2, plan)) then'},
 -- B2 moving-leader emergency: stock only force-stops on a nearly-
 -- stopped leader (TTC<3 & |v_l|<5). Our last-resort guard runs right
 -- after TTC is computed — ahead of the (dial-patched) stock check —
 -- at the same frame rate: closing AND TTC under the dial AND the
 -- decel the gap actually needs exceeds emergency decel -> stop now.
 -- Anchored on the `local TTC` line (single line, CRLF-safe, and not
 -- shared with raceTTC's own anchor so a miss names this patch).
 {name='raceLawTTC',
  find='  local TTC = plan.distances / max(dv, 1e-3)',
  repl='  local TTC = plan.distances / max(dv, 1e-3)\n'
   ..'  if __rpRaceLaw and __rpRaceLaw.on and dv > 0 and TTC < (__rpRaceLaw.ttcE or 1.5) and dv * dv > 2 * (__rpRaceLaw.emergScale or 1.25) * (__rpRaceLaw.bf or g * min(aggression, ego.staticFrictionCoef)) * max(plan.distances, 1e-3) then plan.trafficTargetSpeed = 0 end'},
 -- B3 (overnight queue f7a417cb): loosen the stock L/R overtake commit
 -- margins while GE reports 'attacking'. All three reads go through the
 -- same __rpRaceLaw table — nil fields or any other state reproduce the
 -- stock constants exactly (2 / 1 / full delta_throttle), so a car under
 -- any other state keeps byte-identical commit math.
 {name='b3SpdMargin',
  find='          local speed_margin = 2',
  repl='          local speed_margin = (__rpRaceLaw and __rpRaceLaw.on and __rpRaceLaw.state == \'attacking\' and __rpRaceLaw.spMar) or 2'},
 {name='b3TimeMargin',
  find='          local time_margin = 1',
  repl='          local time_margin = (__rpRaceLaw and __rpRaceLaw.on and __rpRaceLaw.state == \'attacking\' and __rpRaceLaw.tMar) or 1'},
 -- delta_throttle is shared by the left AND right throttle_checks —
 -- scaling it here loosens both checks with one anchor (the two
 -- throttle_check lines are byte-identical and cannot anchor singly).
 {name='b3DthMargin',
  find='          local delta_throttle = linearScale(mainPlan.distances, ego.length, 3 * ego.length, ego.race_dT_min, ego.race_dT_max)',
  repl='          local delta_throttle = ((__rpRaceLaw and __rpRaceLaw.on and __rpRaceLaw.state == \'attacking\' and __rpRaceLaw.dth) or 1) * linearScale(mainPlan.distances, ego.length, 3 * ego.length, ego.race_dT_min, ego.race_dT_max)'},
}

-- WO eec49c6c probes: OPTIONAL anchors applied after the fail-closed
-- PATCHES — a missing/non-unique probe anchor logs 'aiPatch: probe
-- anchor missing' and the swap still proceeds. Probes are read-only:
-- they must never alter the patched module's decisions.
-- probeTraffic counts physics frames in which the stock race traffic
-- branch is the binding limit (its targetSpeed lowers
-- plan.trafficTargetSpeed) and logs the counters + opt.avoidCars per
-- car every 5s of wall time — evidence for how much the stock law
-- caps race cars vs our controller.
local PROBES={
 -- B2 note: the write line is now a fail-closed PATCHES anchor
 -- (raceLawTarget re-emits it, so the probe would always land there
 -- and its miss path went dead). Re-anchored on the MinProjSpeed write
 -- — same loop iteration, same bind semantics (ts < min(ts,prev) is
 -- exactly ts < prev) — so a missing/duplicated anchor still exercises
 -- the optional-miss path.
 {name='probeTraffic',
  find='            plan.trafficMinProjSpeed = min(velProjOnSeg, plan.trafficMinProjSpeed)',
  repl='            plan.trafficMinProjSpeed = min(velProjOnSeg, plan.trafficMinProjSpeed)\n'
   ..'            do\n'
    ..'              if targetSpeed < plan.trafficTargetSpeed then __rpTrBind=(__rpTrBind or 0)+1 end\n'
    ..'              __rpTrN=(__rpTrN or 0)+1\n'
    ..'              local __pt=os.clock()\n'
    ..'              __rpTrT=__rpTrT or __pt\n'
    ..'              if __pt-__rpTrT>=5 then\n'
    .."                log('I','AscensionAI','aiPatch probe veh '..tostring(obj:getId())..' avoid='..tostring(opt.avoidCars)..' frames='..tostring(__rpTrN)..' trafficBind='..tostring(__rpTrBind))\n"
    ..'                __rpTrT=__pt __rpTrN=0 __rpTrBind=0\n'
    ..'              end\n'
    ..'            end'},
}

local stock=nil      -- _G.ai captured at arm (whatever was installed then)
local patchedMod=nil -- live patched module while swapped
local bankEnabled=false
local diagnosticsEnabled=false
local combinedEnabled=false
local passthroughBudget=1
local bankScale=1
local bankSamples=setmetatable({}, {__mode='k'})

local function finite(v)
 return type(v)=='number' and v==v and math.abs(v)<math.huge
end

local maxBankSlope=math.tan(math.rad(25))
local function bankBudget(slope,mu)
 if not finite(slope) or not finite(mu) or mu<=0 then return 1 end
 if slope<=0 then return 1 end
 slope=math.min(slope,maxBankSlope)
 if mu*slope>=0.9 then return 2.2 end
 return math.min(2.2,(1+slope/mu)/(1-mu*slope))
end

-- Cache the signed cross slope along the node normal. The native planner
-- recycles plan tables, so also check their original position and path index.
local function bankSample(node)
 local pos,normal=node.pos,node.normal
 local origin=node.posOrig or pos
 if not origin or not normal then return nil end
 local hit=bankSamples[node]
 if hit and hit.idx==node.pathidx and hit.x==origin.x
  and hit.y==origin.y and hit.z==origin.z then return hit.slope end
 hit={idx=node.pathidx,x=origin.x,y=origin.y,z=origin.z}
 bankSamples[node]=hit
 if not pos or not finite(pos.x) or not finite(pos.y) or not finite(pos.z)
  or not finite(normal.x) or not finite(normal.y) then return nil end
 local len=math.sqrt(normal.x^2+normal.y^2)
 if len<1e-6 then return nil end
 local dx,dy=2*normal.x/len,2*normal.y/len
 local down=vec3(0,0,-1)
 local plus=obj:castRayStatic(vec3(pos.x+dx,pos.y+dy,pos.z+3),down,6)
 local minus=obj:castRayStatic(vec3(pos.x-dx,pos.y-dy,pos.z+3),down,6)
 if finite(plus) and finite(minus) and plus>=0 and plus<6 and minus>=0 and minus<6 then
  hit.slope=(minus-plus)/4
 end
 return hit.slope
end

function M.passthroughScale(value,active,curvature)
 if not active or not finite(value) or not finite(curvature) or math.abs(curvature)<=1e-5 then return 1 end
 return math.max(1,math.min(1.15,value))
end

local function bankFactor(plan,i,mu)
 local node=plan[i]
 local budgetScale=1
 if passthroughBudget>1 then
  local drive=package.loaded.raceprepAiDrive
  budgetScale=M.passthroughScale(passthroughBudget,drive and drive.passthroughNoPlan,node.curvature)
 end
 if not bankEnabled then return budgetScale end
 local slope=bankSample(node)
 if slope and i>1 and i<plan.planCount then
  local left,right=bankSample(plan[i-1]),bankSample(plan[i+1])
  if left and right then
   slope=math.max(math.min(left,right),math.min(math.max(left,right),slope))
  end
 end
 -- Positive native curvature means the turn center is along +normal,
 -- so the side opposite the normal is outside.
 if slope and finite(node.curvature) and math.abs(node.curvature)>1e-5 then
  slope=slope*(node.curvature>0 and -1 or 1)
 elseif slope then
  slope=0
 end
 node.rpBankTheta=slope and math.deg(math.atan(math.min(slope,maxBankSlope))) or nil
 local b=bankBudget(slope,mu)
 local scaled=1+(b-1)*bankScale
 node.rpBankBRaw=b
 node.rpBankB=scaled
 return scaled*budgetScale
end

local profileAnchor='n1.speed = min(n1.acc_max / max(abs(n1.curvature), 1e-30),'
local profileBank='n1.speed = min(n1.acc_max * rpBank(plan,i,totalAccel/g) / max(abs(n1.curvature), 1e-30),'
local BANK_PATCHES={
 {'bankProfilePlanner','\n    '..profileAnchor,'\n    '..profileBank},
 {'bankProfileRoute','\n      '..profileAnchor,'\n      '..profileBank},
 {'bankStandard','local turnSpeedSq = totalAccel * gN / curvature',
  'local turnSpeedSq = totalAccel * gN / curvature * rpBank(plan,i,totalAccel/g)'},
}

local function applyBank(src)
 src=src:gsub('\r\n','\n')
 for _,p in ipairs(BANK_PATCHES) do
  local i=src:find(p[2],1,true)
  if not i or src:find(p[2],i+#p[2],true) then return nil,p[1] end
  src=src:sub(1,i-1)..p[3]..src:sub(i+#p[2])
 end
 return 'local rpBank = ...\n'..src
end
M._applyBank=applyBank
M._bankBudget=bankBudget
function M.bankSpeed() return bankEnabled and ai==patchedMod end
function M.bankScale() return bankScale end
function M.passthroughBudget() return passthroughBudget end

-- chunk-local upvalue read (WO-06): debug.getupvalue is available in the
-- vehicle sandbox — ai.lua:169, powertrain.lua:1225, raceprepTelem.lua.
-- opt/recover/speedProfileMode have no M.* getter; a setter-wrap
-- installed at arm can only record FUTURE calls, and an opt-exposing
-- anchor only ever helps the patched module — this is the only read
-- path that reaches the already-set value on the outgoing one.
local function readUpvalue(fn,name)
 if type(fn)~='function' or type(debug)~='table' or not debug.getupvalue then return end
 for i=1,80 do
  local n,v=debug.getupvalue(fn,i)
  if n==nil then return end
  if n==name then return v end
 end
end

-- public M.* fields safe to copy verbatim onto the patched module
-- (speedMode+routeSpeed are a consistent pair; mode is deliberately
-- excluded — forcing a mode without its internals corrupts, and the
-- venue apply re-issues the operative state post-swap anyway).
local FIELDS={'speedMode','routeSpeed','extAggression','extAvoidCars',
 'cutOffDrivability','debugMode','pullOver','targetObjectID'}

-- carry live state from the outgoing module onto the patched one before
-- the swap. Without this, pcall(chunk) leaves the patched module at
-- stock DEFAULT parameters — the mission's raceAiParameters setParameters
-- (edgeDist/turnForceCoef/awarenessForceCoef/driveStyle), our aids
-- switches and any dev fcm would be silently lost, and the A/B test
-- would compare differently-tuned cars. The merge runs under the patched
-- defaults, so the six dials keep their stock values unless the source
-- table already carries them.
local function carryState(out,mod)
 if type(out)~='table' then return end
 if out.getParameters and mod.setParameters then
  local sp=out.getParameters()
  if type(sp)=='table' then
   local cp={}
   for k,v in pairs(sp) do cp[k]=v end
   mod.setParameters(cp)
  end
 end
 for _,k in ipairs(FIELDS) do
  if out[k]~=nil then mod[k]=out[k] end
 end
 -- dual-state fields: re-derive opt.* through the setters rather than
 -- copying M.* alone (opt.avoidCars/opt.driveInLaneFlag are internals).
 if out.extAvoidCars~=nil and mod.setAvoidCars then mod.setAvoidCars(out.extAvoidCars) end
 if out.driveInLaneFlag~=nil and mod.driveInLane then mod.driveInLane(out.driveInLaneFlag) end
 -- opt locals with no field mirror: read the live table off the
 -- outgoing module's setAggressionMode upvalue and replay through the
 -- patched module's own setters. aggressionMode is the headline gap
 -- ('rubberBand', stamped once by raceAiParameters pre-arm — unreadable
 -- until now); racing/fastPhysics ride along for completeness.
 -- opt.avoidCars/opt.driveInLaneFlag need no opt-level carry: the
 -- setter replays above already re-derived them from the M.* fields.
 local oopt=readUpvalue(out.setAggressionMode,'opt')
 if type(oopt)=='table' then
  if oopt.aggressionMode~=nil and mod.setAggressionMode then
   pcall(mod.setAggressionMode,oopt.aggressionMode)
  end
  if oopt.racing~=nil and mod.setRacing then pcall(mod.setRacing,oopt.racing) end
  if oopt.enableFastPhysicsforTraffic~=nil and mod.setEnableFastPhysicsforTraffic then
   pcall(mod.setEnableFastPhysicsforTraffic,oopt.enableFastPhysicsforTraffic)
  end
 end
 -- non-opt set*-only locals reachable the same way; the race path never
 -- writes them today, but a mission/mod that does now survives the swap.
 local rec=readUpvalue(out.setRecoverOnCrash,'recover')
 if type(rec)=='table' and rec.recoverOnCrash~=nil and mod.setRecoverOnCrash then
  pcall(mod.setRecoverOnCrash,rec.recoverOnCrash)
 end
 local spm=readUpvalue(out.setSpeedProfileMode,'speedProfileMode')
 if spm~=nil and mod.setSpeedProfileMode then pcall(mod.setSpeedProfileMode,spm) end
end

local function applyPatches(src)
 if type(src)~='string' then return nil,'source' end
 for _,p in ipairs(PATCHES) do
  local i1=src:find(p.find,1,true)
  local i2=i1 and src:find(p.find,i1+#p.find,true)
  if not i1 or i2 then return nil,p.name end -- missing or not unique
  src=src:sub(1,i1-1)..p.repl..src:sub(i1+#p.find)
 end
 -- optional probes: best-effort only — a miss names the anchor (2nd
 -- return) so the caller logs 'probe anchor missing'; the swap is
 -- unaffected. Applied AFTER the dial anchors like in production.
 local probeMiss=nil
 for _,p in ipairs(PROBES) do
  local i1=src:find(p.find,1,true)
  local i2=i1 and src:find(p.find,i1+#p.find,true)
  if not i1 or i2 then probeMiss=p.name
  else src=src:sub(1,i1-1)..p.repl..src:sub(i1+#p.find) end
 end
 return src,probeMiss
end
M._apply=applyPatches

-- Optional observation points in the installed native source. Exact unique
-- anchors fail closed; there is no shipped ai.lua or copied control formula.
local DIAGNOSTIC_PATCHES={
 {'frame','local function updateGFX(dtGFX)',
  'local function updateGFX(dtGFX)\n  pcall(rpDiagnosticRecord,"frame",dtGFX)'},
 {'target','  plan.targetSeg = targetSeg\nend',
  '  plan.targetSeg = targetSeg\n  pcall(rpDiagnosticRecord,"target",plan,targetLength,ego,parameters,aggression)\nend'},
 {'plan-race','  --profilerPushEvent("ai_buildPlan")\n  if not pmode then',
  '  pcall(rpDiagnosticRecord,"plan",plan,minPlanLen,"race")\n  --profilerPushEvent("ai_buildPlan")\n  if not pmode then'},
 {'plan-route','  --profilerPushEvent("ai_buildPlan")\n  while not plan[MIN_PLAN_COUNT]',
  '  pcall(rpDiagnosticRecord,"plan",plan,minPlanLen,"route")\n  --profilerPushEvent("ai_buildPlan")\n  while not plan[MIN_PLAN_COUNT]'},
 {'backward-node','    n1.speed = n1.manSpeed or\n               (M.speedMode',
  '    if i<=3 then pcall(rpDiagnosticRecord,"node",plan,i-1,n1,vx_possible_next,n1.speed,plan.stopSeg<=i-1,M.speedMode,M.routeSpeed,speedProfileMode) end\n    n1.speed = n1.manSpeed or\n               (M.speedMode'},
 {'standard-node','      n1.speed = n1.manSpeed or\n                  (M.speedMode',
  '      if i<=2 then pcall(rpDiagnosticRecord,"node",plan,i,n1,sqrt(n1SpeedSq),turnSpeedSq,plan.stopSeg<=i,M.speedMode,M.routeSpeed,nil) end\n      n1.speed = n1.manSpeed or\n                  (M.speedMode'},
 {'race-target','  plan.targetSpeed = min(plan.targetSpeed, plan.trafficTargetSpeed)\n',
  '  plan.targetSpeed = min(plan.targetSpeed, plan.trafficTargetSpeed)\n  pcall(rpDiagnosticRecord,"profile",plan,plan.originaltargetSpeed,plan.targetSpeed)\n'},
 {'route-target','  plan.targetAcc = nil\n  -- TODO: WIP',
  '  plan.targetAcc = nil\n  pcall(rpDiagnosticRecord,"profile",plan,plan.targetSpeed,plan.targetSpeed)\n  -- TODO: WIP'},
 {'controller','  return throttle, brake\nend\n\nM.updateGFX = nop',
  '  pcall(rpDiagnosticRecord,"controller",plan,targetSpeedControl,ego.speed,speedDif,accelCoef,acc_target,throttle_target,throttle,aggression,M.speedMode,M.routeSpeed,throttleAccModel,rpModelSkipped)\n  return throttle, brake\nend\n\nM.updateGFX = nop'},
 {'pedals','  local dirTarget = ego.dirVec:dot(targetVec)',
  '  pcall(rpDiagnosticRecord,"pedals",throttleTcsCoef,throttleOverCoef,throttleUnderCoef,brakeABSCoef,brakeUnderCoef,throttleCoef,brakeCoef,plan,targetPos,ego,parameters,aggression)\n  local dirTarget = ego.dirVec:dot(targetVec)'},
}
local function applyDiagnostics(src,modelEnabled)
 src=src:gsub('\r\n','\n')
 for _,p in ipairs(DIAGNOSTIC_PATCHES)do
  local at=src:find(p[2],1,true)
  if not at or src:find(p[2],at+#p[2],true)then return nil,p[1]end
  src=src:sub(1,at-1)..p[3]..src:sub(at+#p[2])
 end
 local defaults=modelEnabled and '' or 'local rpModelSkipped=0\n'
 return defaults..'local rpDiagnosticRecord=select(2,...)\n'..src
end
M._applyDiagnostics=applyDiagnostics
function M.diagnosticsEnabled()return diagnosticsEnabled and ai==patchedMod end

local modelEnabled=false
function M.modelAppliedPedalEnabled()return modelEnabled and ai==patchedMod end
local function modelPedal()
 local drive=package.loaded.raceprepAiDrive
 if drive and drive.nativeModelAppliedPedal then return drive.takeModelPedal() end
end
local function applyModel(src)
 src=src:gsub('\r\n','\n')
 local changes={
  {'local function updateGFX(dtGFX)','function M._rpSampleModel() rpPreviousPedal=rpTakePedal() end\nlocal function updateGFX(dtGFX)\n  M._rpSampleModel()'},
  {'    throttleAccModel.biasMax = ego.dirVec:dot(gravityDir) * g\n    throttleAccModel:get(lastCommand.throttle, -sensors.gy, dt)',
   '    if rpPreviousPedal~=nil then\n      throttleAccModel.biasMax = ego.dirVec:dot(gravityDir) * g\n      throttleAccModel:get(rpPreviousPedal, -sensors.gy, dt)\n    else rpModelSkipped=rpModelSkipped+1 end'}
 }
 for _,pair in ipairs(changes)do
  local at=src:find(pair[1],1,true)
  if not at or src:find(pair[1],at+#pair[1],true)then return nil end
  src=src:sub(1,at-1)..pair[2]..src:sub(at+#pair[1])
 end
 return 'local rpTakePedal=select(3,...)\nlocal rpPreviousPedal,rpModelSkipped=nil,0\n'..src
end
M._applyModel=applyModel

-- Swap this car's global ai to a patched module. Idempotent; returns a
-- short status string ('patched','already', or a named failure).
local function arm(wantBank,bankOnly,scale,budget,diagnostics,model)
 -- Venue reassertion may issue bare arm() after bankArm already installed
 -- the configured combination. An explicit arm or restore owns key changes.
 if wantBank==nil and model==nil and modelEnabled and ai==patchedMod then return 'already' end
 local wantModel=model==true
 local wantDiagnostics=diagnostics==true
 local wantBudget=M.passthroughScale(budget,true,1)
 if patchedMod and ai==patchedMod and modelEnabled==wantModel and diagnosticsEnabled==wantDiagnostics and (not wantBank or bankEnabled) and (wantBudget<=1 or passthroughBudget==wantBudget) then return 'already' end
 if patchedMod then
  if diagnosticsEnabled or wantDiagnostics or modelEnabled or wantModel then bankOnly=bankOnly and not combinedEnabled
  else bankOnly=false end
 end
 local ok,src=pcall(readFile,'lua/vehicle/ai.lua')
 if not ok or type(src)~='string' then
  log('E','AscensionAI','aiPatch: cannot read lua/vehicle/ai.lua')
  return 'read'
 end
 local out,why=src,nil
 if not bankOnly then out,why=applyPatches(src) end
 if not out then
  log('E','AscensionAI','aiPatch: anchor failed: '..tostring(why))
  return 'anchor:'..tostring(why)
 end
 if wantBank or wantBudget>1 then
  local anchor
  out,anchor=applyBank(out)
  if not out then
   log('E','AscensionAI','bankSpeed anchor failed: '..anchor)
   return 'anchor:'..anchor
  end
 end
 if wantModel then
  out=applyModel(out);if not out then return 'anchor:model-input' end
 end
 if wantDiagnostics then
  local anchor;out,anchor=applyDiagnostics(out,wantModel)
  if not out then log('E','AscensionAI','diagnostics anchor failed: '..tostring(anchor));return 'anchor:diagnostics:'..tostring(anchor)end
 end
 local chunk,err=load(out,'@ai_patched')
 if not chunk then
  log('E','AscensionAI','aiPatch: load failed: '..tostring(err))
  return 'load'
 end
 local observer
 if wantDiagnostics then observer=require('common/raceprep/racecraftDiagnostics')end
 local ok2,mod
 if wantModel then ok2,mod=pcall(chunk,bankFactor,observer and observer.record,modelPedal)
 elseif observer then ok2,mod=pcall(chunk,bankFactor,observer.record)
 else ok2,mod=pcall(chunk,bankFactor)end
 if not ok2 or type(mod)~='table' then
  log('E','AscensionAI','aiPatch: init failed: '..tostring(mod))
  return 'init'
 end
 local outgoing=_G.ai
 if not patchedMod then stock=outgoing end
 local okc,cerr=pcall(carryState,outgoing,mod)
 if not okc then
  log('W','AscensionAI','aiPatch: state carry partial (continuing): '..tostring(cerr))
 end
 _G.ai=mod
 patchedMod=mod
 bankEnabled=wantBank==true
 modelEnabled=wantModel
 diagnosticsEnabled=wantDiagnostics
 combinedEnabled=not bankOnly
 if observer then observer.enable(true)
 else local prior=package.loaded['common/raceprep/racecraftDiagnostics'];if prior then prior.enable(false)end end
 passthroughBudget=wantBudget
 bankScale=finite(scale) and math.max(0,math.min(1,scale)) or 1
 if why then log('W','AscensionAI','aiPatch: probe anchor missing: '..tostring(why)..' (swap unaffected)') end
 log('I','AscensionAI','aiPatch: swapped ai ('..#PATCHES..' anchors, dials at stock defaults)')
 return 'patched'
end
M.arm=arm

-- Restore whatever ai was installed before arm() and reset it clean.
local function restore()
 if not patchedMod then return 'not-patched' end
 if _G.ai==patchedMod then _G.ai=stock end
 -- if something else swapped ai after us, leave the current binding alone
 local mod=patchedMod
 patchedMod=nil;stock=nil
 bankEnabled=false
 diagnosticsEnabled=false
 modelEnabled=false
 combinedEnabled=false
 local observer=package.loaded['common/raceprep/racecraftDiagnostics'];if observer then observer.enable(false)end
 passthroughBudget=1
 bankScale=1
 bankSamples=setmetatable({}, {__mode='k'})
 pcall(function() if _G.ai and _G.ai.reset then _G.ai.reset() end end)
 log('I','AscensionAI','aiPatch: ai restored ('..tostring(_G.ai~=mod and 'stock' or 'overridden')..')')
 return 'restored'
end
M.restore=restore

function M.status() return patchedMod and 'patched' or 'stock' end

-- B2 (GE WO 75c1b8bf): per-frame race-law situation. GE sends the whole
-- table at controller cadence; the patched traffic branch reads the
-- global every graphics frame (GE data stays fresh between sends; the
-- car's own pos/speed/curvature are read live). nil or on=nil -> the
-- patched branch returns the stock targetSpeed untouched.
function M.setRaceLaw(t) rawset(_G,'__rpRaceLaw',t) end
function M.getRaceLaw() return _G.__rpRaceLaw end

-- B2 race following law (75c1b8bf + amd 99ad3845): brake-to-gap on the
-- bumper gap  d = v*tau + v^2/2bf - v_l^2/2bl + d0,  evaluated at the
-- updateGFX rate the stock traffic branch already runs. Returns the
-- target speed SQUARED (the caller's min() + tail sqrt() keep stock
-- shape). ts = the stock formula's value — returned verbatim when the
-- law is off, so neutral terms reproduce stock exactly.
--   defSt (defending / side-by-side): only an in-lane car earns a brake
--   target — the amendment gate dot>0.95 AND lateral offset < w.
--   math.huge = "no constraint from this car" (min() stays a no-op).
function M._raceTarget(ts, v, ego, gap0, velProj, n1, plan, g, agg)
 local rl=_G.__rpRaceLaw
 if not (rl and rl.on) then return ts end
 if rl.state=='defending' or rl.state=='side-by-side' then
  local inLane=v.dirVec and ego.rightVec
   and v.dirVec:dot(ego.dirVec)>(rl.dot or 0.95)
   and math.abs((v.posMiddle-ego.pos):dot(ego.rightVec))<(rl.w or 3.5)
  if not inLane then return math.huge end
 end
 local tau=(rl.tau or 0.45)*(rl.thMul or 1)
 local bf=rl.bf or g*math.min(agg,ego.staticFrictionCoef)
 local bl=(v.id==rl.lead and rl.bl) or rl.blf or bf
 local d0=(rl.d0 or 2.0)*(rl.d0Mul or 1)
 local latmax=rl.latmax or g*math.min(agg,ego.staticFrictionCoef)
 local lat=(ego.speedSq or ego.speed*ego.speed)*math.abs(n1.curvature or 0)
 bf=bf*math.sqrt(math.max(0,1-(lat/latmax)*(lat/latmax)))
 local gap=gap0-(rl.he or 0.5*ego.length)-(rl.hl or 0.5*(v.length or 4.5))
 local close=ego.speed-math.max(0,velProj)
 if close>0 and gap>0 and gap/close<(rl.ttcE or 1.5) then
  bf=bf*(rl.emergScale or 1.25)
 end
 local c=gap-d0+math.max(0,velProj)*velProj/(2*math.max(bl,1e-3))
 local vt=-bf*tau+math.sqrt(math.max(0,bf*bf*tau*tau+2*bf*c))
 return math.max(0,vt)*math.max(0,vt)
end
rawset(_G,'__rpRaceTarget',function(...) return M._raceTarget(...) end)

-- B3 (f7a417cb): the in-lane qualification behind the lane-union patch,
-- kept in our module so it is directly testable. Returns true only when
-- the law is on AND the car is same-heading, laterally within w, and
-- longitudinally inside the plan segment. plan.offset marks an
-- alternative L/R plan — the union never applies there: a car sitting
-- in MY lane must not cap a clear side plan's trafficTargetSpeed (OBB
-- overlap still binds a car actually inside that lane).
function M._inLane(v, ego, n1, n2, plan)
 local rl=_G.__rpRaceLaw
 if not (rl and rl.on) then return false end
 if plan and plan.offset then return false end
 return v.dirVec and ego.rightVec
  and v.dirVec:dot(ego.dirVec) > (rl.dot or 0.95)
  and math.abs((v.posMiddle-ego.pos):dot(ego.rightVec)) < (rl.w or 3.5)
  and v.posMiddle:xnormOnLine(n1.pos, n2.pos) >= 0
  and v.posMiddle:xnormOnLine(n1.pos, n2.pos) <= 1
end
rawset(_G,'__rpInLane',function(...) return M._inLane(...) end)

-- dev readback (WO-06): swap state, applied anchor names, the five live
-- dial values, opt.* state and the parameter diff vs the captured stock
-- module. racing._weekend.aiPatchStatus queues this into
-- _G.rpAiPatch<id> (same reportTag convention as the venue apply) for A's
-- live probes — read-only, never mutates the module.
local DIALS={'race_time_gap','race_catchAgg','race_brakeAgg','raceTTC','overtakeWidthMult','raceLatOff'}
-- the dump crosses the VM boundary via serialize() — strip anything
-- serialize can't write (functions, userdata, threads; depth-capped).
local function clean(v,d)
 local t=type(v)
 if t=='number' or t=='string' or t=='boolean' then return v end
 if t=='table' and (d or 0)<4 then
  local r={} for k,x in pairs(v) do r[k]=clean(x,(d or 0)+1) end
  return r
 end
 return tostring(v)
end
local function statusDump()
 local live=_G.ai
 local out={swapped=patchedMod~=nil and live==patchedMod,anchors={},
  raceLaw=clean(_G.__rpRaceLaw)}
 for _,p in ipairs(PATCHES) do out.anchors[#out.anchors+1]=p.name end
 local mod=out.swapped and patchedMod or live
 if type(mod)~='table' then return out end
 local lp=mod.getParameters and mod.getParameters()
 if type(lp)=='table' then
  out.dials={}
  for _,k in ipairs(DIALS) do out.dials[k]=lp[k] end
 end
 local oopt=readUpvalue(mod.setAggressionMode,'opt')
 if type(oopt)=='table' then
  out.opt={aggressionMode=oopt.aggressionMode,racing=oopt.racing,
   avoidCars=oopt.avoidCars,driveInLaneFlag=oopt.driveInLaneFlag,
   enableFastPhysicsforTraffic=oopt.enableFastPhysicsforTraffic}
  out.aggressionMode=oopt.aggressionMode
 end
 if out.swapped and type(stock)=='table' and stock.getParameters and type(lp)=='table' then
  local sp=stock.getParameters()
  if type(sp)=='table' then
   local d={}
   for k,v in pairs(lp) do if sp[k]~=v then d[k]={stock=sp[k],live=v} end end
   for k,v in pairs(sp) do if lp[k]==nil then d[k]={stock=v} end end
   out.paramDiff=d
  end
 end
 return clean(out)
end
M.statusDump=statusDump

-- WO-54 anchor survival check: dry-run the anchors against the installed
-- ai.lua WITHOUT swapping — per-anchor match counts in patch order on the
-- progressively-substituted source (same visibility applyPatches has).
-- A runs this against a new game build before trusting aiPatch. Read-only.
local function probeAnchors()
 local ok,src=pcall(readFile,'lua/vehicle/ai.lua')
 if not ok or type(src)~='string' then return {ok=false,read=false} end
 local counts,all={},true
 for _,p in ipairs(PATCHES) do
  local i1=src:find(p.find,1,true)
  local i2=i1 and src:find(p.find,i1+#p.find,true)
  local n=(i1 and 1 or 0)+(i2 and 1 or 0)
  counts[p.name]=n
  if n~=1 then all=false
  else src=src:sub(1,i1-1)..p.repl..src:sub(i1+#p.find) end
 end
 -- optional probes: counted for visibility but never gate ok — a
 -- missing probe anchor still leaves a viable swap (WO eec49c6c).
 local probes={}
 for _,p in ipairs(PROBES) do
  local i1=src:find(p.find,1,true)
  local i2=i1 and src:find(p.find,i1+#p.find,true)
  probes[p.name]=(i1 and 1 or 0)+(i2 and 1 or 0)
 end
 return {ok=all,read=true,anchors=counts,probes=probes,swapped=patchedMod~=nil}
end
M.probeAnchors=probeAnchors

return M
