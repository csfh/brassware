-- Toaster hook "combat": low health and mana (once, re-armed when you recover), debuffs you could have dispelled, and
-- buffs about to run out (option "buffsExpiring").
-- Death is left to the game's own dialog (Release, soulstone, death recap). Health, power and aura data can be secret
-- during combat restrictions: those are skipped, never guessed.
--
-- Buffs running out: a buff of 5 minutes or more (so procs never count), and a weapon enchant (poison, oil, stone),
-- gets a card a minute before it ends, with the time left as a bar and as seconds that count down. At zero the card
-- waits for the game: when the buff is removed it says it ended; a refresh takes the card away; dying takes it away too
-- (the death dialog has the screen). Removed before its last minute (cancelled, dispelled) nothing shows.

local _, ns = ...
local toast = _G.ToastMix

local HEALTH_LOW, HEALTH_REARM = 0.20, 0.50
local MANA_LOW, MANA_REARM = 0.15, 0.40
local ICONS, COLORS, DISPEL_COLORS = ns.Style.ICONS, ns.Style.COLORS, ns.Style.DISPEL

local function showLow(kind, f, current, maximum)
    local health = kind == "health"
    local show = health and toast.error or toast.warning
    show(ns.title(health and "low health" or "low mana"), {
        id = "low" .. kind, duration = 4, progress = f, color = (not health) and COLORS.mana or nil,
        icon = health and ICONS.health or ICONS.mana,
        badge = ns.percent(current, maximum),
        description = ns.line(ns.field(health and "Health" or "Mana", ns.percent(current, maximum) .. " left"),
            ns.field("Amount", ns.commas(current) .. " / " .. ns.commas(maximum))),
    })
end

local BUFF_MIN_DURATION = 300 -- seconds: shorter buffs are never tracked
local WARN_BEFORE = 60
local ENCHANT_SLOTS = { -- what GetWeaponEnchantInfo returns, in its order
    { key = "mainhand", slot = 16, label = ns.title("main hand enchant") },
    { key = "offhand", slot = 17, label = ns.title("off hand enchant") },
}
local ENCHANT_ROUNDING = 1 -- seconds: the enchant's time left comes in milliseconds, read at slightly different moments

local function showDebuff(name, icon, dispel, stacks, duration, source)
    local color = DISPEL_COLORS[dispel]
    toast.warning(name, {
        id = "debuff:" .. name, icon = icon, iconColor = color, duration = 5,
        badge = (tonumber(stacks) or 0) > 1 and tostring(stacks) or nil,
        description = ns.line(ns.field("Debuff", (color and ns.hex(color) or "") .. dispel .. "|r"),
            ns.field("Stacks", (tonumber(stacks) or 0) > 1 and stacks or nil),
            ns.field("Lasts", (tonumber(duration) or 0) > 0 and ns.duration(duration) or nil),
            ns.field("From", type(source) == "string" and source or nil)),
    })
end

