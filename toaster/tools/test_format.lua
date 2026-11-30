-- Offline test for Toaster's formatters (Format.lua), loaded alone into a bare ns:
--   lua5.1 tools/test_format.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local passed, failed = 0, 0

local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
local function is(got, want, what)
    check(got == want, ("%s: got %s, wanted %s"):format(what, tostring(got), tostring(want)))
end

local ns = {}
assert(loadfile(here .. "/../Toaster/Format.lua"))("Toaster", ns)

-- ns.readable is Core's: nil for a secret value. Here a table stands for one.
local secret = {}
function ns.readable(value) if value == secret then return nil end return value end

is(ns.commas(0), "0", "commas zero")
is(ns.commas(999), "999", "commas under a thousand")
is(ns.commas(12300), "12,300", "commas thousands")
is(ns.commas(1234567), "1,234,567", "commas millions")
is(ns.commas(-12300), "-12,300", "commas negative")
is(ns.commas(1499.6), "1,500", "commas rounds")
is(ns.commas(nil), "0", "commas nil")

is(ns.percent(50, 200), "25%", "percent")
is(ns.percent(199, 200), "99%", "percent rounds down")
is(ns.percent(0, 200), "0%", "percent of nothing done")
is(ns.percent(5, 0), "0%", "percent of no whole")
is(ns.percent(5, nil), "0%", "percent of a missing whole")
-- 29 / 100 * 100 is 28.999999999999996 in floating point: the share is worked out before it is divided
is(ns.percent(29, 100), "29%", "29 of 100 is 29%, not 28%")
is(ns.percent(57, 100), "57%", "57 of 100 is 57%")
is(ns.percent(58, 100), "58%", "58 of 100 is 58%")
is(ns.percent(2900, 10000), "29%", "and the same share of a bigger total")

is(ns.short(950), "950", "short under ten thousand is exact")
is(ns.short(9999), "9,999", "short just under ten thousand keeps its comma")
is(ns.short(12300), "12.3k", "short thousands")
is(ns.short(20000), "20k", "short drops a zero decimal")
is(ns.short(1250000), "1.25M", "short millions")
is(ns.short(2000000), "2M", "short drops zero decimals of millions")
-- 999,999 is 999.999k, which "%.1f" writes as 1000.0: a number that rounds to a thousand thousands is a million
is(ns.short(999949), "999.9k", "short just under the point where it rounds up stays in thousands")
is(ns.short(999950), "1M", "short 999,950 rounds to a million, not 1000k")
is(ns.short(999999), "1M", "short 999,999 is a million, not 1000k")
is(ns.short(1000000), "1M", "short a million")
is(ns.short(99950), "100k", "short rounding up to a hundred thousand is fine")
is(ns.short(0), "0", "short zero")
is(ns.short(nil), "0", "short nil")

is(ns.coins(0), "0|cffeda55fc|r", "coins nothing is 0c")
is(ns.coins(5), "5|cffeda55fc|r", "coins copper")
is(ns.coins(10000), "1|cffffd700g|r", "coins whole gold leaves out zero silver and copper")
is(ns.coins(123405), "12|cffffd700g|r 34|cffc7c7cfs|r 5|cffeda55fc|r", "coins all three")

is(ns.duration(0), "0s", "duration zero")
is(ns.duration(45), "45s", "duration seconds")
is(ns.duration(60), "1m", "duration a whole minute")
is(ns.duration(200), "3m 20s", "duration minutes and seconds")
is(ns.duration(3600), "1h 0m", "duration a whole hour")
is(ns.duration(3900), "1h 5m", "duration hours have no padding: the one form every toast uses")
is(ns.duration(secret), "0s", "duration of a secret value is nothing, not an error")
is(ns.duration(nil), "0s", "duration nil")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
