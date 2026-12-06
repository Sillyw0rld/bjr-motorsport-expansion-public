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
}

local stock=nil      -- _G.ai captured at arm (whatever was installed then)
local patchedMod=nil -- live patched module while swapped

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
 return src
end
M._apply=applyPatches

-- Swap this car's global ai to a patched module. Idempotent; returns a
-- short status string ('patched','already', or a named failure).
local function arm()
 if patchedMod then return 'already' end
 local ok,src=pcall(readFile,'lua/vehicle/ai.lua')
 if not ok or type(src)~='string' then
  log('E','AscensionAI','aiPatch: cannot read lua/vehicle/ai.lua')
  return 'read'
 end
 local out,why=applyPatches(src)
 if not out then
  log('E','AscensionAI','aiPatch: anchor failed: '..tostring(why))
  return 'anchor:'..tostring(why)
 end
 local chunk,err=load(out,'@ai_patched')
 if not chunk then
  log('E','AscensionAI','aiPatch: load failed: '..tostring(err))
  return 'load'
 end
 local ok2,mod=pcall(chunk)
 if not ok2 or type(mod)~='table' then
  log('E','AscensionAI','aiPatch: init failed: '..tostring(mod))
  return 'init'
 end
 stock=_G.ai
 local okc,cerr=pcall(carryState,stock,mod)
 if not okc then
  log('W','AscensionAI','aiPatch: state carry partial (continuing): '..tostring(cerr))
 end
 _G.ai=mod
 patchedMod=mod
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
 pcall(function() if _G.ai and _G.ai.reset then _G.ai.reset() end end)
 log('I','AscensionAI','aiPatch: ai restored ('..tostring(_G.ai~=mod and 'stock' or 'overridden')..')')
 return 'restored'
end
M.restore=restore

function M.status() return patchedMod and 'patched' or 'stock' end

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
 local out={swapped=patchedMod~=nil and live==patchedMod,anchors={}}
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
 return {ok=all,read=true,anchors=counts,swapped=patchedMod~=nil}
end
M.probeAnchors=probeAnchors

return M
