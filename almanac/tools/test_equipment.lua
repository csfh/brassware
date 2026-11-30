-- Offline test of the "equipment" section. Run from the almanac folder: lua tools/test_equipment.lua
-- Loads Util.lua and Sections/Equipment.lua with GetInventoryItemLink stubbed (every other getter the section asks
-- for is absent, which Almanac.call answers with nothing). One slot's link that is not an item string must not cost
-- the whole section: the game hands out item links for what is worn, but the section reads what it is given.

local sections = {}
local Almanac = {}
assert(loadfile("Almanac/Util.lua"))("Almanac", Almanac)
Almanac.RegisterSection = function(name, collect) sections[name] = collect end
assert(loadfile("Almanac/Sections/Equipment.lua"))("Almanac", Almanac)

local links = {}
GetInventoryItemLink = function(_, slot) return links[slot] end

local failures = 0
local function check(name, condition)
    if not condition then failures = failures + 1 end
    print((condition and "ok   " or "FAIL ") .. name)
end

local function collect(chosen)
    links = chosen
    local ok, result = pcall(sections.equipment, {})
    return ok, result
end
local function bySlot(result)
    local out = {}
    for _, item in ipairs(result and result.items or {}) do out[item.slot] = item end
    return out
end

local helm = "|cffa335ee|Hitem:12345:0:111:222::::::|h[Test Helm]|h|r"
local plain = "|cffffffff|Hitem:777:0::::::::|h[Plain Cloak]|h|r"
local odd = "|Hspell:133|h[Fireball]|h"

local ok, result = collect({ [1] = helm })
local items = bySlot(result)
check("a worn item is listed", ok and items[1] ~= nil and items[1].name == "Test Helm")
check("with its item id, and the gems in its item string", ok and items[1].itemID == 12345
    and items[1].gems and #items[1].gems == 2 and items[1].gems[1] == 111 and items[1].gems[2] == 222)

ok, result = collect({ [15] = plain })
items = bySlot(result)
check("an item with no gems has no gems field", ok and items[15] ~= nil and items[15].gems == nil)

ok, result = collect({ [1] = helm, [2] = odd, [3] = plain })
check("a link that is not an item string does not fail the whole section", ok)
items = bySlot(result)
check("and the items around it are still listed", ok and items[1] ~= nil and items[3] ~= nil)
check("it is listed itself, without an item id or gems", ok and items[2] ~= nil and items[2].itemID == nil
    and items[2].gems == nil and items[2].name == "Fireball")

ok, result = collect({})
check("nothing worn: an empty list", ok and #result.items == 0)

os.exit(failures == 0 and 0 or 1)
