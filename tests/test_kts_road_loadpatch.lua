-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
local path='lua/vehicle/extensions/auto/luukstyrethermalsandwear'
local source=arg and arg[1] or 'client'
local file=source..'/lua/vehicle/extensions/auto/raceprepKtsRoadLoad.lua'
local known='2514b8f99cf8fabb7538ea4e897c32c5455027e69886c79af67a319d02b4961e'
local shaKey='common/raceprep/sha256'
local air,mail,digest,reads=287.5,nil,known,0
local lines={}
log=function(_,_,text) lines[#lines+1]=text end
FS={fileExists=function(_,p) return p=='/'..path..'.lua' end}
obj={getEnvTemperature=function()return air end,
 getLastMailbox=function(_,k) assert(k=='ktsRoadTempC');return mail end}
local fixture=[[
local ENV_TEMP,ROAD_TEMP
local ROAD_TEMP_OFFSET_C=-3
return { read=function(ambientC)
    ENV_TEMP = ambientC
    ROAD_TEMP = ambientC + ROAD_TEMP_OFFSET_C
    return ENV_TEMP,ROAD_TEMP
end }
]]
local payload=fixture
readFile=function(p) assert(p=='/'..path..'.lua');reads=reads+1;return payload end
package.preload[shaKey]=function() return {hex=function()return digest end} end
local function read(kts,wantAir,wantRoad)
 local gotAir,gotRoad=kts.read(air-273.15)
 assert(math.abs(gotAir-wantAir)<1e-8 and math.abs(gotRoad-wantRoad)<1e-8,
   ('ENV %s, road %s'):format(gotAir,gotRoad))
 assert(obj:getEnvTemperature()==air,'native non-KTS caller is unchanged')
end
local loader=function() return assert(loadstring(fixture,'@'..path..'.lua'))() end
table.insert(package.loaders,2,function(name)
 if name==path then return loader end
end)
local registrations,unloads=0,0
extensions={}
function extensions.loadAtRoot(key,root)
 assert(key==path and root=='')
 if not extensions.luukstyrethermalsandwear then
  registrations=registrations+1
  extensions.luukstyrethermalsandwear=require(key)
 end
 return 'luukstyrethermalsandwear',extensions.luukstyrethermalsandwear
end
function extensions.unload(name)
 assert(name=='luukstyrethermalsandwear')
 unloads=unloads+1
 package.loaded[path]=nil
 extensions[name]=nil
end
local function countLoaded()
 local count=0
 for _,line in ipairs(lines) do
  if line=='KTS in-memory road-only patch loaded' then count=count+1 end
 end
 return count
end
local current=dofile(file)
current.onExtensionLoaded()
assert(type(package.preload[path])=='function')
local _,kts=extensions.loadAtRoot(path,'')
current.onVehicleLoaded()
assert(current.isActive() and package.preload[path]==nil and countLoaded()==1 and unloads==0)
assert(debug.getinfo(kts.read,'S').source=='@'..path..'.lua')
local n=reads
current.onExtensionLoaded();assert(reads==n,'loader must not stack')
local nativeC=air-273.15
current.updateGFX()
read(kts,nativeC,nativeC-3)
assert(lines[#lines]:find('no modeled road value',1,true))
for _,road in ipairs({37,12,48,0}) do
 mail=tostring(road);current.updateGFX();read(kts,nativeC,road)
end
mail='off';current.updateGFX();read(kts,nativeC,nativeC-3)
mail=48;current.updateGFX()
current.onExtensionUnloaded()
assert(not current.isActive() and package.preload[path]==nil)
read(kts,nativeC,nativeC-3)
extensions.unload('luukstyrethermalsandwear')
lines={}
local _,stock=extensions.loadAtRoot(path,'')
local before,release=registrations,unloads
current=dofile(file)
extensions.raceprepKtsRoadLoad=current
current.onExtensionLoaded()
assert(package.preload[path]==nil and package.loaded[path]==stock)
current.onVehicleLoaded()
kts=extensions.luukstyrethermalsandwear
assert(kts~=stock and current.isActive() and package.preload[path]==nil)
assert(countLoaded()==1 and registrations==before+1 and unloads==release+1)
current.onVehicleLoaded();current.onExtensionLoaded()
assert(countLoaded()==1 and registrations==before+1 and unloads==release+1)

-- BJR uses this adapter for the seated player's setter. The shared loader
-- also receives the GE mailbox for the rest of the field.
local bridge=dofile(source..'/lua/vehicle/extensions/raceprepKTS.lua')
mail=''
assert(bridge.setRoadTemperature(48))
read(kts,nativeC,48)
mail='37.00';current.updateGFX();read(kts,nativeC,37)
assert(bridge.setRoadTemperature(65));read(kts,nativeC,37)
mail='off';current.updateGFX();read(kts,nativeC,nativeC-3)
current.onExtensionUnloaded()
read(kts,nativeC,nativeC-3)
extensions.unload('luukstyrethermalsandwear')
extensions.raceprepKtsRoadLoad=nil
package.loaded[path]=nil
digest='unsupported';lines={}
current=dofile(file);current.onExtensionLoaded()
assert(not current.isActive() and package.preload[path]==nil)
assert(#lines==1 and lines[1]:find('source hash not supported',1,true))
read(require(path),nativeC,nativeC-3)
local function fallback(bytes,why)
 package.loaded[path]=nil;digest=known;lines={};payload=bytes
 local m=dofile(file);m.onExtensionLoaded()
 assert(not m.isActive() and package.preload[path]==nil)
 assert(#lines==1 and lines[1]:find(why,1,true))
 read(require(path),nativeC,nativeC-3)
end
fallback('return {}','expected one exact source anchor')
fallback(fixture..'\n--[[\n'..fixture..'\n]]','expected one exact source anchor')
fallback(fixture..'\nthis is not valid Lua','compile failed')
package.loaded[path]=nil;lines={}
payload="error('fixture chunk failed')\n"..fixture
current=dofile(file);current.onExtensionLoaded()
read(require(path),nativeC,nativeC-3)
assert(not current.isActive() and package.preload[path]==nil)
assert(#lines==1 and lines[1]:find('patched chunk failed',1,true))
print('PASS: both startup orders, exactly one patch, mailbox and BJR player setter, native ambient and stock fallback')
