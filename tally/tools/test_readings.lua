-- Offline test for Tally's Readings (what each state says, and which state the bar shows). Readings.lua loaded into a
-- bare namespace: it needs nothing from the game.
--   lua5.1 tally/tools/test_readings.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local passed, failed = 0, 0

local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
local function is(got, want, what)
    check(got == want, ("%s: got %s, wanted %s"):format(what, tostring(got), tostring(want)))
end

local Tally = {}
assert(loadfile(here .. "/../Tally/Readings.lua"))("Tally", Tally)
local Readings = Tally.Readings
local F = Readings.format

--------------------------------------------------------------------------------
-- Writing numbers
--------------------------------------------------------------------------------

is(F.comma(0), "0", "comma zero")
is(F.comma(999), "999", "comma under a thousand")
is(F.comma(12300), "12,300", "comma thousands")
is(F.comma(1234567), "1,234,567", "comma millions")
is(F.comma(-12300), "-12,300", "comma negative")
is(F.comma(1499.6), "1,500", "comma rounds")
is(F.percent(50, 200), "25%", "percent")
is(F.percent(199, 200), "99%", "percent rounds down")
is(F.percent(5, 0), "0%", "percent of nothing")
-- 29 / 100 * 100 is 28.999999999999996 in floating point: the share is worked out before it is divided
is(F.percent(29, 100), "29%", "29 of 100 is 29%, not 28%")
is(F.percent(57, 100), "57%", "57 of 100 is 57%")
is(F.percent(58, 100), "58%", "58 of 100 is 58%")
is(F.percent(2900, 10000), "29%", "and the same share of a bigger total")
is(F.money(0), "0c", "money nothing")
is(F.money(5), "5c", "money copper")
is(F.money(3405), "34s 5c", "money silver and copper")
is(F.money(123400), "12g 34s", "money gold and silver")
is(F.money(123400, true), "+12g 34s", "money signed")
is(F.money(-5000, true), "-50s 0c", "money negative")
is(F.money(12345600), "1,234g 56s", "money big gold has commas")
-- an amount that rounds to nothing is zero, not minus zero
is(F.money(-0.5), "0c", "money a negative fraction of a copper is 0c, not -0c")
is(F.money(-0.4, true), "+0c", "...and signed it reads as zero is read")
is(F.money(0.4, true), "+0c", "money a positive fraction signed")
is(F.money(-1), "-1c", "money one copper down is still -1c")
is(F.money(-1.4, true), "-1c", "money rounds toward zero, keeps its sign")

--------------------------------------------------------------------------------
-- Experience
--------------------------------------------------------------------------------

local function snap(extra)
    local s = { now = 1000, money = 500000 }
    for k, v in pairs(extra or {}) do s[k] = v end
    return s
end

local r = Readings.new()
local xp = r.read("xp", snap({ xp = { cur = 1200, total = 5000, level = 12, rested = 800 } }))
is(xp.key, "xp", "xp key")
is(xp.label, "XP \194\183 LV 12", "xp label")
is(xp.percent, "24%", "xp percent")
is(xp.numbers, "1,200 / 5,000", "xp numbers")
is(xp.extra, "+800 rested", "xp rested note")
is(xp.fill, 0.24, "xp fill")
is(xp.rested, 0.4, "xp rested reach")
is(xp.color[1], 0.58, "xp colour")

local capped = r.read("xp", snap({ xp = { cur = 4900, total = 5000, level = 12, rested = 800 } }))
is(capped.rested, 1, "xp rested reach is capped at the full bar")
local unrested = r.read("xp", snap({ xp = { cur = 1, total = 10, rested = 0 } }))
check(unrested.extra == nil and unrested.rested == nil, "no rested note and no ghost when not rested")
is(unrested.label, "XP", "xp label without a level")
local empty = r.read("xp", snap({ xp = { cur = 0, total = 0 } }))
check(empty.percent == "0%" and empty.fill == 0, "xp with a zero total is empty, not a division by zero")
check(r.read("xp", snap()) == nil, "no experience (max level) is no data")
check(r.read("xp", snap({ xp = { cur = nil, total = 5000 } })) == nil, "a secret current value is no data")
check(r.read("xp", snap({ xp = { cur = 10, total = "secret" } })) == nil, "a non-number total is no data")

