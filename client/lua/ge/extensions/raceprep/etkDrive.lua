-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Use the 846x factory AWD hardware with the 846 310d automatic's gearing.
-- No donor engine, gearbox, final drive or tuning variables are copied.
local M={}
local stock={etk800_differential_F='',etk800_differential_R='etk800_differential_R',etk_transfer_case='etk_transfer_case_RWD',etk_DSE_TC='etk_DSE_TC_RWD'}
local awd={etk800_differential_F='etk800_differential_F',etk800_differential_R='etk800_differential_R_active_LSD',etk_transfer_case='etk_transfer_case_AWD',etk_DSE_TC='etk_DSE_TC_AWD'}
local function child(t,id)return t and t.children and t.children[id] end
local function part(t)return t and t.chosenPartName end
function M.preserve(tree,node,path,name)
 if part(tree)~='etk800' or #path~=3 or path[1]~='etk800_body' then return end
 local slot=path[3]
 if slot~='etk800_differential_R' and slot~='etk800_differential_F' then return end
 local body=child(tree,'etk800_body')
 local engine=child(body,'etk_engine')
 if part(engine)~='etk_engine_i6_3.0_diesel' or part(child(engine,'etk_transmission'))~='etk_transmission_8A_diesel' then return end
 local rear=child(child(body,'etk800_suspension_R'),'etk800_differential_R')
 if part(child(rear,'etk_finaldrive_R'))~='etk_finaldrive_R_281' then return end
 if part(rear)~=stock.etk800_differential_R and part(rear)~=awd.etk800_differential_R then return end
 if node==rear and (name==stock[slot] or name==awd[slot]) then
  node.chosenPartName=name
  return true
 end
 if node==child(child(body,'etk800_suspension_F'),slot) and (part(node) or '')=='' and name==awd[slot] then
  node.chosenPartName=name
  -- The shop initially fits 3.23 and both shafts when the front diff
  -- appears. Describe the full 2.81 assembly for the quote and receipt.
  node.children={
   etk_finaldrive_F={id='etk_finaldrive_F',chosenPartName='etk_finaldrive_F_281',children={}},
   etk800_driveshaft_F={id='etk800_driveshaft_F',chosenPartName='etk800_driveshaft_F',children={}},
   etk800_halfshafts_F={id='etk800_halfshafts_F',chosenPartName='etk800_halfshafts_F',children={}},
  }
  return true
 end
end
function M.enabled()
 local settings=jsonReadFile and jsonReadFile('/settings/ascension/dev.json') or {}
 if settings.etkDrivePilot~=nil then return settings.etkDrivePilot==true end
 return require('ge/extensions/raceprep/frontend').isCareer()
end
-- Only the two measured full-car configurations get the matching shortcut.
function M.decorate(rows,parts,enabled)
 if not enabled then return end
 local hash=require('ge/extensions/raceprep/ratingIdentity').hash(parts)
 local group=hash=='226a5d0c' and awd or hash=='c11857d4' and stock
 if not group then return end
 for _,row in ipairs(rows) do
  if row.group=='drivetrain' then row.driveOption=group[row.slot] end
 end
end
-- Do not let a driver remove one of the four draft lines and accidentally
-- keep the rear-drive traction controller or an incomplete axle.
function M.problem(changes)
 local selected,required={}
 for _,change in ipairs(changes or {}) do
  local row,name=change[1],change[2]
  if row.driveOption~=nil then
   selected[row.slot]=name
   if row.driveOption==name then required=awd[row.slot]==name and awd or stock end
  end
 end
 for slot,name in pairs(required or {}) do
  if selected[slot]~=name then return 'Apply both differentials, the transfer case and the matching traction control together.' end
 end
end
return M
