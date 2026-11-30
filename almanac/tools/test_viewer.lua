-- Offline test for Almanac's viewer window and minimap button (Viewer.lua, Minimap.lua) against a stub game, since the
-- game itself is not at hand. What it can show: the words it says about a snapshot are right, nothing is built until the
-- window is first opened, it draws a row per section and redraws on a new snapshot, it scrolls and clamps, the button
-- remembers where it was dragged and whether it is hidden (without disturbing Core.lua's own settings), and /almanac
-- does what the tooltip says. What it cannot: how it looks, or that the client accepts a call.
--   lua5.1 almanac/tools/test_viewer.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local addon = here .. "/../Almanac/"
local W = dofile(here .. "/world.lua")

local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end

local function list(n)
    local t = {}
    for i = 1, n do t[i] = i end
    return t
end

local function snapshot(extra)
    local s = {
        id = "20261128-202410-aaaa", character = "Tester-Realm", trigger = "login", time = 1000,
        localTime = "2026-11-28 20:24:10", utc = "2026-11-29T01:24:10Z", game = { version = "1.60.1" },
        data = {
            quests = { log = list(24), completed = list(312), counts = { total = 24 } },
            bags = list(5),
            character = { name = "Tester", level = 12, class = "Mage" },
            world = {},
        },
    }
    for k, v in pairs(extra or {}) do s[k] = v end
    return s
end

local function texts(world)
    local seen = {}
    for _, o in ipairs(world.all("fontstring")) do
        local t = rawget(o, "text")
        if t and t ~= "" and o.shown then seen[t] = o end
    end
    return seen
end

--------------------------------------------------------------------------------
-- Words (pure)
--------------------------------------------------------------------------------

local world = W.boot({}, addon)
local ui = world.ns.ui
check(type(ui) == "table", "Viewer.lua puts its functions on Almanac.ui")

check(ui.age(0) == "just now" and ui.age(59) == "just now", "under a minute is just now")
check(ui.age(-30) == "just now" and ui.age(nil) == "just now", "a clock that went backwards, or nothing, is just now")
check(ui.age(60) == "1 minute ago" and ui.age(150) == "2 minutes ago", "minutes")
check(ui.age(3600) == "1 hour ago" and ui.age(7300) == "2 hours ago", "hours")
check(ui.age(86400) == "1 day ago" and ui.age(3 * 86400 + 5) == "3 days ago", "days")

check(ui.summarize(list(3)) == "3 entries" and ui.summarize(list(1)) == "1 entry", "a list is its entries")
check(ui.summarize({ log = list(24), completed = list(312), counts = { total = 24 } }) == "completed 312, log 24",
    "a table of fields names its biggest lists, biggest first")
check(ui.summarize({ a = list(2), b = list(9), c = list(5), d = list(7) }) == "b 9, d 7, c 5",
    "and only the three biggest")
check(ui.summarize({ b = list(2), a = list(2) }) == "a 2, b 2", "equal lists go by name")
check(ui.summarize({ name = "x", level = 12, class = "Mage" }) == "3 fields", "scalar fields are counted")
check(ui.summarize({ name = "x" }) == "1 field", "one field")
check(ui.summarize({}) == "empty", "an empty section is empty")
check(ui.summarize("hello") == "hello" and ui.summarize(5) == "5", "a plain value is itself")

local none = ui.describe(nil, 2000)
check(none.lines[1] == "No snapshot yet." and #none.rows == 0, "no snapshot yet says so and has no rows")
check(none.lines[2]:find("8 seconds"), "and says when the first one comes")
check(#ui.describe("junk", 2000).rows == 0, "a damaged snapshot is treated as none")

local full = ui.describe(snapshot(), 1300, { kept = 3, keep = 12, characters = 2 })
check(full.lines[1] == "Tester-Realm: taken 2026-11-28 20:24:10 (5 minutes ago)", "first line: who, when, how long ago: " .. full.lines[1])
check(full.lines[2] == "Why: login, game 1.60.1", "second line: the trigger and the game: " .. full.lines[2])
check(full.lines[3] == "3 of 12 snapshots kept for this character, 2 characters saved", "third line: what is kept: " .. tostring(full.lines[3]))
local names = {}
for _, r in ipairs(full.rows) do names[#names + 1] = r.name end
check(table.concat(names, ",") == "bags,character,quests,world", "a row per section, by name: " .. table.concat(names, ","))
check(full.rows[1].text == "5 entries" and full.rows[3].text == "completed 312, log 24" and full.rows[4].text == "empty",
    "each row says what the section holds")
check(not full.rows[1].failed, "a section that read is not failed")
check(ui.describe(snapshot(), 1300, { kept = 1, keep = 12, characters = 1 }).lines[3] == "1 of 12 snapshots kept for this character",
    "one character: no characters count")
check(ui.describe(snapshot(), 1300).lines[3] == nil, "no footer without the numbers")

local noTime = ui.describe(snapshot({ time = false, localTime = false, game = false, trigger = false }), 1300)
check(noTime.lines[1] == "Tester-Realm: taken 2026-11-29T01:24:10Z", "no clock: the UTC time, no age: " .. noTime.lines[1])
check(noTime.lines[2] == "Why: unknown", "no trigger, no game: " .. noTime.lines[2])

local broken = ui.describe(snapshot({
    errors = { spells = "Almanac/Sections/Spells.lua:12:   attempt to index\n a nil value", talents = ("x"):rep(200) },
}), 1300)
check(#broken.rows == 6, "a failed section is a row of its own")
check(broken.rows[5].name == "spells" and broken.rows[5].failed, "failed sections come after the others, by name")
check(broken.rows[5].text == "failed: Almanac/Sections/Spells.lua:12: attempt to index a nil value",
    "the message loses its line breaks: " .. broken.rows[5].text)
check(#broken.rows[6].text == #"failed: " + 70 and broken.rows[6].text:sub(-3) == "...", "a long message is cut short")

local real = ui.summarize
ui.summarize = function() error("boom") end
local unreadable = ui.describe(snapshot(), 1300)
ui.summarize = real
check(unreadable.rows[1].text == "unreadable" and unreadable.rows[1].failed, "a section that cannot be summarised is unreadable, not an error")

--------------------------------------------------------------------------------
-- The toc: the viewer and the button load after Core.lua and every section
--------------------------------------------------------------------------------

local lines = {}
for line in assert(io.open(addon .. "Almanac.toc")):lines() do
    if line ~= "" and not line:find("^##") then lines[#lines + 1] = line end
end
local position = {}
for i, line in ipairs(lines) do position[line] = i end
check(position["Core.lua"] and position["Viewer.lua"] and position["Minimap.lua"], "the toc lists Core, Viewer and Minimap")
check(position["Viewer.lua"] > position["Core.lua"], "Viewer.lua loads after Core.lua (it uses Almanac.OnSnapshot)")
check(position["Minimap.lua"] == position["Viewer.lua"] + 1, "Minimap.lua loads right after Viewer.lua")
local lastSection = 0
for i, line in ipairs(lines) do if line:find("^Sections\\") then lastSection = i end end
check(position["Viewer.lua"] > lastSection, "and after every section")

--------------------------------------------------------------------------------
-- Load and login: only the button
--------------------------------------------------------------------------------

local config = { snapshot = snapshot(), now = 1300, characters = { "Tester-Realm" },
    db = { settings = { maxSnapshots = 7 }, characters = { ["Tester-Realm"] = { order = { "a", "b" } } } } }
world = W.boot(config, addon)
check(#world.frames == 1, "loading the files builds only the event frame (the window is built on first open)")
world.snapshotTaken()
check(world.named("AlmanacViewer") == nil, "a snapshot with the window never opened builds nothing")
world.boot()
local button = world.named("AlmanacMinimapButton")
check(button ~= nil and button.shown, "the minimap button is made and shown when Almanac has loaded")
check(world.named("AlmanacViewer") == nil, "loading Almanac still builds no window")
check(world.env.AlmanacDB.settings.maxSnapshots == 7, "Core.lua's own setting is untouched")
check(type(world.env.AlmanacDB.settings.minimap) == "table", "the button's settings sit beside it")
local iconSet
for _, o in ipairs(world.all("texture")) do
    local call = W.last(o, "SetTexture")
    if call and call[1] == "Interface\\AddOns\\Almanac\\Media\\Almanac" then iconSet = true end
end
check(iconSet, "the button shows Almanac's own icon")

local other = W.boot({}, addon)
check(W.count(other.frames[1], "RegisterEvent") == 1 and W.last(other.frames[1], "RegisterEvent")[1] == "PLAYER_LOGIN",
    "the button waits for the login and nothing else (every addon is loaded by then, Brassware included)")
check(other.named("AlmanacMinimapButton") == nil, "and is not made before it")

--------------------------------------------------------------------------------
-- Click: opens, draws, closes, reopens the same window
--------------------------------------------------------------------------------

world = W.boot(config, addon)
world.boot()
button = world.named("AlmanacMinimapButton")
button.scripts.OnClick(button, "LeftButton")
local viewer = world.named("AlmanacViewer")
check(viewer ~= nil and viewer.shown, "a click opens the viewer")
check(viewer.template == "BackdropTemplate" and W.last(viewer, "SetFrameStrata")[1] == "DIALOG", "a backdrop window in the dialog strata")
local specials = 0
for _, name in ipairs(world.env.UISpecialFrames) do if name == "AlmanacViewer" then specials = specials + 1 end end
check(specials == 1, "the window is a special frame once, so Escape closes it")

local shown = texts(world)
check(shown["Tester-Realm: taken 2026-11-28 20:24:10 (5 minutes ago)"] ~= nil, "the first header line is drawn")
check(shown["Why: login, game 1.60.1"] ~= nil, "the second header line is drawn")
check(shown["2 of 7 snapshots kept for this character"] ~= nil, "the third header line counts the kept snapshots")
for _, section in ipairs({ "bags", "character", "quests", "world" }) do
    check(shown[section] ~= nil, "the section " .. section .. " has a row")
end
check(shown["completed 312, log 24"] ~= nil and shown["5 entries"] ~= nil and shown["3 fields"] ~= nil, "and says what it holds")
local rowTop = W.last(shown["bags"], "SetPoint")
check(rowTop[1] == "TOPLEFT" and rowTop[5] == -4, "the first row sits at the top of the list")
check(W.last(shown["character"], "SetPoint")[5] == -24, "the next row is one row lower")
local scrolls = world.all("ScrollFrame")
check(#scrolls == 1, "one scroll frame")
local scroll = scrolls[1]
local child = W.last(scroll, "SetScrollChild")[1]
check(child.height == 4 * 20 + 8, "the scroll child is as tall as its rows")

local fontStringsBefore = #world.all("fontstring")
button.scripts.OnClick(button, "LeftButton")
check(viewer.shown == false, "a second click closes it")
button.scripts.OnClick(button, "LeftButton")
check(viewer.shown == true, "a third click opens it again")
local windows = 0
for _, f in ipairs(world.frames) do if f.name == "AlmanacViewer" then windows = windows + 1 end end
check(windows == 1, "the window is built once")
check(#world.all("fontstring") == fontStringsBefore, "and its texts are reused, not made again")

-- A new snapshot while open
config.snapshot = snapshot({ time = 1290, trigger = "logout", data = { world = list(2) },
    errors = { spells = "bad" } })
world.snapshotTaken()
shown = texts(world)
check(shown["Tester-Realm: taken 2026-11-28 20:24:10 (10 seconds ago)"] == nil
    and shown["Tester-Realm: taken 2026-11-28 20:24:10 (just now)"] ~= nil, "a new snapshot redraws the header while open")
check(shown["Why: logout, game 1.60.1"] ~= nil, "with its own trigger")
check(shown["world"] ~= nil and shown["2 entries"] ~= nil, "and its section")
check(shown["bags"] == nil and shown["quests"] == nil, "the sections it no longer has are hidden")
local spells = shown["spells"]
check(spells ~= nil, "a failed section has a row")
local failedText = shown["failed: bad"]
check(failedText and failedText.color and failedText.color[1] == 1 and failedText.color[2] < 0.5, "drawn in red")
local okText = shown["2 entries"]
check(okText.color and okText.color[1] < 1, "and a section that read is not")

-- Closed: a snapshot costs nothing
viewer:Hide()
local before = W.count(viewer, "Show")
config.snapshot = snapshot()
world.snapshotTaken()
check(viewer.shown == false and W.count(viewer, "Show") == before, "a snapshot while closed does not open it")
button.scripts.OnClick(button, "LeftButton")
check(texts(world)["quests"] ~= nil, "opening it reads the newest snapshot")

-- No snapshot yet
config.snapshot = nil
viewer:Hide()
button.scripts.OnClick(button, "LeftButton")
shown = texts(world)
check(shown["No snapshot yet."] ~= nil, "no snapshot: the viewer says so")
check(shown["bags"] == nil and shown["quests"] == nil, "and shows no rows")
check(child.height == 8, "and the list is empty: just its padding")

--------------------------------------------------------------------------------
-- Scrolling, closing, moving
--------------------------------------------------------------------------------

scroll.range = 100
scroll.scripts.OnMouseWheel(scroll, -1)
check(scroll.scroll == 40, "the wheel scrolls down a step")
for _ = 1, 10 do scroll.scripts.OnMouseWheel(scroll, -1) end
check(scroll.scroll == 100, "scrolling down stops at the end of the range")
for _ = 1, 10 do scroll.scripts.OnMouseWheel(scroll, 1) end
check(scroll.scroll == 0, "scrolling up stops at the top")
scroll.range = 0
scroll.scripts.OnMouseWheel(scroll, -1)
check(scroll.scroll == 0, "a window that fits does not scroll")

scroll.range, scroll.scroll = 200, 150
config.snapshot = snapshot()
viewer:Hide()
scroll.range = 20 -- the list got shorter
button.scripts.OnClick(button, "LeftButton")
check(scroll.scroll == 20, "a list that got shorter pulls the scroll position back in range")

local close
for _, o in ipairs(world.all("Button")) do if o.parent == viewer and o.scripts.OnClick then close = o end end
check(close ~= nil, "the window has a close button")
close.scripts.OnClick(close)
check(viewer.shown == false, "the close button hides the window")
viewer.scripts.OnDragStart(viewer)
viewer.scripts.OnDragStop(viewer)
check(W.count(viewer, "StartMoving") == 1 and W.count(viewer, "StopMovingOrSizing") == 1, "the window can be dragged")

--------------------------------------------------------------------------------
-- The button: drag, tooltip, hiding
--------------------------------------------------------------------------------

config = { snapshot = snapshot(), now = 1300, cursor = { 100, 200 } } -- straight above the minimap's centre (100, 100)
world = W.boot(config, addon)
world.boot()
button = world.named("AlmanacMinimapButton")
button.scripts.OnDragStart(button)
check(button.scripts.OnUpdate ~= nil, "dragging follows the cursor")
button.scripts.OnUpdate(button)
check(math.abs(world.env.AlmanacDB.settings.minimap.angle - 90) < 0.001, "the button's angle is where the cursor is (90)")
button.scripts.OnDragStop(button)
check(button.scripts.OnUpdate == nil, "letting go stops following")
local point = W.last(button, "SetPoint")
check(point[1] == "CENTER" and math.abs(point[4]) < 0.001 and math.abs(point[5] - 75) < 0.001,
    "the button sits on the rim straight above the centre")

button.scripts.OnEnter(button)
local tip = world.env.GameTooltip
check(W.last(tip, "SetText")[1] == "Almanac", "the tooltip names Almanac")
check(W.calls == nil and tip.calls.AddLine[1][1] == "Tester-Realm: taken 2026-11-28 20:24:10 (5 minutes ago)",
    "the tooltip says when the last snapshot was taken")
check(W.last(tip, "AddDoubleLine")[1] == "Sections" and W.last(tip, "AddDoubleLine")[2] == 4, "and how many sections it holds")
check(W.count(tip, "Show") == 1, "the tooltip is shown")
button.scripts.OnLeave(button)
check(W.count(tip, "Hide") >= 1, "leaving hides the tooltip")

config.snapshot = nil
button.scripts.OnEnter(button)
check(W.count(tip, "AddDoubleLine") == 1, "no snapshot: the tooltip has no section count")
check(tip.calls.AddLine[#tip.calls.AddLine - 3][1] == "No snapshot yet.", "and says there is no snapshot")
config.snapshot = snapshot()

local slash = world.env.SlashCmdList.ALMANAC
check(world.env.SLASH_ALMANAC1 == "/almanac" and type(slash) == "function", "/almanac is registered")
slash("")
check(world.named("AlmanacViewer") ~= nil and world.named("AlmanacViewer").shown, "/almanac opens the viewer")
slash("   ")
check(world.named("AlmanacViewer").shown == false, "/almanac again closes it")
slash("minimap")
check(button.shown == false and world.env.AlmanacDB.settings.minimap.hide == true, "/almanac minimap hides the button")
check(world.printed[#world.printed]:find("hidden"), "and says so")
slash("MiniMap")
check(button.shown == true and not world.env.AlmanacDB.settings.minimap.hide, "/almanac minimap again brings it back")
check(world.printed[#world.printed]:find("shown"), "and says so")
check(world.named("AlmanacViewer").shown == false, "toggling the button leaves the viewer alone")

-- Saved: hidden stays hidden, the angle stays where it was left, Core.lua's setting stays
local saved = W.boot({ snapshot = snapshot(), db = { settings = { maxSnapshots = 5, minimap = { hide = true, angle = 33 } } } }, addon)
saved.boot()
local savedButton = saved.named("AlmanacMinimapButton")
check(savedButton ~= nil and savedButton.shown == false, "a button hidden last time starts hidden")
check(saved.env.AlmanacDB.settings.minimap.angle == 33 and saved.env.AlmanacDB.settings.maxSnapshots == 5,
    "and keeps its angle and Core.lua's setting")
saved.env.SlashCmdList.ALMANAC("minimap")
check(savedButton.shown == true and not saved.env.AlmanacDB.settings.minimap.hide, "/almanac minimap brings a hidden button back")

local junk = W.boot({ db = { settings = { minimap = "oops" } } }, addon)
junk.boot()
check(junk.named("AlmanacMinimapButton") ~= nil and type(junk.env.AlmanacDB.settings.minimap) == "table",
    "a damaged minimap table is replaced, not an error")
local junk2 = W.boot({ db = { settings = "oops" } }, addon)
junk2.boot()
check(junk2.named("AlmanacMinimapButton") ~= nil and type(junk2.env.AlmanacDB.settings) == "table",
    "a damaged settings table is replaced, not an error")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
