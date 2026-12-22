-- Exercise the same runtime source substitution as the vehicle VM.
package.path='client/lua/?.lua;'..package.path
local patch=dofile('client/lua/vehicle/extensions/raceprepAiPatch.lua')
local drive=dofile('client/lua/vehicle/extensions/raceprepAiDrive.lua')
local fixture=[[
local M={}
local function updateGFX(dtGFX)
  if lastCommand.brake==0 then
    throttleAccModel.biasMax = ego.dirVec:dot(gravityDir) * g
    throttleAccModel:get(lastCommand.throttle, -sensors.gy, dt)
  end
end
return updateGFX
]]
-- Supply native locals through the environment so vararg 3 remains the actual sampler.
local src=assert(patch._applyModel(fixture))
assert(not patch._applyModel(fixture..fixture),'ambiguous native patch refused')
-- Optional: check the patch against the game's own ai.lua when BEAMNG_LUA_DIR
-- points at BeamNG.drive's lua/ folder (for example .../BeamNG.drive/lua/).
local stockPath=os.getenv('BEAMNG_LUA_DIR')
if stockPath and stockPath~='' and not stockPath:match('/$') then stockPath=stockPath..'/' end
local f=stockPath and stockPath~='' and io.open(stockPath..'vehicle/ai.lua','rb')
if f then
 local stock=f:read('*a');f:close()
 for _,s in ipairs({stock,assert(patch._applyBank((patch._apply(stock))))})do
  assert(loadstring(assert(patch._applyDiagnostics(assert(patch._applyModel(s)),true))))
 end
 dofile(stockPath..'common/filters.lua')
end
function square(v)return v*v end
function clamp(x,a,b)return math.max(a,math.min(b,x))end
input={state={throttle={source='raceprepAiDrive'}},throttle=.48,brake=0}
local function prepare(cut)
 drive._modelCut=cut
 drive._modelInputProcessed()
end
local function learn(enabled)
 local learned=newLineFitting and newLineFitting(3,.3,-.1,nil,.05) or nil
 local fit={count=0,sxx=0,sxy=0}
 function fit:get(x,y,dt)
  self.count=self.count+1
  self.sxy=self.sxy+x*y;self.sxx=self.sxx+x*x
  if learned then learned.biasMax=self.biasMax;learned:get(x,y,dt)end
 end
 local env=setmetatable({lastCommand={throttle=.5,brake=0},sensors={gy=-2.88},
  throttleAccModel=fit,ego={dirVec={dot=function()return 0 end}},g=9.81,dt=.02},{__index=_G})
 local tick=setfenv(assert(loadstring(enabled and src or fixture)),env)(nil,nil,drive.takeModelPedal)
 for i=1,800 do prepare(.5-.48);tick(.02)end
 assert(fit.count==800)
 if learned then assert(math.abs(learned.weight-(enabled and 6 or 5.76))<.005)end
 if enabled then
  prepare(.021);tick(.02)
  prepare(.01);drive._modelWheelBraked=true;tick(.02)
  tick(.02) -- no fresh sample
  input.brake=.01;prepare(.01);tick(.02);input.brake=0
  input.state.throttle.source='ai';prepare(0);tick(.02);input.state.throttle.source='raceprepAiDrive'
  assert(fit.count==800,'large cut, wheel brake, stale, pedal brake and foreign source excluded')
  prepare(0);tick(.02);assert(fit.count==801,'resumes with next clean input')
 end
 return fit.sxy/fit.sxx
end
assert(math.abs(learn(false)-5.76)<1e-8 and math.abs(learn(true)-6)<1e-8)
print('PASS native fit: .48 applied, .50 requested, gain 6.00 enabled vs 5.76 stock')

-- Normal venue fallback reasserts with bare arm(). The next explicit arm
-- can still turn the feature off without replacing the stock module on disk.
log=function()end
readFile=function()return fixture:gsub('return updateGFX','return {updateGFX=updateGFX}')end
ai={}
assert(patch.arm(false,true,1,1,false,true)=='patched')
local installed=ai
assert(patch.arm()=='already' and installed==ai and patch.modelAppliedPedalEnabled())
assert(patch.arm(false,true,1,1,false,false)=='patched' and not patch.modelAppliedPedalEnabled())
assert(patch.restore()=='restored')
