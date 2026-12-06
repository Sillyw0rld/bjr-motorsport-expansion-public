-- Shared KTS brake-duct policy for BJR:ME and Motorsport:Ascension.
-- Duct values are sent through KTS's public mailbox; KTS itself is untouched.
local D = {}

local FRONT = "$WheelCoolingDuctFront"
local REAR = "$WheelCoolingDuctRear"
local STOCK_DEFAULT = 13 -- KTS maps 13 to 100% of BeamNG's native cooling.

local function packageType(vdata, catalog)
    local found
    for _, name in pairs(vdata and vdata.activeParts or {}) do
        local info = type(name) == "string" and catalog and catalog.parts and catalog.parts[name]
        if type(info) == "table" and info.kind == "brake" then
            if info.level == "race" then return "race" end
            if info.level == "sport" then found = "sport" end
        end
    end
    return found or "stock"
end

function D.packageType(vdata, catalog)
    return packageType(vdata, catalog)
end

function D.visible(vdata, catalog)
    return packageType(vdata, catalog) == "race"
end

local function ductValue(name, data)
    local configured = data.config and data.config.vars and tonumber(data.config.vars[name])
    local meta = data.vdata and data.vdata.variables and data.vdata.variables[name]
    local default = tonumber(meta and meta.default) or STOCK_DEFAULT
    -- Values at the JBeam default are still defaults. Any other saved value
    -- belongs to the player and must be preserved exactly.
    if configured and math.abs(configured - default) > 1e-8 then return configured end
    local loaded = tonumber(meta and meta.val)
    if loaded and math.abs(loaded - default) > 1e-8 then return loaded end
    return STOCK_DEFAULT
end

function D.mailboxValues(data, catalog)
    local kind = packageType(data and data.vdata, catalog)
    -- Sport brakes own their cooling behavior. Do not send or reset ducts for them.
    if kind == "sport" then return nil, kind end
    return { ductValue(FRONT, data), ductValue(REAR, data) }, kind
end

function D.send(data, catalog, mailbox)
    local values, kind = D.mailboxValues(data, catalog)
    if not values or type(mailbox) ~= "function" then return false, kind end
    mailbox("tyreWearMailboxDuct", serialize(values))
    return true, kind, values
end

return D
