-- Toaster hook "rest": entering a rested area (an inn or a city) shows how much rested XP you have and what share of
-- a level that is; leaving shows how much more you gained while there. The state you log in or reload in is not news,
-- and at the level cap there is no rested XP to speak of, so nothing shows there.
-- Rested XP full (option "restedFull"): while resting, once per stay, when rested XP reaches its cap. The cap (one and
-- a half levels' worth of XP) is a game rule the API does not state; it is the one number here not read from the game.
-- Full already when you log in, reload or walk in is not news.

local _, ns = ...
local toast = _G.ToastMix

local ICON, RESTED_COLOR = ns.Style.ICONS.resting, ns.Style.COLORS.rested

local function atCap()
    if IsPlayerAtEffectiveMaxLevel then return IsPlayerAtEffectiveMaxLevel() end
    if GetMaxPlayerLevel then return (UnitLevel("player") or 0) >= GetMaxPlayerLevel() end
    return false
end

local function rested() return GetXPExhaustion and ns.readable(GetXPExhaustion()) or 0 end

local function place()
    local sub, zone = GetSubZoneText and GetSubZoneText() or "", GetZoneText and GetZoneText() or ""
    return sub ~= "" and sub or (zone ~= "" and zone or nil)
end

local RESTED_CAP = 1.5 -- levels' worth of XP (the game rule, see above)

local function full()
    local maximum = ns.readable(UnitXPMax("player"))
    local amount = rested()
    return type(maximum) == "number" and maximum > 0 and type(amount) == "number" and amount >= maximum * RESTED_CAP
end

local function share(amount)
    local maximum = ns.readable(UnitXPMax("player"))
    if not maximum or maximum <= 0 then return nil end
    return math.floor(amount / maximum * 100 + 0.5) .. "% of a level"
end

ToastMix.RegisterHook("rest", function()
    local resting = IsResting and IsResting() or false
    local entered = resting and rested() or nil
    local fullShown = resting and full() -- once per stay; full on arrival is not news

    ns.listen({
        PLAYER_UPDATE_RESTING = function()
            local now = IsResting and IsResting() or false
            if now == resting then return end
            resting = now
            if atCap() then entered = nil; return end
            local amount = rested() or 0
            fullShown = now and full()
            if now then
                entered = amount
                local where = place()
                toast.info(where and (ns.title("resting in", true) .. " " .. where) or ns.title("resting"), {
                    id = "rested", duration = 5, icon = ICON, color = RESTED_COLOR,
                    description = ns.line(amount > 0 and ns.field("Rested XP", ns.commas(amount)) or ns.hint("No rested XP yet"),
                        ns.field("Worth", amount > 0 and share(amount) or nil)),
                })
            else
                local gained = entered and amount - entered or 0
                entered = nil
                if gained > 0 then
                    toast.info("+" .. ns.commas(gained) .. " " .. ns.title("rested xp while resting"), {
                        id = "rested", duration = 5, icon = ICON, color = RESTED_COLOR,
                        description = ns.line(ns.field("Rested XP", ns.commas(amount)), ns.field("Worth", share(amount))),
                    })
                end
            end
        end,
        UPDATE_EXHAUSTION = function()
            if not resting or fullShown or atCap() or not full() then return end
            fullShown = true
            if not ns.option("restedFull") then return end
            local amount = rested() or 0
            toast.success(ns.title("rested xp full"), {
                id = "rested", option = "restedFull", duration = 6, icon = ICON, color = RESTED_COLOR,
                description = ns.line(ns.field("Rested XP", ns.commas(amount)), ns.field("Worth", share(amount)),
                    ns.hint("It won't grow any more")),
            })
        end,
    })
end, {
    label = "Resting",
    description = "Entering and leaving an inn or city, with your rested XP, and when it is full.",
    preview = function()
        local where = "Goldshire"
        toast.info(ns.title("resting in", true) .. " " .. where, {
            id = "preview:rested", duration = 6, icon = ICON, color = RESTED_COLOR,
            description = ns.line(ns.field("Rested XP", ns.commas(2400)), ns.field("Worth", "65% of a level")),
        })
    end,
})
