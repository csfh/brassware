-- Toaster hook "session": every 30 minutes, one toast sums up what those minutes brought: XP and kills, gold looted
-- or earned, quests turned in, levels and deaths, and how long the level takes at that pace. Thirty minutes with
-- nothing to report show nothing. Its "Whole session" button shows the same since the hook was switched on (at login,
-- unless it was switched on later in the settings).
-- This hook keeps its own count from the game's events, so it works whichever other hooks are switched off.

local _, ns = ...
local toast = _G.ToastMix

local PERIOD = 30 * 60 -- seconds
local ICON = ns.Style.ICONS.session

local function empty() return { xp = 0, kills = 0, money = 0, quests = 0, levels = 0, deaths = 0 } end

local function anything(c)
    return c.xp > 0 or c.kills > 0 or c.money > 0 or c.quests > 0 or c.levels > 0 or c.deaths > 0
end

local function describe(c, seconds)
    local eta
    local current, maximum = ns.readable(UnitXP("player")), ns.readable(UnitXPMax("player"))
    if c.xp > 0 and seconds > 0 and current and maximum and maximum > current then
        eta = (maximum - current) / (c.xp / seconds)
    end
    return ns.line(
        ns.field("XP", c.xp > 0 and ("+" .. ns.short(c.xp)) or nil),
        ns.field("Kills", c.kills > 0 and c.kills or nil),
        ns.field("Money", c.money > 0 and ("+" .. ns.coins(c.money)) or nil),
        ns.field("Quests", c.quests > 0 and c.quests or nil),
        ns.field("Levels", c.levels > 0 and c.levels or nil),
        ns.field("Deaths", c.deaths > 0 and c.deaths or nil),
        ns.field("Level In", eta and ("~" .. ns.duration(eta)) or nil))
end

ToastMix.RegisterHook("session", function()
    local total, period = empty(), empty()
    local started, periodStarted = GetTime(), GetTime()
    local xp = { last = ns.readable(UnitXP("player")), maximum = ns.readable(UnitXPMax("player")) }
    local money = GetMoney()

    local function add(key, n)
        total[key] = total[key] + n
        period[key] = period[key] + n
    end

    local function showTotal()
        local seconds = GetTime() - started
        toast.info(ns.title("whole session in " .. ns.duration(seconds)), {
            id = "session-total", duration = 10, icon = ICON,
            description = anything(total) and describe(total, seconds) or ns.hint("Nothing to report yet"),
        })
    end

    local function recap()
        local seconds = GetTime() - periodStarted
        if anything(period) then
            toast.info(ns.title("last " .. ns.duration(seconds)), {
                id = "session", duration = 10, icon = ICON, description = describe(period, seconds),
                action = { label = "Whole Session", onClick = showTotal },
            })
        end
        period, periodStarted = empty(), GetTime()
        ns.after(PERIOD, recap)
    end
    ns.after(PERIOD, recap)

    ns.listen({
        PLAYER_XP_UPDATE = function(unit)
            if unit ~= "player" then return end
            local current, maximum = ns.readable(UnitXP("player")), ns.readable(UnitXPMax("player"))
            if not current or not maximum or maximum <= 0 then return end
            if xp.last then
                local gained = current - xp.last
                if gained < 0 then gained = (xp.maximum or maximum) - xp.last + current end -- crossed a level
                if gained > 0 then add("xp", gained) end
            end
            xp.last, xp.maximum = current, maximum
        end,
        CHAT_MSG_COMBAT_XP_GAIN = function(message)
            if ns.killed(message) then add("kills", 1) end
        end,
        PLAYER_MONEY = function()
            local current = GetMoney()
            if current > money then add("money", current - money) end -- spending is not counted
            money = current
        end,
        QUEST_TURNED_IN = function() add("quests", 1) end,
        PLAYER_LEVEL_UP = function() add("levels", 1) end,
        PLAYER_DEAD = function() add("deaths", 1) end,
    })
end, {
    label = "Session recap",
    description = "Every 30 minutes: XP, kills, gold, quests, levels, deaths and time to level.",
    preview = function()
        local sample = { xp = 48000, kills = 52, money = 32000, quests = 12, levels = 1, deaths = 0 }
        toast.info(ns.title("last " .. ns.duration(1800)), {
            id = "preview:session", duration = 10, icon = ICON, description = describe(sample, 1800),
            action = { label = "Whole Session" },
        })
    end,
})
