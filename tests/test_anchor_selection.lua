-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
package.path='client/lua/?.lua;'..package.path
local A=require('ge/extensions/raceprep/anchorSelection')
local petrol={model='car',config='base',pi=300,source='measured',formula={pi=310},
    parts={['/body']='wagon',['/body/engine']='petrol',['/body/gearbox']='manual'}}
local diesel={model='car',config='diesel',pi=290,source='measured',formula={pi=320},
    parts={['/body']='wagon',['/body/engine']='diesel',['/body/gearbox']='auto'}}
local seed={entries={z=petrol,a=diesel},baselines={['car/base']='z',['car/diesel']='a'}}
assert(A.select(seed,'car','base')==petrol,'explicit config baseline')
assert(A.select(seed,'car','diesel')==diesel,'diesel must not anchor to petrol')
assert(A.select(seed,'car','saved',{['/body']='wagon',['/body/engine']='diesel',
    ['/body/gearbox']='auto',['/body/mod']='rp_native_holder'})==diesel,'renamed saved setup')
assert(A.select(seed,'car','unknown',{['/body']='wagon'})==nil,'ambiguous match stays unanchored')
assert(A.select(seed,'car')==nil,'no arbitrary pairs order fallback')
assert(A.select({entries={only=petrol}},'car')==petrol,'preserve Automation single-baseline behavior')
seed.baselines={}
assert(A.select(seed,'car','diesel')==diesel,'unique exact config without baseline index')
seed.entries={only={model='car',source='computed',pi=300,formula={pi=300}}}
assert(A.select(seed,'car')==nil,'never anchor to another prediction')
print('PASS: deterministic config/parts-aware anchors and ambiguous baseline rejection')
local identity=require('ge/extensions/raceprep/ratingIdentity')
local parts={['/motor/ecu']='original_ecu'}
local entry={model='pilot',source='computed',config='base',pi=428,formula={pi=355},factoryHardware=identity.hash(parts)}
local seed2={entries={k=entry},baselines={['pilot/base']='k'},constants={v7=true,rawRevision=1},nativeFormulaRevision=1,nativePartSources={rp_ecu='original_ecu'}}
assert(A.select(seed2,'pilot','base',{},identity.hash)==entry,'compiled computed trim takes precedence')
assert(A.presentationBase(seed2,'pilot','custom',{['/motor/ecu']='rp_ecu'},identity.hash)==entry,'renamed generated hardware uses surveyed stock')
assert(not A.select(seed2,'pilot','custom',{['/motor/ecu']='other'},identity.hash),'do not borrow another computed trim')
seed2.constants.rawRevision=2
assert(not A.select(seed2,'pilot','base',{},identity.hash),'stale formula revision is ineligible')

-- Renaming a measured conversion must retain the recipient's formula offset
-- and aero. A different parts tree must never acquire that reference.
local known={
 {model='etk800',config='846_310d_A',before='226a5d0c',fitted='c11857d4'},
 {model='bastion',config='sport_M',before='e0437786',fitted='81396ed9'},
}
local function hash(p) return p.hardware end
local models={}
for _,row in ipairs(known) do
 local k=row.model..'/'..row.config
 local ref={model=row.model,config=row.config,factoryHardware=row.before,formula={pi=301},source='computed'}
 local db={entries={base=ref},baselines={[k]='base'},constants={v7=true,rawRevision=1},nativeFormulaRevision=1}
 local p={hardware=row.fitted}
 for _,mod in ipairs({A,dofile('server/RacePrep/AnchorSelection.lua')}) do
  local origin,key,formula=mod.select(db,row.model,'my_custom_name',p,hash)
  assert(origin==ref and key=='base' and formula==ref.formula,'renamed conversion lost original trim '..k)
  assert(not mod.presentationBase(db,row.model,'my_custom_name',p,hash),'converted hardware is not stock')
  assert(not mod.select(db,row.model,'my_custom_name',{hardware='other'},hash),'unknown build')
 end
 models[row.model]={parts={},configs={[row.config:lower()]={cdA=.7},["001"]={cdA=1.1}}}
end
local savedHash=identity.hash
identity.hash=hash
jsonReadFile=function()return {models=models} end
local aero=require('ge/extensions/raceprep/nativeAero')
for _,row in ipairs(known) do
 assert(aero.lookup(row.model,'my_custom_name',{hardware=row.fitted}).cdA==.7,'unchanged recipient aero')
 assert(aero.lookup(row.model,'my_custom_name',{hardware='other'}).cdA==1.1)
end
identity.hash=savedHash
print('PASS conversion ratings and aero keep the recipient after renaming')
