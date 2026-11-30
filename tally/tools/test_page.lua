-- Offline test for Tally's settings page, minimap button and /tally: the addon's files loaded in Tally.toc order into
-- the stub game (world.lua), then the page's controls used the way the game would.
--   lua5.1 tally/tools/test_page.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local addon = here .. "/../Tally/"
local passed, failed = 0, 0

local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
local function is(got, want, what)
    check(got == want, ("%s: got %s, wanted %s"):format(what, tostring(got), tostring(want)))
end

local W = dofile(here .. "/world.lua")

local MIXIN = { Event = { OnValueChanged = "OnValueChanged" }, Label = { Right = "Right" } }

local function boot(config)
    local w = W.boot(config, addon)
    w.boot()
    return w
end

local function ofKind(world, kind)
    local list = {}
    for _, frame in ipairs(world.frames) do if frame.kind == kind then list[#list + 1] = frame end end
    return list
end

local function press(box, on)
    box.checked = on
    box.scripts.OnClick(box)
end

--------------------------------------------------------------------------------
-- The page is registered, and opens
--------------------------------------------------------------------------------

local w = boot({ mixin = MIXIN })
local category = w.game.category
check(category ~= nil and category.name == "Tally", "the page is registered in the Settings panel as Tally")
local panel = category.panel
check(panel.OnRefresh and panel.OnDefault and panel.OnCommit,
    "it has the panel's refresh, default and commit callbacks")
w.env.Tally.openSettings()
is(w.opened[1], 42, "openSettings opens the page's category")
is(w.env.SLASH_TALLY1, "/tally", "the slash command is /tally")

local slash = w.env.SlashCmdList.TALLY
slash("")
is(#w.opened, 2, "/tally opens the page")
slash("  Reset ")
check(w.printed[#w.printed] and w.printed[#w.printed]:find("started over"), "/tally reset starts the session over")
slash("nonsense")
check(w.printed[#w.printed]:find("/tally reset"), "anything else prints the commands")

--------------------------------------------------------------------------------
-- The switches
--------------------------------------------------------------------------------

local checks = ofKind(w, "CheckButton")
is(#checks, 5, "four state switches and the minimap switch")
local xp, rep, honor, gold, minimapSwitch = checks[1], checks[2], checks[3], checks[4], checks[5]
panel.scripts.OnShow()
check(xp.checked and rep.checked and honor.checked and gold.checked, "every state starts switched on")
check(xp.enabled and gold.enabled, "and none is locked while more than one is on")

local db = w.env.TallyDB
press(xp, false)
is(db.enabled.xp, false, "switching a state off is saved")
local bar = w.tally.bar
check(bar.label.text ~= "XP \194\183 LV 12", "and the bar stops showing it at once")
press(rep, false)
press(honor, false)
check(not gold.enabled, "the last state on is locked, so it cannot be switched off")
press(gold, false)
is(db.enabled.gold, true, "and a click on it is refused")
check(gold.checked == true, "it stays ticked")
press(xp, true)
check(gold.enabled, "switching another on frees it again")

--------------------------------------------------------------------------------
-- Gold per hour
--------------------------------------------------------------------------------

local sliders = ofKind(w, "Frame")
local registerCallback
for _, frame in ipairs(sliders) do
    if frame.calls.RegisterCallback then registerCallback = frame.calls.RegisterCallback[1] end
end
check(registerCallback ~= nil, "the fill step slider listens for changes")
registerCallback[2](nil, 25)
is(db.goldStep, 25, "moving the slider saves the fill step")
registerCallback[2](nil, 7.4)
is(db.goldStep, 7, "a step is a whole number of gold")

w.game.shift = true
w.game.time = w.game.time + 100
w.game.money = w.game.money + 50000
w.tally.update()
local buttons = {}
for _, frame in ipairs(ofKind(w, "Button")) do
    if frame.calls.SetText and frame.text == "Reset gold session" then buttons[#buttons + 1] = frame end
end
is(#buttons, 1, "there is a reset button")
w.tally.bar.frame.scripts.OnClick(w.tally.bar.frame, "LeftButton") -- onto a state, then gold
press(xp, false)
press(rep, false)
press(honor, false)
w.tally.update()
check(w.tally.bar.numbers.text:find("session %+5g"), "five gold into the session before the reset")
buttons[1].scripts.OnClick(buttons[1])
is(w.tally.bar.numbers.text, "session +0c", "the button starts the session over")

--------------------------------------------------------------------------------
-- The minimap button
--------------------------------------------------------------------------------

local button
for _, frame in ipairs(w.frames) do if frame.name == "TallyMinimapButton" then button = frame end end
check(button ~= nil and button.shown, "the minimap button is made at login and shown")
is(button.parent, w.env.Minimap, "it is a child of the minimap")
local opens = #w.opened
button.scripts.OnClick(button, "LeftButton")
is(#w.opened, opens + 1, "a click on it opens the settings")
button.scripts.OnDragStart(button)
check(button.scripts.OnUpdate ~= nil, "dragging follows the cursor")
button.scripts.OnUpdate()
is(db.minimap.angle, 225, "and saves the angle it was dragged to")
button.scripts.OnDragStop(button)
check(button.scripts.OnUpdate == nil, "letting go stops following")

press(minimapSwitch, false)
check(not button.shown and db.minimap.hide == true, "the switch hides the button and saves that")
press(minimapSwitch, true)
check(button.shown and db.minimap.hide == false, "and shows it again")

--------------------------------------------------------------------------------
-- Defaults
--------------------------------------------------------------------------------

db.goldStep = 50
db.enabled.xp = false
db.minimap.hide = true
db.minimap.angle = 10
local before = w.env.TallyDB
panel.OnDefault()
check(w.env.TallyDB == before, "the settings are reset in place (the bar holds this very table)")
is(db.goldStep, 10, "the fill step is back to 10")
is(db.enabled.xp, true, "every state is back on")
check(db.minimap.hide == false and db.minimap.angle == 290, "the minimap button is back where it started")
check(button.shown, "and shown")

--------------------------------------------------------------------------------
-- Without a Settings panel
--------------------------------------------------------------------------------

local bare = boot({ noSettings = true })
bare.env.Tally.openSettings()
bare.env.SlashCmdList.TALLY("")
check(#bare.opened == 0 and bare.game.category == nil,
    "no Settings API: nothing registered, nothing opens, nothing errors")
check(bare.tally.bar ~= nil, "and the bar itself is unaffected")

-- the rule behind the switches, with nothing else loaded
local settings = boot()
local tally = settings.env.Tally
check(tally.setEnabled("xp", false) and tally.setEnabled("reputation", false) and tally.setEnabled("honor", false),
    "three states can be switched off")
is(tally.setEnabled("gold", false), false, "the fourth cannot")
is(tally.setEnabled("gold", true), true, "switching one on is always allowed")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
