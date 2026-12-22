package.path='client/lua/?.lua;'..package.path
local P=dofile('client/lua/vehicle/extensions/raceprepPower.lua')
local e={name='mainEngine',type='combustionEngine',torqueCurve={[0]=100,[1000]=200},friction=20,dynamicFriction=.01}
e.getTorqueData=function(self)return {maxPower=self.torqueCurve[1000]-self.friction,maxTorque=self.torqueCurve[1000]}end
local ev={name='electric',type='electricMotor',torqueCurve={[0]=300}}
powertrain={getDevicesByCategory=function()return{e,ev}end}
P.applyNativeScales({mainEngine=.8,electric=.1})
assert(e.torqueCurve[1000]==160 and e.friction==16 and ev.torqueCurve[0]==300)
P.applyNativeScales({mainEngine=.8});assert(e.torqueCurve[1000]==160,'cached spawn/reset does not compound')
P.applyNativeScales({mainEngine=.6});assert(e.torqueCurve[1000]==120 and e.friction==12,'changed policy derives from unmodified curve')
-- The scale is from canonical/rated tuning; it is never recalculated from a
-- reduced boost slider, so lowering boost cannot be silently cancelled out.
local reducedBoost=.5
assert(e.torqueCurve[1000]*reducedBoost==60)
assert(not P.applyNativeScale(ev,.5)and ev.torqueCurve[0]==300)
assert(not pcall(P.applyNativeScale,e,math.huge))

-- BeamNG 0.41 calls extensions.onReset BEFORE powertrain.reset. The
-- combustion engine keeps its torque curve and re-reads both losses.
local source={friction=11.5,dynamicFriction=.0144,factoryTag='untouched'}
local calls=0
local engine={name='mainEngine',type='combustionEngine',torqueCurve={[3000]=200},
 friction=11.5,initialFriction=11.5,dynamicFriction=.0144}
function engine:getTorqueData()
 local net=self.torqueCurve[3000]-self.friction-self.dynamicFriction*3000*math.pi/30
 return {maxTorque=net,maxPower=net*3000*.0001404345295653085}
end
function engine:reset(config,reason)
 calls=calls+1
 assert(config.factoryTag=='untouched' and reason=='grid')
 self.friction=config.friction
 self.dynamicFriction=config.dynamicFriction
 self.torqueData=self:getTorqueData()
 self.maxPower=self.torqueData.maxPower
 return 'ok',calls
end
local other={type='combustionEngine',name='untouched',reset=engine.reset}
local stockReset=other.reset
powertrain.getDevicesByCategory=function()return{engine,other,ev}end
local count=0
for _,scale in ipairs({1.416824979,.6,1,1.416824979}) do
 P.applyNativeScales({mainEngine=scale})
 local original=engine.maxPower
 local reset=engine.reset
 P.applyNativeScales({mainEngine=scale})
 assert(reset==engine.reset and other.reset==stockReset,'install once per scaled engine')
 for attempt=1,2 do
  count=count+1
  local value,n=engine:reset(source,'grid')
  assert(value=='ok' and n==count and calls==count)
  assert(engine.friction==11.5*scale and engine.dynamicFriction==.0144*scale,
   'grid reset lost the native friction scale')
  assert(engine.initialFriction==11.5*scale,'oil damage uses the scaled friction baseline')
  assert(engine.torqueCurve[3000]==200*scale and engine.maxPower==original,
   'reset calculated the engine power with different losses')
  assert(source.friction==11.5 and source.dynamicFriction==.0144,'modified shared config')
 end
end
print('PASS native engine keeps rated friction and cached power across grid resets')

-- Native reset calculates its throttle reference before partCondition
-- puts the odometer back. The first post-reset frame sees the worn car.
local fresh={name='fresh',type='combustionEngine',torqueCurve={[3000]=200},
 friction=11.5,dynamicFriction=.0144,maxPowerThrottleMap=100*735.499,wear=1}
