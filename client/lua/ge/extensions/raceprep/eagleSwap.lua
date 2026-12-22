-- SPDX-License-Identifier: AGPL-3.0-or-later
-- The owned adapter occupies an empty accessory slot. The original engine, its
-- settings and parts stay in the saved tree even when the export is unmounted.
local M={}
M.id='rp_bastion_eagle_44e86a96'
M.slot='bastion_mod'
M.model='eagle_musc_le'
M.digest='44e86a96de97fd9f06a8eb07bf2de6332669a70a7630e1a5d39dc1158ddb3353'
M.engine='Camso_Engine_c02f4'
M.bank='C02F49B54CF6BF5D8B0EBF883263CE76'
local root='/vehicles/eagle_musc_le/'
local preset=root..'41309.pc'
local shopFits=setmetatable({},{__mode='k'})
local archive,denied,donor,stock,visual
local carrier='/mods/unpacked/ascensioneagle/vehicles/bastion/raceprep/rp_eagle.jbeam'
local function reason(message) denied=message;return nil,message end
function M.reset()
 archive,denied,donor,stock,visual=nil,nil,nil,nil,nil
 shopFits=setmetatable({},{__mode='k'})
end
local function owner(path)
 local manager=extensions and extensions.core_modmanager
 if not manager then return end
 local origin=FS.getOriginArchivePathRelative and FS:getOriginArchivePathRelative(path)
 if not origin and FS.getFileOriginInfo then
  local info=FS:getFileOriginInfo(path)
  origin=info and info.archivePath
 end
 local mod=origin and manager.getModFromOriginArchivePath(origin)
 if mod and mod.active~=false and not mod.unpackedPath then return mod.fullpath end
end
function M.verify(path,hash,owners,wavs,resolve)
 resolve=resolve or owner
 if not path or not path:lower():match('^/mods/.+%.zip$') then return nil,'Install and enable the original Eagle export.' end
 if hash(path)~=M.digest then return nil,'Eagle archive changed. This revision has no approved adapter.' end
 for _,member in ipairs(owners) do
  if resolve(member)~=path then return nil,'Missing or overridden Eagle file: '..member end
 end
 if not wavs then return nil,'Eagle exhaust samples are unavailable.' end
 return path
end
-- The VFS lists our generated upgrades beside the export. Exempt only
-- files under the generator's own mount whose content and input match.
local generated='/mods/unpacked/ascensiongenerated'
local function generatedPart(file,state)
 if not file:match('^/vehicles/eagle_musc_le/raceprep/[%w_%-]+%.jbeam$') then return false end
 local cars=state and state.inputs and state.inputs.cars
 local input=cars and cars[M.model]
 local expected=state and state.outputs and state.outputs[file:sub(2)]
 if not input or input.sha256~=M.digest or not expected or not FS.getFileRealPath then return false end
 local source=FS:getFileRealPath(file)
 if not source or source~=FS:getFileRealPath(generated..file) then return false end
 local bytes=readFile(file)
 return bytes and require('ge/extensions/raceprep/generator/sha256').hex(bytes)==expected
