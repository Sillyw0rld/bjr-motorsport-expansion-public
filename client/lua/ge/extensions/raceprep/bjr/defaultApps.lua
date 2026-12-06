-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Default HUD apps for everyone on a BJR:ME server (owner request 2026-12-05):
-- the KTS tyre app, placed where the owner has it. (The proximity radar is
-- BJR:ME's own overlay, on by default in raceprepBJR.js, not BeamNG's app.)
--
-- Once per layout per player: each app is added only if the layout does not
-- already hold it, and the layout is then remembered, so an app a player
-- removes or moves stays the player's choice. Nothing is added while the
-- layout editor is open, and the KTS app only when KTS is installed.
--
-- Placements are the owner's (3440x1440 at UI scale 1.2 = 2867x1200 CSS px)
-- anchored to the screen edges instead of absolute left/top, so they land in
-- the same spot relative to the corner on any resolution.
local D = {}

D.VERSION = 1
D.MARKER = '/settings/raceprep/default-apps.json'
D.APPS = {
    {
        appName = 'tyreWearThermals',
        needs = '/ui/modules/apps/tyrewearthermals/app.json', -- KTS (server-sent)
        placement = {position = 'absolute', left = '', top = '', right = '223px', bottom = '116px',
            width = '211px', height = '266px', ['min-width'] = '160px', ['min-height'] = '120px'},
    },
}

local done = nil -- {[layout filename] = version}

local function readMarker()
    local ok, data = pcall(jsonReadFile, D.MARKER)
    return ok and type(data) == 'table' and data or {}
end

local function has(layout, appName)
    for _, app in ipairs(layout.apps or {}) do
        if app.appName == appName then return true end
    end
    return false
end

--- Call about once a second while the player is in a car. Returns the app
--- names added this call (empty when nothing was due).
D.update = function()
    local L = rawget(_G, 'ui_appLayouts') or (extensions and extensions.ui_appLayouts)
    if not L or not L.getCurrentLayout or not L.addApp then return {} end
    if L.isEditing and L.isEditing() then return {} end
    local current = L.getCurrentLayout()
    local filename = type(current) == 'table' and current.filename
    if type(filename) ~= 'string' or filename == '' then return {} end
    done = done or readMarker()
    -- per app, so an app whose mod is not mounted yet (KTS) is still due later
    local mark = type(done[filename]) == 'table' and done[filename] or {}
    local added, changed = {}, false
    for _, app in ipairs(D.APPS) do
        local available = not app.needs or (FS and FS.fileExists and FS:fileExists(app.needs) == true)
        if (tonumber(mark[app.appName]) or 0) < D.VERSION and available then
            local present = has(current, app.appName)
            if present or L.addApp(filename, app.appName, deepcopy and deepcopy(app.placement) or app.placement) then
                if not present then added[#added + 1] = app.appName end
                mark[app.appName] = D.VERSION
                changed = true
            end
        end
    end
    if not changed then return {} end
    done[filename] = mark
    pcall(jsonWriteFile, D.MARKER, done, true)
    if #added > 0 and L.setCurrentLayout then L.setCurrentLayout(filename) end -- re-read and redraw
    return added
end

D.reset = function() done = nil end

return D
