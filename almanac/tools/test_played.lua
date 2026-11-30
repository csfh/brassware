-- Offline test of which snapshot /played is attached to. Run from the almanac folder: lua tools/test_played.lua
-- Loads Util.lua and Core.lua against stubbed game globals and fires the events the game would.

local now = 1800000000
local onEvent, timers

local function loadAlmanac(savedVariables)
    AlmanacDB = savedVariables
    timers = {}
    time = function() return now end
    GetTime = function() return now end
    date = os.date
    random = math.random
    UnitName = function() return "Tester" end
    GetNormalizedRealmName = function() return "Realm" end
    GetRealmName = function() return "Realm" end
    GetBuildInfo = function() return "1.0", "1", "Jan 1 2026", 10000 end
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
    -- Like Sections/Character.lua: the section carries the cached /played.
    Almanac.RegisterSection("character", function(caches) return { played = caches.played } end)
    return Almanac
end

local function enterWorld() onEvent(nil, "PLAYER_ENTERING_WORLD", true, false) end
local function fireTimers() for _, fn in ipairs(timers) do fn() end; timers = {} end
local function typePlayed(total) onEvent(nil, "TIME_PLAYED_MSG", total, math.floor(total / 2)) end
local function playedOf(snapshot) return snapshot.data.character.played end

local failures = 0
local function check(name, condition)
    if not condition then failures = failures + 1 end
    print((condition and "ok   " or "FAIL ") .. name)
end

-- /played can create a character cache before the first snapshot of a new character.
do
    local Almanac = loadAlmanac(nil)
    enterWorld()
    typePlayed(50)
    check("a cached /played alone does not list a character", #Almanac.Characters() == 0)
    fireTimers()
    local characters = Almanac.Characters()
    check("the first snapshot lists the character", #characters == 1 and characters[1] == "Tester-Realm")
end

-- /played typed long after the session's snapshot still lands in that snapshot.
do
    local Almanac = loadAlmanac(nil)
    enterWorld(); fireTimers()
    now = now + 3600
    typePlayed(100)
    local latest = Almanac.GetLatest()
    check("late /played is attached to this session's snapshot", playedOf(latest) and playedOf(latest).total == 100)
end

-- /played typed before this session's first snapshot is kept for it, not written into the previous session's.
do
    local Almanac = loadAlmanac(nil)
    enterWorld(); fireTimers()
    onEvent(nil, "PLAYER_LOGOUT")
    local previous = Almanac.GetLatest()
    now = now + 30
    Almanac = loadAlmanac(AlmanacDB)
    enterWorld()
    typePlayed(200)
    check("early /played is not attached to the previous session", playedOf(previous) == nil)
    fireTimers()
    local first = Almanac.GetLatest()
    check("early /played reaches this session's first snapshot", first ~= previous and playedOf(first).total == 200)
end

-- Snapshots saved before the session field existed are never this session's.
do
    local Almanac = loadAlmanac(nil)
    enterWorld(); fireTimers()
    local legacy = Almanac.GetLatest()
    legacy.session = nil
    now = now + 30
    loadAlmanac(AlmanacDB)
    typePlayed(300) -- before the first world load: there is no session yet
    check("no session yet: nothing is attached", playedOf(legacy) == nil)
    enterWorld()
    typePlayed(400)
    check("legacy snapshot without a session is not attached", playedOf(legacy) == nil)
end

os.exit(failures == 0 and 0 or 1)