end
function M.archive()
 if archive or denied then return archive,denied end
 local path=owner(preset)
 if not path then return reason('Install and enable the original Eagle export.') end
 local blend='/art/sound/blends/'..M.bank..'.sfxBlend2D.json'
 local files={}
 local state=jsonReadFile(generated..'/generation-state.json')
 for _,file in ipairs(FS:findFiles(root,'*.jbeam',-1,true,false)) do
  if not generatedPart(file,state) then files[#files+1]=file end
 end
 for _,p in ipairs({preset,root..'eng_c02f4/camso_engine_c02f4.jbeam',blend}) do files[#files+1]=p end
 local samples=jsonReadFile(blend)
 local count=0
 for _,layer in ipairs(samples and samples.samples or {}) do
  for _,sample in ipairs(layer) do files[#files+1]='/'..sample[1];count=count+1 end
 end
 archive,denied=M.verify(path,function(p)
  if FS:hashFileSHA1(p)~='217980ec8a5d88f14fd9ebd24f0f1f2ee6270da9' then return end
  local bytes=readFile(p)
  return bytes and require('ge/extensions/raceprep/generator/sha256').hex(bytes)
 end,files,count>0)
 return archive,denied
end
local function enabled()
 local settings=jsonReadFile('/settings/ascension/dev.json') or {}
 if settings.bastionEaglePilot~=nil then return settings.bastionEaglePilot==true end
 return require('ge/extensions/raceprep/frontend').isCareer()
end
function M.ratingSource()
 return enabled() and M.archive() and M.digest or 'original'
end
function M.start()
 M.reset()
 local exposed=enabled() and M.archive()~=nil
 local part={slotType=M.slot,information={name='Eagle V8 conversion (Bastion Sport manual)',value=3500,
  description='Installed Eagle engine and exhaust. Requires the ultra radiator.',isAuxiliary=not exposed}}
 local output=jsonEncode({[M.id]=part})
 local previous=readFile(carrier)
 if previous~=output then
  FS:directoryCreate(carrier:match('^(.+)/'),true)
  assert(writeFile(carrier,output),'Could not prepare Eagle conversion adapter')
  return {{filename='/vehicles/bastion/raceprep/rp_eagle.jbeam',type=previous and 'modified' or 'added'}}
 end
 return {}
end
local function has(v,part)
 for _,name in pairs(v.activeParts or {}) do if name==part then return true end end
 return false
end
local function compile(id,model,name)
 local dir='/vehicles/'..model..'/'
 local cfg=assert(jsonReadFile(dir..name..'.pc'))
 return assert(require('jbeam/loader').loadJbeam(id,nil,{dir,'/vehicles/common/'},cfg)).vdata
end
local factorySources={
 ['/vehicles/bastion/bastion_differential_R.jbeam']='bdf888722d7a7b2f9df6586bad8a55b4f5b246ec',
 ['/vehicles/bastion/bastion_driveshafts.jbeam']='1cf9751280fd9be297d3873cb04463cb582b584e',
 ['/vehicles/bastion/bastion_enginemounts.jbeam']='faec53ae4837ab65a9e3a88d7517c362249fbddf',
 ['/vehicles/bastion/bastion_exhaust.jbeam']='38fa6f73fdbabf35e8ae569646ca3a8d293c0816',
 ['/vehicles/bastion/bastion_radiator.jbeam']='a5e2d00daf0630526286c37d5a5732c1a62a33e9',
 ['/vehicles/bastion/bastion_transmission.jbeam']='6e256231231ac7bcefff171453d6c416dbc1066b',
 ['/vehicles/bastion/sport_M.pc']='33888cf65892e4be6e539a4b689ead6f15097809',
 ['/vehicles/common/engines/bastion/bastion_engine_v6.jbeam']='92eb8a7a6db13021f64ef75765025ea8afff2b8e',
 ['/vehicles/common/engines/bastion/bastion_engine_v8_small.jbeam']='1d42371de8e8a3f540c595bd47f76dbec39e34de',
}
local function reference(id)
 if not donor then
  local ok,v=pcall(compile,id,M.model,'41309')
  if not ok or not has(v,M.engine) or not v.mainEngine or not v.soundConfigExhaust or v.soundConfigExhaust.sampleName~=M.bank then
   return nil,'Installed Eagle engine or exhaust did not compile.'
  end
  donor=v
 end
 if not stock then
  for path,sum in pairs(factorySources) do
   if FS:hashFileSHA1(path)~=sum then return nil,'Bastion recipient revision changed: '..path end
  end
  local ok,v=pcall(compile,id,'bastion','sport_M')
  if not ok then return nil,'Original Bastion Sport manual could not be verified.' end
  stock=v
 end
 return donor
end
local function block(v)
 local nodes,total,x,y,z={},0,0,0,0
 for _,i in ipairs(v.mainEngine.engineBlock._engineGroup_nodes) do
  local n=v.nodes[i];local mass=n.nodeWeight
  nodes[#nodes+1]=n;total=total+mass
  x=x+n.pos.x*mass;y=y+n.pos.y*mass;z=z+n.pos.z*mass
 end
 return nodes,total,{x=x/total,y=y/total,z=z/total}
end
local function match(v,ref)
 -- Stock paint/trim is immaterial. Require the recipient engine, all of
 -- its fitted children, its exact manual driveline and the original mounts.
 for path,name in pairs(ref.activeParts) do
  if path:find('/bastion_engine/',1,true) or path:match('bastion_[^/]*shaft') or path:match('bastion_differential') or path:match('bastion_finaldrive') then
   if v.activeParts[path]~=name then return false end
  end
 end
 for path,name in pairs(v.activeParts) do
  if path:find('/bastion_engine/',1,true) and ref.activeParts[path]~=name then return false end
 end
 return has(v,'bastion_engine_v8') and has(v,'bastion_transmission_6M') and has(v,'bastion_flywheel')
end
local function eligible(v,d,ref)
 if not match(v,ref) then return 'Requires the original Bastion Sport manual engine tree and RWD driveline.' end
 local e,source=v.mainEngine,d.mainEngine
 if not has(v,'bastion_radiator_ultra') or e.radiatorArea*e.radiatorEffectiveness<source.radiatorArea*source.radiatorEffectiveness then return 'Requires the Bastion ultra high performance radiator.' end
 -- The Battlehawk manual uses the same 6M, flywheel, rear differential
 -- and shafts at 1020 Nm. Account for the Sport's shorter 3.07 final drive.
 local rawPeak=0
 for _,point in ipairs(source.torque or {}) do
  rawPeak=math.max(rawPeak,tonumber(point[2]) or 0)
 end
 if rawPeak<=0 or rawPeak*3.07>1020*2.81*.95 then return 'Insufficient factory driveline torque reserve.' end
 for _,section in ipairs({'gearbox','clutch'}) do
  for _,key in ipairs({'maxInputTorque','torqueCapacity','lockTorque'}) do
   local cap=tonumber((v[section] or {})[key])
   if cap and cap>0 and cap<rawPeak then return 'Insufficient fitted driveline capacity.' end
  end
 end
 if e.requiredEnergyType~=source.requiredEnergyType then return 'Incompatible fuel.' end
 return require('ge/extensions/raceprep/vanillaConversions').wheelProblem(v,'RWD')
end
local transferred={}
for key in ('torque torqueModExhaust torqueModIntake torqueModMult inertia friction dynamicFriction engineBrakeTorque idleRPM idleRPMRoughness idleRPMStartCoef idleRPMStartRate maxRPM revLimiterRPM revLimiterType revLimiterRPMDrop revLimiterCutTime revLimiterSmoothOvershootRPM starterTorque starterMaxRPM starterSample starterSampleExhaust starterVolume starterVolumeExhaust shutOffSampleEngine shutOffSampleExhaust shutOffVolumeEngine shutOffVolumeExhaust burnEfficiency engineBlockMaterial engineBlockAirCoolingEfficiency maxTorqueRating maxOverTorqueDamage cylinderWallTemperatureDamageThreshold headGasketDamageThreshold pistonRingDamageThreshold connectingRodDamageThreshold'):gmatch('%S+') do transferred[#transferred+1]=key end

-- A renderer must resolve every material and texture before replacing the
-- native visuals. Retain each donor-authored transform, including export scale.
local function meshAvailable()
 if visual~=nil then return visual end
 if not (scenetree and loadJsonMaterialsFile) then return false end
 local file=root..'41309.materials.json'
 if owner(file)~=archive or owner(root..'41309/41309_mesh.dae')~=archive then return false end
 local mats=jsonReadFile(file) or {}
 for i=79,106 do
  local name='material_'..i..'_41309';local m=mats[name]
  if not m or m.mapTo~=name then return false end
  local previous=scenetree.findObject(name)
  if previous and (not previous.getFileName or tostring(previous:getFileName()):lower():gsub('^/','')~=file:lower():sub(2)) then return false end
  for _,stage in pairs(m.Stages or {}) do
   for _,value in pairs(stage) do
    if type(value)=='string' and value:lower():match('%.dds$') and owner(root..value:lower())~=archive then return false end
   end
  end
 end
 loadJsonMaterialsFile(file)
 for i=79,106 do if not scenetree.findObject('material_'..i..'_41309') then return false end end
 visual=true;return true
end
function M.meshDirectories(dirs)
 -- Rating and shop projections may already include the mounted donor.
 for _,dir in ipairs(dirs) do if dir==root then return dirs end end
 local copy=deepcopy(dirs)
 copy[#copy+1]=root
 return copy
end
local function fitMesh(v,d,center,from)
 for _,f in pairs(d.flexbodies) do
  if f.mesh=='41309_engine14' then
   for _,base in pairs(v.flexbodies) do
    if base.mesh=='bastion_v8_block' then
     local items,n={},0
     for _,body in pairs(v.flexbodies) do
      if body~=base and not (body.partOrigin=='bastion_engine_v8' or body.partOrigin=='bastion_v8_intake' or body.partOrigin=='bastion_v8_exhmanifold') then
       items[n]=body;body.cid=n;n=n+1
      end
     end
     local new=deepcopy(f);new.cid=n;new._group_nodes=deepcopy(base._group_nodes)
     for _,axis in ipairs({'x','y','z'}) do new.pos[axis]=new.pos[axis]+center[axis]-from[axis] end
     items[n]=new;v.flexbodies=items
     v.directoriesLoaded=M.meshDirectories(v.directoriesLoaded)
     return true
    end
   end
  end
 end
end
function M.apply(id,v)
 if v.model~='bastion' or not has(v,M.id) then return end
 local path,why=M.archive()
 if not path then v.rpEagleStatus=why;return end
 if not enabled() then v.rpEagleStatus='Eagle conversion disabled. The original engine is fitted.';return end
 local d,problem=reference(id)
 if not d then v.rpEagleStatus=problem;return end
 problem=eligible(v,d,stock)
 if problem then v.rpEagleStatus=problem;return end
 local nodes,mass,center=block(v)
 local _,target,from=block(d)
 local e=v.mainEngine
 for _,key in ipairs(transferred) do e[key]=deepcopy(d.mainEngine[key]) end
 e.soundConfig=d.mainEngine.soundConfig
 v.soundConfig=deepcopy(d.soundConfig)
 e.soundConfigExhaust='soundConfigExhaust';v.soundConfigExhaust=deepcopy(d.soundConfigExhaust)
 -- Keep native block connectivity, reaction nodes, exhaust outlets and gearbox.
 for _,node in ipairs(nodes) do node.nodeWeight=node.nodeWeight*target/mass end
 v.rpEagleAppearance='original engine appearance'
 v.rpEagleVisualReason='Donor flexmesh or its materials have not resolved on this renderer.'
 if meshAvailable() and fitMesh(v,d,center,from) then v.rpEagleAppearance='Eagle donor mesh';v.rpEagleVisualReason=nil end
 v.rpEagleActive=M.digest
end
-- Chassis odometer and drivetrain service continue while the other engine is
-- in storage. Keep each engine's elapsed wear distance relative to that clock.
local function stash(v)
 local cm=v.AscensionWearCounted or 0
 local result={used=cm-(v.AscensionWearOffset or 0),factor=v.AscensionWearCond,loss=v.AscensionWearLoss,oil=v.AscensionServiceOil}
 for _,key in ipairs({'AscensionWearSvc','AscensionServiceNotice','AscensionServiceFailed'}) do
  local current=v[key] or {}
  result[key]={oil=current.oil,coolant=current.coolant}
 end
 return result
end
function M.switchCondition(v,want)
 local record=v.AscensionEagle
 if not record then
  if want~='eagle' then return end
  record={version=1,source=M.digest,mode='original'};v.AscensionEagle=record
 end
 if record.mode==want then return end
 record[record.mode]=stash(v)
 local stored=record[want] or {used=0,factor=1,loss=0,AscensionWearSvc={oil=0,coolant=0}}
 v.AscensionWearOffset=(v.AscensionWearCounted or 0)-stored.used
 v.AscensionWearCond,v.AscensionWearLoss,v.AscensionServiceOil=stored.factor,stored.loss,stored.oil
 for _,key in ipairs({'AscensionWearSvc','AscensionServiceNotice','AscensionServiceFailed'}) do
  v[key]=v[key] or {}
  for _,item in ipairs({'oil','coolant'}) do v[key][item]=(stored[key] or {})[item] end
 end
 record.mode=want
end
function M.observedCondition(v,vd)
 if not (v.AscensionEagle and vd and vd.model=='bastion') then return end
 local node=v.config and v.config.partsTree and v.config.partsTree.children[M.slot]
 -- A shopping preview may have a different accessory than the owned car.
 if has(vd,M.id)~=(node~=nil and node.chosenPartName==M.id) then return end
 M.switchCondition(v,vd.rpEagleActive==M.digest and 'eagle' or 'original')
end
function M.ratingParts(v,parts)
 if v.rpEagleStatus or v.rpEagleActive then
  local effective=deepcopy(parts)
  effective['/ascension/eagleSource']=v.rpEagleActive or 'original'
  -- Prior ratings include a saved native power scale for the recipient.
  if v.rpEagleActive then effective['/ascension/eagleCurve']='donor-v1' end
  return effective
 end
 return parts
end
-- Some graphics backends accept material registration but fail to create a
-- flexmesh. Rebuild that vehicle once with the original block in that case.
function M.checkRendered(id)
 local data=core_vehicle_manager and core_vehicle_manager.getVehicleData(id)
 local v=data and data.vdata
 if not v or v.rpEagleAppearance~='Eagle donor mesh' then return end
 local car=be and be:getObjectByID(id)
 if not car or not car.getFlexmesh then return end
 for _,body in pairs(v.flexbodies or {}) do
  if (body.originalMesh or body.mesh)=='41309_engine14' and body.fid and body.fid>=0 and car:getFlexmesh(body.fid) then return end
 end
 visual=false
 log('W','ascensionEagle','Eagle flexmesh unavailable; restoring original engine appearance on vehicle '..id)
 car:respawn(serialize(data.config))
end
function M.validateTree(id,d,tree)
 if not d or not d.vdata or d.vdata.model~='bastion' then return end
 local marker=tree.children and tree.children[M.slot]
 if not marker or marker.chosenPartName~=M.id then return end
 local cfg=deepcopy(d.config);cfg.parts=nil;cfg.partsTree=tree
 local ok,b=pcall(require('jbeam/loader').loadJbeam,id,nil,d.vdata.directoriesLoaded,cfg)
 if not ok or not b or not b.vdata then return 'Eagle conversion could not compile.' end
 if b.vdata.rpEagleActive~=M.digest then return b.vdata.rpEagleStatus or 'Eagle adapter was not fitted.' end
 return nil,b.vdata.rpEagleAppearance
end
local function radiator(tree,path)
 for k,child in pairs(tree.children or {}) do
  path[#path+1]=k
  if k=='bastion_radiator' then return child,deepcopy(path) end
  local found,where=radiator(child,path)
  if found then return found,where end
  path[#path]=nil
 end
end
function M.change(d,name)
 if not d or d.vdata.model~='bastion' or (name~='' and name~=M.id) then return nil,'Unknown conversion.' end
 local tree=deepcopy(d.config.partsTree)
 local marker=tree.children[M.slot]
 if marker and marker.chosenPartName and marker.chosenPartName~='' and marker.chosenPartName~=M.id then return nil,'Additional modification slot is occupied.' end
 tree.children[M.slot]={chosenPartName=name,children={}}
 local changes={}
 if name==M.id then
  local node,path=radiator(tree,{})
  if not node then return nil,'Bastion radiator slot missing.' end
  if node.chosenPartName~='bastion_radiator_ultra' then
   if node.chosenPartName~='bastion_radiator_large' then return nil,'Requires the Sport or ultra radiator.' end
   changes[1]={path=path,name='bastion_radiator_ultra',old=node.chosenPartName,kind='radiator'}
   node.chosenPartName='bastion_radiator_ultra';node.children={}
  end
 end
 return tree,nil,{changes=changes,drive='RWD',eagle=true}
end
function M.row(d,available,id)
 if not (d.vdata and d.vdata.model=='bastion') then return end
 local fitted=has(d.vdata,M.id)
 if not fitted and (not enabled() or not M.archive() or not available[M.id]) then return end
 local node=d.config.partsTree.children[M.slot]
 if node and node.chosenPartName and node.chosenPartName~='' and node.chosenPartName~=M.id then return end
 local tree,why,plan=M.change(d,M.id)
 if not fitted and not tree then return end
 local appearance=d.vdata.rpEagleAppearance
 if not fitted then
  local checked=shopFits[d.vdata]
  if not checked then
   local problem,look=M.validateTree(id,d,tree)
   checked={problem=problem,look=look};shopFits[d.vdata]=checked
  end
  if checked.problem then return end
  appearance=checked.look
 end
 local title='Eagle V8 · '..(appearance or 'original engine appearance')
 return {group='conversion',eagleConversion=true,path={M.slot},slot=M.slot,title='Eagle V8 conversion',
  current=fitted and M.id or '',options={{name='',title='Original Bastion engine'},
   {name=M.id,title=title,included=plan and plan.changes,tooltip=why or d.vdata.rpEagleStatus or 'Includes the ultra radiator if needed. Keep the original Eagle Musc-LE export installed to use this engine.',rule={kind='engineConversion'}}}}
end
return M
