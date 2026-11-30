-- Toaster hook "warnings": low durability and nearly full bags, each warning once on the way down and re-arming when
-- things are fixed, so it never nags. At a vendor that can help, one toast offers to repair everything and to sell the
-- gray junk, with the cost and the value.
-- Ammo running low and a hunter pet getting hungry (option "ammoPet"), the same once-and-re-arm way. Instance resets
-- and the "too many instances" lockout (option "instances"), in the game's own words.

local _, ns = ...
local toast = _G.ToastMix

local DURABILITY_WARN, DURABILITY_CRITICAL, DURABILITY_REARM = 25, 10, 50 -- percent
local BAGS_WARN, BAGS_REARM = 3, 5                                         -- free slots
local AMMO_WARN, AMMO_REARM = 200, 400                                     -- rounds
local ICONS = ns.Style.ICONS
-- The game's messages for instances, by global name. A name this client lacks is skipped (no English stand-in).
local INSTANCE_MESSAGES = {
    { "INSTANCE_RESET_SUCCESS", "success" },
    { "INSTANCE_RESET_FAILED", "error" }, { "INSTANCE_RESET_FAILED_OFFLINE", "error" },
    { "INSTANCE_RESET_FAILED_ZONING", "error" },
    { "TRANSFER_ABORT_TOO_MANY_INSTANCES", "limit" }, { "ERR_TOO_MANY_INSTANCES", "limit" },
    { "ERR_LFG_FARM_LIMIT", "limit" },
}

local C = C_Container or {}

-- The most damaged item (percent, slot) and how many items are under half.
local function durability()
    local lowest, lowestSlot, low = nil, nil, 0
    for slot = 1, 18 do
        local current, maximum = GetInventoryItemDurability(slot)
        if current and maximum and maximum > 0 then
            local pct = current * 100 / maximum -- (not current / maximum * 100: 29 of 100 would come out as 28.99...)
            if pct < 50 then low = low + 1 end
            if not lowest or pct < lowest then lowest, lowestSlot = pct, slot end
        end
    end
    return lowest, lowestSlot, low
end

-- Free and total slots in the ordinary bags.
local function bagSpace()
    if not (C.GetContainerNumFreeSlots and C.GetContainerNumSlots) then return nil end
    local free, total = 0, 0
    for bag = 0, NUM_BAG_SLOTS or 4 do
        local n, bagType = C.GetContainerNumFreeSlots(bag)
        if n and (bagType == nil or bagType == 0) then
            free = free + n
            total = total + (C.GetContainerNumSlots(bag) or 0)
        end
    end
    return free, total
end

