-- Format: how a toast writes a number, an amount of money or a length of time. Every hook goes through these, so a
-- number, a sum of money and a length of time are spelled one way everywhere (TOAST-STYLE.md: numbers ns.commas or
-- ns.short, time ns.duration, money ns.coins). What a hook rounds before it asks (an estimate to whole minutes, say)
-- is still the hook's call.
--
--   ns.commas(n)        12300 -> "12,300"
--   ns.short(n)         950 -> "950", 12300 -> "12.3k", 1250000 -> "1.25M": for a rate, where the exact figure is noise
--   ns.coins(copper)    "12g 34s 5c", the units coloured
--   ns.duration(secs)   "45s", "3m 20s", "1h 5m"
--   ns.percent(n, of)   (29, 100) -> "29%": a share rounded down, "0%" when there is no whole
--
-- Nothing here touches the game, so tools/test_format.lua loads this file alone. ns.readable (Core.lua) guards a
-- secret value; duration asks it when called, not when loaded.

local _, ns = ...

function ns.commas(n)
    local text = tostring(math.floor((tonumber(n) or 0) + 0.5))
    local sign, digits = text:match("^(-?)(%d+)$")
    if not digits then return text end
    digits = digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return sign .. digits
end

-- Worked out as n * 100 / of: through n / of the share picks up floating point dust and floor reads 29 of 100 as 28.
function ns.percent(n, of)
    if not (of and of > 0) then return "0%" end
    return math.floor(n * 100 / of) .. "%"
end

function ns.short(n)
    n = math.floor((tonumber(n) or 0) + 0.5)
    -- from 999,950 the thousands would round to "1000.0k": that is a million
    if n >= 999950 then return (string.format("%.2fM", n / 1000000):gsub("%.?0+M$", "M")) end
    if n >= 10000 then return (string.format("%.1fk", n / 1000):gsub("%.0k$", "k")) end
    return ns.commas(n)
end

function ns.coins(copper)
    copper = math.floor(tonumber(copper) or 0)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = ns.commas(g) .. "|cffffd700g|r" end
    if s > 0 then parts[#parts + 1] = s .. "|cffc7c7cfs|r" end
    if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "|cffeda55fc|r" end
    return table.concat(parts, " ")
end

function ns.duration(seconds)
    seconds = math.floor(tonumber(ns.readable(seconds)) or 0)
    if seconds >= 3600 then return math.floor(seconds / 3600) .. "h " .. math.floor(seconds % 3600 / 60) .. "m" end
    if seconds >= 60 then
        return math.floor(seconds / 60) .. "m" .. (seconds % 60 > 0 and (" " .. seconds % 60 .. "s") or "")
    end
    return seconds .. "s"
end
