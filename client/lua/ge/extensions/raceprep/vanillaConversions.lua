-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Local, installed-source performance conversions. Recipient geometry and powertrain connections stay in place.
local M={recipes={},prepared={}}
local lastReason={}
local function copy(v)
 if type(v)~='table' then return v end
 local n={};for k,x in pairs(v)do n[k]=copy(x)end;return setmetatable(n,getmetatable(v))
end
local folder='/mods/unpacked/ascensionvanillaconversions'
local recipeFile='/lua/ge/extensions/raceprep/career/vanilla-conversions.json'
local fields={}
for key in ('torque inertia friction dynamicFriction engineBrakeTorque burnEfficiency requiredEnergyType idleRPM maxRPM revLimiterRPM revLimiterType revLimiterCutTime revLimiterRPMDrop engineBlockMaterial engineBlockAirCoolingEfficiency maxTorqueRating maxOverTorqueDamage cylinderWallTemperatureDamageThreshold headGasketDamageThreshold pistonRingDamageThreshold connectingRodDamageThreshold torqueModExhaust torqueModMult torqueModIntake'):gmatch('%S+') do fields[key]=true end
local function overlay(dest,source,allowed)
 -- Apply replacement values before the source's relative modifiers.
 for k,v in pairs(source or {})do if k:sub(1,1)~='$' and (not allowed or allowed[k]) then dest[k]=copy(v) end end
 for k,v in pairs(source or {})do
  local op,key=k:match('^%$([+*])(.+)')
  if op and (not allowed or allowed[key]) and type(dest[key])=='number' and type(v)=='number' then
   if op=='+' then dest[key]=dest[key]+v else dest[key]=dest[key]*v end
  end
 end
end
local function block(part)
 local weight,group,total=0,nil,0
 local ids={}
 for _,r in ipairs(part.nodes or {})do
  if r[1]==nil then weight=r.nodeWeight or weight;group=r.engineGroup or group
  elseif type(r[2])=='number' then
   local props=r[5] or {};local g=props.engineGroup or group
   local selected=g=='engine_block'
   if type(g)=='table' then for _,v in ipairs(g)do if v=='engine_block'then selected=true end end end
   if selected then ids[r[1]]=props.nodeWeight or weight;total=total+ids[r[1]] end
  end
 end
 assert(total>0,'Missing block mass');return total,ids
