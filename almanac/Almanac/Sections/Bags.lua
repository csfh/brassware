-- Section "bags": every bag and what is in it. The same collector reads the bank when the bank window is open
-- (see Bank.lua).

local _, Almanac = ...
local call = Almanac.call

-- Reads the given container ids. `kinds` (optional) maps an id to a label saved with the bag.
function Almanac.collectBags(ids, kinds)
    local bags, used, total, free = {}, 0, 0, 0
    for _, bag in ipairs(ids) do
        local slots = call("C_Container.GetContainerNumSlots", bag)
        if slots and slots > 0 then
            local freeSlots, family = call("C_Container.GetContainerNumFreeSlots", bag)
            local entry = {
                id = bag, name = call("C_Container.GetBagName", bag), slots = slots,
                free = freeSlots, family = family, kind = kinds and kinds[bag] or nil, items = {},
            }
            for slot = 1, slots do
                local info = call("C_Container.GetContainerItemInfo", bag, slot)
                if type(info) == "table" and (info.itemID or info.hyperlink) then
                    local link = info.hyperlink
                    local itemID, enchant, gems = Almanac.itemString(link)
                    entry.items[#entry.items + 1] = {
                        slot = slot, itemID = info.itemID or itemID, name = info.itemName or Almanac.linkName(link), link = link,
                        count = info.stackCount, quality = info.quality,
                        bound = info.isBound or nil, lootable = info.hasLoot or nil, readable = info.isReadable or nil,
                        worthless = info.hasNoValue or nil,
                        itemLevel = call("C_Item.IsEquippableItem", link) and call("C_Item.GetDetailedItemLevelInfo", link) or nil,
                        enchantID = enchant, gems = (gems and #gems > 0) and gems or nil, -- (no hyperlink: no item string, no gems)
                    }
                end
            end
            total = total + slots
            free = free + (freeSlots or 0)
            used = used + (slots - (freeSlots or 0))
            bags[#bags + 1] = entry
        end
    end
    return { bags = bags, totals = { slots = total, used = used, free = free } }
end

local function bagIds()
    local ids = {}
    for bag = 0, (NUM_BAG_SLOTS or 4) do ids[#ids + 1] = bag end
    local index = Enum and Enum.BagIndex
    if index and index.ReagentBag then ids[#ids + 1] = index.ReagentBag end
    ids[#ids + 1] = (index and index.Keyring) or -1
    return ids
end

Almanac.RegisterSection("bags", function()
    return Almanac.collectBags(bagIds())
end)
