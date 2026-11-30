-- Section "equipment": what the character wears and carries in the equipped bag slots.

local _, Almanac = ...
local call = Almanac.call

local SLOTS = {
    [0] = "Ammo", "Head", "Neck", "Shoulder", "Shirt", "Chest", "Waist", "Legs", "Feet", "Wrist", "Hands",
    "Finger1", "Finger2", "Trinket1", "Trinket2", "Back", "MainHand", "OffHand", "Ranged", "Tabard",
    "Bag1", "Bag2", "Bag3", "Bag4", -- the bags themselves (inventory slots 20-23)
}

Almanac.RegisterSection("equipment", function()
    local items = {}
    for slot = 0, 23 do
        local link = call("GetInventoryItemLink", "player", slot)
        if link then
            local itemID, enchant, gems = Almanac.itemString(link)
            local current, maximum = call("GetInventoryItemDurability", slot)
            items[#items + 1] = {
                slot = slot, slotName = SLOTS[slot],
                itemID = call("GetInventoryItemID", "player", slot) or itemID,
                name = Almanac.linkName(link), link = link,
                quality = call("GetInventoryItemQuality", "player", slot),
                count = call("GetInventoryItemCount", "player", slot),
                itemLevel = call("C_Item.GetDetailedItemLevelInfo", link),
                enchantID = enchant, gems = (gems and #gems > 0) and gems or nil, -- (no item string: no gems either)
                durability = current and { current = current, max = maximum } or nil,
                broken = call("GetInventoryItemBroken", "player", slot) or nil,
            }
        end
    end
    local average, equipped = call("GetAverageItemLevel")
    return { items = items, averageItemLevel = average, equippedItemLevel = equipped }
end)
