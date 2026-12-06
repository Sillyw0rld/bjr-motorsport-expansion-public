-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Vehicle extension preload with a startup handoff for KTS-first mounts. Never writes the source or the archive.
local M={}
local name='luukstyrethermalsandwear'
local path='lua/vehicle/extensions/auto/'..name
local sourcePath=path..'.lua'
local roadKey='rpKtsModeledRoadC'
local tag='raceprepKtsRoadLoad'
local versions={
 ['2514b8f99cf8fabb7538ea4e897c32c5455027e69886c79af67a319d02b4961e']={
  anchor='    ENV_TEMP = ambientC\n    ROAD_TEMP = ambientC + ROAD_TEMP_OFFSET_C',
  replacement="    ENV_TEMP = ambientC\n    ROAD_TEMP = rawget(_G, 'rpKtsModeledRoadC') or (ambientC + ROAD_TEMP_OFFSET_C)",
 },
}
local preload,previous
local patchedModule,missingRoad
local pendingStock,pendingChunk
local directTemperature
local attempted=false

local function prepare(source,digest)
 if type(source)~='string' then return nil,'source unavailable' end
 local hash=digest(source)
 local patch=versions[hash]
 if not patch then return nil,'source hash not supported '..tostring(hash) end
 local first,last=source:find(patch.anchor,1,true)
 if not first or source:find(patch.anchor,first+1,true) then return nil,'expected one exact source anchor' end
 local replaced=source:sub(1,first-1)..patch.replacement..source:sub(last+1)
 local chunk,err=loadstring(replaced,'@'..sourcePath)
 if not chunk then return nil,'compile failed '..tostring(err) end
 return chunk
end

local function unhook()
 if preload and package.preload[path]==preload then package.preload[path]=previous end
 preload,previous=nil,nil
end

local function nativeLoader()
 -- Capture the regular loader before attaching the one-shot preload.
 for _, searcher in ipairs(package.searchers or package.loaders or {}) do
  local loader=searcher(path)
  if type(loader)=='function' then return loader end
 end
end

local function install(chunk)
 previous=package.preload[path]
 preload=function(...)
  unhook()
  local loaded,result=pcall(chunk,...)
  if loaded and type(result)=='table' then
   patchedModule=result
   log('I',tag,'KTS in-memory road-only patch loaded')
   return result
  end
  log('W',tag,'KTS stock: patched chunk failed '..tostring(result))
  local stock=assert(nativeLoader(),'stock KTS loader unavailable')
  return stock(...)
 end
 package.preload[path]=preload
end

function M.onExtensionLoaded()
 if attempted or not FS:fileExists('/'..sourcePath) then return end
 attempted=true
 if package.preload[path] then
  log('W', tag, 'KTS stock: existing preload belongs to another extension')
  return
 end
 local ok,chunk,reason=pcall(function()
  local sha=require('common/raceprep/sha256')
  return prepare(readFile('/'..sourcePath),sha.hex)
 end)
 if not ok or not chunk then
  log('W',tag,'KTS stock: '..tostring(ok and reason or chunk))
  return
 end
 local stock=rawget(extensions,name)
 if stock or package.loaded[path] then
  if type(stock)~='table' or stock~=package.loaded[path] then
   log('W',tag,'KTS stock: unexpected module identity')
   return
  end
  pendingStock,pendingChunk=stock,chunk
 else
  install(chunk)
 end
end

-- BeamNG invokes this after the entire VE auto directory has loaded and
-- before its first update. The pinned stock KTS has no onVehicleLoaded hook.
function M.onVehicleLoaded()
 local stock,chunk=pendingStock,pendingChunk
 pendingStock,pendingChunk=nil,nil
 if stock then
  if rawget(extensions,name)~=stock or package.loaded[path]~=stock
   or package.preload[path] or type(extensions.unload)~='function'
   or type(extensions.loadAtRoot)~='function' then
   log('W',tag,'KTS stock: module changed before startup handoff')
   return
  end
  extensions.unload(name)
  if rawget(extensions,name) or package.loaded[path] then
   log('W',tag,'KTS stock: could not release original module')
   return
  end
  install(chunk)
 end
 if not preload then return end
 local loaded,_,module=pcall(extensions.loadAtRoot,path,'')
 unhook()
 if loaded and type(module)=='table' then return end
 log('W',tag,'KTS stock: startup registration failed')
 patchedModule=nil
 if not rawget(extensions,name) then
  package.loaded[path]=stock
  pcall(extensions.loadAtRoot,path,'')
 end
end

function M.isActive()
 return patchedModule~=nil and package.loaded[path]==patchedModule
end

local function validTemperature(value)
 value=tonumber(value)
 if value and value==value and value>=-50 and value<=90 then return value end
end

function M.setRoadTemperature(value)
 directTemperature=validTemperature(value)
 if not M.isActive() then return false end
 M.updateGFX()
 return true
end

function M.updateGFX()
 if not M.isActive() then
  if patchedModule then rawset(_G,roadKey,nil);patchedModule=nil end
  return
 end
 local mailbox=obj:getLastMailbox('ktsRoadTempC')
 local value=validTemperature(mailbox)
 if mailbox==nil or mailbox=='' then value=directTemperature end
 if value==nil then
  if not missingRoad then log('I',tag,'KTS stock temperature: no modeled road value');missingRoad=true end
 else
  missingRoad=false
 end
 if rawget(_G,roadKey)~=value then rawset(_G,roadKey,value) end
end

function M.onExtensionUnloaded()
 unhook()
 rawset(_G,roadKey,nil)
 patchedModule,pendingStock,pendingChunk,directTemperature=nil,nil,nil,nil
end

return M
