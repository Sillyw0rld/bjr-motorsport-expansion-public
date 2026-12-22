-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
local M = {}

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

-- Positive beta denotes a slide in the same rotational direction as
-- positive yaw. A correction therefore has the opposite sign.
function M.step(state, dt, speed, beta, yawError, demand)
  local side = beta >= 0 and 1 or -1
  local angle = math.abs(beta)
  local sameSide = state.beta and side * state.beta > 0
  local rate = sameSide and clamp((beta - state.beta) / dt, -4, 4) or 0
  state.beta = beta
  local growth = side * rate
  local yawGrowth = side * yawError
  local active = angle > 0.065 and growth > 0.22 and yawGrowth > 0.12
    and angle + growth * 0.16 > 0.20
  if active then state.side = side end

  -- Start releasing before the slip changes sign. The signed trend reduces
  -- correction while the rear is returning. Never carry old lock through zero.
  if not state.side then return demand, 0 end
  local release = state.side ~= side or angle <= 0.025 or angle + math.min(0, growth) * 0.12 <= 0
  if release then
    state.side, state.correction = nil, 0
    return demand, 0
  end
  local scale = clamp(20 / speed, 0.5, 1)
  local target = scale * math.max(0, 0.75 * angle + 0.32 * growth + 0.11 * yawGrowth)
  local previous = state.correction or 0
  local correction = clamp(target, math.max(0, previous - 4 * dt), previous + 9 * dt)
  state.correction = correction
  local output = clamp(demand - side * correction, -1, 1)
  return output, output - demand
end

return M
