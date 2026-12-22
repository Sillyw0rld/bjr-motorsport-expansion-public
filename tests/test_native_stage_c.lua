-- Stock hardware, manufacturer power curve and independently priced internals.
package.path='client/lua/?.lua;career/lua/?.lua;'..package.path
local E=require('common/raceprep/engineEffects')
local P=require('common/raceprep/nativePackages')
local S=require('ge/extensions/raceprep/nativePackageShop')
local fit=require('ge/extensions/raceprep/nativeStageFits')
local ref={{1000,50},{6000,1188}}
local expected={E={1.223707,1.596551,2.043964},D={1.507454,2.353211,3.368118},
 C={1.138482,1.369285,1.674930},B={1.177917,1.474446,1.922097},R={1.065961,1.160895,1.298085},A={1.0897,1.2392,1.4857},S={1.1019,1.2718,1.5462}}
for class,stages in pairs(expected) do
 local spec={layout='I4',litres=2,nativeStageClass=class,nativeTorqueLimit=5000}
 for stage,ratio in ipairs(stages) do
  local scale=E.nativeStageScale(ref,ref,spec,stage)
  assert(math.abs(scale-ratio)<.0002, class..' expected Automation median at stage '..stage..', got '..scale)
 end
end
function deepcopy(o)
 if type(o)~='table' then return o end
 local n={};for k,v in pairs(o) do n[k]=deepcopy(v) end;return n
end
for model,pilot in pairs(P.pilots) do
 local ecu={slotType='engine_ecu',information={name='original'}}
 local parts=S.generate(model,function()return {[pilot.ecu]=ecu}end)
 local name='rp_parity_'..model..'_internals'
 local stage='rp_parity_'..model..'_stage3'
 local part=assert(parts[name],'missing built internals')
 assert(part.information.value>0 and part.slotType==name)
 local row=parts[stage].slots2[2]
 assert(row[1]==name and row[4]==name and row[6].coreSlot)
 assert(not ecu.slots2 and not parts['rp_parity_'..model..'_stage2'].slots2)
 local v={model=model,activeParts={engine=pilot.engine,ecu=stage,i=name},
  mainEngine={maxRPM=6800,maxTorqueRating=400,torque={{'rpm','torque'},{6000,280}}},
  gearbox={maxInputTorque=520},clutch={lockTorque=490}}
 P.apply(v)
 assert(v.mainEngine.maxTorqueRating>400 and P.torqueLimit(v)==490,'retain weakest driveline limit')
 v.activeParts.ecu='rp_parity_'..model..'_stage2';v.mainEngine.maxTorqueRating=400
 P.apply(v)
 assert(v.mainEngine.maxTorqueRating==400,'loose part bypassed stage requirement')
end
print('PASS native class medians and built internals, slot, cost, driveline limits')
local U=require('ge/extensions/raceprep/upgrades')
local src={children={ecu={chosenPartName=P.pilots.sbr.ecu,children={preset={chosenPartName='retained'}}}}}
local name=P.internals('sbr')
local s3=assert(U.changedTree(src,{'ecu'},'rp_parity_sbr_stage3'))
assert(s3.children.ecu.children[name].chosenPartName==name)
local stock=assert(U.changedTree(s3,{'ecu'},P.pilots.sbr.ecu))
assert(not stock.children.ecu.children[name] and not src.children.ecu.children[name])
assert(stock.children.ecu.children.preset.chosenPartName=='retained')
local ident=require('ge/extensions/raceprep/ratingIdentity')
local survey=require('ge/extensions/raceprep/nativeStageSurvey')
local anchor=require('ge/extensions/raceprep/anchorSelection')
local base={ecu=P.pilots.sbr.ecu,gearbox='sequential'}
local h=ident.hash(base)
local record={factoryHardware=h,factoryCoolingNeutral=h,model='sbr',pi=743,formula={},config='original'}
local seed={constants={v7=true,rawRevision=8},nativeFormulaRevision=8,
 entries={key=record},nativePartSources={rp_parity_sbr_stage3=P.pilots.sbr.ecu}}
local actual={ecu='rp_parity_sbr_stage3',gearbox='sequential',internals=name,
 ['/sbr_mod/rp_native_db526bfe0626_holder']='rp_native_db526bfe0626_holder',
 ['/sbr_mod/rp_body_db526bfe0626/rp_body_db526bfe0626_race']='rp_body_db526bfe0626_race'}
local v={model='sbr',rpParityECU=3,activeParts=actual}
survey.sbr.original={hash=h,stock={hp={10,10,10,10},pi={12,12,12,12}},race={hp={10,12,14,17},pi={110,120,130,140}}}
assert(fit.stockClass('sbr','hillclimb',{})=='S')
assert(fit.config('sbr','renamed',actual)=='original')
assert(anchor.presentationBase(seed,'sbr','renamed',actual,ident.hash)==record,'renamed race body lost its trim')
assert(not fit.check(v),'race shell must use its own valid ladder')
v.rpParityDevice=true;assert(fit.check(v),'unmeasured combination');v.rpParityDevice=nil
local wrong=deepcopy(actual);wrong.gearbox='stock'
assert(not anchor.presentationBase(seed,'sbr','renamed',wrong,ident.hash))
v.activeParts=wrong;assert(fit.check(v),'other gearbox cannot borrow a verified ladder')
wrong=deepcopy(actual);wrong['/sbr_mod/rp_native_db526bfe0626_holder']=nil
v.activeParts=wrong;assert(fit.check(v),'incomplete shell fit')
local count=0
survey.sbr.original=nil
for model,rows in pairs(survey) do
 for id,row in pairs(rows) do
  if row.race then
   count=count+1
   assert(not fit.problem(row.race,3,row.class),model..'/'..id..' body and stages')
  end
 end
end
assert(count==5 and survey.sbr.hillclimb.race.pi[2]==812)
print('PASS fitted bracket, saved name and separate race body ladders')
assert(not fit.problem(survey.sbr.custom.stock,3,'C'))
assert(fit.problem(survey.scintilla.drag.stock,3,'S'):find('Stage 2'))
local spec={nativeStageClass='E',nativeTorqueLimit=900,layout='I4',litres=2}
local low={{6000,85}}
assert(math.abs(E.nativeStageScale(low,low,spec,3)-2.0439641)<.00001,'do not stack old and new ceilings')
