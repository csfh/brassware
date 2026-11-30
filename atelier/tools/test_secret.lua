-- Offline test for Atelier's secret-value guard (Secret.lua): the one place that asks whether a value from the game is
-- a secret, one that an addon may pass around but never read or compare. Four files used to carry their own copy.
--   lua5.1 test_secret.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local dir = here .. "/../Atelier/"
local passed, failed = 0, 0

local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end

local SECRET = {}
local ns = {}

-- An older client has no issecretvalue: nothing is secret there.
assert(loadfile(dir .. "Secret.lua"))("Atelier", ns)
check(type(ns.secret) == "function", "Secret.lua gives ns.secret")
check(ns.secret(1, SECRET) == false and ns.secret(SECRET) == false, "with no issecretvalue in the client, nothing is secret")

issecretvalue = function(value) return value == SECRET end
check(ns.secret() == false, "no values: not secret")
check(ns.secret(1, "a", true, {}) == false, "plain values: not secret")
check(ns.secret(SECRET) == true, "one secret value")
check(ns.secret(1, 2, SECRET) == true and ns.secret(SECRET, 1, 2) == true, "a secret among others, at either end")
check(ns.secret(nil, nil) == false, "nil values are not secret")
check(ns.secret(nil, SECRET) == true, "a secret after a nil is still found")
check(ns.secret(false) == false, "false is not secret")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
