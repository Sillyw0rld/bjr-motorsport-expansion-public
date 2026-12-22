-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Match the complete factory tree, including the gearbox. Only the package
-- slots, an exact measured body pair and the cooling prerequisite are normalized.
local P=require('common/raceprep/nativePackages')
local identity=require('ge/extensions/raceprep/ratingIdentity')
local survey=require('ge/extensions/raceprep/nativeStageSurvey')
local anchor=require('ge/extensions/raceprep/anchorSelection')
local M={}
local function original(name)
 local option=P.options[name]
 return option and option.source or name
end
local function lookup(model,parts)
 local rows=survey[model]
 if not rows then return end
 local holder,body=anchor.raceBody(model,parts)
 local hardware={}
 for path,part in pairs(parts or {}) do
  if path~=holder and path~=body and part~=P.internals(model) and not path:find('/'..model..'_radiator/',1,true) then
   hardware[path:gsub('[^/]+',original)]=original(part)
  end
 end
 local hash=identity.hash(hardware)
 local trim,aero=anchor.aeroSource(model,hash)
 if trim then return trim,rows[trim],body~=nil,aero end
 for name,row in pairs(rows) do
  if row.hash==hash then return name,row,body~=nil end
 end
end
function M.aero(model,parts)
 if model~='sbr' then return end
 local _,_,_,source=lookup(model,parts)
 return source
end
function M.config(model,config,parts,savedFrom)
 local name=lookup(model,parts)
 if name then return name end
 local rows=survey[model] or {}
 if rows[savedFrom] then return savedFrom end
 if rows[config] then return config end
end
-- Use the original trim class, never the current class after an upgrade.
function M.stockClass(model,config,parts,savedFrom)
 local name=M.config(model,config,parts,savedFrom)
 return name and survey[model][name].class
end
-- Bound large jumps by the measured Automation upper end. A torque
-- ceiling can put an intermediate gain below the sample minimum. Judge
-- that purchase by *both* real improvements, even on the lightweight shell.
local ceilings={E={43,120,158},D={91,148,168},C={42,89,132},A={27,61,97},S={18,46,68}}
-- Compare consecutive steps, even if the buyer jumps straight to Stage 3.
-- A later step cannot rescue a missing or non-improving predecessor.
function M.problem(ladder,stage,class)
 if not ladder then return 'This combination has no verified power and PI readings.' end
 for step=1,stage do
  local hp,pi=ladder.hp,ladder.pi
  if not hp[step+1] or not pi[step+1] or hp[step+1]<hp[step]*1.01 or pi[step+1]<pi[step]+1 then
   return 'Stage '..step..' or higher is unavailable. Each step needs at least 1% more power and 1 more PI on this build.'
  end
  local cap=ceilings[class] and ceilings[class][step]
  if cap and pi[step+1]-pi[1]>cap then
   return 'Stage '..step..' exceeds the '..class..' class limit of +'..cap..' PI from stock.'
  end
 end
end
function M.check(vd)
 local _,row,raceBody,aero=lookup(vd.model,vd.activeParts)
 local ladder=raceBody and (vd.rpParityDevice and 'raceCharged' or 'race') or (vd.rpParityDevice and 'charged' or 'stock')
 if aero and not vd.rpParityDevice then ladder=raceBody and 'raceAero' or 'aero' end
 return M.problem(row and row[ladder],vd.rpParityECU,row and row.class)
end
return M