-- The gray items in the bags: how many stacks, what they sell for, and where they are.
local function junk()
    local stacks, value, slots = 0, 0, {}
    if not C.GetContainerItemInfo then return stacks, value, slots end
    for bag = 0, NUM_BAG_SLOTS or 4 do
        for slot = 1, (C.GetContainerNumSlots and C.GetContainerNumSlots(bag) or 0) do
            local info = C.GetContainerItemInfo(bag, slot)
            if info and info.quality == 0 and not info.hasNoValue and info.itemID then
                local price = select(11, C_Item.GetItemInfo(info.itemID)) or 0
                if price > 0 then
                    stacks = stacks + 1
                    value = value + price * (info.stackCount or 1)
                    slots[#slots + 1] = { bag, slot }
                end
            end
        end
    end
    return stacks, value, slots
end

local function itemName(slot)
    local link = slot and GetInventoryItemLink and GetInventoryItemLink("player", slot)
    return link and link:match("%[(.-)%]")
end

local function showDurability(pct, name, icon, low, critical)
    local show = critical and toast.error or toast.warning
    show(ns.title(critical and "armor nearly broken" or "armor wearing down"), {
        id = "durability", duration = 10, icon = icon or ICONS.durability, badge = math.floor(pct) .. "%",
        progress = pct / 100,
        description = ns.line(ns.field("Item", name or "Most damaged"), ns.field("Durability", math.floor(pct) .. "%"),
            ns.field("Under Half", low > 1 and low or nil), ns.hint("Repair at an armor or weapon vendor")),
    })
end

local function showBags(free, total, junkStacks, junkValue)
    local full = free == 0
    local show = full and toast.error or toast.warning
    show(ns.title(full and "bags full" or "bags nearly full"), {
        id = "bags", duration = 10, icon = ICONS.bags, badge = free,
        progress = total and total > 0 and (total - free) / total or nil,
        description = ns.line(ns.field("Free Slots", full and "none: new loot will be lost" or (free .. " of " .. (total or "?"))),
            ns.field("Gray Items", junkStacks > 0 and (junkStacks .. ", worth " .. ns.coins(junkValue)) or "none to sell")),
    })
end

local function showVendor(repairCost, junkStacks, junkValue, sell)
    local repair = repairCost > 0
    local money = GetMoney and GetMoney() or 0
    toast.info(repair and (ns.title("repair for", true) .. " " .. ns.coins(repairCost)) or ns.title("sell junk"), {
        id = "vendor", duration = 15, icon = repair and ICONS.repair or ICONS.gold,
        description = ns.line(repair and (repairCost > money and ns.field("Repair", ns.alert("you can't afford it"))
                or ns.field("You Have", ns.coins(money))) or nil,
            ns.field("Gray Items", junkStacks > 0 and (junkStacks .. ", sell for " .. ns.coins(junkValue)) or nil)),
        action = repair and repairCost <= money and { label = "Repair All", onClick = function()
            if RepairAllItems then RepairAllItems() end
            -- then the junk, as its own toast (once this one has gone)
            if junkStacks > 0 then ns.after(0.3, function() showVendor(0, junkStacks, junkValue, sell) end) end
        end } or (junkStacks > 0 and { label = "Sell Junk", onClick = sell } or nil),
        cancel = { label = "Not Now" },
    })
end

ToastMix.RegisterHook("warnings", function()
    local durabilityLevel, bagLevel, ammoLevel = 0, 0, 0 -- 0 fine, 1 warned, 2 critical

    -- Ammo: only while the ammo slot holds some. When the last round is used the slot empties; that counts as out of
    -- ammo only if the game says none of that ammo is left in the bags (not when you took it out yourself).
    local lastAmmo
    local function checkAmmo()
        if not (GetInventoryItemID and GetInventoryItemCount) then return end
        local slot = INVSLOT_AMMO or 0
        local id, count = GetInventoryItemID("player", slot), nil
        if id then
            lastAmmo, count = id, GetInventoryItemCount("player", slot)
        elseif lastAmmo then
            local itemCount = C_Item and C_Item.GetItemCount or GetItemCount
            if itemCount and itemCount(lastAmmo) == 0 then count = 0 end
        end
        count = tonumber(ns.readable(count))
        if not count then return end
        if count >= AMMO_REARM then ammoLevel = 0; return end
        local level = count == 0 and 2 or (count < AMMO_WARN and 1 or ammoLevel)
        if level <= ammoLevel then return end
        ammoLevel = level
        if not ns.option("ammoPet") then return end
        local name = id and GetInventoryItemLink and (GetInventoryItemLink("player", slot) or ""):match("%[(.-)%]")
        local icon = (id and GetInventoryItemTexture and GetInventoryItemTexture("player", slot))
            or (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(lastAmmo)) or ICONS.ammo
        local show = level == 2 and toast.error or toast.warning
        show(ns.title(level == 2 and "out of ammo" or "low on ammo"), {
            id = "ammo", option = "ammoPet", duration = 8, icon = icon, badge = count > 0 and tostring(count) or nil,
            description = level == 2 and ns.hint("Nothing left in your bags")
                or ns.line(ns.field("Left", ns.commas(count)), ns.field("Of", name)),
        })
    end

    -- A hunter pet's happiness (1 unhappy, 2 content, 3 happy): each drop once; rising again re-arms. The pet you have
    -- when this starts or when a pet is called is not news.
    local happiness
    local function petHappiness() return GetPetHappiness and tonumber(ns.readable(GetPetHappiness())) or nil end
    local function checkPet()
        local now = petHappiness()
        if now and happiness and now < happiness and ns.option("ammoPet") then
            local name = UnitName and ns.readable(UnitName("pet"))
            name = type(name) == "string" and name ~= "" and name or "Pet"
            if now == 1 then
                toast.warning(name .. " " .. ns.title("is unhappy"), { id = "pet", option = "ammoPet", duration = 8, icon = ICONS.petUnhappy,
                    description = ns.hint("Feed it now") })
            elseif now == 2 then
                toast.info(name .. " " .. ns.title("is content"), { id = "pet", option = "ammoPet", duration = 6, icon = ICONS.petContent,
                    description = ns.hint("Feed it soon to keep it happy") })
            end
        end
        happiness = now
    end

    -- Instances: the game's own message as the description.
    local instancePatterns = {}
    for _, entry in ipairs(INSTANCE_MESSAGES) do
        local format = _G[entry[1]]
        if type(format) == "string" then instancePatterns[#instancePatterns + 1] = { pattern = ns.pattern(format), kind = entry[2] } end
    end
    local function checkInstance(message)
        message = ns.readable(message)
        if type(message) ~= "string" or not ns.option("instances") then return end
        for _, p in ipairs(instancePatterns) do
            if ns.match(message, p.pattern) then
                local show = p.kind == "success" and toast.success or (p.kind == "limit" and toast.warning or toast.error)
                local title = ns.title(p.kind == "success" and "instance reset" or (p.kind == "limit" and "too many instances" or "instance not reset"))
                show(title, { id = "instance", option = "instances", duration = 8, description = message, icon = ICONS.instance })
                return
            end
        end
    end

    local function checkDurability()
        local pct, slot, low = durability()
        if not pct then return end
        if pct > DURABILITY_REARM then durabilityLevel = 0; return end
        local level = pct < DURABILITY_CRITICAL and 2 or (pct < DURABILITY_WARN and 1 or durabilityLevel)
        if level > durabilityLevel then
            durabilityLevel = level
            showDurability(pct, itemName(slot), slot and GetInventoryItemTexture and GetInventoryItemTexture("player", slot), low, level == 2)
        end
    end

    local function checkBags()
        local free, total = bagSpace()
        if not free then return end
        if free > BAGS_REARM then bagLevel = 0; return end
        local level = free == 0 and 2 or (free <= BAGS_WARN and 1 or bagLevel)
        if level > bagLevel then
            bagLevel = level
            local stacks, value = junk()
            showBags(free, total, stacks, value)
        end
    end

    local function sellJunk()
        if not (MerchantFrame and MerchantFrame:IsShown() and C.UseContainerItem) then return end
        local _, _, slots = junk()
        for _, at in ipairs(slots) do C.UseContainerItem(at[1], at[2]) end
    end

    -- The hearthstone: when its cooldown ends, say so (option "hearthReady"). Only a real cooldown (5 minutes or more,
    -- not the global cooldown), and only one timer per cooldown.
    local HEARTHSTONE, HEARTH_MIN = 6948, 300
    local hearthEnds -- when the cooldown we have a timer for ends (GetTime clock)
    local function hearthCooldown()
        if not (C_Item and C_Item.GetItemCooldown) then return end
        local start, duration = C_Item.GetItemCooldown(HEARTHSTONE)
        start, duration = tonumber(ns.readable(start)), tonumber(ns.readable(duration))
        if start and duration and start > 0 and duration >= HEARTH_MIN then return start + duration end
    end
    local function checkHearth()
        if not (C_Item and C_Item.GetItemCount and (C_Item.GetItemCount(HEARTHSTONE) or 0) > 0) then return end
        local ends = hearthCooldown()
        if not ends or ends == hearthEnds then return end
        hearthEnds = ends
        ns.after(math.max(ends - GetTime(), 0) + 0.5, function()
            if hearthEnds ~= ends or hearthCooldown() then return end -- a newer cooldown, or still cooling down
            hearthEnds = nil
            if not ns.option("hearthReady") then return end
            local home = GetBindLocation and GetBindLocation()
            toast.success(ns.title("hearthstone ready"), {
                id = "hearth", duration = 6,
                icon = C_Item.GetItemIconByID and C_Item.GetItemIconByID(HEARTHSTONE) or ICONS.hearthstone,
                description = ns.field("Home", home and home ~= "" and home or nil),
            })
        end)
    end

    ns.listen({
        UPDATE_INVENTORY_DURABILITY = checkDurability,
        BAG_UPDATE_COOLDOWN = checkHearth,
        PLAYER_ENTERING_WORLD = function() checkDurability(); checkBags(); checkHearth(); checkAmmo() end,
        BAG_UPDATE_DELAYED = function() checkBags(); checkAmmo() end,
        UNIT_INVENTORY_CHANGED = function(unit) if unit == "player" then checkAmmo() end end,
        UNIT_HAPPINESS = function(unit) if unit == nil or unit == "pet" then checkPet() end end,
        UNIT_PET = function(unit) if unit == "player" then happiness = petHappiness() end end,
        CHAT_MSG_SYSTEM = checkInstance,
        UI_ERROR_MESSAGE = function(_, message) checkInstance(message) end,
        MERCHANT_SHOW = function()
            local cost = CanMerchantRepair and CanMerchantRepair() and GetRepairAllCost and GetRepairAllCost() or 0
            local stacks, value = junk()
            if (cost or 0) > 0 or stacks > 0 then showVendor(cost or 0, stacks, value, sellJunk) end
        end,
        MERCHANT_CLOSED = function() toast.dismiss("vendor") end,
    }, { UNIT_INVENTORY_CHANGED = "player" })
    happiness = petHappiness()
    -- switched on mid-session: no PLAYER_ENTERING_WORLD to come, so look at the hearthstone and the ammo now
    if IsLoggedIn and IsLoggedIn() then checkHearth(); checkAmmo() end
end, {
    label = "Warnings",
    description = "Low durability, nearly full bags, low ammo and a hungry pet, and instance resets; at a vendor, "
        .. "repair everything and sell gray items.",
    preview = function()
        showDurability(18, "Linen Robe", nil, 3, false)
        showBags(2, 74, 3, 450)
    end,
})