xp.color[1] = 9
is(r.read("xp", snap({ xp = { cur = 1, total = 2 } })).color[1], 0.58, "a reading's colour is its own copy")

--------------------------------------------------------------------------------
-- Reputation
--------------------------------------------------------------------------------

local rep = r.read("reputation", snap({ reputation = {
    name = "Stormwind", label = "Honored", standing = 9500, lo = 9000, hi = 21000, color = { 0.1, 0.8, 0.2 } } }))
is(rep.label, "REP \194\183 Stormwind \194\183 Honored", "rep label")
is(rep.percent, "4%", "rep percent is progress into the standing")
is(rep.numbers, "500 / 12,000", "rep numbers")
is(rep.color[2], 0.8, "rep uses the standing's colour")
local plain = r.read("reputation", snap({ reputation = { name = "Orgrimmar", standing = 10, lo = 0, hi = 100 } }))
is(plain.label, "REP \194\183 Orgrimmar", "rep label without a standing")
is(plain.color[2], 0.6, "rep falls back to its own colour")
local maxed = r.read("reputation", snap({ reputation = { name = "X", standing = 42000, lo = 42000, hi = 42000 } }))
check(maxed.numbers == "Maxed" and maxed.percent == "" and maxed.fill == 1, "a maxed faction reads Maxed, full")
check(r.read("reputation", snap()) == nil, "no watched faction is no data")
check(r.read("reputation", snap({ reputation = { name = "" } })) == nil, "a nameless faction is no data")

--------------------------------------------------------------------------------
-- Honor
--------------------------------------------------------------------------------

local honor = r.read("honor", snap({ honor = { cur = 250, total = 1000, level = 3 } }))
is(honor.label, "HONOR \194\183 LV 3", "honor label")
is(honor.percent, "25%", "honor percent")
is(honor.fill, 0.25, "honor fill")
is(r.read("honor", snap({ honor = { cur = 1, total = 10 } })).label, "HONOR", "honor label without a level")
check(r.read("honor", snap()) == nil, "no honor is no data")
check(r.read("honor", snap({ honor = { cur = 0, total = 0 } })) == nil, "honor with nothing to reach is no data")

--------------------------------------------------------------------------------
-- Gold per hour
--------------------------------------------------------------------------------

local g = Readings.new()
g.resetGold(snap({ now = 1000, money = 500000 }))
local early = g.read("gold", snap({ now = 1010, money = 600000 }))
is(early.label, "GOLD/HR", "gold label")
is(early.percent, "--", "no rate in the warm-up")
is(early.numbers, "session +10g 0s", "gold session total shows from the start")
local later = g.read("gold", snap({ now = 4600, money = 1100000 }))
is(later.percent, "+60g 0s /hr", "gold rate after the warm-up (60g over an hour)")

-- down by one copper over two hours is a rate of half a copper an hour: nothing, and not "-0c /hr"
local drift = Readings.new()
drift.resetGold(snap({ now = 0, money = 100000 }))
local slightly = drift.read("gold", snap({ now = 7200, money = 99999 }))
is(slightly.percent, "+0c /hr", "a loss of less than a copper an hour reads as zero, not -0c")
is(slightly.numbers, "session -1c", "while the session total shows the copper")
is(later.fill, 0, "60g of gain is exactly six fills of 10g")
local part = g.read("gold", snap({ now = 4600, money = 630000 }))
is(part.fill, 0.3, "gold fill is the progress into the current 10g")
local loss = g.read("gold", snap({ now = 4600, money = 400000 }))
check(loss.fill == 0 and loss.numbers == "session -10g 0s", "a loss shows an empty fill and a negative total")
local noMoney = snap({ now = 1000 })
noMoney.money = nil
check(g.read("gold", noMoney) == nil, "unreadable money is no data")
check(g.read("gold", { money = 5 }) == nil, "no clock is no data")

