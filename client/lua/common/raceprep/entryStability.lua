-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Optional entry controls. No venue, car-name or stored telemetry rules.
local M={}
function M.earlyEsc(yaw,desired,slip,rate,gripYaw,brake,native)
 if native or brake>=.65 or rate<=.02 or yaw*slip<=0 or gripYaw<=0 then return 0 end
 local excess=math.abs(yaw)-math.abs(desired)
 local threshold=math.max(.075,.35*gripYaw)
 local early=math.abs(slip)>=.10 and excess>threshold
 local snap=math.abs(slip)>=.025 and excess>math.max(.16,gripYaw)
 if not (early or snap) then return 0 end
 return math.min(.80,math.max((excess-threshold)*2.04,
  early and math.max(0,math.abs(slip)-.09)*2.5 or 0))
end

-- Unknown/all-wheel drive stays conservative unless live propulsion torque
-- proves a rear bias. Coasting or engine-braking torque never proves bias.
function M.rearDrive(rotators)
 local front,rear,ft,rt=0,0,0,0
 for _,w in pairs(rotators or {}) do
  if w.isPropulsed and w.isBroken then return false end
  if w.isPropulsed and not w.isBroken then
   local axle=(w.name or ''):sub(-2,-2)
   if axle~='F' and axle~='R' and w.pos and type(w.pos.y)=='number' then
    axle=w.pos.y<0 and 'F' or 'R'
   end
   local torque=tonumber(w.propulsionTorque) or 0
   -- wheelDir orients wheel torque; absent direction is not enough for AWD.
   torque=type(w.wheelDir)=='number' and math.max(0,torque*w.wheelDir) or 0
   if axle=='F' then front=front+1;ft=ft+torque
   elseif axle=='R' then rear=rear+1;rt=rt+torque end
  end
 end
 if rear>0 and front==0 then return true end
 return rear>0 and front>0 and rt+ft>0 and rt/(rt+ft)>.60
end
function M.throttleBudget(budget,rear,slip,yaw,desired,speed,blocked,steering)
 if not blocked and math.abs(steering)>=1 and rear and speed>6 and math.abs(slip)<.08
  and math.abs(desired)>.075 and yaw*desired>=0
  and math.abs(yaw)<.8*math.abs(desired) then return 1 end
 return budget
end
return M
