-- Toaster hook "loot": your own loot of uncommon quality or better (common too, unless that option is off), currency
-- gained, and gold gained. A burst of the same item or currency is one toast whose count grows; gold gained in a few
-- seconds is one toast.
-- Gray junk is never shown item by item: the first piece opens a one-minute window, and one toast then reports how
-- many pieces and what they sell for.

local _, ns = ...
local toast = _G.ToastMix
local ICONS, COLORS = ns.Style.ICONS, ns.Style.COLORS

local MIN_QUALITY = 2      -- uncommon (green); common (white) too with the "common" option
local MONEY_MIN = 1000     -- copper: 10 silver
local MONEY_WINDOW = 4     -- seconds of quiet that start a new total
local JUNK_WINDOW = 60     -- seconds from the first gray item to its summary

local HONOR = Constants and Constants.CurrencyConsts and Constants.CurrencyConsts.CLASSIC_HONOR_CURRENCY_ID
local SKIP_CURRENCY = { [1792] = true } -- honor: the XP hook already shows it
if HONOR then SKIP_CURRENCY[HONOR] = true end
local QUEST_ITEM_CLASS = Enum and Enum.ItemClass and Enum.ItemClass.Questitem or 12

local QUALITY_BY_COLOR = {
    ["9d9d9d"] = 0, ["ffffff"] = 1, ["1eff00"] = 2, ["0070dd"] = 3, ["a335ee"] = 4, ["ff8000"] = 5, ["e6cc80"] = 6,
}
local BINDS = {
    [1] = ITEM_BIND_ON_PICKUP or "Binds when picked up", [2] = ITEM_BIND_ON_EQUIP or "Binds when equipped",
    [3] = ITEM_BIND_ON_USE or "Binds when used", [4] = ITEM_BIND_QUEST or "Quest item",
}

local function quality(link, itemID)
    local q = C_Item and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(itemID)
    if q then return q end
    local hex = link:match("|cff(%x%x%x%x%x%x)|Hitem")
    if hex and QUALITY_BY_COLOR[hex:lower()] then return QUALITY_BY_COLOR[hex:lower()] end
    local index = link:match("|cnIQ(%d):")
    return index and tonumber(index) or 1
end

local function isQuestItem(itemID)
    local classID = C_Item and C_Item.GetItemInfoInstant and select(6, C_Item.GetItemInfoInstant(itemID))
    return classID == QUEST_ITEM_CLASS
end

local function colorOf(q)
    local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    return c and { c.r, c.g, c.b } or nil, c and c.hex
end

-- one line each: "Leather Chest", "Binds when equipped", "12 owned", "sells 1g 20s", and the item level for gear, from what the
-- client knows about the item (nil if it is not cached yet).
local function describe(link, count)
    if not (C_Item and C_Item.GetItemInfo) then return nil end
    local _, _, _, level, _, itemType, subType, _, equipLoc, _, sellPrice, _, _, bindType = C_Item.GetItemInfo(link)
    if not itemType then return nil end
    local slot = equipLoc and equipLoc ~= "" and _G[equipLoc] or nil
    local kind = slot and ((subType and subType ~= "" and subType ~= slot and subType .. " " or "") .. slot) or
        ((subType and subType ~= "" and subType ~= itemType) and (itemType .. ": " .. subType) or itemType)
    local owned = C_Item.GetItemCount and ns.readable(C_Item.GetItemCount(link, true)) or nil
    local itemLevel = slot and level and level > 1 and level or nil
    if slot and C_Item.GetDetailedItemLevelInfo then itemLevel = C_Item.GetDetailedItemLevelInfo(link) or itemLevel end
    return ns.line(ns.field("Type", kind), ns.field("Binding", BINDS[bindType]),
            ns.field("Owned", (tonumber(owned) or 0) > (count or 1) and ns.commas(owned) or nil),
            (sellPrice and sellPrice > 0) and ns.field("Sells For", ns.coins(sellPrice * (count or 1))) or ns.hint("Can't be sold")),
        itemLevel and itemLevel > 1 and ("ilvl " .. itemLevel) or nil
end

local function showItem(link, itemID, q, total, onGone)
    local color, hex = colorOf(q)
    local name = link:match("%[(.-)%]") or "Item"
    local icon = C_Item.GetItemIconByID and C_Item.GetItemIconByID(itemID) or select(5, C_Item.GetItemInfoInstant(itemID))
    local id = "loot:" .. itemID
    local description, itemLevel = describe(link, total)
    toast.toast((hex and (hex .. name .. "|r") or name) .. (total > 1 and (" x" .. total) or ""), {
        id = id, icon = icon, color = color, iconColor = color, duration = 5, description = description or ns.hint("Looted"),
        badge = itemLevel or (total > 1 and total or nil), onDismiss = onGone, onAutoClose = onGone,
    })
    if not description then -- not cached yet: fill in the details once the client has them
        ns.after(0.6, function()
            local later, laterLevel = describe(link, total)
            if later then ToastMix.update(id, { description = later, badge = laterLevel or false }) end
        end)
    end
end

