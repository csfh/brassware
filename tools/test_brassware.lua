-- Offline test for Brassware itself (Brassware.lua, Flyout.lua, Minimap.lua) against a stub game, since the game is not
-- at hand. What it can show: the registry takes what it should and refuses the rest, the layout and the side the flyout
-- opens on are right, nothing is built or read from saved data until login, the one button follows the entries and the
-- player's hide switch, the flyout opens, closes and forwards clicks and tooltips as it says, and /brassware does what
-- the tooltip says. What it cannot: how it looks, or that the client accepts a call.
--   lua5.1 tools/test_brassware.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local addon = here .. "/../src/"
local W = dofile(here .. "/world.lua")

local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end

local function entry(title, extra)
    local def = { title = title, icon = "Interface\\AddOns\\" .. (title or "X") .. "\\Media\\" .. (title or "X"),
        onClick = function() end }
    for k, v in pairs(extra or {}) do def[k] = v end
    return def
end

local function titles(list)
    local out = {}
    for _, e in ipairs(list) do out[#out + 1] = e.title end
    return table.concat(out, ",")
end

--------------------------------------------------------------------------------
-- The registry
--------------------------------------------------------------------------------

local world = W.boot({}, addon)
local B = world.env.Brassware
check(B ~= nil and B == world.ns, "Brassware.lua publishes the global Brassware (the namespace itself)")
check(B.VERSION == 1, "and a version")

local firstTie, secondTie = { id = "a", title = "same" }, { id = "b", title = "Same" }
check(B.byTitle(firstTie, secondTie) and not B.byTitle(secondTie, firstTie), "equal titles sort by id")

local calls = 0
B.listen(function() calls = calls + 1 end)

check(B.Register(nil, entry("A")) == nil and B.Register("", entry("A")) == nil, "no id, or an empty one, is refused")
check(B.Register("a", nil) == nil and B.Register("a", "x") == nil, "no definition, or not a table, is refused")
check(B.Register("a", entry("A", { icon = false })) == nil and B.Register("a", entry("A", { icon = "" })) == nil,
    "no icon is refused")
check(B.Register("a", entry("A", { onClick = false })) == nil and B.Register("a", entry("A", { onClick = "go" })) == nil,
    "no click handler, or one that is not a function, is refused")
check(#B.Entries() == 0 and calls == 0, "a refused entry leaves nothing behind and tells no one")

check(B.Register("toaster", entry("Toaster")) == true, "a good entry is accepted")
check(calls == 1, "and listeners hear of it")
B.Register("almanac", entry("almanac"))
B.Register("halo", entry("Halo"))
check(titles(B.Entries()) == "almanac,Halo,Toaster", "entries come by title, not case: " .. titles(B.Entries()))
check(titles(B.visible()) == "almanac,Halo,Toaster", "and so do the visible ones")

local noTitle = B.Register("swatch", { icon = "Interface\\Icons\\X", onClick = function() end })
local byId = {}
for _, e in ipairs(B.Entries()) do byId[e.id] = e end
check(noTitle == true and byId.swatch and byId.swatch.title == "swatch", "a missing title is the id")
B.Unregister("swatch")

local first = B.Entries()[1]
check(first.id == "almanac" and first.icon and first.shown == true and first.onClick == nil, "Entries() gives id, title, icon and shown")
first.shown = false
check(B.Entries()[1].shown == true, "...as a copy: changing it changes nothing")

calls = 0
check(B.SetShown("halo", false) == true and calls == 1, "SetShown hides an entry and tells listeners")
check(titles(B.visible()) == "almanac,Toaster" and #B.Entries() == 3, "a hidden entry is not visible but still listed")
check(B.Entries()[2].shown == false, "and says it is hidden")
check(B.SetShown("nobody", true) == false and calls == 1, "SetShown on an unknown id is false and silent")
B.Register("halo", entry("Halo Renamed", { icon = "Interface\\AddOns\\Halo\\Media\\Halo2" }))
check(#B.Entries() == 3 and B.Entries()[2].title == "Halo Renamed", "registering an id again replaces it (new title: " .. titles(B.Entries()) .. ")")
check(B.Entries()[2].shown == false and titles(B.visible()) == "almanac,Toaster", "...keeping whether it was shown")
calls = 0
check(B.Unregister("halo") == true and #B.Entries() == 2 and calls == 1, "Unregister removes it")
check(B.Unregister("halo") == false and calls == 1, "and twice is false and silent")
B.Unregister("almanac")
B.Unregister("toaster")
check(#B.Entries() == 0, "emptied")

--------------------------------------------------------------------------------
-- Layout and sides (pure)
--------------------------------------------------------------------------------

local one, four, five, six = B.layout(1), B.layout(4), B.layout(5), B.layout(6)
check(one.rows == 1 and one.width == 174 and one.height == 50, "one entry: a 174 x 50 list")
check(four.rows == 4 and four.width == 174 and four.height == 152, "four entries: 174 x 152, one row each")
check(five.rows == 5 and five.height == 186 and six.rows == 6 and six.height == 220, "and one more row for each entry after")
check(B.layout(0).rows == 1 and B.layout(nil).height == 50, "none is laid out as one, never as zero")
local x1, y1 = B.rowOffset(1)
local x2, y2 = B.rowOffset(2)
local x5, y5 = B.rowOffset(5)
check(x1 == 8 and y1 == 8, "the first row sits a pad in from the corner")
check(x2 == 8 and y2 == 8 + 34, "the second is one row lower, at the same left edge")
check(x5 == 8 and y5 == 8 + 4 * 34, "the fifth is four rows down")

local function points(bx, by) local a, b, c = B.flyoutPoints(bx, by, 512, 384); return a .. "/" .. b .. "/" .. c end
check(points(900, 700) == "TOPRIGHT/BOTTOMRIGHT/-2", "a button top right: the flyout hangs below, reaching left")
check(points(100, 700) == "TOPLEFT/BOTTOMLEFT/-2", "top left: below, reaching right")
check(points(900, 100) == "BOTTOMRIGHT/TOPRIGHT/2", "bottom right: above, reaching left")
check(points(100, 100) == "BOTTOMLEFT/TOPLEFT/2", "bottom left: above, reaching right")
check(points(512, 384) == "TOPRIGHT/BOTTOMRIGHT/-2", "dead centre is settled, not an error")

--------------------------------------------------------------------------------
-- Loading and login: only the event frame, and nothing read from saved data
--------------------------------------------------------------------------------

local saved = { angle = 33 }
world = W.boot({ db = saved }, addon)
B = world.env.Brassware
check(#world.frames == 1, "loading the files builds only the event frame")
check(world.env.BrasswareDB == saved, "and does not touch BrasswareDB (the game applies saved variables after the files run)")
B.Register("halo", entry("Halo"))
B.SetShown("halo", true)
check(world.named("BrasswareMinimapButton") == nil, "registering before login builds no button yet")
world.login()
local button = world.named("BrasswareMinimapButton")
check(button ~= nil and button.shown == true, "at login the button is made, and shown: an entry was already waiting")
check(world.env.BrasswareDB.angle == 33, "the saved angle is kept")
local iconSet
for _, o in ipairs(world.created) do
    local call = W.last(o, "SetTexture")
    if call and call[1] == "Interface\\AddOns\\Brassware\\Media\\Brassware" then iconSet = true end
end
check(iconSet, "the button shows Brassware's own icon")
local rimIcon
for _, o in ipairs(world.created) do
    local call = W.last(o, "SetTexture")
    if call and call[1] == "Interface\\AddOns\\Brassware\\Media\\Brassware" and W.last(o, "SetSize") then rimIcon = W.last(o, "SetSize") end
end
check(W.last(button, "SetSize")[1] == 40 and W.last(button, "SetSize")[2] == 40 and rimIcon and rimIcon[1] == 26 and rimIcon[2] == 26,
    "the rim button is 40 pixels across, its icon 26")
check(W.last(button, "SetPoint")[1] == "CENTER" and W.last(button, "SetPoint")[2] == world.env.Minimap, "on the minimap")
local point = W.last(button, "SetPoint")
check(math.abs(point[4] - 75 * math.cos(math.rad(33))) < 0.001, "at the saved angle (33)")

-- No entries: nothing to open, no button
world = W.boot({}, addon)
B = world.env.Brassware
world.login()
button = world.named("BrasswareMinimapButton")
check(button ~= nil and button.shown == false, "with nothing registered the button is there but hidden")
point = W.last(button, "SetPoint")
check(math.abs(point[4] - 75 * math.cos(math.rad(225))) < 0.001 and type(world.env.BrasswareDB) == "table",
    "at the default place (225), with a table to save into")
B.Register("halo", entry("Halo"))
check(button.shown == true, "an addon registering after login brings the button")
B.Register("tally", entry("Tally"))
B.SetShown("halo", false)
check(button.shown == true, "one entry hidden, another still showing: the button stays")
B.SetShown("tally", false)
check(button.shown == false, "none showing: the button goes")
B.SetShown("halo", true)
check(button.shown == true, "and returns when one does")

--------------------------------------------------------------------------------
-- The flyout
--------------------------------------------------------------------------------

world = W.boot({}, addon)
B = world.env.Brassware
local log = {}
local function mine(title, tip)
    return entry(title, {
        onClick = function(mouseButton)
            local window = world.named("BrasswareFlyout")
            log[#log + 1] = { title, mouseButton, window and window.shown }
        end,
        tooltip = tip,
    })
end
B.Register("almanac", mine("Almanac"))
B.Register("halo", mine("Halo", function(tip) tip:SetText("Halo says"); log[#log + 1] = { "tooltip", tip } end))
B.Register("toaster", mine("Toaster"))
B.Register("tally", mine("Tally"))
B.Register("swatch", entry("Swatch"))
world.login()
button = world.named("BrasswareMinimapButton")
check(world.named("BrasswareFlyout") == nil, "no flyout until it is asked for")

button.center = { 900, 700 } -- top right
button.scripts.OnEnter(button)
local tip = world.env.GameTooltip
check(W.last(tip, "SetText")[1] == "Brassware", "the button's tooltip names Brassware")
local lines = {}
for _, call in ipairs(tip.calls.AddLine or {}) do lines[#lines + 1] = call[1] end
check(lines[1] == "Almanac" and lines[2] == "Halo" and lines[3] == "Swatch" and lines[4] == "Tally" and lines[5] == "Toaster",
    "and lists the addons by title")
button.scripts.OnLeave(button)
check(W.count(tip, "Hide") >= 1, "leaving hides the tooltip")

button.scripts.OnClick(button, "LeftButton")
local flyout = world.named("BrasswareFlyout")
check(flyout ~= nil and flyout.shown == true, "a click opens the flyout")
check(flyout.template == "BackdropTemplate" and W.last(flyout, "SetFrameStrata")[1] == "DIALOG", "a backdrop window in the dialog strata")
local specials = 0
for _, name in ipairs(world.env.UISpecialFrames) do if name == "BrasswareFlyout" then specials = specials + 1 end end
check(specials == 1, "a special frame once, so Escape closes it")
local size = W.last(flyout, "SetSize")
check(size[1] == 174 and size[2] == 186, "five entries make a 174 x 186 list")
local place = W.last(flyout, "SetPoint")
check(place[1] == "TOPRIGHT" and place[2] == button and place[3] == "BOTTOMRIGHT" and place[5] == -2,
    "opening away from the top right corner: below the button, reaching left")
local cells = world.cells()
check(#cells == 5, "a button for each entry")
check(W.last(cells[1].icon, "SetTexture")[1] == "Interface\\AddOns\\Almanac\\Media\\Almanac", "each row shows its addon's icon")
check(cells[1].label.text == "Almanac" and cells[2].label.text == "Halo" and cells[5].label.text == "Toaster",
    "and its addon's name")
-- (in the scrolling content, which starts six pixels inside the window)
check(W.last(cells[2], "SetPoint")[4] == 2 and W.last(cells[2], "SetPoint")[5] == -(2 + 34), "laid out in a list: one row below the last")
check(W.last(cells[5], "SetPoint")[5] == -(2 + 4 * 34), "all the way down")
check(W.last(cells[1], "SetSize")[1] == 158 and W.last(cells[1], "SetSize")[2] == 34, "a row is 158 x 34")
check(W.last(cells[1], "RegisterForClicks")[2] == "RightButtonUp", "each takes left and right clicks")

-- Tooltips
cells[2].scripts.OnEnter(cells[2])
check(W.last(tip, "SetOwner")[1] == cells[2], "hovering a row puts the tooltip by it")
check(W.last(tip, "SetOwner")[2] == "ANCHOR_LEFT", "to the left of a flyout that opened at the top right (away from the screen edge)")
check(log[#log][1] == "tooltip" and log[#log][2] == tip, "and the addon's own tooltip function fills it")
cells[1].scripts.OnEnter(cells[1])
check(W.last(tip, "SetText")[1] == "Almanac", "an entry with no tooltip function shows its title")
check(W.count(tip, "Show") >= 2, "the tooltip is shown")

-- Clicks reach the addon, with the flyout already closed
log = {}
cells[5].scripts.OnClick(cells[5], "RightButton") -- (by title: Almanac, Halo, Swatch, Tally, Toaster)
check(#log == 1 and log[1][1] == "Toaster" and log[1][2] == "RightButton", "a right-click reaches the addon as RightButton")
check(log[1][3] == false, "with the flyout already closed, so the addon's window is not covered")
check(flyout.shown == false, "the flyout stays closed after")
button.scripts.OnClick(button, "LeftButton")
cells[1].scripts.OnClick(cells[1], "LeftButton")
check(log[#log][1] == "Almanac" and log[#log][2] == "LeftButton", "a left-click reaches the addon as LeftButton")

-- The button toggles it
button.scripts.OnClick(button, "LeftButton")
check(flyout.shown == true, "opens again")
button.scripts.OnClick(button, "LeftButton")
check(flyout.shown == false, "and the button closes it")
check(#world.cells() == 5, "the entry buttons are reused, not made again")

-- Other corners
button.center = { 100, 100 }
button.scripts.OnClick(button, "LeftButton")
place = W.last(flyout, "SetPoint")
check(place[1] == "BOTTOMLEFT" and place[3] == "TOPLEFT" and place[5] == 2, "from the bottom left it opens above, reaching right")
world.cells()[1].scripts.OnEnter(world.cells()[1])
check(W.last(tip, "SetOwner")[2] == "ANCHOR_RIGHT", "and a row's tooltip opens to the right")
button.scripts.OnClick(button, "LeftButton")

-- The entries change while it is open
button.scripts.OnClick(button, "LeftButton")
B.Register("atelier", mine("Atelier"))
check(#world.cells() == 6 and W.last(flyout, "SetSize")[1] == 174 and W.last(flyout, "SetSize")[2] == 220, "a new entry joins the open flyout")
check(W.last(world.cells()[1].icon, "SetTexture")[1]:find("Almanac") and W.last(world.cells()[2].icon, "SetTexture")[1]:find("Atelier"),
    "in its place by title")
B.SetShown("atelier", false)
B.SetShown("swatch", false)
B.SetShown("tally", false)
check(W.last(flyout, "SetSize")[1] == 174 and W.last(flyout, "SetSize")[2] == 118, "and it shrinks to three rows (174 x 118)")
local visible = 0
for _, c in ipairs(world.cells()) do if c.shown then visible = visible + 1 end end
check(visible == 3, "three buttons are showing")
B.SetShown("almanac", false)
B.SetShown("halo", false)
B.SetShown("toaster", false)
check(flyout.shown == false and button.shown == false, "with nothing left the flyout closes and the button goes")
B.SetShown("halo", true)

-- Closing by itself
button.scripts.OnClick(button, "LeftButton")
check(flyout.shown == true, "open again")
flyout.scripts.OnUpdate(flyout, 5)
check(flyout.shown == true, "a flyout the pointer was never over stays (it was opened away from the pointer)")
flyout.mouseOver = true
flyout.scripts.OnUpdate(flyout, 0.1)
flyout.mouseOver = false
flyout.scripts.OnUpdate(flyout, 0.5)
check(flyout.shown == true, "half a second off it: still open")
button.mouseOver = true
flyout.scripts.OnUpdate(flyout, 0.5)
button.mouseOver = false
check(flyout.shown == true, "the pointer on the button keeps it open")
flyout.scripts.OnUpdate(flyout, 0.5)
check(flyout.shown == true, "the clock restarts when the pointer returns")
flyout.scripts.OnUpdate(flyout, 0.4)
check(flyout.shown == false, "and a moment off it after that, it closes")
button.scripts.OnClick(button, "LeftButton")
check(flyout.shown == true and rawget(flyout, "entered") == nil, "a flyout opened again starts afresh")

-- Tooltips: only an entry's own is the flyout's to hide
do
    local hides = W.count(tip, "Hide")
    flyout:Hide() -- nobody's tooltip of ours is up (the one from before was cleared by the click)
    check(W.count(tip, "Hide") == hides, "closing the flyout leaves someone else's tooltip alone")
    button.scripts.OnClick(button, "LeftButton")
    local cell = world.cells()[1]
    cell.scripts.OnEnter(cell)
    hides = W.count(tip, "Hide")
    flyout:Hide()
    check(W.count(tip, "Hide") == hides + 1, "closing it with an entry's tooltip up hides that tooltip")
    button.scripts.OnClick(button, "LeftButton")
    cell.scripts.OnEnter(cell)
    cell.scripts.OnLeave(cell)
    hides = W.count(tip, "Hide")
    flyout:Hide()
    check(W.count(tip, "Hide") == hides, "once the pointer left the entry, its tooltip is gone and the flyout leaves the next one alone")
    button.scripts.OnClick(button, "LeftButton")
    cell.scripts.OnEnter(cell)
    local other = world.cells()[2]
    hides = W.count(tip, "Hide")
    other.scripts.OnLeave(other) -- another entry's leave does not take this one's tooltip
    check(W.count(tip, "Hide") == hides, "leaving a different entry hides nothing")
    flyout:Hide()
end

--------------------------------------------------------------------------------
-- The button: drag, hiding, /brassware
--------------------------------------------------------------------------------

world = W.boot({ cursor = { 100, 200 } }, addon)
B = world.env.Brassware
B.Register("halo", mine("Halo"))
world.login()
button = world.named("BrasswareMinimapButton")
button.center = { 900, 700 }
button.scripts.OnClick(button, "LeftButton")
flyout = world.named("BrasswareFlyout")
button.scripts.OnDragStart(button)
check(flyout.shown == false and button.scripts.OnUpdate ~= nil, "dragging closes the flyout and follows the cursor")
button.scripts.OnUpdate(button)
check(math.abs(world.env.BrasswareDB.angle - 90) < 0.001, "the angle is where the cursor is (90), saved in BrasswareDB")
point = W.last(button, "SetPoint")
check(math.abs(point[4]) < 0.001 and math.abs(point[5] - 75) < 0.001, "the button sits on the rim straight above the centre")
button.scripts.OnDragStop(button)
check(button.scripts.OnUpdate == nil, "letting go stops following")

local slash = world.env.SlashCmdList.BRASSWARE
check(world.env.SLASH_BRASSWARE1 == "/brassware" and type(slash) == "function", "/brassware is registered")
slash("")
check(flyout.shown == true, "/brassware opens the flyout")
slash("  ")
check(flyout.shown == false, "and again closes it")
slash("minimap")
check(button.shown == false and world.env.BrasswareDB.hide == true, "/brassware minimap hides the button")
check(world.printed[#world.printed]:find("hidden"), "and says so")
slash("")
check(flyout.shown == true, "the flyout still opens with the button hidden")
place = W.last(flyout, "SetPoint")
check(place[1] == "CENTER" and place[2] == world.env.UIParent, "...in the middle of the screen, since there is no button to open from")
slash("")
B.Register("tally", mine("Tally"))
check(button.shown == false, "a new entry does not bring back a button the player hid")
slash("MiniMap")
check(button.shown == true and not world.env.BrasswareDB.hide, "/brassware minimap again brings it back")
check(world.printed[#world.printed]:find("shown"), "and says so")

local before = #world.printed
slash("help")
check(flyout.shown == false, "/brassware help does not open the flyout")
check(#world.printed == before + 4, "/brassware help prints one line per command")
check(world.printed[before + 1]:find("^Brassware: /brassware opens"), "...the first being the bare command")
check(world.printed[before + 4]:find("^Brassware: /brassware help lists these commands%.$"), "...and the last being help")
slash("  HELP  ")
check(flyout.shown == false and #world.printed == before + 8, "/brassware HELP with spaces works the same")
slash("frobnicate")
check(flyout.shown == false, "an unknown word does not open the flyout")
check(world.printed[#world.printed] == "Brassware: unknown command 'frobnicate'. Type /brassware help for the list.",
    "an unknown word prints the unknown command line")
slash("FROBNICATE")
check(world.printed[#world.printed] == "Brassware: unknown command 'frobnicate'. Type /brassware help for the list.",
    "an unknown word is echoed lowercased, as the other addons do")
slash("minimap")
check(button.shown == false and world.printed[#world.printed]:find("hidden"), "known subcommands still work after help")
slash("minimap")
check(button.shown == true, "and the minimap switch goes back")
slash("")
check(flyout.shown == true, "/brassware with no word still opens the flyout")
slash("")

button.scripts.OnClick(button, "LeftButton")
button.scripts.OnEnter(button)
local shownBefore = W.count(world.env.GameTooltip, "Show")
button.scripts.OnEnter(button)
check(W.count(world.env.GameTooltip, "Show") == shownBefore, "the button's tooltip waits while the flyout is open")
button.scripts.OnClick(button, "LeftButton")

-- Saved state
local hidden = W.boot({ db = { hide = true, angle = 33 } }, addon)
hidden.env.Brassware.Register("halo", mine("Halo"))
hidden.login()
check(hidden.named("BrasswareMinimapButton").shown == false, "a button hidden last time starts hidden, even with entries")
local junk = W.boot({ db = "oops" }, addon)
junk.login()
check(type(junk.env.BrasswareDB) == "table" and junk.named("BrasswareMinimapButton") ~= nil, "a damaged saved table is replaced, not an error")
local bad = W.boot({ db = { angle = "up" } }, addon)
bad.login()
local at = W.last(bad.named("BrasswareMinimapButton"), "SetPoint")
check(math.abs(at[4] - 75 * math.cos(math.rad(225))) < 0.001, "an angle that is not a number reads as the default")
bad = W.boot({ db = { angle = 0 / 0 } }, addon)
bad.login()
at = W.last(bad.named("BrasswareMinimapButton"), "SetPoint")
check(at[4] == at[4] and at[5] == at[5], "NaN does not put the button nowhere")

-- a listener that errors does not unwind into the addon that registers
do
    local world = W.boot({}, addon)
    local B = world.env.Brassware
    local errors = {}
    world.env.geterrorhandler = function() return function(err) errors[#errors + 1] = err end end
    local after = false
    B.listen(function() error("boom") end)
    B.listen(function() after = true end)
    check(B.Register("Fragile", entry("Fragile")) == true, "Register still answers when a listener errors")
    check(after and #errors >= 1, "the other listeners run, and the error goes to the error handler")
end

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
