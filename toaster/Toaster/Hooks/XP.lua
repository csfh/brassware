-- Toaster hook "xp": two kinds of toast for experience and honor.
--  * Each gain: "+N XP" with a bar to the next level and how many more gains like the last one that takes. A burst
--    (a few kills in a row) is one toast whose total grows.
--  * A one-minute summary: the first gain opens a 60-second window; when it closes, one toast reports the total, the
--    bar to the next level, the pace per hour, how long the level takes at that pace and how many kills it took.
--    A minute without gains shows nothing.
--  * Almost there: once per level, when one more gain like the last one would level you up (option "almostThere").

local _, ns = ...
local toast = _G.ToastMix

local WINDOW = 60            -- seconds from the first gain to the summary
local MAX_ETA_MINUTES = 600  -- a pace slower than this says nothing useful

local ICONS, COLORS = ns.Style.ICONS, ns.Style.COLORS
local function xpColor(rested) return (rested and rested > 0) and COLORS.rested or COLORS.xp end

local function showXPGain(total, last, current, maximum, level, rested, onGone)
    if not ns.option("xpGain") then return end
    local remaining = maximum - current
    local more = last > 0 and math.ceil(remaining / last) or nil
    toast.info("+" .. ns.commas(total) .. " " .. ns.title("xp"), {
        id = "xp", duration = 4, icon = ICONS.xp, color = xpColor(rested), onDismiss = onGone, onAutoClose = onGone, badge = ns.percent(current, maximum),
        progress = current / maximum,
        description = ns.line(ns.field("To Level " .. (level + 1), ns.commas(remaining)),
            ns.field("More Like That", more),
            ns.field("Rested XP", rested and rested > 0 and ns.commas(rested) or nil)),
    })
end

local function showXP(gained, kills, current, maximum, level, rested)
    if not ns.option("xpMinute") then return end
    local remaining = maximum - current
    local perMinute = gained * 60 / WINDOW
    local eta = remaining > 0 and remaining / perMinute or nil
    toast.info("+" .. ns.commas(gained) .. " " .. ns.title("xp this minute"), {
        id = "xp-minute", duration = 6, icon = ICONS.xp, color = xpColor(rested), badge = ns.percent(current, maximum),
        progress = current / maximum,
        description = ns.line(
            ns.field("To Level " .. (level + 1), ns.commas(remaining)),
            ns.field("Rate", ns.short(perMinute * 60) .. " XP/hr"),
            ns.field("Kills", kills > 0 and kills or nil),
            ns.field("Level In", (eta and eta <= MAX_ETA_MINUTES) and ("~" .. ns.duration(math.max(1, math.floor(eta + 0.5)) * 60)) or nil),
            ns.field("Rested XP", rested and rested > 0 and ns.commas(rested) or nil)),
    })
end

local function showAlmost(remaining, level)
    if not ns.option("almostThere") then return end
    toast.success(ns.title("almost level") .. " " .. (level + 1), {
        id = "almost", duration = 5, icon = ICONS.xp, color = COLORS.xp,
        description = ns.line(ns.field("To Level " .. (level + 1), ns.commas(remaining)), ns.hint("One more gain like the last one")),
    })
end

local function honorIcon()
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    return { faction == "Horde" and "PVPCurrency-Honor-Horde" or "PVPCurrency-Honor-Alliance", ICONS.honor[2] }
end

local function showHonorGain(total, current, maximum, level, onGone)
    if not ns.option("xpGain") then return end
    toast.info("+" .. ns.commas(total) .. " " .. ns.title("honor"), {
        id = "honor", duration = 4, badge = level, onDismiss = onGone, onAutoClose = onGone, icon = honorIcon(),
        progress = maximum > 0 and current / maximum or nil,
        description = ns.line(ns.field("Honor Level", level),
            ns.field("To Next Level", maximum > 0 and ns.commas(maximum - current) or nil)),
    })
end