end
function M.build(r,read,exists)
 local stock=read(r.stock);local donor=read(r.donor.engine)
 local physics={};overlay(physics,donor.mainEngine,fields)
 assert(type(physics.torque)=='table' and #physics.torque>=2,'Missing donor curve')
 local mods={}
 for _,ref in ipairs(r.donor.modifiers)do mods[#mods+1]=read(ref) end
 local turbo
 for _,part in ipairs(mods)do if part.turbocharger and part.mainEngine and part.mainEngine.turbocharger then turbo=copy(part.turbocharger) end end
 for _,part in ipairs(mods)do
  overlay(physics,part.mainEngine,fields)
  if turbo and part.turbocharger and not (part.mainEngine and part.mainEngine.turbocharger) then overlay(turbo,part.turbocharger) end
 end
 local sound,exhaust=copy(donor.soundConfig),copy(donor.soundConfigExhaust)
 local function resolves(c)
  return c and c.sampleName and exists('/'..(c.sampleFolder or 'art/sound/blends/'):gsub('^/','')..c.sampleName..'.sfxBlend2D.json')
 end
 if not (resolves(sound) and resolves(exhaust)) then sound,exhaust=nil,nil end
 local mass,weights=block(stock);local donorMass=block(donor)
 local active={stock=stock,physics=physics,turbo=turbo,weights=weights,massDelta=donorMass-mass,stockMass=mass,sound=sound,exhaust=exhaust}
 local clone=copy(stock)
 clone.information.name=r.donorModel..' performance conversion'
 clone.information.isAuxiliary=true
 clone.information.value=r.price or 3500
 clone.information.description='Performance conversion: the engine bay keeps its original look.'
 -- Only a successful compiled fit activates these data. Stock picker / stale drafts cannot bypass the check.
 clone.rpVanillaDonor={torque=copy(physics.torque)}
 local parts={[r.id]=clone}
 if r.donor.upgrade then
  local upgrade=read(r.donor.upgrade)
  active.upgrade=copy(physics);overlay(active.upgrade,upgrade.mainEngine,fields)
  local slot=r.id..'_internals'
  local option=r.id..'_heavy'
  local slots=clone.slots2 or clone.slots
  if clone.slots2 then slots[#slots+1]={slot,{slot},{},'','Donor internals'}
  else slots[#slots+1]={slot,'','Donor internals'} end
  parts[option]={slotType=slot,information={name='Heavy-duty donor internals',isAuxiliary=true,value=r.internalsPrice or 550}}
 end
 for id,spec in pairs(r.support and r.support.generated or {}) do
  local p=copy(read(spec.ref))
  for k,val in pairs(spec.changes or {}) do p[spec.section][k]=val end
  p.information.name=spec.title;p.information.value=spec.price
  parts[id]=p
 end
 return parts,active
end
local function identity(active)
 local names={}
 for _,n in pairs(active or {})do if type(n)=='string' then names[n]=true end end
 return names
end
local function criteria(r,f,fuel,cooling)
 if fuel~=r.donor.fuel then return 'Fuel type does not match.' end
 for _,limit in ipairs(f.limits)do if limit<r.donor.torque then return 'Clutch or converter torque capacity is insufficient.' end end
 if f.stockTorque*0.95<r.donor.torque then return 'Factory driveline torque evidence has insufficient reserve.' end
 if (cooling or f.cooling)<r.donor.cooling then return 'Radiator capacity is below the donor reference.' end
end
M.criteria=criteria
local function physical(r,v,f)
 for _,section in ipairs({'gearbox','clutch','torqueConverter'})do
  for _,key in ipairs({'maxInputTorque','torqueCapacity','lockTorque','lockupClutchTorque'})do
   local cap=(v[section] or {})[key]
   if type(cap)=='number' and cap>0 and cap<r.donor.torque then return 'Fitted driveline torque limit is insufficient.' end
  end
 end
 return M.wheelProblem(v,f.drive)
end
function M.wheelProblem(v,drive)
 local resolver=require('common/raceprep/driveline')
 for _,wheel in ipairs({'FL','FR','RL','RR'})do
  local expected=drive=='AWD' or drive=='4WD' or (wheel:sub(1,1)=='F' and drive=='FWD') or (wheel:sub(1,1)=='R' and drive=='RWD')
  local path=resolver.resolve(v.powertrain,v,{[wheel]=true},{mainEngine=true})
  if (path~=nil)~=expected then return 'Driven wheels do not match the verified layout.' end
 end
end
function M.reason(r,v)
 if not r or not v then return 'Vehicle data unavailable.' end
 local names=identity(v.activeParts)
 if not names[r.stock.name] and not names[r.id] then return 'Requires the surveyed recipient engine.' end
 local universe={}
 for _,f in ipairs(r.fits)do for _,n in ipairs(f.parts)do universe[n]=true end end
 local why='Gearbox, cooling or driven-wheel configuration has no factory fit evidence.'
 for _,f in ipairs(r.fits)do
  local required={};for _,n in ipairs(f.parts)do required[n]=true end
  local match=true
  for n in pairs(universe)do if names[n]~=required[n] then match=false;break end end
  if match then
   local e=v.mainEngine or {}
   local capacity=(tonumber(e.radiatorArea) or 0)*(tonumber(e.radiatorEffectiveness) or 0)
   why=criteria(r,f,e.requiredEnergyType,capacity) or physical(r,v,f)
   if not why then return nil end
  end
 end
 -- A certified gearbox/clutch combination may also fit another layout.
 -- Observe each driven wheel and the actual compiled limits again.
 for _,p in ipairs(r.support and r.support.plans or {}) do
  local match=names[p.radiator]
  for _,part in ipairs(p.parts) do match=match and names[part] end
  if match then
   local e=v.mainEngine or {}
   local f={drive=p.drive,limits={},stockTorque=p.stockTorque}
   local cap=(tonumber(e.radiatorArea) or 0)*(tonumber(e.radiatorEffectiveness) or 0)
   if not criteria(r,f,e.requiredEnergyType,cap) and not physical(r,v,f) then return nil end
  end
 end
 return why
end
function M.apply(v)
 local r=M.recipes[v.model];local a=r and M.prepared[v.model]
 if not a or not identity(v.activeParts)[r.id] or M.reason(r,v) then return end
 local e=v.mainEngine
 local heavy=identity(v.activeParts)[r.id..'_heavy']
 local physics=heavy and a.upgrade or a.physics
 for k in pairs(fields)do e[k]=copy(physics[k]) end
 e.turbocharger=a.turbo and 'rpVanillaTurbo' or nil
 v.rpVanillaTurbo=copy(a.turbo)
 e.supercharger=nil
 if a.sound then
  v.rpVanillaEngineSound=copy(a.sound);v.rpVanillaExhaustSound=copy(a.exhaust)
  e.soundConfig='rpVanillaEngineSound';e.soundConfigExhaust='rpVanillaExhaustSound'
 end
 for _,node in pairs(v.nodes or {})do
  local weight=a.weights[node.name]
  if weight then node.nodeWeight=node.nodeWeight+a.massDelta*weight/a.stockMass end
 end
end
local function engineNode(tree,slot,path)
 for id,child in pairs(tree.children or {})do
  local p={};for i,k in ipairs(path)do p[i]=k end;p[#p+1]=id
  if id==slot then return child,p end
  local n,sub=engineNode(child,slot,p);if n then return n,sub end
 end
end
local function patched(tree,changes)
 local out=copy(tree)
 local remaining={}
 for _,c in ipairs(changes) do
  local parent=out
  for i=1,#c.path-1 do parent=parent and parent.children and parent.children[c.path[i]] end
  if not parent then return end
  local id=c.path[#c.path]
  parent.children=parent.children or {}
  local node=parent.children[id]
  local current=node and node.chosenPartName or ''
  if current~=c.name then
   if current~=c.old then return end
   remaining[#remaining+1]=c
   if c.name=='' then parent.children[id]=nil
   else node=node or {id=id};node.chosenPartName=c.name;parent.children[id]=node end
  end
 end
 return out,remaining
end
local function compile(d,tree)
 local cfg=copy(d.config);cfg.parts=nil;cfg.partsTree=tree
 return require('jbeam/loader').loadJbeam(d.id,nil,d.vdata.directoriesLoaded,cfg)
end
local cache=setmetatable({},{__mode='k'})
local planning=false
function M.plan(d,refresh,compiler)
 local r=M.recipes[d.vdata.model]
 local why=M.reason(r,d.vdata)
 if not why then return {changes={}},nil end
 if not (r and r.support and d.config and d.config.partsTree) then return nil,why end
 local original=d.config.partsTree
 if not refresh and cache[original] then return unpack(cache[original],1,2) end
 local names=identity(d.vdata.activeParts)
 if not names[r.stock.name] and not names[r.id] then return nil,why end
 if (d.vdata.mainEngine or {}).requiredEnergyType~=r.donor.fuel then return nil,why end
 for _,p in ipairs(r.support.plans) do
  local match=#p.changes>0 and not M.wheelProblem(d.vdata,p.drive)
  local replaced={}
  for _,change in ipairs(p.changes) do replaced[change.old]=true end
  for _,name in ipairs(p.initial) do match=match and (names[name] or replaced[name]) end
  if match then
   local tree,remaining=patched(original,p.changes)
   if tree and #remaining>0 then
    planning=true
    local ok,b=pcall(compiler or compile,d,tree)
    planning=false
    if ok and b and b.vdata then
     local fitted=identity(b.vdata.activeParts)
     local complete=fitted[p.radiator]
     for _,n in ipairs(p.parts) do complete=complete and fitted[n] end
     why=M.reason(r,b.vdata) or M.wheelProblem(b.vdata,p.drive)
     if complete and not why then
      local result={drive=p.drive,changes=remaining}
      cache[original]={result};return result
     end
     why=why or 'Included parts did not fit.'
    else why='Could not verify the fitted conversion bundle.' end
   end
  end
 end
 cache[original]={nil,why};return nil,why
end
function M.row(d,available)
 local model=d.vdata.model or d.config.model;local r=M.recipes[model]
 if not r then return end
 local n,path=engineNode(d.config.partsTree,r.slot,{})
 if not n or (n.chosenPartName~=r.id and n.chosenPartName~=r.stock.name) then return end
 local bundle,why=M.plan(d)
 if not why and (not M.prepared[model] or not available[r.id]) then why='Conversion parts have not mounted.' end
 if why~=lastReason[model] then
  lastReason[model]=why
  if why and log then log('I','vanillaConversions',model..': '..why) end
 end
 if why and n.chosenPartName~=r.id then return nil,why end
 local options={{name=r.stock.name,title='Original engine'}}
 if not why then options[2]={name=r.id,title=r.donorModel..' performance conversion',tooltip='Performance conversion: the engine bay keeps its original look.',included=bundle.changes,rule={kind='engineConversion'}} end
 return {group='conversion',vanillaConversion=true,path=path,slot=r.slot,title='Engine conversion',current=n.chosenPartName,options=options},why
end
function M.change(d,entry,name)
 local r=M.recipes[d.vdata.model or d.config.model]
 if not r or not M.prepared[d.vdata.model or d.config.model] then return nil,'Conversion is unavailable.' end
 local tree=copy(d.config.partsTree);local n,path=engineNode(tree,r.slot,{})
 if not n or table.concat(entry.path,'/')~=table.concat(path,'/') or (n.chosenPartName~=r.stock.name and n.chosenPartName~=r.id) then return nil,'Engine slot changed.' end
 local bundle
 if name==r.id then local why;bundle,why=M.plan(d,true);if why then return nil,why end
  if bundle and #bundle.changes>0 then
   tree=patched(tree,bundle.changes);if not tree then return nil,'Supporting parts changed.' end
   n=engineNode(tree,r.slot,{})
  end
 elseif name~=r.stock.name then return nil,'Unknown conversion.' end
 n.chosenPartName=name
 if name==r.stock.name and n.children then n.children[r.id..'_internals']=nil end
 return tree,nil,bundle
end
-- Stock career filters auxiliary parts. Expose only this broker's certified
-- options, on its own vehicle, without modifying cached stock descriptions.
function M.shopParts(parts,d)
 local v=d and d.vdata
 local r=v and M.recipes[v.model]
 if not parts or not r or not M.prepared[v.model] or not M.plan(d) then return parts end
 local result={}
 for name,desc in pairs(parts)do result[name]=desc end
 for _,name in ipairs({r.id,r.id..'_heavy'})do
  if parts[name] then result[name]=copy(parts[name]);result[name].isAuxiliary=false end
 end
 return result
end
local original,wrapped
local function bindShop(enabled)
 local api=package.loaded['jbeam/io']
 if enabled and not api then local ok,result=pcall(require,'jbeam/io');if ok then api=result end end
 if not api or type(api.getAvailableParts)~='function' then return end
 if enabled and not wrapped then
  original=api.getAvailableParts
  wrapped=function(ctx,...)
   local parts=original(ctx,...)
   local workshop=package.loaded['ge/extensions/raceprep/career/workshop']
   local veh=workshop and workshop.sessionVehicle and workshop.sessionVehicle()
   local d=veh and core_vehicle_manager.getVehicleData(veh:getID())
   if not planning and d and d.ioCtx==ctx then return M.shopParts(parts,d) end
   return parts
  end
  api.getAvailableParts=wrapped
 elseif not enabled and wrapped and api.getAvailableParts==wrapped then
  api.getAvailableParts=original;original=nil;wrapped=nil
 end
end
function M.start()
 local settings=jsonReadFile('/settings/ascension/dev.json') or {}
 local enabled=settings.vanillaEngineSwaps==true
 M.recipes=enabled and (jsonReadFile(recipeFile) or {}) or {};M.prepared={}
 cache=setmetatable({},{__mode='k'})
 bindShop(enabled)
 local user=enabled and jsonReadFile('/settings/ascension.json')
 local prices=type(user)=='table' and user.workshop or {}
 local function price(k,default)
  local n=tonumber(prices and prices[k]);return n and n>=0 and n<math.huge and n or default
 end
 local changes={}
 local cache={}
 local function source(ref)
  if not cache[ref.file] then
   local f=io.open(ref.file,'rb')
   local raw
   if f then raw=f:read('*a');f:close() else raw=assert(readFile(ref.file),'Missing '..ref.file) end
   assert(require('ge/extensions/raceprep/generator/sha256').hex(raw)==ref.sha,'Installed source changed: '..ref.file)
   cache[ref.file]=assert(jsonReadFile(ref.file),'Cannot read '..ref.file)
  end
  return assert(cache[ref.file][ref.name],ref.name)
 end
 for _,model in ipairs({'pessima','fullsize','bastion','bolide'})do
  local dir=folder..'/vehicles/'..model..'/raceprep'
  local virtual='/vehicles/'..model..'/raceprep/rp_vanilla_performance.jbeam'
  local path=folder..virtual
  local exists=FS:fileExists(path)
  local r=M.recipes[model];local allowed=false
  for _,fit in ipairs(r and r.fits or {})do if not criteria(r,fit,r.fuel,math.huge) then allowed=true end end
  allowed=allowed or (r and r.support and #r.support.plans>0)
  local output
  if allowed then
   r.price=price('vanillaConversionPrice',3500);r.internalsPrice=price('vanillaInternalsPrice',550)
   local ok,parts,a=pcall(M.build,r,source,function(p)return FS:fileExists(p)end)
   if ok then output=jsonEncode(parts);M.prepared[model]=a
   else log('E','vanillaConversions',model..': '..tostring(parts)) end
  end
  if output then
   if not exists or readFile(path)~=output then
    FS:directoryCreate(dir,true)
    assert(writeFile(path,output),'Conversion part write failed')
    changes[#changes+1]={filename=virtual,type=exists and 'modified' or 'added'}
   end
  elseif exists then
   FS:removeFile(path)
   changes[#changes+1]={filename=virtual,type='deleted'}
  end
 end
 return changes
end
return M