local reads=0
function fresh:getTorqueData()
 reads=reads+1
 local net=self.torqueCurve[3000]-self.friction-self.dynamicFriction*3000*self.wear
 return {maxPower=net*.5,maxTorque=net}
end
function fresh:reset(config)
 self.wear=1
 self.friction=config.friction
 self.dynamicFriction=config.dynamicFriction
 self.torqueData=self:getTorqueData()
 self.maxPower=self.torqueData.maxPower
 self.maxTorque=self.torqueData.maxTorque
 self.maxPowerThrottleMap=self.maxPower*735.499
end
powertrain.getDevicesByCategory=function()return {fresh,other,ev}end
P.applyNativeScale(fresh,1.4)
assert(fresh.maxPowerThrottleMap==fresh.maxPower*735.499,'native throttle map still uses the old rating')
for _,wear in ipairs({1.1369164124227,1.08}) do
 fresh:reset(source)
 fresh.wear=wear
 local reference=fresh:getTorqueData()
 local before=reads
 P.updateGFX(.016)
 assert(fresh.maxPower==reference.maxPower and fresh.maxTorque==reference.maxTorque
  and fresh.torqueData.maxPower==reference.maxPower and fresh.maxPowerThrottleMap==reference.maxPower*735.499,
  'post-reset cache missed the restored odometer')
 for i=1,6 do P.updateGFX(.016) end
 assert(reads==before+1,'engine dyno must run only once per reset')
end
P.applyNativeScale(fresh,1)
assert(fresh.maxPowerThrottleMap==fresh.maxPower*735.499,'stock reversion kept the scaled map')
fresh:reset(source)
local before=reads
P.updateGFX(.016)
assert(reads==before,'plain stock reset rebuilt the engine curve')
print('PASS native throttle reference follows power and restored wear once per reset')

-- Career only (Motorsport: Ascension): the public BJR:ME tree has no career
-- files, so this part runs where the travel snapshot exists.
local travelFile=io.open('career/lua/vehicle/extensions/ascensionTravelSnapshot.lua')
if travelFile then
  travelFile:close()
  -- A free visit can restore the saved engine after the first reset frame.
  -- Use the actual snapshot consumer without resetting the engine again.
  local travel=dofile('career/lua/vehicle/extensions/ascensionTravelSnapshot.lua')
  extensions={raceprepPower=P}
  local spare={name='unscaled',type='combustionEngine',_raceprepNativeBase={scale=1},
   getTorqueData=function()error('unscaled engine was re-rated')end}
  powertrain.getDevicesByCategory=function()return {fresh,spare,other,ev}end
  partCondition={getConditions=function()return nil end,
   initConditions=function(value)fresh.wear=value.wear end}
  P.applyNativeScale(fresh,1.416824979)
  fresh:reset(source)
  P.updateGFX(.016)
  local curve=fresh.torqueCurve
  local newPower=fresh.maxPower
  for _,wear in ipairs({1.136916971134,1.08}) do
   travel.apply(nil,nil,1,{wear=wear})
   local ref=fresh:getTorqueData()
   local prior=reads
   for i=1,4 do P.updateGFX(.016) end
   assert(ref.maxPower<newPower and fresh.maxPower==ref.maxPower and fresh.torqueData.maxPower==ref.maxPower
    and fresh.maxPowerThrottleMap==ref.maxPower*735.499 and fresh.maxTorque==ref.maxTorque,
    'free visit kept the power reference from before the odometer was restored')
   assert(fresh.torqueCurve==curve and reads==prior+1,'restore must reuse the scaled curve and refresh once')
  end
  local last=reads
  travel.apply(nil,nil,1,false)
  P.updateGFX(.016)
  assert(reads==last,'a frame without conditions changed power')
  extensions.raceprepPower=nil
  travel.apply(nil,nil,1,{wear=1})
  assert(fresh.wear==1,'travel still restores stock car conditions without native tuning')
  print('PASS restored conditions refresh only the scaled native engine on a free visit')
end
print('PASS: cached native scales, no compounding, policy replacement, tuning range and unchanged electric motors')
