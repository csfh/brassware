-- Offline test for a chat line that names a link you gained (Core.lua ns.matchGain), and for loot lines
-- (ns.ownLoot), which are one of its callers. Currency lines are the other; they are local to the loot hook,
-- so they are checked here through the same formats.
--   lua5.1 tools/test_chat.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local passed, failed = 0, 0

local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
local function is(got, want, what)
    check(got == want, ("%s: got %s, wanted %s"):format(what, tostring(got), tostring(want)))
end

local function fakeFrame()
    return setmetatable({}, { __index = function() return function() end end })
end
_G.UIParent = fakeFrame()
_G.CreateFrame = function() return fakeFrame() end
_G.SlashCmdList = {}

local ns = {}
assert(loadfile(here .. "/../Toaster/Core.lua"))("Toaster", ns)

local fang = "|cff9d9d9d|Hitem:7073:0:0:0:0:0:0:0|h[Broken Fang]|h|r"
local bronze = "|Hcurrency:2778|h[Bronze]|h|r"

local function loot(what, message, link, id, count, how)
    local a, b, c, d = ns.ownLoot(message)
    is(a, link, what .. " link")
    is(b, id, what .. " id")
    is(c, count, what .. " count")
    is(d, how, what .. " how")
end

loot("two fangs", "You receive loot: " .. fang .. "x2.", fang, 7073, 2, "loot")
loot("one fang", "You receive loot: " .. fang .. ".", fang, 7073, 1, "loot")
loot("pushed", "You receive item: " .. fang .. ".", fang, 7073, 1, "pushed")
loot("pushed four", "You receive item: " .. fang .. "x4.", fang, 7073, 4, "pushed")
loot("created", "You create: " .. fang .. ".", fang, 7073, 1, "created")
loot("created three", "You create: " .. fang .. "x3.", fang, 7073, 3, "created")
loot("someone else", "Bob receives loot: " .. fang .. ".", nil, nil, nil, nil)
loot("no item id", "You receive loot: plainx2.", nil, nil, nil, nil)

check(type(ns.matchGain) == "function", "a gained link is read in one place")
if type(ns.matchGain) == "function" then
    local currency = {
        { "CURRENCY_GAINED_MULTIPLE_BONUS", "You receive currency: %s x%d. (Bonus Objective)" },
        { "CURRENCY_GAINED_MULTIPLE", "You receive currency: %s x%d." },
        { "CURRENCY_GAINED", "You receive currency: %s." },
    }
    local function money(what, message, link, id, count, global)
        local a, b, c, spec = ns.matchGain(message, currency, "currency")
        is(a, link, what .. " link")
        is(b, id, what .. " id")
        is(c, count, what .. " count")
        is(spec and spec[1], global, what .. " format")
    end
    money("bonus", "You receive currency: " .. bronze .. " x40. (Bonus Objective)", bronze, 2778, 40, "CURRENCY_GAINED_MULTIPLE_BONUS")
    money("forty", "You receive currency: " .. bronze .. " x40.", bronze, 2778, 40, "CURRENCY_GAINED_MULTIPLE")
    money("one", "You receive currency: " .. bronze .. ".", bronze, 2778, 1, "CURRENCY_GAINED")
    money("not currency", "You receive currency: nothing.", nil, nil, nil, nil)

    -- The client's own string wins over the English fallback. A name with MULTIPLE keeps the captured count;
    -- a name without it is one, even when the line carries a number.
    _G.AWARD_MULTIPLE = "Awarded %sx%d."
    local awarded = { { "AWARD_MULTIPLE", "You receive loot: %sx%d." } }
    local link, id, count, spec = ns.matchGain("Awarded |Hitem:3:0|h[Z]|h|rx4.", awarded, "item")
    is(link, "|Hitem:3:0|h[Z]|h|r", "the client's string is what matches")
    is(id, 3, "the client's string still yields the item id")
    is(count, 4, "MULTIPLE in the global's name keeps the count")
    is(spec[1], "AWARD_MULTIPLE", "the format that matched is returned")
    local ignored = ns.matchGain("You receive loot: |Hitem:3:0|h[Z]|h|rx4.", awarded, "item")
    is(ignored, nil, "the English fallback is not tried once the client has the string")

    _G.AWARD_ONCE = "Awarded %sx%d."
    link, id, count = ns.matchGain("Awarded |Hitem:3:0|h[Z]|h|rx4.", { { "AWARD_ONCE", "nope %s." } }, "item")
    is(id, 3, "a name without MULTIPLE still finds the item")
    is(count, 1, "a name without MULTIPLE counts as one")

    local fallback = { { "NO_SUCH_GLOBAL_GAIN", "You receive loot: %s." } }
    link, id, count = ns.matchGain("You receive loot: |Hitem:3:0|h[Z]|h|r.", fallback, "item")
    is(link, "|Hitem:3:0|h[Z]|h|r", "English is used when the client has no such global")
    is(id, 3, "the English fallback yields the item id")
    is(count, 1, "the English fallback has no count")

    -- The first format that matches is the answer. A link with no id is not a gain, even when a later format
    -- would have named an item.
    local ordered = {
        { "FIRST_MULTIPLE", "Head %s tail %sx%d." },
        { "SECOND", "Head plain tail %s." },
    }
    local none = ns.matchGain("Head plain tail |Hitem:5:0|h[A]|h|rx2.", ordered, "item")
    is(none, nil, "the first match stands: a link with no id is not a later format's item")
end

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
