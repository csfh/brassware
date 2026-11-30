-- Offline test of the group section (Sections/World.lua). Run from the almanac folder:
-- lua tools/test_group.lua
-- Loads Util.lua and Sections/World.lua with the group getters stubbed. party1-4 are the other
-- members; the player is a separate unit. A raid's raidN units already include the player.

local sections = {}
local Almanac = {}
assert(loadfile("Almanac/Util.lua"))("Almanac", Almanac)
Almanac.RegisterSection = function(name, collect) sections[name] = collect end
assert(loadfile("Almanac/Sections/World.lua"))("Almanac", Almanac)

local inGroup, inRaid, size = false, false, 0
local present = {}
IsInGroup = function() return inGroup end
IsInRaid = function() return inRaid end
GetNumGroupMembers = function() return size end
UnitExists = function(unit) return present[unit] == true end
UnitName = function(unit) return unit end

local failures = 0
local function check(name, condition)
    if not condition then failures = failures + 1 end
    print((condition and "ok   " or "FAIL ") .. name)
end

local function names()
    local group = sections.group()
    local out = {}
    for _, member in ipairs(group.members or {}) do out[#out + 1] = member.name end
    return table.concat(out, ",")
end

inGroup, inRaid, size = false, false, 0
present = {}
check("alone: no roster", sections.group().members == nil)

inGroup, inRaid, size = true, false, 3
present = { player = true, party1 = true, party2 = true }
check("a party lists you and the others, in that order", names() == "player,party1,party2")

inGroup, inRaid, size = true, true, 2
present = { player = true, raid1 = true, raid2 = true, party1 = true }
check("a raid lists each raid unit once", names() == "raid1,raid2")

os.exit(failures == 0 and 0 or 1)
