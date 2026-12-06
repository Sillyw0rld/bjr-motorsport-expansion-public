-- SPDX-License-Identifier: AGPL-3.0-or-later
package.path='client/lua/?.lua;client/lua/?/init.lua;'..package.path
local mounted,bjr=false,false
local ops={}
local car={getID=function()return 77 end,
 queueLuaCommand=function(_,cmd) ops[#ops+1]=cmd end,
 getPosition=function()return {x=0,y=0,z=0}end,
 getDirectionVectorUp=function()return {x=0,y=0,z=1}end,
 getNodePosition=function()return {x=0,y=0,z=0}end}
getObjectByID=function()return car end
getAllVehicles=function()return {car}end
FS={fileExists=function(_,path)
 if path:find('beamjoy',1,true) then return bjr end
 return mounted and path:find('luukstyrethermalsandwear',1,true)~=nil
end}
log=function()end
local road=dofile('client/lua/ge/extensions/roadTemperature.lua')
road.onExtensionLoaded()
road.onVehicleSpawned(77)
assert(#ops==0,'no KTS means no bridge load')
mounted=true
road.onExtensionLoaded()
road.onVehicleSpawned(77)
assert(#ops==2 and ops[1]=='extensions.load("raceprepKTS")' and ops[2]==ops[1])
bjr=true
road.onVehicleSpawned(77)
assert(#ops==2,'BJR retains its existing bridge lifecycle')
bjr=false
package.loaded['ge/extensions/raceprep/platform']={get=function()return nil end,isBJR=function()return bjr end}
package.loaded['ge/extensions/raceprep/rubberSurface']={wet=false,update=function()end}
be={getObjectByID=function()return car end,getObjectCount=function()return 0 end}
core_vehicle_manager={getVehicleData=function()
 return {vdata={wheels={{name='FL',node1=1,node2=2,radius=1}}}}
end}
local rubber=dofile('client/lua/ge/extensions/raceprep/rubberLine.lua')
local function exercise()
 rubber.configure({enabled=true},0)
 rubber.onWheels(77,{patched=true,instance='stock',wheels={FL={id=0,road=true}}})
 rubber.update(.25)
 local cmd=ops[#ops]
 assert(cmd:find('extensions.raceprepKTS',1,true) and cmd:find('setRubberGrip',1,true)
  and not cmd:find('luukstyrethermalsandwear',1,true),'rubber write routes only through bridge')
 rubber.restore()
 assert(ops[#ops]:find('extensions.raceprepKTS',1,true),'rubber reset routes only through bridge')
 return cmd:match('setRubberGrip%((%b{})%)')
end
local single=exercise()
bjr=true
assert(single and exercise()==single,'BJR wheel payload unchanged')
print('PASS: single-player startup and stock rubber dispatch, BJR payload parity')
