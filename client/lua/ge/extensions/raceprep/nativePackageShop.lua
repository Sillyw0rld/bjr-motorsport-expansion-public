-- SPDX-License-Identifier: AGPL-3.0-or-later
local packages=require('common/raceprep/nativePackages')
local M={}
local folder='/mods/unpacked/ascensionnativepackages/vehicles/'
function M.generate(model,read)
 local p=packages.pilots[model]
 local parts={}
 for name,o in pairs(packages.options) do
  if o.model==model then
   local filename=o.stage and p.ecuFile or p.intakeFile
   local definitions=read('/vehicles/'..model..'/'..filename..'.jbeam')
   local source=definitions and definitions[o.source]
   if source and type(source.slotType)=='string' then
    local part=deepcopy(source)
    part.information=deepcopy(part.information or {})
    part.information.name=o.title
    part.information.description=o.stage and 'Complete native engine package. Uses the factory engine power ceiling.' or 'Single charger. Requires verified upgraded cooling.'
    part.information.value=o.price
    if o.stage==3 then
     local id=packages.internals(model)
     part.information.description='Includes a reinforced rotating assembly. The fitted drivetrain can still limit torque.'
     part.slots2=part.slots2 or {{'name','allowTypes','denyTypes','default','description'}}
     table.insert(part.slots2,{id,{id},{},id,'Built internals',{coreSlot=true}})
     parts[id]={slotType=id,information={name='Stage 3 built internals',value=packages.internalsPrice,
      description='Reinforced rods, pistons and crankshaft for the Stage 3 package.'}}
    end
    if o.charger then
     local donor=read('/vehicles/'..p.deviceFile..'.jbeam')
     local device=donor and donor[p.devicePart]
     part.rpParityDevice=device and deepcopy(device[o.charger])
     if not part.rpParityDevice then part=nil end
    end
    if part then parts[name]=part end
   end
  end
 end
 return parts
end
local function same(a,b)
 if a==b then return true end
 if type(a)~='table' or type(b)~='table' then return false end
 for k,v in pairs(a) do if not same(v,b[k]) then return false end end
 for k in pairs(b) do if a[k]==nil then return false end end
 return true
end
function M.start()
 local changes={}
 for model in pairs(packages.pilots) do
  local parts=M.generate(model,jsonReadFile)
  local dir=folder..model..'/raceprep'
  local virtual='/vehicles/'..model..'/raceprep/rp_native_packages.jbeam'
  local path=dir..'/rp_native_packages.jbeam'
  local exists=FS:fileExists(path)
  if next(parts) then
   local encoded=jsonEncode(parts)
   if not exists or not same(jsonReadFile(path),jsonDecode(encoded)) then
    FS:directoryCreate(dir,true)
    assert(writeFile(path,encoded),'Could not write native engine packages')
    changes[#changes+1]={filename=virtual,type=exists and 'modified' or 'added'}
   end
  elseif exists then
   FS:removeFile(path)
   changes[#changes+1]={filename=virtual,type='deleted'}
  end
 end
 return changes
end
-- Recompile the proposed tree. Cooling can change in a different slot, and
-- factory boost can arrive through a part which is not named "turbo".
function M.checkTree(id,d,tree)
 if not (d.vdata and packages.pilots[d.vdata.model]) then return end
 local function has(node)
  if packages.options[node.chosenPartName] then return true end
  for _,child in pairs(node.children or {}) do if has(child) then return true end end
 end
 if not has(tree) then return end
 local cfg=deepcopy(d.config)
 cfg.parts=nil;cfg.partsTree=tree
 local ok,bundle=pcall(require('jbeam/loader').loadJbeam,id,nil,d.vdata.directoriesLoaded,cfg)
 local vd=ok and bundle and bundle.vdata
 if not vd then return 'Native engine package failed to compile.' end
 if vd.model=='bolide' and d.vdata.rpParityECU==3 and not d.vdata.rpParityDevice and vd.rpParityECU==3 and vd.rpParityDevice then
  return 'This blower reduces power on the naturally aspirated Stage 3 build. Keep the race intake.'
 end
 if vd.rpParityECU==3 then
  local installed=false
  for _,name in pairs(vd.activeParts) do
   if name==packages.internals(vd.model) then installed=true; break end
  end
  if not installed and not vd.rpParityStageUnavailable then return 'Stage 3 requires built internals.' end
 end
 if vd.rpParityStageUnavailable then return vd.rpParityStageUnavailable end
 if vd.rpParityRejected then return vd.rpParityRejected end
 if not vd.rpParityStage then return 'Requested native engine package was not fitted.' end
 local function matched(node)
  local n=node.chosenPartName
  if packages.options[n] then
   local found=false
   for _,part in pairs(vd.activeParts or {}) do if part==n then found=true;break end end
   if not found then return false end
  end
  for _,child in pairs(node.children or {}) do if not matched(child) then return false end end
  return true
 end
 if not matched(tree) then return 'Requested native engine part is missing.' end
 if vd.rpParityECU and d.vdata.rpParityECU and vd.rpParityECU<d.vdata.rpParityECU then
  return 'A higher stage is already fitted. Restore the stock ECU before choosing a lower stage.'
 end
 if vd.rpParityECU and (vd.rpParityECU~=d.vdata.rpParityECU or
     (not vd.rpParityDevice)~=(not d.vdata.rpParityDevice)) then
  return require('ge/extensions/raceprep/nativeStageFits').check(vd)
 end
end
return M