local function showHonor(gained, current, maximum, level)
    if not ns.option("xpMinute") then return end
    toast.info("+" .. ns.commas(gained) .. " " .. ns.title("honor this minute"), {
        id = "honor-minute", duration = 6, badge = level, icon = honorIcon(),
        progress = (current and maximum and maximum > 0) and current / maximum or nil,
        description = ns.line(ns.field("Honor Level", level),
            ns.field("To Next Level", (current and maximum and maximum > 0) and ns.commas(maximum - current) or nil),
            ns.field("Rate", ns.short(gained * 3600 / WINDOW) .. " honor/hr")),
    })
end

ToastMix.RegisterHook("xp", function()
    local xp = { last = nil, maximum = nil, total = 0 }
    local honor = { last = nil, total = 0 }
    local function forgetXP() xp.total = 0 end
    local function forgetHonor() honor.total = 0 end

    -- the minute: XP and kills share one window, so it does not matter which of the two events comes first
    local xpMinute = ns.window(WINDOW, function(totals)
        local gained = totals.xp or 0
        if gained <= 0 or not xp.last or not xp.maximum or xp.maximum <= 0 then return end
        local rested = GetXPExhaustion and ns.readable(GetXPExhaustion()) or nil
        showXP(gained, totals.kills or 0, xp.last, xp.maximum, UnitLevel("player") or 0, rested)
    end)

    local honorMinute = ns.window(WINDOW, function(totals)
        local gained = totals.honor or 0
        if gained <= 0 then return end
        local current, maximum = ns.readable(UnitHonor("player")), ns.readable(UnitHonorMax("player"))
        showHonor(gained, current, maximum, UnitHonorLevel and ns.readable(UnitHonorLevel("player")))
    end)

    ns.listen({
        PLAYER_XP_UPDATE = function(unit)
            if unit ~= "player" then return end
            local current, maximum = ns.readable(UnitXP("player")), ns.readable(UnitXPMax("player"))
            if not current or not maximum or maximum <= 0 then return end
            if xp.last then
                local gained = current - xp.last
                if gained < 0 then gained = (xp.maximum or maximum) - xp.last + current end -- crossed a level
                if gained > 0 then
                    xp.total = xp.total + gained
                    local rested = GetXPExhaustion and ns.readable(GetXPExhaustion()) or nil
                    local level = UnitLevel("player") or 0
                    showXPGain(xp.total, gained, current, maximum, level, rested, forgetXP)
                    if maximum - current > 0 and maximum - current <= gained and xp.almostAt ~= level then
                        xp.almostAt = level
                        showAlmost(maximum - current, level)
                    end
                    xpMinute.add("xp", gained)
                end
            end
            xp.last, xp.maximum = current, maximum
        end,
        CHAT_MSG_COMBAT_XP_GAIN = function(message)
            if ns.killed(message) then xpMinute.add("kills", 1) end
        end,
        HONOR_XP_UPDATE = function(unit)
            if unit and unit ~= "player" then return end
            local current, maximum = ns.readable(UnitHonor("player")), ns.readable(UnitHonorMax("player"))
            if not current or not maximum then return end
            if honor.last and current > honor.last then
                local gained = current - honor.last
                honor.total = honor.total + gained
                showHonorGain(honor.total, current, maximum, UnitHonorLevel and ns.readable(UnitHonorLevel("player")), forgetHonor)
                honorMinute.add("honor", gained)
            end
            honor.last = current
        end,
    })
    xp.last, xp.maximum = ns.readable(UnitXP("player")), ns.readable(UnitXPMax("player"))
    honor.last = ns.readable(UnitHonor("player"))
end, {
    label = "Experience and honor",
    description = "XP and honor gained, per gain and as a one-minute summary.",
    preview = function()
        showXPGain(120, 60, 1800, 3000, 11, 0)
        showXP(1900, 14, 1800, 3000, 11, 0)
    end,
})
