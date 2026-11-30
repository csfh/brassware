-- Dynamic: colours that follow a unit, for the Bar colour and Text colour overrides. A dynamic value is
-- { mode = "class" | "health" | "power" | "reaction", unit = "player" }; a fixed one is { r, g, b, a }.
--
--   class     the unit's class colour (players); anything else falls back to its reaction colour
--   health    red at 0, yellow at half, green at full. Health can be secret to addons, so the colour comes from the
--             game itself: UnitHealthPercent evaluated through a colour curve, which hands back a colour the bar can
--             take without Atelier ever reading the number
--   power     the colour of the unit's power type (mana blue, rage red, energy yellow ...)
--   reaction  hostile red, neutral yellow, friendly green
--
-- Store applies these like any colour; this file also re-applies them when the unit changes (a new target, a power
-- type switch, health going up or down).

local _, ns = ...
local Dynamic = {}
ns.Dynamic = Dynamic

Dynamic.MODES = {
    { "class", "Class" },
    { "health", "Health" },
    { "power", "Power type" },
    { "reaction", "Reaction" },
}

local secret = ns.secret -- (Secret.lua)

local function safe(fn, ...)
    if type(fn) ~= "function" then return nil end
    local result = { pcall(fn, ...) }
    if not result[1] or secret(unpack(result, 2)) then return nil end
    return unpack(result, 2)
end

local function rgb(c)
    if not c then return nil end
    if c.GetRGB then return c:GetRGB() end
    return c.r, c.g, c.b
end

local function reaction(unit)
    local value = safe(UnitReaction, unit, "player")
    local colors = FACTION_BAR_COLORS
    if value and colors and colors[value] then return rgb(colors[value]) end
end

local function class(unit)
    if not safe(UnitIsPlayer, unit) then return reaction(unit) end
    local _, file = safe(UnitClass, unit)
    if not file then return nil end
    local c = (C_ClassColor and C_ClassColor.GetClassColor and safe(C_ClassColor.GetClassColor, file))
        or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[file])
    return rgb(c)
end

local function power(unit)
    local index, token = safe(UnitPowerType, unit)
    local colors = PowerBarColor
    if not colors then return nil end
    return rgb((token and colors[token]) or (index and colors[index]))
end

local curve
local function healthCurve()
    if curve == nil then
        curve = false
        if C_CurveUtil and C_CurveUtil.CreateColorCurve and CreateColor then
            local ok, c = pcall(C_CurveUtil.CreateColorCurve)
            if ok and c then
                c:AddPoint(0.0, CreateColor(0.85, 0.10, 0.10, 1))
                c:AddPoint(0.5, CreateColor(0.95, 0.80, 0.10, 1))
                c:AddPoint(1.0, CreateColor(0.10, 0.80, 0.20, 1))
                curve = c
            end
        end
    end
    return curve or nil
end

local function health(unit)
    -- the game evaluates the curve; the result may be secret, which a bar colour accepts
    local c = healthCurve()
    if c and UnitHealthPercent then
        local ok, color = pcall(UnitHealthPercent, unit, true, c)
        if ok and color and color.GetRGB then return color:GetRGB() end
    end
    -- without curves: work it out when the numbers can be read
    local current, maximum = safe(UnitHealth, unit), safe(UnitHealthMax, unit)
    if not current or not maximum or maximum <= 0 then return nil end
    local t = math.min(1, math.max(0, current / maximum))
    if t < 0.5 then
        local k = t / 0.5
        return 0.85 + (0.95 - 0.85) * k, 0.10 + (0.80 - 0.10) * k, 0.10
    end
    local k = (t - 0.5) / 0.5
    return 0.95 + (0.10 - 0.95) * k, 0.80, 0.10 + (0.20 - 0.10) * k
end

local RESOLVE = { class = class, health = health, power = power, reaction = reaction }

-- r, g, b, a for a colour value (fixed or dynamic), or nil when there is nothing to show (no such unit right now).
function Dynamic.resolve(value)
    if type(value) ~= "table" then return nil end
    if not value.mode then return value.r, value.g, value.b, value.a or 1 end
    local resolve = RESOLVE[value.mode]
    if not resolve or not value.unit or not safe(UnitExists, value.unit) then return nil end
    local r, g, b = resolve(value.unit)
    if r == nil then return nil end
    return r, g, b, 1
end

function Dynamic.isDynamic(value)
    return type(value) == "table" and value.mode ~= nil
end

-- Re-apply dynamic colours when what they follow changes.
local events = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED", "UNIT_PET",
    "UNIT_TARGET", "UNIT_DISPLAYPOWER", "UNIT_FACTION", "UNIT_HEALTH", "UNIT_MAXHEALTH", "GROUP_ROSTER_UPDATE" }) do
    pcall(events.RegisterEvent, events, event)
end
events:SetScript("OnEvent", function()
    if ns.Store and ns.Store.refreshDynamic then ns.Store.refreshDynamic() end
end)
