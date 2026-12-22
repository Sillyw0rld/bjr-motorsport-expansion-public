package.path='client/lua/?.lua;career/lua/?.lua;'..package.path
function deepcopy(t)
 if type(t)~='table' then return t end
 local out={};for k,v in pairs(t) do out[k]=deepcopy(v) end;return out
end
local P=require('common/raceprep/nativePackages')
local S=require('ge/extensions/raceprep/nativePackageShop')
local function vehicle(model)
 local p=P.pilots[model]
 return {model=model,activeParts={engine=p.engine,ecu=p.ecu,intake=p.intake,radiator=model..'_radiator_race'},
  mainEngine={maxTorqueRating=220,maxRPM=7000,torque={{'rpm','torque'},{1500,80},{6000,150}},radiatorArea=.35,radiatorEffectiveness=15000},rpParityDevice={}}
end
local function compile(model,stage,charger)
 local v=vehicle(model)
 if stage then v.activeParts.ecu='rp_parity_'..model..'_stage'..stage end
 if charger then v.activeParts.intake='rp_parity_'..model..'_'..charger end
 P.apply(v);return v
end
local count=0
for model,p in pairs(P.pilots) do
 local v=compile(model)
 assert(not v.rpParityStage and v.mainEngine.torque[3][2]==150)
 local previous=150
 for i=1,3 do
  local staged=compile(model,i)
  assert(staged.rpParityStage==i and staged.mainEngine.torque[3][2]>previous)
  previous=staged.mainEngine.torque[3][2];count=count+1
 end
end
assert(count==15)
for model,charger in pairs({covet='turbocharger',bolide='supercharger'}) do
 local v=compile(model,2,charger)
 assert(v.mainEngine[charger]=='rpParityDevice' and v.rpParityStage==2)
 assert(v.rpParityTurbo==(model=='covet'))
 local function invalid(f)
  local v=vehicle(model);v.activeParts.intake='rp_parity_'..model..'_'..charger
  f(v);P.apply(v);assert(v.rpParityRejected and not v.rpParityStage and v.mainEngine[charger]~='rpParityDevice')
 end
 invalid(function(v)v.activeParts.radiator=model..'_radiator' end)
 invalid(function(v)v.mainEngine.radiatorEffectiveness=100 end)
 invalid(function(v)v.mainEngine.maxTorqueRating=nil end)
 invalid(function(v)v.rpParityDevice=nil end)
 invalid(function(v)v.mainEngine.turbocharger='factory';v.factory={} end)
 invalid(function(v)v.activeParts.engine='rp_generic_existing' end)
end
local src={slotType='covet_engine_ecu',information={name='Original'},mainEngine={revLimiterRPM=6600}}
local before=deepcopy(src)
local tableData={covet_engine_ecu=src,covet_intake_1_3={},covet_turbo_stock={turbocharger={wastegateLimit=12.5}}}
tableData['covet_intake_1.3_carb']={slotType='covet_intake',information={}}
local parts=S.generate('covet',function()return tableData end)
assert(parts.rp_parity_covet_stage3.mainEngine.revLimiterRPM==6600 and src.information.name==before.information.name)
assert(parts.rp_parity_covet_turbocharger.rpParityDevice.wastegateLimit==12.5)
assert(not next(S.generate('bolide',function()return {} end)))
assert(not S.checkTree(1,{vdata={model='covet'}},{chosenPartName='covet'}))

local shop=require('ge/extensions/raceprep/upgrades')
local old={chosenPartName='covet',children={ecu={chosenPartName='covet_engine_ecu',children={setting={chosenPartName='kept'}}}}}
local tagged=assert(shop.changedTree(old,{'ecu'},'rp_parity_covet_stage1'))
assert(tagged.children.ecu.children.setting.chosenPartName=='kept')
assert(not shop.changedTree(tagged,{'ecu'},'rp_parity_bolide_stage3'))
local function loader()
 local v=vehicle('covet');v.rpParityDevice=nil;v.activeParts.ecu='rp_parity_covet_stage1';P.apply(v)
 return {vdata=v}
end
package.loaded['jbeam/loader']={loadJbeam=loader}
local d={config={},vdata={model='covet'}}
assert(S.checkTree(1,d,tagged):find('no verified',1,true))
local Fits=require('ge/extensions/raceprep/nativeStageFits')
local Survey=require('ge/extensions/raceprep/nativeStageSurvey')
local identity=require('ge/extensions/raceprep/ratingIdentity')
local parts=vehicle('covet').activeParts
local ladder={hp={100,101,104,110},pi={250,251,252,255}}
Survey.covet.test={hash=identity.hash(parts),stock=ladder}
assert(not S.checkTree(1,d,tagged))
assert(Fits.config('covet','renamed',loader().vdata.activeParts)=='test')
assert(Fits.config('covet','test',{})=='test')
assert(Fits.config('covet','renamed',{},'test')=='test')
assert(not Fits.config('covet','unknown',{}))
ladder.hp[2]=100.999
assert(S.checkTree(1,d,tagged) and Fits.problem(ladder,3))
ladder.hp[2]=101
ladder.pi[3]=251
assert(not Fits.problem(ladder,1) and Fits.problem(ladder,2) and Fits.problem(ladder,3))
ladder.pi[3]=252
assert(not Fits.problem(ladder,3))
Survey.covet.test=nil
package.loaded['jbeam/loader'].loadJbeam=function()return {vdata={rpParityRejected='Cooling missing'}} end
assert(S.checkTree(1,d,tagged)=='Cooling missing')
package.loaded['jbeam/loader'].loadJbeam=function()return {vdata={rpParityStage=1,activeParts={}}} end
assert(S.checkTree(1,d,tagged))