-- Your own currency line ("You receive currency: [Bronze] x40."): the link, currency ID and amount; nil otherwise.
-- The multiple forms are tried first, as in ns.ownLoot.
local currencyPatterns
local function ownCurrency(message)
    if not currencyPatterns then
        currencyPatterns = {}
        for _, entry in ipairs({
            { "CURRENCY_GAINED_MULTIPLE_BONUS", "You receive currency: %s x%d. (Bonus Objective)" },
            { "CURRENCY_GAINED_MULTIPLE", "You receive currency: %s x%d." },
            { "CURRENCY_GAINED", "You receive currency: %s." },
        }) do
            local pattern = ns.pattern(type(_G[entry[1]]) == "string" and _G[entry[1]] or entry[2])
            if pattern then currencyPatterns[#currencyPatterns + 1] = { pattern = pattern, multiple = entry[1] ~= "CURRENCY_GAINED" } end
        end
    end
    for _, p in ipairs(currencyPatterns) do
        local link, count = ns.match(message, p.pattern)
        if link then
            local currencyID = tonumber(link:match("currency:(%d+)"))
            if not currencyID then return end
            return link, currencyID, p.multiple and tonumber(count) or 1
        end
    end
end

local function currencyInfo(currencyID)
    return C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and C_CurrencyInfo.GetCurrencyInfo(currencyID)
end

-- "Currency" and "you have 1,240 / 2,000" (the cap only if there is one), one line each.
local function describeCurrency(info)
    local held = info and info.quantity and ns.commas(info.quantity) or nil
    if held and info.maxQuantity and info.maxQuantity > 0 then held = held .. " / " .. ns.commas(info.maxQuantity) end
    return ns.line(ns.hint("Currency"), ns.field("You Have", held))
end

local function showCurrency(link, currencyID, total, onGone)
    local info = currencyInfo(currencyID)
    local name = (info and info.name) or link:match("%[(.-)%]") or "Currency"
    local color, hex = colorOf(info and info.quality or 1)
    local id = "currency:" .. currencyID
    toast.toast((hex and (hex .. name .. "|r") or name) .. " +" .. ns.commas(total), {
        id = id, icon = info and info.iconFileID, color = color, iconColor = color, duration = 4,
        description = describeCurrency(info), onDismiss = onGone, onAutoClose = onGone,
    })
    -- The chat line can arrive before the total is updated: read it again a moment later.
    ns.after(0.5, function() ToastMix.update(id, { description = describeCurrency(currencyInfo(currencyID)) }) end)
end

local function showMoney(total, atVendor)
    toast.success("+" .. ns.coins(total), {
        id = "money", duration = 3, icon = ICONS.gold,
        description = ns.line(ns.hint(atVendor and "From the vendor" or "Looted"), ns.field("You Have", ns.coins(GetMoney()))),
    })
end

-- totals: itemID -> pieces. The value counts only items the client has details for; if one is missing, the value is
-- left out rather than shown too low.
local function showJunk(totals)
    if not ns.option("junk") then return end
    local pieces, value, known, icon = 0, 0, true, nil
    for itemID, count in pairs(totals) do
        pieces = pieces + count
        local sellPrice = C_Item and C_Item.GetItemInfo and select(11, C_Item.GetItemInfo(itemID))
        if sellPrice then value = value + sellPrice * count else known = false end
        icon = icon or (C_Item.GetItemIconByID and C_Item.GetItemIconByID(itemID))
    end
    if pieces == 0 then return end
    toast.toast("+" .. pieces .. " " .. ns.title("gray " .. (pieces == 1 and "item" or "items") .. " this minute"), {
        id = "junk", duration = 5, icon = icon or ICONS.junk, color = COLORS.junk,
        description = ns.line(ns.field("Sells For", known and value > 0 and ns.coins(value) or nil), ns.hint("Sell at a vendor")),
    })
end

ToastMix.RegisterHook("loot", function()
    local counts = {} -- itemID or "currency:ID" -> amount in the current burst (while its toast is up)
    local function forget(key) return function() counts[key] = nil end end
    local money = { last = 0, total = 0, at = 0 }
    local junk = ns.window(JUNK_WINDOW, showJunk)

    ns.listen({
        CHAT_MSG_LOOT = function(message)
            local link, itemID, count = ns.ownLoot(message)
            if not link then return end
            local q = quality(link, itemID)
            if q == 0 then junk.add(itemID, count) end
            if q < (ns.option("common") and 1 or MIN_QUALITY) then return end
            if q < MIN_QUALITY and isQuestItem(itemID) then return end -- the quests hook shows its progress
            counts[itemID] = (counts[itemID] or 0) + count
            showItem(link, itemID, q, counts[itemID], forget(itemID))
        end,
        CHAT_MSG_CURRENCY = function(message)
            if not ns.option("currency") then return end
            local link, currencyID, count = ownCurrency(message)
            if not link or SKIP_CURRENCY[currencyID] then return end
            local key = "currency:" .. currencyID
            counts[key] = (counts[key] or 0) + count
            showCurrency(link, currencyID, counts[key], forget(key))
        end,
        PLAYER_MONEY = function()
            local current = GetMoney()
            local delta = current - money.last
            money.last = current
            if delta <= 0 then return end -- spending is not news
            local now = GetTime()
            if now - money.at > MONEY_WINDOW then money.total = 0 end
            money.at = now
            money.total = money.total + delta
            if money.total >= MONEY_MIN then showMoney(money.total, MerchantFrame and MerchantFrame:IsShown()) end
        end,
    })
    money.last = GetMoney()
end, {
    label = "Loot",
    description = "Items you loot, currency, gold looted or earned, and a one-minute summary of gray items.",
    preview = function()
        showItem("|Hitem:2589::::::::|h[Linen Cloth]|h", 2589, 1, 3)
        showMoney(12500, false)
    end,
})
