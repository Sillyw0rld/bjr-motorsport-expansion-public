-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Pure native/mod transformations; twin of tools/native_parts.py.
-- Source objects come from the player's install and are never bundled.
local M={}
local BODY_STIFFNESS=require('common/raceprep/bodyStiffness')
local STAGES={sport=1.15,race=1.30}
local BODY={street=.96,sport=.93,race=.85}
local function number(v) return type(v)=='number' and v==v and math.abs(v)<math.huge end
local function copy(v)
 if type(v)~='table' then return v end
 local out={};for k,x in pairs(v) do out[k]=copy(x) end
 return setmetatable(out,getmetatable(v))
end
local function round(v) return tonumber(string.format('%.8f',v)) end
local function fail(why) error(why,0) end
local function scaled(v,f)
 if number(v) and v>0 then return round(v*f) end
 if type(v)=='string' and v:sub(1,1)=='$' then
  local expr=v:sub(1,2)=='$=' and v:sub(3) or v
  if expr:match('%S') then return '$=('..expr..')*'..tostring(f) end
 end
 fail('unsupported numeric field')
end
M.scaled=scaled
function M.build(model,source,original,kind,stage,hash)
 local slot=original.slotType
 if type(slot)~='string' or slot=='' or slot=='main' or slot:sub(1,5)=='Camso' then fail('unsupported native slot') end
 local p=copy(original);local fields={};local factor=STAGES[stage];local torqueLimit,engineName
 if kind=='brake' then
  if not slot:lower():find('brake',1,true) or slot:lower():find('pad',1,true) then fail('not a brake slot') end
  if not factor then fail('unknown brake stage') end
  for _,section in ipairs({'pressureWheels','wheels','rotators'}) do
   for i,row in ipairs(p[section] or {}) do
    if type(row)=='table' and row.brakeTorque~=nil then
     row.brakeTorque=scaled(row.brakeTorque,factor);fields[#fields+1]=section..'/'..i..'/brakeTorque'
    end
   end
  end
  if #fields==0 then fail('no explicit brake torque') end
 elseif kind=='body' then
  factor=BODY[stage];if not factor then fail('unknown body stage') end
  if type(p.nodes)~='table' or type(p.nodes[1])~='table' then fail('missing nodes header') end
  local weights=0
  for i,row in ipairs(p.nodes) do if i>1 and type(row)=='table' and row.nodeWeight~=nil then
   if not number(row.nodeWeight) or row.nodeWeight<=0 then fail('body node weights need compilation') end
   weights=weights+1
  end end
  if weights==0 then fail('body node weights need compilation') end
  local spring=false
  for _,r in ipairs(p.beams or {}) do if type(r)=='table' and r.beamSpring~=nil then spring=true end end
  if not spring then fail('body stiffness unavailable') end
  fields={'scalenodeWeight'}
  for _,key in ipairs(BODY_STIFFNESS) do fields[#fields+1]='scale'..key end
  for _,key in ipairs(fields) do local current=p[key];if current==nil then current=1 end;p[key]=current==0 and 0 or scaled(current,factor) end
 elseif kind=='aero' then
  local s=slot:lower()
  if not factor or not (s:find('spoiler',1,true) or s:find('wing',1,true) or s:find('aero',1,true)) then fail('not a standalone aero slot') end
  for i,row in ipairs(p.triangles or {}) do if type(row)=='table' and row.liftCoef~=nil then
   if not number(row.liftCoef) or not number(row.dragCoef) then fail('aero coefficients need compilation') end
   if row.liftCoef<=0 or row.dragCoef<0 then fail('aero sign or drag unsupported') end
   row.liftCoef=round(row.liftCoef*factor);row.dragCoef=round(row.dragCoef*factor)
   fields[#fields+1]='triangles/'..i..'/liftCoef';fields[#fields+1]='triangles/'..i..'/dragCoef'
  end end
  if #fields==0 then fail('no explicit aerodynamic surface') end
 elseif kind=='engine' then
  factor=({sport=1.03,race=1.06})[stage];if not factor then fail('unknown engine stage') end
  local engines={}
  for i,r in ipairs(p.powertrain or {}) do if i>1 and type(r)=='table' and r[1]=='combustionEngine' then engines[#engines+1]=r[2] end end
  if #engines~=1 then fail('not a single combustion engine') end
  local e=p[engines[1]] or {};local curve=e.torque or {}
  if #curve<3 then fail('engine torque needs compilation') end
  local peak=-math.huge
  for i,r in ipairs(curve) do if i>1 then
   if type(r)~='table' or #r~=2 or not number(r[1]) or not number(r[2]) then fail('engine torque needs compilation') end
   peak=math.max(peak,r[2]*factor)
  end end
  if not number(e.maxTorqueRating) or e.maxTorqueRating<peak then fail('engine torque limit unknown or exceeded') end
  torqueLimit=e.maxTorqueRating;engineName=engines[1]
  for i,row in ipairs(curve) do if i>1 then row[2]=round(row[2]*factor);fields[#fields+1]=engines[1]..'/torque/'..i..'/2' end end
 elseif kind=='induction' then fail('induction requires compiled torque and cooling proof')
 elseif kind=='tyre' then fail('native tyre PI batch not accepted')
 else fail('unknown part kind') end
 local token=hash(model..'\0'..source):sub(1,16)
 local name='rp_generic_'..token..'_'..kind..'_'..stage
 local title=stage:sub(1,1):upper()..stage:sub(2)..' '..kind..' — '..source
 p.information=p.information or {}
 local stockTitle
 if kind=='engine' then
  local raw=p.information.name
  local label=type(raw)=='string' and raw:match('^%s*(.-)%s*$')
  if label and label~='' and label~=source then stockTitle=label end
  local level=stage:sub(1,1):upper()..stage:sub(2)
  title=stockTitle and stockTitle..' - '..level or level..' engine'
 end
 p.information.name=title
 p.information.value=({body=1200,engine=900,aero=600,brake=350})[kind]*(stage=='race' and 2 or 1)
 return name,p,{native=true,generic=true,model=model,kind=kind,name=title,stockPart=source,stockTitle=stockTitle,slotType=slot,
  stage=stage,factor=factor,fields=fields,piPolicy='compiled-part-only',value=p.information.value,torqueLimit=torqueLimit,engineName=engineName}
end
function M.classify(p)
 local s=tostring(p.slotType or ''):lower()
 if s=='' or s=='main' or s:sub(1,5)=='camso' then return end
 if s:find('tire_',1,true) or s:find('tyre_',1,true) then return 'tyre' end
 if s:find('brake',1,true) and not s:find('pad',1,true) then return 'brake' end
 if s:find('spoiler',1,true) or s:find('wing',1,true) or s:find('aero',1,true) then return 'aero' end
 if p.nodes and p.beams and (s:find('body',1,true) or s:find('frame',1,true) or s:find('chassis',1,true)) then return 'body' end
 for i,r in ipairs(p.powertrain or {}) do if i>1 and type(r)=='table' and r[1]=='combustionEngine' then return 'engine' end end
 if s:find('turbo',1,true) or s:find('supercharger',1,true) then return 'induction' end
end
function M.generate(model,parts,hash,emit,candidate)
 local result={parts={},catalog={},hidden={}}
 local sources={};for n,p in pairs(parts) do
  if p.slotType=='Camso_Engine' then return result end
  sources[#sources+1]=n
 end;table.sort(sources)
 for _,source in ipairs(sources) do if source:sub(1,3)~='rp_' then
  local original=parts[source];local kind=M.classify(original)
  if kind then
   local stages=kind=='body' and {'street','sport','race'} or {'sport','race'}
   for _,stage in ipairs(stages) do
    local ok,name,p,info=pcall(M.build,model,source,original,kind,stage,hash)
    if ok and kind=='aero' and not candidate then ok=false;name='native aero force probe unavailable' end
    if ok then result.parts[name]=p;result.catalog[name]=info
    else
     result.hidden[#result.hidden+1]={model=model,part=source,kind=kind,stage=stage,reason=tostring(name)}
     if emit then emit('hidden: '..model..'/'..source..'/'..kind..'/'..stage..': '..tostring(name)) end
    end
   end
  end
 end end
 return result
end
return M
