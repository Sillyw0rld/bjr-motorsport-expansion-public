-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Fixed trajectory replay and installed control share these equations.
local M={}
local function finite(x)return type(x)=='number' and x==x and math.abs(x)<math.huge end
function M.delta(speed,wheelbase,yaw,desired,mu,blocked)
 if blocked or not(finite(speed) and finite(wheelbase) and finite(yaw) and finite(desired) and finite(mu))
  or speed<=10 or wheelbase<=0 or mu<=0 then return 0,0,0 end
 local authority=.15*math.min(1,(speed-10)/20)
 -- Reject the steady bicycle model residual within 75% of available grip yaw.
 local deadband=math.max(.06,.75*mu*9.81/speed)
 local excess=math.max(0,math.abs(yaw)-math.abs(desired)-deadband)
 -- Partial inverse bicycle response, scaled by speed and measured axle span.
 local gain=.7*(wheelbase+.0035*speed*speed)/speed
 local delta=-math.min(authority,excess*gain)*(yaw<0 and -1 or 1)
 return delta,excess,authority
end
return M
