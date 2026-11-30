-- Offline test of the logout snapshot (Core.lua). Run from the almanac folder:
-- lua5.1 tools/test_logout.lua
-- A real quit can fire PLAYER_LOGOUT after the client has torn the player down
-- (max health 0). That must not replace the session's snapshot. A quit that
-- still has the player, such as /reload, still records one.

local now = 1800000000
local onEvent, timers
local maxHealth = 100

local function loadAlmanac()
    AlmanacDB = nil
    timers = {}
    maxHealth = 100
    time = function() return now end
    GetTime = function() return now end
    date = os.date
    random = math.random
    UnitName = function() return "Tester" end
    GetNormalizedRealmName = function() return "Realm" end
    GetRealmName = function() return "Realm" end
    GetBuildInfo = function() return "1.0", "1", "Jan 1 2026", 10000 end
    UnitHealthMax = function() return maxHealth end
    C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
    CreateFrame = function()
        return {
            RegisterEvent = function() end,
            SetScript = function(_, _, handler) onEvent = handler end,
        }
    end

    local Almanac = {}
    for _, file in ipairs({ "Almanac/Util.lua", "Almanac/Core.lua" }) do
        assert(loadfile(file))("Almanac", Almanac)
    end
    Almanac.RegisterSection("character", function()
        return { health = { max = UnitHealthMax("player") } }
    end)
    return Almanac
end

local function enterWorld() onEvent(nil, "PLAYER_ENTERING_WORLD", true, false) end
local function fireTimers() for _, fn in ipairs(timers) do fn() end; timers = {} end

local failures = 0
local function check(name, condition)
    if not condition then failures = failures + 1 end
    print((condition and "ok   " or "FAIL ") .. name)
end

do
    local Almanac = loadAlmanac()
    enterWorld(); fireTimers()
    local kept = Almanac.GetLatest()
    maxHealth = 0
    onEvent(nil, "PLAYER_LOGOUT")
    local latest = Almanac.GetLatest()
    check("a torn-down quit does not replace the session snapshot",
        latest == kept and latest.trigger == "login" and latest.data.character.health.max == 100)
end

do
    local Almanac = loadAlmanac()
    enterWorld(); fireTimers()
    local kept = Almanac.GetLatest()
    onEvent(nil, "PLAYER_LOGOUT")
    local latest = Almanac.GetLatest()
    check("a quit that still has the player records a logout snapshot",
        latest ~= kept and latest.trigger == "logout" and latest.data.character.health.max == 100)
end

os.exit(failures == 0 and 0 or 1)
