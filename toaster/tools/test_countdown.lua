-- Offline test for Toaster's countdown cards (Core.lua), loaded alone with a stub game:
--   lua5.1 tools/test_countdown.lua        (from anywhere)
-- A countdown card whose text names the time left (opts.describe) rewrites that text as the seconds pass.

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local passed, failed = 0, 0

local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
local function is(got, want, what)
    check(got == want, ("%s: got %s, wanted %s"):format(what, tostring(got), tostring(want)))
end

-- A frame that accepts every call; the few the test reads are real.
local function fakeFrame()
    local f = { shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, name)
        if name == "SetScript" then return function(self, event, fn) self.scripts[event] = fn end end
        if name == "Show" then return function(self) self.shown = true end end
        if name == "Hide" then return function(self) self.shown = false end end
        if name == "IsShown" then return function(self) return self.shown end end
        if name == "IsMouseOver" then return function() return false end end
        return function() end
    end })
end

-- The card the stack would draw: records what Core tells it.
local function fakeCard()
    local card = { descriptions = {}, height = 56 }
    function card:SetContent(t) self.toast = t; self.descriptions[#self.descriptions + 1] = t.description or ""; return self.height end
    function card:SetDescription() self.descriptions[#self.descriptions + 1] = self.toast.description or ""; return self.height end
    function card:SetExpanded() return self.height end
    function card:SetProgress(value) self.progress = value end
    function card:Refit() return nil end
    function card:SetHover() end
    function card:IsMouseOver() return false end
    function card:SetTucked() end
    function card:SetLevel() end
    function card:SetInteractive() end
    function card:SetScale() end
    function card:SetAlpha() end
    function card:ClearAllPoints() end
    function card:SetPoint() end
    function card:SetPhase() end
    return card
end

local cards = {}
_G.UIParent = fakeFrame()
_G.CreateFrame = function() return fakeFrame() end
_G.geterrorhandler = function() return function(err) error(err, 0) end end
_G.unpack = unpack
_G.SlashCmdList = {}

local ns = {}
function ns.acquireFrame() local card = fakeCard(); cards[#cards + 1] = card; return card end
function ns.releaseFrame() end
assert(loadfile(here .. "/../Toaster/Core.lua"))("Toaster", ns)
local toast = _G.ToastMix

local function tick(seconds)
    local step = 0.05
    for _ = 1, math.floor(seconds / step + 0.5) do ns.container.scripts.OnUpdate(ns.container, step) end
end
local function left(remaining) return "left " .. math.floor(remaining) .. "s" end

toast.warning("Runs out", { id = "buff", countdown = true, hold = true, duration = 10, description = left(10), describe = left })
local card = cards[1]
is(card.descriptions[1], "left 10s", "the card starts with the time given")

tick(0.5)
is(card.descriptions[#card.descriptions], "left 9s", "half a second in, the text says 9s")
local writes = #card.descriptions
tick(0.3)
is(#card.descriptions, writes, "the text is not rewritten while the second is the same")

tick(3.1)
is(card.descriptions[#card.descriptions], "left 6s", "just under four seconds in, the text says 6s")

tick(6)
is(card.descriptions[#card.descriptions], "left 0s", "a held card ends on 0s")
local final = #card.descriptions
tick(1)
is(#card.descriptions, final, "a held card at zero is not rewritten")

-- an update with a description of its own (and no describe) ends the rewriting, even though the card is still a countdown
toast.warning("Runs out", { id = "again", countdown = true, duration = 10, description = left(10), describe = left })
local again = cards[2]
tick(0.5)
toast.warning("Flagged", { id = "again", duration = 5, description = "now flagged" })
tick(2)
is(again.descriptions[#again.descriptions], "now flagged", "a new description without describe is not overwritten")

-- an update that ends the countdown: no more rewrites
toast.update("buff", { countdown = false, hold = false, describe = false, duration = 4, description = "" })
tick(1)
is(card.descriptions[#card.descriptions], "", "an ended card keeps the text it was given")

-- a countdown with no describe keeps its text
toast.info("Plain", { id = "plain", countdown = true, duration = 5, description = "fixed" })
local plain = cards[3]
tick(2)
is(plain.descriptions[#plain.descriptions], "fixed", "no describe: the text stays")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
