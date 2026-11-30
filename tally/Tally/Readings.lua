-- Readings: what each of Tally's four states says about the character, and which state the bar shows.
--
-- Nothing here touches the game. The glue (Bar.lua) reads the game's numbers into a snapshot and hands it in; what
-- comes back is plain data to draw. A number the game would not give (a secret value in combat, or no such thing on
-- this client) is nil in the snapshot, and nil means "no data": that state is skipped, never an error.
--
--   snapshot = {
--       now = seconds (a clock that only goes forward), money = copper,
--       xp = { cur, total, level, rested },                  nil at max level or with experience off
--       reputation = { name, standing, lo, hi, label, color },  the watched faction; nil if none
--                                                            (standing within lo..hi; label the standing's name;
--                                                            color {r,g,b} the standing's colour, optional)
--       honor = { cur, total, level },                       nil if honor is not in play
--   }
--
--   local readings = Readings.new(settings)       settings.goldStep: gold per fill of the Gold bar (default 10)
--   readings.read(key, snapshot)                  -> reading, or nil when that state has no data
--   readings.pick(snapshot, enabled, remembered)  -> the state to show now: the remembered one if it is switched on
--                                                    and has data, else the first that is, else nil
--   readings.step(snapshot, enabled, current, d)  -> the next switched-on state with data, d = 1 or -1, or nil
--   readings.resetGold(snapshot)                  start the Gold session now (it lives in memory only)
--
--   reading = { key, color = {r,g,b}, label, percent, numbers, extra, fill (0..1, nil for none), rested (0..1, nil) }
--   Readings.KEYS    the states in the order they cycle      Readings.NONE   the reading for "nothing to show"
--   Readings.format  comma, percent and money, as the bar writes them
--
-- `enabled` is the page's switches, { xp = false } turns one off; a state not named is on.

local _, Tally = ...
local Readings = {}
Tally.Readings = Readings

local floor, abs, min, max = math.floor, math.abs, math.min, math.max

Readings.KEYS = { "xp", "reputation", "honor", "gold" }

local WARMUP = 30        -- seconds of a Gold session before a rate is shown
local DEFAULT_STEP = 10  -- gold the Gold bar fills in, then starts over
local COPPER_PER_GOLD = 10000

local COLORS = {
    xp = { 0.58, 0.0, 0.55 },
    reputation = { 0.0, 0.6, 0.1 },
    honor = { 1.0, 0.24, 0.0 },
    gold = { 1.0, 0.82, 0.0 },
}

Readings.NONE = { key = "none", color = { 0.5, 0.5, 0.5 }, label = "No data", percent = "", numbers = "" }

--------------------------------------------------------------------------------
-- Writing numbers
--------------------------------------------------------------------------------

local function comma(n)
    local text = string.format("%d", floor(abs(n) + 0.5))
    local count
    repeat text, count = text:gsub("^(%d+)(%d%d%d)", "%1,%2") until count == 0
    return (n < 0 and "-" or "") .. text
end

-- Worked out as cur * 100 / total: through cur / total the share picks up floating point dust, and floor then reads 29
-- of 100 as 28 (29 / 100 * 100 is 28.999999999999996).
local function percent(cur, total)
    return total > 0 and string.format("%d%%", floor(cur * 100 / total)) or "0%"
end

-- copper as "12g 34s", "34s 5c" or "5c", with a sign if asked for ("+12g 34s"). Less than a copper is nothing, and
-- nothing has no minus: a loss of half a copper reads "0c", not "-0c".
local function money(copper, signed)
    local rest = floor(abs(copper))
    local sign = copper < 0 and rest > 0 and "-" or (signed and "+" or "")
    local gold, silver = floor(rest / COPPER_PER_GOLD), floor(rest % COPPER_PER_GOLD / 100)
    local text
    if gold > 0 then
        text = string.format("%sg %ds", comma(gold), silver)
    elseif silver > 0 then
        text = string.format("%ds %dc", silver, rest % 100)
    else
        text = string.format("%dc", rest % 100)
    end
    return sign .. text
end

Readings.format = { comma = comma, percent = percent, money = money }

--------------------------------------------------------------------------------
-- The four states
--------------------------------------------------------------------------------

local function number(value) return type(value) == "number" and value or nil end

local MIDDLE_DOT = "\194\183" -- UTF-8, "·"

local function readXP(snapshot)
    local xp = snapshot.xp
    local cur, total = xp and number(xp.cur), xp and number(xp.total)
    if not (cur and total) then return nil end
    local rested = number(xp.rested)
    local ahead = rested and rested > 0 and total > 0 and min(1, (cur + rested) / total) or nil
    return {
        label = xp.level and string.format("XP %s LV %d", MIDDLE_DOT, xp.level) or "XP",
        percent = percent(cur, total),
        numbers = comma(cur) .. " / " .. comma(total),
        extra = (rested and rested > 0) and ("+" .. comma(rested) .. " rested") or nil,
        fill = total > 0 and cur / total or 0,
        rested = ahead,
    }
end

local function readReputation(snapshot)
    local rep = snapshot.reputation
    if not (rep and type(rep.name) == "string" and rep.name ~= "") then return nil end
    local label = "REP " .. MIDDLE_DOT .. " " .. rep.name
    if rep.label then label = label .. " " .. MIDDLE_DOT .. " " .. rep.label end
    local lo, hi = number(rep.lo) or 0, number(rep.hi) or 0
    local cur, total = (number(rep.standing) or 0) - lo, hi - lo
    local color = rep.color and { rep.color[1], rep.color[2], rep.color[3] } or nil
    if total <= 0 then return { label = label, percent = "", numbers = "Maxed", fill = 1, color = color } end
    return {
        label = label,
        percent = percent(cur, total),
        numbers = comma(cur) .. " / " .. comma(total),
        fill = cur / total,
        color = color,
    }
end

local function readHonor(snapshot)
    local honor = snapshot.honor
    local cur, total = honor and number(honor.cur), honor and number(honor.total)
    if not (cur and total and total > 0) then return nil end
    return {
        label = honor.level and string.format("HONOR %s LV %d", MIDDLE_DOT, honor.level) or "HONOR",
        percent = percent(cur, total),
        numbers = comma(cur) .. " / " .. comma(total),
        fill = cur / total,
    }
end

local READ = { xp = readXP, reputation = readReputation, honor = readHonor }

--------------------------------------------------------------------------------
-- The module
--------------------------------------------------------------------------------

function Readings.new(settings)
    local session = {} -- the Gold session: money and time at its start

    local function goldStep()
        local step = settings and number(settings.goldStep)
        return (step and step > 0 and step or DEFAULT_STEP) * COPPER_PER_GOLD
    end

    local function readGold(snapshot)
        local now, current = number(snapshot.now), number(snapshot.money)
        if not (now and current) then return nil end
        local net = current - (session.money or current)
        local elapsed = now - (session.time or now)
        local step = goldStep()
        return {
            label = "GOLD/HR",
            percent = elapsed >= WARMUP and (money(net / elapsed * 3600, true) .. " /hr") or "--",
            numbers = "session " .. money(net, true),
            fill = net > 0 and (net % step) / step or 0,
        }
    end

    local function enabledIn(enabled, key) return enabled == nil or enabled[key] ~= false end

    local readings = {}

    function readings.resetGold(snapshot)
        session.money, session.time = number(snapshot.money), number(snapshot.now)
    end

    function readings.read(key, snapshot)
        local read = key == "gold" and readGold or READ[key]
        local reading = read and read(snapshot)
        if not reading then return nil end
        reading.key = key
        reading.color = reading.color or { COLORS[key][1], COLORS[key][2], COLORS[key][3] }
        reading.fill = reading.fill and max(0, min(1, reading.fill)) or nil
        return reading
    end

    local function usable(key, snapshot, enabled)
        return enabledIn(enabled, key) and readings.read(key, snapshot) ~= nil
    end

    function readings.pick(snapshot, enabled, remembered)
        if remembered and usable(remembered, snapshot, enabled) then return remembered end
        for _, key in ipairs(Readings.KEYS) do
            if usable(key, snapshot, enabled) then return key end
        end
    end

    function readings.step(snapshot, enabled, current, direction)
        local count = #Readings.KEYS
        local at = 1
        for i, key in ipairs(Readings.KEYS) do if key == current then at = i end end
        for _ = 1, count - 1 do
            at = (at - 1 + direction) % count + 1
            local key = Readings.KEYS[at]
            if usable(key, snapshot, enabled) then return key end
        end
    end

    return readings
end