g.resetGold(snap({ now = 5000, money = 1000000 }))
is(g.read("gold", snap({ now = 5001, money = 1000000 })).numbers, "session +0c", "a reset starts the session over")

local fresh = Readings.new()
is(fresh.read("gold", snap({ now = 99, money = 77 })).numbers, "session +0c",
    "with no session yet it is empty, not wrong")

local five = Readings.new({ goldStep = 5 })
five.resetGold(snap({ now = 0, money = 0 }))
is(five.read("gold", snap({ now = 1, money = 60000 })).fill, 0.2,
    "the fill step comes from the settings (5g: 6g is 1g in)")
for _, bad in ipairs({ 0, -3, "x" }) do
    local bad_step = Readings.new({ goldStep = bad })
    bad_step.resetGold(snap({ now = 0, money = 0 }))
    is(bad_step.read("gold", snap({ now = 1, money = 30000 })).fill, 0.3, "a bad step (" .. tostring(bad) .. ") is 10g")
end
local live = { goldStep = 10 }
local liveReadings = Readings.new(live)
liveReadings.resetGold(snap({ now = 0, money = 0 }))
is(liveReadings.read("gold", snap({ now = 1, money = 50000 })).fill, 0.5, "before the setting changes")
live.goldStep = 20
is(liveReadings.read("gold", snap({ now = 1, money = 50000 })).fill, 0.25, "the setting is read live")

--------------------------------------------------------------------------------
-- Which state shows
--------------------------------------------------------------------------------

local all = snap({
    xp = { cur = 1, total = 10 }, reputation = { name = "F", standing = 1, lo = 0, hi = 10 },
    honor = { cur = 1, total = 10 },
})
is(r.pick(all), "xp", "pick: the first with data")
is(r.pick(all, nil, "honor"), "honor", "pick: the remembered state while it has data")
is(r.pick(all, { honor = false }, "honor"), "xp", "pick: not a remembered state that is switched off")
is(r.pick(snap(), nil, "xp"), "gold", "pick: a remembered state with no data falls to the first that has")
is(r.pick(snap({ honor = all.honor }), { gold = false }, "xp"), "honor", "pick: switched-off states are skipped")
check(r.pick(snap(), { gold = false }) == nil, "pick: nothing enabled has data is nil")
check(r.pick(all, { xp = false, reputation = false, honor = false, gold = false }) == nil, "pick: all off is nil")
is(r.pick(all, nil, "nonsense"), "xp", "pick: an unknown remembered state is ignored")

is(r.step(all, nil, "xp", 1), "reputation", "step forward")
is(r.step(all, nil, "reputation", -1), "xp", "step back")
is(r.step(all, nil, "gold", 1), "xp", "step forward wraps around")
is(r.step(all, nil, "xp", -1), "gold", "step back wraps around")
is(r.step(all, { reputation = false }, "xp", 1), "honor", "step skips a switched-off state")
is(r.step(snap(), nil, "xp", 1), "gold", "step skips states with no data")
is(r.step(all, { honor = false, reputation = false, gold = false }, "xp", 1), nil,
    "step with nowhere else to go is nil")
is(r.step(all, { reputation = false, honor = false }, "gold", 1), "xp", "step: two states trade places")
is(r.step(all, nil, "nonsense", 1), "reputation", "step from an unknown state starts at the first")

--------------------------------------------------------------------------------
-- The shape
--------------------------------------------------------------------------------

is(table.concat(Readings.KEYS, ","), "xp,reputation,honor,gold", "the states cycle in this order")
check(Readings.NONE.label == "No data" and Readings.NONE.fill == nil, "the empty reading is a label and no fill")
check(r.read("nonsense", all) == nil, "an unknown state reads nothing")

local before = { name = "F", standing = 1, lo = 0, hi = 10, color = { 1, 0, 0 } }
local given = snap({ reputation = before })
r.read("reputation", given)
check(given.reputation == before and before.color[1] == 1 and before.name == "F", "reading leaves the snapshot alone")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
