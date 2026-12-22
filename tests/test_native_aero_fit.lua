-- SPDX-License-Identifier: AGPL-3.0-or-later
package.path='client/lua/?.lua;'..package.path
local rules=require('ge/extensions/raceprep/partsRules')
for _,id in ipairs({'sbr_spoiler','sbr_lip_F','sbr_lip_FL','sbr_lip_FR','sbr_diffuser_R','sbr_exhausttip'}) do
 assert(rules.groupOf(id,true)=='aero',id..' missing from the Aero category')
end
assert(rules.groupOf('sbr_exhausttip',false)~='aero')
local anchor=require('ge/extensions/raceprep/anchorSelection')
local trim,source=anchor.aeroSource('sbr','1817cb1f')
assert(trim=='track' and source=='hillclimb')
assert(not anchor.aeroSource('sbr','aa9fa357') and not anchor.aeroSource('other','1817cb1f'))
local entry={factoryHardware='aaa',factoryCoolingNeutral='aa9fa357',formula={},config='track',model='sbr',pi=657}
local seed={constants={v7=true,rawRevision=1},nativeFormulaRevision=1,entries={base=entry},baselines={['sbr/track']='base'}}
local function hash(t)return t.diffuser=='matching' and '1817cb1f' or 'other' end
assert(anchor.presentationBase(seed,'sbr','renamed',{diffuser='matching'},hash)==entry)
assert(not anchor.presentationBase(seed,'sbr','renamed',{diffuser='wrong'},hash))
local ident=require('ge/extensions/raceprep/ratingIdentity')
ident.hash=hash
jsonReadFile=function()return {models={sbr={parts={},configs={track={cdA=.674},hillclimb={cdA=1.406}}}}} end
local aero=require('ge/extensions/raceprep/nativeAero')
assert(aero.lookup('sbr','track',{diffuser='matching'}).cdA==1.406)
assert(aero.lookup('sbr','track',{diffuser='wrong'}).cdA==.674)
assert(aero.lookup('sbr','renamed',{diffuser='matching'}).cdA==1.406)
print('PASS SBR factory aero selections, exact hardware, renamed setup and original trim')
local fits=require('ge/extensions/raceprep/nativeStageFits')
local package={model='sbr',activeParts={diffuser='matching'},rpParityECU=3}
assert(not fits.check(package),'stage 3 with the complete factory kit')
local track=require('ge/extensions/raceprep/nativeStageSurvey').sbr.track
assert(track.aero.pi[4]==766 and track.raceAero.pi[4]==813)
local actual=track.aero;track.aero=nil
assert(fits.check(package),'unmeasured kit cannot fall back to the stock ladder')
track.aero=actual
