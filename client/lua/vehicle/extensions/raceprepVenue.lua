-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Venue tuning apply (vehicle side). One queued call per AI car that:
--   1. resolves every target node against THIS vehicle's road graph
--      (mapmgr.mapData — names can differ from the GE map's),
--   2. splices optional named-section extra targets, verifying reachability
--      of every consecutive target pair (a broken pair means a silently
--      wrong route — never re-path on failure),
--   3. resolves wpSpeeds anchors (positions or node names) onto the
--      resolved route plus slope-aware corner speeds, and
--   4. re-paths ATOMICALLY inside this single vehicle command:
--      ai.setRacing(false) -> ai.driveUsingPath{...} -> ai.setRacing(true)
--      (driveUsingPath on a racing car nil-indexes stock raceplanAhead —
--      the flag must drop before the path command lands).
-- Reports through the GE rpVenue<vehId> mailbox.

local M={}
local G=9.81

local function report(tag,out)
 pcall(function()
  obj:queueGameEngineLua('rawset(_G,'..string.format('%q',tag)..','..serialize(out)..')')
 end)
end

-- node name -> canonical vehicle-graph name (alias then exact then nil)
local function canon(name,md)
 local a=mapmgr.nodeAliases and mapmgr.nodeAliases[name]
 if a and md.graph[a] then return a end
 if md.graph[name] then return name end
 return nil
end

-- nearest node in positions to p within snapM; last-resort remap for names
-- the post-processing renamed away entirely.
local function nearest(p,positions,snapM)
 local best,bd=nil,snapM or 30
 for k,v in pairs(positions or {}) do
  local d=v:distance(p)
  if d<bd then bd,best=d,k end
 end
 return best
end

-- resolved route node sequence through the targets (shortest path per
-- consecutive pair — same primitive stock uses between wpTargetList
-- entries), de-duplicated at the joints. broken[] collects unreachable pairs.
local function resolveRoute(targets,md)
 local route,broken={}, {}
 for i=1,#targets-1 do
  local a,b=targets[i],targets[i+1]
  local seg=md:getPath(a,b)
  if not seg or #seg==0 then
   broken[#broken+1]={i,a,b}
  else
   -- j=2 drops only the shared joint node; a name-based `seen` set would
   -- also drop every LATER repeat, deleting the second traversal on
   -- dual-traversed routes (002's shared corridor) and truncating the
   -- slope/vP coverage to the first traversal.
   for j=(i==1 and 1 or 2),#seg do
    route[#route+1]=seg[j]
   end
  end
 end
 return route,broken
end

-- A miss on BeamNG's extensions table calls load(). A capability check
-- must not try to load KTS on stock-only cars. Recheck after each reset.
local function loadedExtension(name)
 if not extensions then return end
 local ext=rawget(extensions,name)
 if ext then return ext end
 local loaded=rawget(extensions,'isExtensionLoaded')
 if loaded and loaded(name) then return extensions[name] end
end

-- rubber-aware grip (GE samples rubberLine levelAt along the route and
-- ships it as spec.rubber={x,y,z,gain,...}): the planner's mu gets
-- mu*gain where the node is on the rubbered line, nothing extra off it.
local function rubberCapable()
 -- "one grip source" handshake: the planner may only spend grip the car
 -- physically receives. Mirrors the wheel report's `patched` predicate —
 -- a real write path exists iff KTS exposes setRubberGrip (patched API)
 -- or our raceprepKTS guarded hook bound on this vehicle. With neither,
 -- the tyres never see the rubber factor and spec.rubber stays neutral.
 local kts=loadedExtension('luukstyrethermalsandwear')
 if kts and kts.setRubberGrip then return true end
 local rk=loadedExtension('raceprepKTS')
 return rk and rk.status and rk.status.grip~=nil or false
end
-- credit requires APPLICATION, not just capability: a write must have
-- actually landed (n>0) in this VM. Written grip persists until the
-- next write, so recency is not required — a reset write stamps n=0
-- and drops credit, a car that never received a write spends nothing.
local function rubberLive()
 if not rubberCapable() then return false end
 local rw=rawget(_G,'rpRubberWrote')
 if not rw then local rk=loadedExtension('raceprepKTS');rw=rk and rk.status and rk.status.rubberWrote end
 return rw and rw.n and rw.n>0 or false
end
local function rubberGainAt(px,py,rb)
 if not rb then return 1 end
 local best,bd=1,35*35
 for i=1,#rb,4 do
  local dx,dy=px-rb[i],py-rb[i+1]
  local d=dx*dx+dy*dy
  if d<bd then bd,best=d,rb[i+3] or 1 end
 end
 return best
end

-- Stage-2b: live tyre temperature/wear -> conservative envelope
-- adjustment. Supported surface: KTS's public snapshot API
-- (extensions.luukstyrethermalsandwear.forzaRewindCaptureState ->
-- tyreData[wheelID] = {surface_temp|temp={outer,mid,inner} C,
-- condition=0..1 (1 fresh)}), the same read-only surface raceprepTelem
-- and raceprepKTS already use; no KTS source is copied here.
-- Units/lifecycle: surface-average C and remaining-condition fraction,
-- one deep-clone capture per slopeCaps call (per-apply, seconds apart —
-- temps move slowly). A missing/failed capture reuses the last good
-- read while it is fresh (spec.tyreStaleS, default 30 s); older or
-- never-seen data is NO CLAIM, factor 1.
-- tyreK is bounded to <=1: live state may only DEGRADE the measured
-- per-car terms (muLat floor, brkDecel envelope, env.acc curve), never
-- raise them — a misread can only plan slower. Class ceilings
-- (slopeMu/slopeBrakeG) and the fleet floor (slopeAccelG) keep their
-- documented values: they are the "no per-car knowledge" bounds and
-- scaling them would claim a relation we never measured. The rubber
-- channel stays a separate factor on the same mu product — track
-- rubbering and carcass state are distinct physical terms, not a
-- double count. Fixed per-class assistance is untouched.
-- Generic documented curve — deliberately no per-compound model:
--   tempK: full credit in 50..130 C (broad no-claim band; compound
--          optima differ and we invent none), linear to a 0.85 floor
--          at 20 C below and at 180 C above.
--   wearK: 0.8 + 0.2*condition (~20% max carcass loss), worst wheel.
--   tyreK = max(0.75, tempK*wearK): below that the combined claim is
--   unknowable, not modelled.
local tyreCache
function M._tyreRead(st)
 if type(st)~='table' or type(st.tyreData)~='table' then return nil end
 local tMin,cMin,n=math.huge,math.huge,0
 for _,td in pairs(st.tyreData) do
  if type(td)~='table' then return nil end
  local s=td.surface_temp or td.temp
  if type(s)=='table' and tonumber(s[1]) and tonumber(s[2]) and tonumber(s[3]) then
   local t=(s[1]+s[2]+s[3])/3
   if t==t and t<tMin then tMin=t end
  end
  local c=tonumber(td.condition)
  if c and c==c and c<cMin then cMin=c end
  n=n+1
 end
 if n==0 or (tMin==math.huge and cMin==math.huge) then return nil end
 local tk,wk=1,1
 if tMin~=math.huge then
  if tMin<50 then tk=math.max(0.85,0.85+0.15*(tMin-20)/30)
  elseif tMin>130 then tk=math.max(0.85,1-0.15*(tMin-130)/50) end
 end
 if cMin~=math.huge then wk=0.8+0.2*math.max(0,math.min(1,cMin)) end
 local k=math.min(1,math.max(0.75,tk*wk))
 return k,tMin~=math.huge and tMin or nil,cMin~=math.huge and cMin or nil,n
end
-- Pure step for tests: parse the snapshot and refresh/expire the cache.
-- Missing/invalid snap -> reuse last good while fresh, else no-claim.
function M._tyreStep(spec,snap,now)
 if spec and spec.tyreKTS==false then tyreCache=nil;return 1,{src='off',k=1} end
 local k,t,c,n=M._tyreRead(snap)
 local stale=spec and tonumber(spec.tyreStaleS) or 30
 if k then
  tyreCache={k=k,tempC=t,cond=c,n=n,at=now or 0}
  return k,{src='kts',k=k,tempC=t,cond=c,n=n}
 end
 if tyreCache and now and now-tyreCache.at<stale then
  return tyreCache.k,{src='cache',k=tyreCache.k,tempC=tyreCache.tempC,
   cond=tyreCache.cond,n=tyreCache.n,age=now-tyreCache.at}
 end
 tyreCache=nil
 return 1,{src='none',k=1}
end
function M._tyreReset() tyreCache=nil end -- test hook
function M._resolveRoute(t,md) return resolveRoute(t,md) end -- test hook
local function tyreSnap()
 local e=loadedExtension('luukstyrethermalsandwear')
 if not(e and type(e.forzaRewindCaptureState)=='function') then return nil end
 local ok,st=pcall(e.forzaRewindCaptureState)
 return ok and st or nil
end

-- slope-aware corner speeds for the resolved route (adverse-only, material
-- deltas only — flat/banked nodes keep the stock solver target).
-- Two passes: scan candidates first, then emit only those that BIND.
-- wpSpeeds entries are manSpeed OVERRIDES in stock's planner
-- (n1.speed = manSpeed or propagated), not clamps: a value above the
-- braking-propagated bound strips every tighter downstream corner from
-- the backward pass — observed live as a 115 m/s override on the open
-- DR551_105 approach ~100 m before a ~20 m/s apex (slopeRaw), with the
-- cars arriving at 42-58 m/s and beaching 40 m off the road.
local function slopeCaps(route,md,spec,base)
 local cand,flat,ds={},{},{}
 -- per-node data the forward pass needs: tightest fitted radius (kR),
 -- longitudinal grade fraction along travel (gLon), rubber-adjusted mu.
 local kR,gLon,muNAt={},{},{}
 local gSum,gN=0,0
 -- Live tyre state: tyreK (<=1) degrades only the measured per-car
 -- terms; class ceilings and floors keep their documented values.
 local tK,tyreInfo=M._tyreStep(spec,tyreSnap(),os.clock())
 -- Stage-2b per-car floor guard: the class/venue mu is the ceiling; a car
 -- whose measured envelope sits lower plans on its own capability.
 local mu=math.min(spec.slopeMu or 1.3,
  ((spec.env and tonumber(spec.env.muLat)) or math.huge)*tK)
 local minTheta=spec.slopeMinTheta or 0.02
 local minImprove=spec.slopeMinImprove or 0.02
 local pos=md.positions
 local rb=rubberLive() and spec.rubber or nil
 local function circumR(a,b,c)
  if not(a and b and c) then return nil end
  local ux,uy=b.x-a.x,b.y-a.y
  local vx,vy=c.x-b.x,c.y-b.y
  local e1=math.sqrt(ux*ux+uy*uy);local e2=math.sqrt(vx*vx+vy*vy)
  local lc=math.sqrt((c.x-a.x)^2+(c.y-a.y)^2)
  local cross=ux*vy-uy*vx
  if e1<=1e-6 or e2<=1e-6 or lc<=1e-6 or math.abs(cross)<=1e-9 then return nil end
  return e1*e2*lc/(2*math.abs(cross))
 end
 for i=2,#route-1 do
  local p0,p1,p2=pos[route[i-1]],pos[route[i]],pos[route[i+1]]
  if p0 and p1 and p2 then
   local ux,uy=p1.x-p0.x,p1.y-p0.y
   local vx,vy=p2.x-p1.x,p2.y-p1.y
   local e1=math.sqrt(ux*ux+uy*uy)
   local e2=math.sqrt(vx*vx+vy*vy)
   if e1>1e-6 and e2>1e-6 then
    local dx,dy=(p2.x-p0.x),(p2.y-p0.y)
    local dl=math.sqrt(dx*dx+dy*dy)
    if dl>1e-6 then
     dx,dy=dx/dl,dy/dl
     local n=mapmgr.surfaceNormalBelow(p1,(md.radius or {})[route[i]])
     local sLat=(n.x*-dy+n.y*dx)/math.max(0.2,n.z)
     -- longitudinal tilt along travel: >0 = the normal tips forward, i.e.
     -- downhill (gravity assists); <0 = uphill. Same max(0.2,n.z) guard
     -- as sLat so a degenerate sample cannot blow the term up.
     gLon[i]=(n.x*dx+n.y*dy)/math.max(0.2,n.z)
     local cross=ux*vy-uy*vx
     local lc=math.sqrt((p2.x-p0.x)^2+(p2.y-p0.y)^2)
     -- radius-aware: cap for the tightest sub-arc the car traverses
     -- anywhere in the ±2 node window, not just the smoothed center
     -- triple. Sparse route nodes (~20 m) smear a 13 m kink to ~26 m;
     -- the neighbor arcs (i-2..i, i..i+2) catch the sharp sub-turn so
     -- the cap lands at approach speed, not apex speed.
     local R=circumR(p0,p1,p2)
     local Rl=circumR(pos[route[i-2]],p0,p1)
     local Rr=circumR(p1,p2,pos[route[i+2]])
     if Rl and (not R or Rl<R) then R=Rl end
     if Rr and (not R or Rr<R) then R=Rr end
     if R and lc>1e-6 then
      -- theta<0 = adverse camber: sLat is the normal's component left of
      -- the chord; for a right-hander (cross<0) adverse camber reads
      -- sLat<0, so the sign must FLIP the raw sLat — multiplying by
      -- sign(cross) made off-camber right-handers positive and skipped
      -- them all (slopeCaps=0 on every node of every plan). Center ~straight
      -- (cross≈0): neutral camber — the cap comes from the neighbor arc.
      local theta=math.abs(cross)>1e-9 and -sLat*(cross>0 and 1 or -1) or 0
      local g=rb and rubberGainAt(p1.x,p1.y,rb) or 1
      gSum,gN=gSum+g,gN+1
      local muN=mu*g
      kR[i],muNAt[i]=R,muN
      local aFlat=muN*G
      local vFlat=math.sqrt(aFlat*R)
      flat[i]=vFlat
      local aSlope=muN*G*math.cos(theta)+G*math.sin(theta)
      local vSlope=math.sqrt(math.max(0.5,aSlope)*R)
      -- emit only where the flat estimate already says "corner": wpSpeeds is
      -- an OVERRIDE in stock's planner (n1.speed = manSpeed or ...), so a
      -- slope value above the solver's own choice would strip the limit and
      -- break the backward braking chain into real downstream caps.
      if theta<-minTheta and vSlope<vFlat*(1-minImprove)
         and vFlat<=(spec.slopeMaxFlat or 130) then
       cand[i]=vSlope
      elseif vFlat<=(spec.geomMaxFlat or 25) then
       -- flat/banked but tight (kinks, hairpins): stock's own fit under-rates
       -- these on this map (DR540 13 m kink was entered at 30-40 m/s ->
       -- queue pileup). Cap to the pure lateral limit with a working
       -- margin: vFlat is the 100%-grip ceiling — at C it asked ~1.34 g of
       -- a ~1.3 g car (E: ~0.87 g of ~0.85) so cars arrived at the edge and
       -- drifted onto the outer verge (same shape as DR551_13). geomMargin
       -- buys the understeer envelope room; min(vSlope,...) keeps a slight
       -- adverse below minTheta honest without claiming banking benefit.
       local gm=spec.geomMargin or 0.85
       cand[i]=math.min(vSlope,vFlat*gm)
      end
     end
    end
   end
  end
 end
 -- Braking-propagated bound, resolved in backward passes: at node i the
 -- bound b from downstream constraints is already known, so a candidate
 -- earns its override iff cand < b (it actually binds). The emitted value
 -- is min(cand, vP[i]): the forward pass above guarantees it never exceeds
 -- the speed the car can physically reach by that node. The effective
 -- speed propagated upstream is min(flat fit, emitted-or-bound, authored
 -- cap): a suppressed candidate contributes the BOUND, not its inflated
 -- value, so a chain of oversized candidates cannot shield each other
 -- (each still faces the bound the real apex imposes). Decel a is a
 -- deliberately weak guaranteed floor — tight bounds only ever suppress
 -- overrides stock's own braking would have covered anyway.
 -- Convergence: an OPEN route resolves in exactly one pass (no feedback).
 -- A CLOSED route feeds node-1's bound back into the tail; iterate until
 -- a pass changes no emission — that pass IS the fixpoint certificate
 -- (bound and emission set are then self-consistent). Every pass only
 -- shrinks bounds and the emitted set, so each iterating pass removes
 -- >=1 of <=N-2 candidates: the loop provably stabilises in <=N-1
 -- passes; the N+1 cap is an unreachable runaway guard, not an
 -- approximation cutoff.
 -- Per-car floor: the guaranteed decel may not exceed ~70% of this car's
 -- measured envelope braking (a weak car propagates its braking earlier,
 -- never claims stopping power it does not have; capable cars keep the
 -- 0.55 g floor unchanged).
 local a=math.min(spec.slopeBrakeG or 0.55,
  (spec.env and spec.env.brkDecel and spec.env.brkDecel*0.7*tK/G) or math.huge)*G
 local N=#route
 for i=1,N do
  local p,q=pos[route[i]],pos[route[i+1]]
  ds[i]=(p and q) and p:distance(q) or 0
 end
 local closed=route[1]==route[N]
 -- Forward acceleration-feasibility pass (Stage 2c): compute the reachable
 -- profile vP BEFORE emissions are decided, over
 --   lim[i] = min(flat fit, slope candidate, authored cap)
 -- — the physical+authored ceiling, never the emitted overrides (vP must
 -- not depend on the values it clamps):
 --   vP[i] = min(lim[i], sqrt(vP[i-1]^2 + 2*fa*ds[i-1]))
 --   fa    = min(accAt(vP[i-1]), friction-circle residual) + gLon*G
 -- The residual is the longitudinal grip left once v^2/R cornering demand
 -- is spent (friction circle); gLon adds gravity (downhill >0 helps,
 -- uphill <0 hurts — crest/dip normal-load is still Stage-2a work, not
 -- modelled). accAt is the per-car envelope curve env.acc at a 0.7
 -- capability margin (same guaranteed-capability convention as the
 -- braking floor — never claims more accel than measured). accTop is the
 -- envelope's interpolated zero-accel speed: a single Euler step
 -- sqrt(v^2+2*a*ds) evaluated at the pre-step speed can vault the
 -- top-speed cliff, so the profile is capped at it outright. A curve
 -- that never fades is trusted only to its last sampled speed.
 -- Missing envelope: slopeAccelG (default 0.04 g) — the fleet-evidence
 -- floor. The weakest measured sustained acceleration in the 55-car
 -- rating-golden fleet is ~0.586 m/s^2 (hawk_viviv_si, min over
 -- 10 m/s..0.8*top; 51 of 55 cars sit below 0.25 g), so the earlier
 -- 0.25 g floor overstated reachability for most of the fleet. 0.04 g
 -- is 0.7 x that fleet minimum, same guaranteed-capability margin as
 -- the envelope path, rounded down. tests/test_raceprep_slopeaccel_
 -- floor.lua recomputes the fleet floor and fails if the default stops
 -- being bounded by it — the floor serves only collection-failed cars;
 -- everything else reads its real env.acc.
 local acc=spec.env and type(spec.env.acc)=='table' and spec.env.acc
 local accAt,accTop
 if acc and #acc>1 and type(acc[1])=='table' and acc[1][2] then
  accTop=acc[#acc][1]
  for k=1,#acc-1 do
   local p,q=acc[k],acc[k+1]
   if p[2]>0 and q[2]<=0 then
    accTop=p[1]+(q[1]-p[1])*p[2]/(p[2]-q[2]);break
   end
  end
  accAt=function(v)
   if v<=acc[1][1] then return acc[1][2]*0.7 end
   for k=1,#acc-1 do
    local p,q=acc[k],acc[k+1]
    if p[1]<=v and v<=q[1] then
     return (p[2]+(q[2]-p[2])*(v-p[1])/(q[1]-p[1]))*0.7
    end
   end
   return 0
  end
  -- tyre state degrades the whole measured curve: its low-speed part is
  -- traction-bound (grip-limited, correct to scale) and understating
  -- the engine-bound part is the safe direction. The fallback floor is
  -- deliberately NOT scaled — it is the no-knowledge bound.
  local accRaw=accAt
  accAt=function(v) return accRaw(v)*tK end
 else
  local floorA=(spec.slopeAccelG or 0.04)*G
  accAt=function() return floorA end
 end
 local lim={}
 for i=1,N do
  lim[i]=math.min(flat[i] or math.huge,cand[i] or math.huge,
   base and base[route[i]] or math.huge)
 end
 local vP={}
 -- Seed: the first node's own ceiling (an authored cap there keeps it
 -- honest); an unconstrained start is a standing start — a rolling
 -- resume only under-clamps early overrides, never raises them.
 local reach=lim[1]
 if reach==math.huge then reach=0 end
 vP[1]=reach
 local fpass=closed and (N+1) or 1
 for _=1,fpass do
  local changed=false
  local vp=reach
  for i=2,N do
   local fa=accAt(vp)
   if kR[i-1] then
    local aLat=vp*vp/kR[i-1]
    local gripMax=(muNAt[i-1] or mu)*G
    fa=math.min(fa,math.sqrt(math.max(0,gripMax*gripMax-aLat*aLat)))
   end
   fa=fa+(gLon[i-1] or 0)*G
   local nv=vp
   if ds[i-1] and ds[i-1]>0 then
    -- fa<0 (steep uphill / grip edge) is physical: the reachable speed
    -- shrinks through the segment, not just fails to grow.
    nv=math.sqrt(math.max(0.25,vp*vp+2*fa*ds[i-1]))
   end
   if accTop and nv>accTop then nv=accTop end
   if lim[i]<nv then nv=lim[i] end
   if vP[i]~=nv then changed=true end
   vP[i]=nv
   vp=nv
  end
  -- closed route: the entry speed is whatever the lap's tail reaches —
  -- iterate to the same self-consistent fixpoint the backward pass uses.
  if closed then reach=vP[N] or reach end
  if not changed then break end
 end
 -- report the converged seam feed (open routes keep the initial seed).
 vP[1]=reach
 local emit,sup={},{}
 local need=math.min(flat[N] or math.huge,cand[N] or math.huge,
  base and base[route[N]] or math.huge)
 local maxPass=closed and (N+1) or 1
 for _=1,maxPass do
  local changed=false
  for i=N-1,1,-1 do
   local b=math.sqrt(need*need+2*a*ds[i])
   local c=math.min(flat[i] or math.huge,
    base and base[route[i]] or math.huge)
   local v=cand[i]
   -- Emit only a real cornering limit: the candidate must bind against
   -- the braking bound (v<b). vP never emits and never clamps an emitted
   -- value — a candidate above the reachable profile simply never binds,
   -- while dropping it would strip protection exactly where the pessimistic
   -- profile underestimates the car (the 0.04 g collecting floor wrote
   -- ~6 m/s overrides through sectors driven at ~15-20, and gating on vP
   -- dropped real caps at the DR540 kink — Agent A gap evidence). A
   -- suppressed candidate still bounds upstream braking via need; it gets
   -- no override.
   local e=(v and v<b) and v or nil
   if e~=emit[i] then changed=true end
   if v and not e then
    -- report the tightest suppressed candidate per name: on a repeated
    -- node both traversals can suppress with different values, and the
    -- bound keeps tightening across fixpoint passes — first-pass inf
    -- must not survive into the report.
    local n=route[i]
    if not sup[n] or v<sup[n].v or b<sup[n].b then sup[n]={v=v,b=b} end
   end
   emit[i]=e
   need=math.min(c,e or math.huge,b)
  end
  if not changed then break end
 end
 -- emit[] is per-occurrence; wpSpeeds is keyed by node NAME, so a node
 -- repeated on a dual-traversed lap gets ONE value that binds at every
 -- traversal — it must be the tightest (a looser one would plan the
 -- slower traversal's corner too fast). pairs() picked an arbitrary
 -- occurrence (non-deterministic run to run); iterate the route in
 -- index order and keep the min.
 local out={}
 for i=1,#route do
  local v=emit[i]
  if v then
   local n=route[i]
   if not out[n] or v<out[n] then out[n]=v end
  end
 end
 return out,gN>0 and gSum/gN or 1,gN,sup,vP,tyreInfo,emit,cand
end

-- cap anchor {pos={x,y,z}, speed, radiusM} -> route nodes within radiusM of
-- the anchor (radial semantics) OR nearest single node when radiusM absent.
local function anchorNodes(anchor,route,md)
 local p=vec3(anchor.pos[1],anchor.pos[2],anchor.pos[3] or 0)
 local pos=md.positions
 local out={}
 if anchor.radiusM then
  for _,n in ipairs(route) do
   local np=pos[n]
   if np and np:distance(p)<=anchor.radiusM then out[#out+1]=n end
  end
 else
  local best,bd=nil,1e18
  for _,n in ipairs(route) do
   local np=pos[n]
   if np then local d=np:distance(p) if d<bd then bd,best=d,n end end
  end
  if best then out={best} end
 end
 return out
end

-- vP reachability count (report only): a speed above the reachable
-- profile at a node can never bind (the car cannot get there), but it is
-- still a real authored/corner limit — kept, never dropped. speeds is
-- keyed by node NAME but binds at EVERY occurrence of a repeated node,
-- so a speed counts as unreachable only when it exceeds vP everywhere
-- the node appears; a value reachable on one traversal binds there (the
-- other traversals simply never attain it). Per-name vPmax makes the
-- count independent of iteration order.
local function vPGate(speeds,route,vP)
 if not vP then return 0 end
 local vPmax={}
 for i,n in ipairs(route) do
  if vP[i] and (not vPmax[n] or vP[i]>vPmax[n]) then vPmax[n]=vP[i] end
 end
 local unbound=0
 for n,sp in pairs(speeds) do
  local mx=vPmax[n]
  if mx and sp>mx then unbound=unbound+1 end
 end
 return unbound
end

function M.apply(spec)
 local out={ok=false}
 local ok,err=pcall(function()
  if not(mapmgr and mapmgr.mapData) then error('no vehicle mapData') end
  local md=mapmgr.mapData
  if type(spec)~='table' or type(spec.targets)~='table' or #spec.targets<2 then
   error('bad spec')
  end
  -- 1) canonical target names (alias first, exact second; a position hint
  --    can remap a name the graph post-processing renamed away)
  local remaps,targets={}, {}
  for i,t in ipairs(spec.targets) do
   local c=canon(t,md)
   if not c and type(spec.targetPos)=='table' and spec.targetPos[i] then
    local hp=spec.targetPos[i]
    c=nearest(vec3(hp[1],hp[2],hp[3] or 0),md.positions,30)
    if c then remaps[#remaps+1]={t,c} end
   end
   if not c then error('unknown target '..tostring(t)) end
   targets[i]=c
  end
  out.remaps=remaps
  -- 2) named-section extra targets: splice after the given target index,
  --    verifying reachability into and out of the spliced run.
  local dropped={}
  for _,s in ipairs(spec.extraTargets or {}) do
   local at=math.max(1,math.min(#targets-1,tonumber(s.after or 1) or 1))
   local nodes={}
   for _,n in ipairs(s.nodes or {}) do
    local c=canon(n,md)
    if c then nodes[#nodes+1]=c else dropped[#dropped+1]=n end
   end
   if #nodes>0 then
    local okIn=#md:getPath(targets[at],nodes[1])>0
    local okOut=#md:getPath(nodes[#nodes],targets[at+1])>0
    if okIn and okOut then
     local tail={}
     for i=at+1,#targets do tail[#tail+1]=targets[i] end
     for i=#targets,at+1,-1 do targets[i]=nil end
     for _,n in ipairs(nodes) do targets[#targets+1]=n end
     for _,n in ipairs(tail) do targets[#targets+1]=n end
    else dropped[#dropped+1]='section:'..tostring(s.name or at) end
   end
  end
  out.dropped=dropped
  -- 3) resolved route for anchor/slope lookups
  local route,broken=resolveRoute(targets,md)
  out.broken=broken
  if #broken>0 and spec.strict then error('unreachable target pair') end
  out.routeNodes=#route
  -- 4) wpSpeeds: venue caps first (min-wins), then slope caps. Every
  --    commanded speed is floored at spec.minSpeed: a degenerate node triple
  --    (tiny fitted R) or a misconfigured anchor must never plan a crawl —
  --    the backward pass would drag the whole approach to walking pace and
  --    stall the car mid-track.
  local minV=math.max(1,tonumber(spec.minSpeed) or 8)
  local speeds={}
  local capN=0
  local capSc=nil
  local rbLive=rubberLive() and spec.rubber or nil
  for _,a in ipairs(spec.caps or {}) do
   -- per-car grip release (muRef-tagged caps only): the authored value is
   -- calibrated on a stock-mu car, so v scales by sqrt(muCar/muRef) and is
   -- floored at authored — grippy cars release upward, stock/weaker cars
   -- keep the authored value. No env/no mu -> authored (flat, opt-in).
   local auth=tonumber(a.speed) or minV
   local ref=tonumber(a.muRef)
   local mu=spec.env and tonumber(spec.env.muLat)
   if ref and ref>0 and mu and mu>0 then
    local sc=math.max(auth,auth*math.sqrt(mu/ref))
    if not capSc then capSc={} end
    capSc[#capSc+1]={a=math.floor(auth*100+0.5)/100,
     v=math.floor(sc*100+0.5)/100,mu=math.floor(mu*1000+0.5)/1000,ref=ref}
    auth=sc
   end
   for _,n in ipairs(anchorNodes(a,route,md)) do
    -- authored caps are baseline-mu corner speeds: live rubber lifts the
    -- grip limit physically (v prop. sqrt(mu)) so the cap scales by
    -- sqrt(gain); off-line/green nodes see gain 1 and stay authored.
    local p=md.positions[n]
    local g=(p and rbLive) and rubberGainAt(p.x,p.y,rbLive) or 1
    local v=math.max(minV,auth*math.sqrt(g))
    if not speeds[n] or v<speeds[n] then speeds[n]=v end
    capN=capN+1
   end
  end
  if capSc then out.capScale=capSc end
  if spec.slope then
   local sc,rbAvg,rbN,sup,vP,tyreInfo=slopeCaps(route,md,spec,speeds)
   out.rubberCap=rubberCapable() and true or false
   -- capability (write path exists) vs application: rubberApplied counts
   -- wheels in the last successfully issued write — stamped in this VM
   -- by the rubberLine write command itself (covers both receivers),
   -- with raceprepKTS's own tracking as fallback. 0 after a reset;
   -- absent writes never stamp. rubberAge is seconds since it.
   do
    local rw=rawget(_G,'rpRubberWrote')
    if not rw then local rk=loadedExtension('raceprepKTS');rw=rk and rk.status and rk.status.rubberWrote end
    out.rubberApplied=rw and rw.n or 0
    out.rubberAge=rw and math.floor(os.clock()-rw.t+0.5) or -1
   end
   if rbLive then out.rubberAvg=math.floor(rbAvg*1000+0.5)/1000 out.rubberN=rbN end
   if spec.env then out.env={muLat=spec.env.muLat,brkDecel=spec.env.brkDecel,accN=type(spec.env.acc)=='table' and #spec.env.acc or 0,veh=spec.env.veh,model=spec.env.model,sig=spec.env.sig} elseif spec.envWhy then out.envWhy=spec.envWhy end
   if tyreInfo then out.tyre={src=tyreInfo.src,k=math.floor(tyreInfo.k*1000+0.5)/1000,tempC=tyreInfo.tempC,cond=tyreInfo.cond,n=tyreInfo.n,age=tyreInfo.age and math.floor(tyreInfo.age+0.5) or nil} end
   local k=0
   local raw={}
   for n,v in pairs(sc) do
    raw[#raw+1]={n=n,v=math.floor(v*10+0.5)/10}
    local fv=math.max(minV,v)
    if not speeds[n] or fv<speeds[n] then speeds[n]=fv end
    k=k+1
   end
   table.sort(raw,function(x,y) return x.n<y.n end)
   out.slopeCaps=k out.slopeRaw=raw
   -- forward-pass reachable profile, parallel to route: the emitted
   -- override at node i is provably <= vP[i]; on a closed route
   -- vP[1]==vP[N] is the seam fixpoint certificate.
   if vP then
    local pv={}
    for i=1,#route do
     pv[#pv+1]={i=i,n=route[i],v=vP[i] and math.floor(vP[i]*1000+0.5)/1000 or nil}
    end
    out.vP=pv
   end
   if sup then
    local s2={}
    for n,e in pairs(sup) do
     s2[#s2+1]={n=n,v=math.floor(e.v*10+0.5)/10,
      b=math.floor(e.b*10+0.5)/10}
    end
    table.sort(s2,function(x,y) return x.n<y.n end)
    out.slopeSup=s2
   end
   -- Counted for the payload: wpSpeeds entries provably above vP at every
   -- occurrence of their node. They are kept — a speed the car cannot
   -- reach simply never binds; dropping it would strip corner caps from
   -- the least-instrumented cars (the O4 floor-profile defect).
   local unbound=vPGate(speeds,route,vP)
   if unbound>0 then out.capUnbound=unbound end
  end
  out.caps=capN
  local spN,smin=0,1e18
  local spd={}
  for n,v in pairs(speeds) do
   spN=spN+1 if v<smin then smin=v end
   spd[#spd+1]={n=n,v=math.floor(v*10+0.5)/10}
  end
  table.sort(spd,function(x,y) return x.n<y.n end)
  out.speedNodes=spN out.speeds=spd
  if spN>0 then out.minSpeed=smin end
  -- 5) atomic re-path
  local arg={wpTargetList=targets}
  if next(speeds) then arg.wpSpeeds=speeds end
  if spec.laps then arg.noOfLaps=spec.laps end
  if spec.aggression then arg.aggression=spec.aggression end
  ai.setRacing(false)
  ai.driveUsingPath(arg)
  ai.setRacing(true)
  out.ok=true
 end)
 if not ok then out.error=tostring(err) end
 report(spec and spec.reportTag or 'rpVenue',out)
 return out
end

function M._slopeCaps(route,md,spec,base)
 return slopeCaps(route,md,spec,base)
end -- test hook
function M._vPGate(speeds,route,vP) return vPGate(speeds,route,vP) end -- test hook

return M
