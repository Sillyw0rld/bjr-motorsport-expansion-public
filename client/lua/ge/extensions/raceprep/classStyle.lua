-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Class colours and badges for the car rating (Forza Motorsport style:
-- a coloured class block next to the PI number).
--  * imgui windows (Race Prep, standings tower): coloured class letter + PI
--  * BeamNG's vehicle selector (Vue UI): selectorBadges.lua restyles tile
--    names ending in "[C 478]" (or a range, "[A 601–671]") into a coloured
--    badge; shared with BJR:ME PI.
local Text, TooltipText = require("ge/extensions/raceprep/safeText").Text, require("ge/extensions/raceprep/safeText").TooltipText

local S = {}

local Badges = require("ge/extensions/raceprep/selectorBadges")

-- class -> {background hex, text hex}
S.COLORS = Badges.COLORS

local function hexToVec(hex)
    local r, g, b = hex:match("#(%x%x)(%x%x)(%x%x)")
    local vec = rawget(_G, "ImVec4")
    if not r or not vec then
        return nil
    end
    return vec(tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255, 1)
end

local vecCache = {}
S.color = function(class)
    if vecCache[class] == nil then
        local c = S.COLORS[class]
        vecCache[class] = c and hexToVec(c[1]) or false
    end
    return vecCache[class] or nil
end

--- draw "C 478" with the class letter in its colour (imgui, current line)
S.drawBadge = function(entry, numberColor)
    if not entry or not entry.class then
        Text("--", { color = BJI.Utils.Style.TEXT_COLORS.DISABLED })
        return
    end
    Text(entry.class, { color = S.color(entry.class) })
    SameLine()
    Text(tostring(entry.pi or "?"), { color = numberColor or BJI.Utils.Style.TEXT_COLORS.DEFAULT })
end

--- inject (or re-inject after a UI reload) the selector badge script
S.injectSelectorBadges = Badges.inject

return S
