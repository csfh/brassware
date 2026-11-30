-- Offline test of the bags collector (Sections/Bags.lua, which the bank section reuses). Run from the almanac folder:
-- lua tools/test_bags.lua
-- Loads Util.lua and Sections/Bags.lua with the container getters stubbed. A slot can come back with an item id and no
-- hyperlink (the collector accepts either), and that slot must not cost the whole collector its result.

local Almanac = {}
assert(loadfile("Almanac/Util.lua"))("Almanac", Almanac)
Almanac.RegisterSection = function() end
assert(loadfile("Almanac/Sections/Bags.lua"))("Almanac", Almanac)

local slots = {}
C_Container = {
    GetContainerNumSlots = function(bag) return bag == 0 and 4 or 0 end,
    GetContainerNumFreeSlots = function() return 1, 0 end,
    GetBagName = function() return "Backpack" end,
    GetContainerItemInfo = function(_, slot) return slots[slot] end,
}

local failures = 0
local function check(name, condition)
    if not condition then failures = failures + 1 end
    print((condition and "ok   " or "FAIL ") .. name)
end

local helm = "|cffa335ee|Hitem:12345:0:111:222::::::|h[Test Helm]|h|r"
local plain = "|cffffffff|Hitem:777:0::::::::|h[Plain Cloak]|h|r"

slots = {
    [1] = { itemID = 12345, itemName = "Test Helm", hyperlink = helm, stackCount = 1, quality = 4 },
    [2] = { itemID = 777, itemName = "Plain Cloak", hyperlink = plain, stackCount = 1, quality = 1 },
    [3] = { itemID = 555, itemName = "No Link Yet", stackCount = 3, quality = 1 }, -- an item id, and no hyperlink
}
local ok, result = pcall(Almanac.collectBags, { 0 })
check("a slot with an item id and no hyperlink does not fail the collector", ok)
local items = ok and result.bags[1].items or {}
check("the slots around it are listed", #items == 3 and items[1].slot == 1 and items[2].slot == 2)
check("an item with gems keeps them", items[1] and items[1].gems and #items[1].gems == 2 and items[1].gems[1] == 111)
check("an item with none has no gems field", items[2] and items[2].gems == nil)
check("the slot with no hyperlink is listed by its item id and name, with no gems",
    items[3] and items[3].slot == 3 and items[3].itemID == 555 and items[3].name == "No Link Yet" and items[3].gems == nil)
check("its count is kept", items[3] and items[3].count == 3)
check("the bag's totals still add up", ok and result.totals.slots == 4)

os.exit(failures == 0 and 0 or 1)
