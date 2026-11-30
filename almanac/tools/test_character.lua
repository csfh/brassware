-- Offline test of the "character" section. Run from the almanac folder: lua tools/test_character.lua
-- Loads Util.lua and Sections/Character.lua. The section calls many game getters directly, so every global the test
-- does not set gets a stub that returns nothing.

local sections = {}
local Almanac = {}
assert(loadfile("Almanac/Util.lua"))("Almanac", Almanac)
Almanac.RegisterSection = function(name, collect) sections[name] = collect end
assert(loadfile("Almanac/Sections/Character.lua"))("Almanac", Almanac)

GetManaRegen = function() return 1.5, 3.0 end
-- This client: honorable kills, dishonorable kills, highest rank. The rank is the third.
GetPVPLifetimeStats = function() return 500, 3, 14 end
setmetatable(_G, { __index = function() return function() end end })
local result = sections.character({})
setmetatable(_G, nil)

local failures = 0
local function check(name, condition)
    if not condition then failures = failures + 1 end
    print((condition and "ok   " or "FAIL ") .. name)
end

local regen = result.manaRegen
check("mana regen is named after what the game returns",
    regen.base == 1.5 and regen.casting == 3.0 and regen.inCombat == nil)
local pvp = result.pvp
check("the highest PvP rank is the third return, not the dishonorable-kill count",
    pvp and pvp.honorableKills == 500 and pvp.highestRank == 14)

os.exit(failures == 0 and 0 or 1)
