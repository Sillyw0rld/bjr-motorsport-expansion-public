-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Stable IDs for the five measured-config candidates. Generated parts replace
-- their exact source ECU or intake, leaving factory engine identity intact.
local M={}
M.pilots={
 covet={factory='13s_M',engine='covet_engine_sohc_small',ecu='covet_engine_ecu',intake='covet_intake_1.3_carb',charger='turbocharger',
  ecuFile='covet_engine',intakeFile='covet_engine_1.3',deviceFile='covet/covet_engine',devicePart='covet_turbo_stock'},
 bolide={factory='390gt_strada',engine='bolide_engine_3.9_v8',ecu='bolide_engine_ecu_3.9_v8',intake='bolide_intake_race',charger='supercharger',
  ecuFile='bolide_engine',intakeFile='bolide_engine',deviceFile='moonhawk/moonhawk_engine_v8_small',devicePart='moonhawk_supercharger_v8_small_stage1'},
 etki={factory='2400ti_sport_evo_M',engine='etki_engine_2.4',ecu='etki_engine_ecu',ecuFile='etki_engine'},
 sbr={factory='hillclimb_SQ',engine='sbr_engine_2.5',ecu='sbr_engine_ecu_race',ecuFile='sbr_engine'},
 scintilla={factory='race',engine='scintilla_engine_5.0_v10',ecu='scintilla_engine_5.0_ecu_race',ecuFile='scintilla_engine'},
}
-- These ratings belong to the fitted rotating assembly. The original
-- transmission, clutch and converter still impose independent ceilings.
local internalsFactor={covet=1.50,etki=1.25,bolide=2.05,sbr=1.50,scintilla=1.50}
M.internalsPrice=3500
function M.internals(model) return 'rp_parity_'..model..'_internals' end
local options={}
for model,p in pairs(M.pilots) do
 for stage=1,3 do
  local name='rp_parity_'..model..'_stage'..stage
  options[name]={model=model,source=p.ecu,stage=stage,title=stage==3 and 'Stage 3 engine package with built internals' or 'Stage '..stage..' engine package',price=({1200,3200,6500})[stage]}
 end
 if p.charger then
  options['rp_parity_'..model..'_'..p.charger]={model=model,source=p.intake,charger=p.charger,
   title=p.charger=='turbocharger' and 'Small single turbo' or 'Sport supercharger',price=p.charger=='turbocharger' and 2200 or 3000}
 end
end
M.options=options
function M.selection(model,active)
 local p=M.pilots[model]
 if not p then return end
 local names,stage,charger={},nil,nil
 for _,name in pairs(active or {}) do
  names[name]=true
  local o=options[name]
  if o and o.model==model then
   stage=o.stage or stage
   charger=o.charger or charger
  end
 end
 if stage or charger then return p,names,stage,charger end
end
function M.torqueLimit(v)
 local limit=tonumber((v.mainEngine or {}).maxTorqueRating)
 if not limit or limit<=0 or limit==math.huge then return end
 for _,device in ipairs({'gearbox','clutch','torqueConverter'}) do
  for _,field in ipairs({'maxInputTorque','torqueCapacity','lockTorque','lockupClutchTorque'}) do
   local value=tonumber((v[device] or {})[field])
   if value and value>0 then limit=math.min(limit,value) end
  end
 end
 return limit
end
function M.problem(v)
 local p,names,_,charger=M.selection(v.model,v.activeParts)
 if not p then return end
 if not names[p.engine] then return 'Requires the original pilot engine. Remove the legacy engine stage or conversion first.' end
 local e=v.mainEngine
 if not e or not tonumber(e.maxRPM) then return 'Engine readback unavailable.' end
 if not M.torqueLimit(v) then return 'Fitted engine torque limit unavailable.' end
 if not charger then return end
 local model=v.model
 if not (names[model..'_radiator_race'] or names[model..'_radiator_ultra']) then
  return 'Fit the verified race or ultra radiator first.'
 end
 local minimum=model=='covet' and 3510 or 5250
 if (tonumber(e.radiatorArea) or 0)*(tonumber(e.radiatorEffectiveness) or 0)+0.001<minimum then
  return 'Fitted radiator has insufficient verified cooling capacity.'
 end
 if (e.turbocharger and v[e.turbocharger]) or (e.supercharger and v[e.supercharger]) then
  return 'A factory induction device already occupies this engine.'
 end
 if not v.rpParityDevice then return 'Installed induction device definition unavailable.' end
end
-- Phase 2 runs for spawns, saved cars and private preview compilations.
-- Only a valid final tree receives the package. Invalid external edits keep
-- the ECU/intake's original behaviour.
function M.apply(v)
 local p,names,stage,charger=M.selection(v.model,v.activeParts)
 if not p then return end
 local reason=M.problem(v)
 if reason then v.rpParityRejected=reason;return end
 local e=v.mainEngine
 if stage and charger and v.model=='covet' and M.torqueLimit(v)<=150 then
  v.rpParityStageUnavailable='Small turbo already uses this 150 Nm engine limit. Fit the original ECU or intake.'
  stage=nil
 end
 if stage then
  local curve=e.torque
  if type(curve)~='table' or #curve<2 then v.rpParityRejected='Missing engine torque curve.';return end
  local rpmColumn,torqueColumn
  for i,key in ipairs(curve[1]) do
   if key=='rpm' then rpmColumn=i elseif key=='torque' then torqueColumn=i end
  end
  if not rpmColumn or not torqueColumn then v.rpParityRejected='Unsupported native torque curve.';return end
  for i=2,#curve do
   local r=curve[i]
   if type(r[rpmColumn])~='number' or type(r[torqueColumn])~='number' then v.rpParityRejected='Uncompiled native torque curve.';return end
  end
  if stage==3 and names[M.internals(v.model)] and not charger then
   e.maxTorqueRating=e.maxTorqueRating*internalsFactor[v.model]
  end
  -- Keep a small native response before the VM normalizes the package.
  local factor=1+.02*stage
  for i=2,#curve do
   local row=curve[i]
   row[torqueColumn]=row[torqueColumn]*factor
  end
 end
 if charger then e[charger]='rpParityDevice' end
 v.rpParityECU=stage
 v.rpParityStage=stage or 1
 v.rpParityTurbo=charger=='turbocharger'
end
return M