local blocked=vehicle('covet')
blocked.activeParts.ecu='rp_parity_covet_stage3'
blocked.activeParts.intake='rp_parity_covet_turbocharger'
blocked.mainEngine.maxTorqueRating=150
P.apply(blocked)
assert(blocked.rpParityStageUnavailable and not blocked.rpParityECU and blocked.mainEngine.turbocharger=='rpParityDevice')
package.loaded['jbeam/loader'].loadJbeam=function()return {vdata=blocked} end
assert(S.checkTree(1,d,tagged)==blocked.rpParityStageUnavailable)
local E=require('common/raceprep/engineEffects')
local reference={{1000,90},{6000,100}}
local rated={{1000,100},{6000,110}}
local spec={nativeTorqueLimit=1000,layout='I4',litres=2}
local base=E.peak(reference)
for step,share in ipairs({.15,.40,.70}) do
 local scale=E.nativeStageScale(rated,reference,spec,step)
 local power=E.peak(rated)*scale
 local ceiling=step==3 and 320*1.06 or 320
 assert(math.abs(power-(base+(ceiling-base)*share))<.0001)
end
spec.fittedForcedInduction=true
assert(math.abs(E.nativeStageScale(rated,reference,spec,2)*E.peak(rated)-(base+(800-base)*.4))<.0001)
spec.nativeTorqueLimit=122
assert(math.abs(E.nativeStageScale(rated,reference,spec,3)*110-122)<.0001)
local hot={{6000,1200}}
assert(math.abs(E.nativeStageScale(hot,hot,{layout='I4',litres=2,nativeTorqueLimit=2000},3)-1.05)<.0001)
local oldRead,oldInfo=jsonReadFile,require('common/raceprep/engineSelection').info
local selector=require('common/raceprep/engineSelection')
selector.info=function()return {native=true,stockEngine='etki_engine_2.4'}end
local factory='/vehicles/etki/2400_M.pc'
jsonReadFile=function(file)assert(file==factory,file);return {parts={engine='etki_engine_2.4'},vars={boost=4}}end
package.loaded['jbeam/loader'].loadJbeam=function(_,_,_,cfg)
 assert(cfg.vars.boost==4)
 return {vdata={activeParts=cfg.parts,powertrain={}}}
end
assert(require('ge/extensions/raceprep/nativeEnginePotential').reference(1,{model='etki',config='2400_M'},{},{rpParityStage=1,activeParts={}}))
selector.info=oldInfo;jsonReadFile=oldRead
local bolide=compile('bolide',3,'supercharger')
package.loaded['jbeam/loader'].loadJbeam=function()return {vdata=bolide} end
assert(S.checkTree(1,{vdata={model='bolide',rpParityECU=3},config={}},tagged):find('reduces power',1,true))

-- Option C only changes measured native ECU stages. The input is the class
-- of the original trim, even when a saved preset or new PI has another name.
assert(Fits.stockClass('sbr','hillclimb_SQ',{})=='A')
assert(Fits.stockClass('sbr','new',{},'hillclimb')=='S')
assert(not Fits.stockClass('unknown','other',{}))
-- Keep torque in reserve for later purchases, using the maximum-boost
-- torque and the canonical crank curves for different purposes.
local capped={layout='I4',litres=2,nativeStageClass='D',nativeTorqueLimit=1800}
local fullBoost={{6000,1600}}
for step,fraction in ipairs({.77,1,1}) do
 local scale=E.nativeStageScale(fullBoost,hot,capped,step,hot)
 assert(math.abs(scale-(1+.125*fraction))<.00001 and scale*1600<=1800)
end
local cLadder={hp={100,115,140,170},pi={428,442,462,477}}
assert(not Fits.problem(cLadder,3,'C'),'inclusive lower bounds relative to stock')
cLadder.pi[3]=461
assert(not Fits.problem(cLadder,3,'C'),'the measured lower end is not a purchase minimum')
cLadder.pi={428,470,517,560}
assert(not Fits.problem(cLadder,3,'C'),'inclusive upper bounds')
cLadder.pi[4]=561
assert(Fits.problem(cLadder,3,'C'),'reject over-target stage')

-- Displayed PI from the 0.47.27 stock controls and the three seated ECU stages.
-- The shop validates consecutive steps against this same survey.
for _,row in ipairs({
 {'etki','2400_M',               {266,270,275,278}},
 {'etki','2400tix_sport_evo_M', {302,393,415,454}},
 {'sbr','hillclimb',           {743,759,779,799}},
}) do
 local ref=Survey[row[1]][row[2]]
 for i,pi in ipairs(row[3]) do
  assert(ref.stock.pi[i]==pi,row[2]..' incorrect PI at stage '..(i-1))
 end
 assert(not Fits.problem(ref.stock,3,ref.class),row[2]..' lost a verified purchase')
end
print('PASS native packages, factory controls, real device and cooling guards')
