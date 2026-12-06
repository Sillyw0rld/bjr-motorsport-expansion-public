-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- raceprepKTS on unmodified KTS (2026-10-20): public surface only. No hidden-
-- variable writes (the vehicle sandbox refuses debug.setupvalue); rubber grip
-- through a wrapper on KTS's public grip-write route _gripRefresh.applyWheel.
local realSet=debug.setupvalue;local writes=0
debug.setupvalue=function() writes=writes+1;error('function not allowed by sandbox') end
local M=dofile('client/lua/vehicle/extensions/raceprepKTS.lua')
local actual={}
local route={applied={}}
route.applyWheel=function(id,g) route.applied[id]=g;actual[id]=g;return true end
local e={updateGFX=function() end,_gripRefresh=route}
extensions={luukstyrethermalsandwear=e}
local original=route.applyWheel
assert(pcall(M.updateGFX) and not M.setRoadTemperature(45),'no stock temperature bridge in this fixture')
assert(M.status.temperature==nil and M.status.automation=='tyre type via KTS preset')
route.applyWheel(0,.9);assert(M.setRubberGrip({[0]=1.03}));assert(math.abs(actual[0]-.927)<1e-8,'rubber reaches the wheel')
for i=1,100 do route.applyWheel(0,route.applied[0]) end
assert(math.abs(actual[0]-.927)<1e-8 and route.applied[0]==.9,'no compounding: KTS keeps its own unmultiplied grip')
assert(M.status.grip=='guarded KTS grip-write hook')
M.setRubberGrip({});assert(actual[0]==.9,'clearing removes rubber')
M.setRubberGrip({[0]=1.5});assert(actual[0]==.9,'out-of-range factor ignored')
M.setRubberGrip({[0]=1.02});M.onExtensionUnloaded();assert(route.applyWheel==original and actual[0]==.9,'unload restores KTS')
-- KTS reloaded (new instance): re-attaches by itself
local route2={applied={}};route2.applyWheel=function(id,g) route2.applied[id]=g;actual[id]=g;return true end
extensions.luukstyrethermalsandwear={updateGFX=function() end,_gripRefresh=route2}
route2.applyWheel(1,1.0);assert(M.setRubberGrip({[1]=1.04}) and math.abs(actual[1]-1.04)<1e-9,'new KTS instance re-wrapped')
-- unknown KTS without the route: fails closed
extensions.luukstyrethermalsandwear={updateGFX=function() end};assert(not M.setRubberGrip({[0]=1.02}),'no route: nothing changed')
assert(writes==0,'never attempts a hidden-variable write')
debug.setupvalue=realSet
print('PASS: stock KTS: rubber grip via public grip-write route, no compounding, restore on unload/reload, no sandboxed writes')
-- KTS with its own public API (patched builds / a future official API) is preferred
do
 local P=dofile('client/lua/vehicle/extensions/raceprepKTS.lua')
 local values={}
 extensions={luukstyrethermalsandwear={setRoadTemperatureC=function(c) values.temp=c end,setRubberGrip=function(v) values.grip=v end}}
 assert(P.setRoadTemperature(33) and values.temp==33 and P.status.temperature=='public API')
 assert(P.setRubberGrip({[0]=1.01}) and values.grip[0]==1.01)
 local got;extensions={luukstyrethermalsandwear={updateGFX=function() end,setRubberGrip=function(v) got=v;return true end}}
 local Q=dofile('client/lua/vehicle/extensions/raceprepKTS.lua')
 assert(Q.setRubberGrip({[1]=1.04}) and got[1]==1.04 and Q.status.grip=='public API')
end
print('PASS: KTS public grip/temperature API used when present')
-- Ascension fitted-set wear factor composes inside the same clamped write
-- (KTS raw x rubber x wear); unset, the output is byte-identical for BJR:ME.
do
 local A=dofile('client/lua/vehicle/extensions/raceprepKTS.lua')
 local out={}
 local rt={applied={}}
 rt.applyWheel=function(id,g) rt.applied[id]=g;out[id]=g;return true end
 extensions={luukstyrethermalsandwear={updateGFX=function() end,_gripRefresh=rt}}
 assert(not A.setRoadTemperature(20))
 rt.applyWheel(0,1.10)
 assert(A.setRubberGrip({[0]=1.02}) and out[0]==1.10*1.02)
 assert(A.setTyreWear(0.90))
 assert(math.abs(out[0]-1.0098)<1e-9,'raw x rubber x wear inside the clamp, got '..tostring(out[0]))
 -- the clamp still sees the composed value: 1.8 x 1.2 x 0.5 -> clamp(1.08);
 -- a post-clamp factor would give clamp(2.16) x 0.5 = 1.0
 A.setRubberGrip({[0]=1.2});rt.applyWheel(0,1.8);A.setTyreWear(0.5)
 assert(math.abs(out[0]-1.08)<1e-9,'composed before the clamp, got '..tostring(out[0]))
 A.setTyreWear(1);rt.applyWheel(0,1.10)
 assert(out[0]==1.10*1.2,'wear unset: output identical to today, got '..tostring(out[0]))
 assert(A.ktsActive()==true,'KTS owns wheel grip')
end
print('PASS: wear factor composes raw x rubber x wear inside the clamp; unset factor is byte-identical')
-- patched-API route: the factor scales the rubber write itself
do
 local C=dofile('client/lua/vehicle/extensions/raceprepKTS.lua')
 local got
 extensions={luukstyrethermalsandwear={updateGFX=function() end,setRubberGrip=function(v) got=v end}}
 assert(C.setRubberGrip({[0]=1.02}))
 C.setTyreWear(0.8)
 assert(math.abs(got[0]-1.02*0.8)<1e-9,'patched-API rubber carries the wear factor, got '..tostring(got[0]))
 assert(C.ktsActive()==true)
end
-- no KTS extension at all: not active, the factor still lands for later
do
 local B=dofile('client/lua/vehicle/extensions/raceprepKTS.lua')
 extensions={}
 assert(B.ktsActive()==false,'no KTS: not active')
 assert(B.setTyreWear(0.7)==true)
end
print('PASS: wear factor reaches patched-API KTS; no-KTS reports inactive')