ToastMix.RegisterHook("combat", function()
    local lowHealth, lowMana = false, false

    local function fraction(current, maximum)
        current, maximum = ns.readable(current), ns.readable(maximum)
        if type(current) == "number" and type(maximum) == "number" and maximum > 0 then return current / maximum, current, maximum end
    end

    ----------------------------------------------------------------------------
    -- Buffs running out
    ----------------------------------------------------------------------------
    local tracked = {} -- key (aura instance ID, or "mainhand"/"offhand") -> { name, icon, expires, warned }
    local checkEnchants -- (below)

    local function cardId(key) return "buff:" .. tostring(key) end

    local function warn(key, b)
        local remaining = b.expires - GetTime()
        if remaining <= 0 or not ns.option("buffsExpiring") then return end
        b.warned = true
        local function timeLeft(seconds) return ns.field("Runs Out In", ns.duration(seconds)) end
        toast.warning(b.name .. " " .. ns.title("runs out"), {
            id = cardId(key), option = "buffsExpiring", icon = b.icon or nil, duration = remaining,
            countdown = true, hold = true, description = timeLeft(remaining), describe = timeLeft,
        })
    end

    -- Start watching, or watch again after a refresh: one timer to the last minute; a refreshed buff's old timer finds
    -- a different table in `tracked` and does nothing.
    local function watch(key, name, icon, expires)
        local old = tracked[key]
        if old and math.abs(old.expires - expires) < (type(key) == "string" and ENCHANT_ROUNDING or 0.001) then return end
        if old and old.warned then toast.dismiss(cardId(key)) end
        local b = { name = name, icon = icon, expires = expires }
        tracked[key] = b
        local wait = expires - WARN_BEFORE - GetTime()
        if wait <= 0 then warn(key, b)
        else ns.after(wait, function() if tracked[key] == b then warn(key, b) end end) end
        -- an enchant's end may come with no event: ask the game again just after the end it gave
        if type(key) == "string" then
            ns.after(math.max(expires - GetTime(), 0) + 0.5, function() if tracked[key] == b then checkEnchants() end end)
        end
    end

    -- Stop watching. `ended`: the game removed it, so a card that is up says so; otherwise the card just goes.
    local function unwatch(key, ended)
        local b = tracked[key]
        if not b then return end
        tracked[key] = nil
        if not b.warned then return end
        if ended and not UnitIsDeadOrGhost("player") then
            toast.update(cardId(key), {
                message = b.name .. " " .. ns.title("ended"), type = "info", countdown = false, hold = false, duration = 4,
                description = "",
            })
        else
            toast.dismiss(cardId(key))
        end
    end

    -- An aura data table -> watched when it is a long enough buff the game shows us in full.
    local function consider(aura)
        if type(aura) ~= "table" or ns.readable(aura) == nil then return nil end
        local id = ns.readable(aura.auraInstanceID)
        if id == nil then return nil end
        local name, icon = ns.readable(aura.name), ns.readable(aura.icon)
        local duration, expires = ns.readable(aura.duration), ns.readable(aura.expirationTime)
        if ns.readable(aura.isHelpful) and type(name) == "string" and type(duration) == "number"
            and duration >= BUFF_MIN_DURATION and type(expires) == "number" and expires > 0 then
            watch(id, name, icon, expires)
        end
        return id
    end

    -- Every buff the game lists now. Instance IDs are renewed on a full update, so the old ones just go (no "ended":
    -- the buff may well still be there, under its new ID).
    local function rebuild()
        local seen = {}
        if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
            for i = 1, 255 do
                local aura = C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")
                if aura == nil then break end
                local id = consider(aura)
                if id ~= nil then seen[id] = true end
            end
        end
        for key in pairs(tracked) do
            if type(key) ~= "string" and not seen[key] then unwatch(key, false) end
        end
    end

    function checkEnchants()
        if not GetWeaponEnchantInfo then return end
        local info = { GetWeaponEnchantInfo() }
        for i, e in ipairs(ENCHANT_SLOTS) do
            local has, ms = info[(i - 1) * 4 + 1], info[(i - 1) * 4 + 2]
            local secret = issecretvalue and (issecretvalue(has) or issecretvalue(ms))
            if not secret then
                if has and type(ms) == "number" and ms > 0 then
                    local icon = GetInventoryItemTexture and GetInventoryItemTexture("player", e.slot)
                    watch(e.key, e.label, icon, GetTime() + ms / 1000)
                elseif not has then
                    unwatch(e.key, true) -- the game says there is no enchant on it now
                end
            end
        end
    end

    ns.listen({
        UNIT_INVENTORY_CHANGED = function(unit) if unit == "player" then checkEnchants() end end,
        WEAPON_ENCHANT_CHANGED = checkEnchants,
    }, { UNIT_INVENTORY_CHANGED = "player" })

    ns.listen({
        UNIT_HEALTH = function(unit)
            if unit ~= "player" then return end
            local f, current, maximum = fraction(UnitHealth("player"), UnitHealthMax("player"))
            if not f or UnitIsDeadOrGhost("player") then return end
            if f >= HEALTH_REARM then lowHealth = false
            elseif f < HEALTH_LOW and not lowHealth then
                lowHealth = true
                showLow("health", f, current, maximum)
            end
        end,
        UNIT_POWER_UPDATE = function(unit)
            if unit ~= "player" then return end
            local _, token = UnitPowerType("player")
            if token ~= "MANA" then return end
            local f, current, maximum = fraction(UnitPower("player", 0), UnitPowerMax("player", 0))
            if not f then return end
            if f >= MANA_REARM then lowMana = false
            elseif f < MANA_LOW and not lowMana then
                lowMana = true
                showLow("mana", f, current, maximum)
            end
        end,
        UNIT_AURA = function(unit, updateInfo)
            if unit ~= "player" then return end
            if type(updateInfo) ~= "table" or ns.readable(updateInfo) == nil then return end
            if ns.readable(updateInfo.isFullUpdate) then rebuild(); return end
            local updated = ns.readable(updateInfo.updatedAuraInstanceIDs)
            if type(updated) == "table" and C_UnitAuras and C_UnitAuras.GetAuraDataByAuraInstanceID then
                for _, id in ipairs(updated) do
                    id = ns.readable(id)
                    if id ~= nil and tracked[id] then consider(C_UnitAuras.GetAuraDataByAuraInstanceID("player", id)) end
                end
            end
            local removed = ns.readable(updateInfo.removedAuraInstanceIDs)
            if type(removed) == "table" then
                for _, id in ipairs(removed) do
                    id = ns.readable(id)
                    if id ~= nil then unwatch(id, true) end
                end
            end
            local added = ns.readable(updateInfo.addedAuras)
            if type(added) ~= "table" then return end
            for _, aura in ipairs(added) do
                consider(aura)
                if type(aura) == "table" then
                    local name, icon, dispel, harmful = ns.readable(aura.name), ns.readable(aura.icon), ns.readable(aura.dispelName), ns.readable(aura.isHarmful)
                    if harmful and type(dispel) == "string" and dispel ~= "" and type(name) == "string" then
                        local source = ns.readable(aura.sourceUnit)
                        source = type(source) == "string" and UnitExists and UnitExists(source) and ns.readable(UnitName(source)) or nil
                        showDebuff(name, icon, dispel, ns.readable(aura.applications), ns.readable(aura.duration), source)
                    end
                end
            end
        end,
    }, { UNIT_HEALTH = "player", UNIT_POWER_UPDATE = "player", UNIT_AURA = "player" })

    -- what you log in or reload with: those buffs and enchants still warn
    rebuild()
    checkEnchants()
end, {
    label = "Combat",
    description = "Low health and mana, debuffs you can dispel, and buffs about to run out.",
    preview = function()
        showLow("health", 0.18, 780, 4300)
        showDebuff("Frostbolt", "Interface\\Icons\\Spell_Frost_FrostBolt02", "Magic", 2, 8, "Auldrion")
    end,
})
