-- Offline test for the second half of the flyout: the minimap buttons of addons that are not ours (Discover.lua), the
-- two groups they make with our own entries (ours first, a rule, the others, each by title), and the layout that wraps
-- a long list into columns. Against a stub game: it shows what is found, what is filtered out, what a row copies from
-- the button and what a click reaches. It cannot show that the real client's buttons look the way these stubs do.
--   lua5.1 tools/test_discover.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local addon = here .. "/../src/"
local W = dofile(here .. "/world.lua")

local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end

local function titles(list)
    local out = {}
    for _, e in ipairs(list) do out[#out + 1] = e.title end
    return table.concat(out, ",")
end

-- A texture region the way the game answers for one.
local function texture(path, layer, extra)
    local t = W.newObject("texture")
    t.GetObjectType = function() return "Texture" end
    t.GetTexture = function() return path end
    t.GetDrawLayer = function() return layer or "ARTWORK" end
    for k, v in pairs(extra or {}) do t[k] = v end
    return t
end

-- A minimap child: a button with a name, regions, and a click script.
local function button(name, regions, extra)
    local b = W.newObject("button")
    b.GetName = function() return name end
    b.GetObjectType = function() return "Button" end
    b.GetRegions = function() return (unpack or table.unpack)(regions or {}) end
    b.clicks = {}
    b.scripts.OnClick = function(self, mouseButton, down)
        b.clicks[#b.clicks + 1] = { self, mouseButton, down }
    end
    for k, v in pairs(extra or {}) do b[k] = v end
    return b
end

local function rim(path)
    return { texture("Interface\\Minimap\\UI-Minimap-Background", "BACKGROUND"), texture(path, "ARTWORK"),
        texture("Interface\\Minimap\\MiniMap-TrackingBorder", "OVERLAY") }
end

--------------------------------------------------------------------------------
-- Layout and rule (pure)
--------------------------------------------------------------------------------

local world = W.boot({}, addon)
local B = world.env.Brassware

local one, mixed = B.layout(1), B.layout(2, 3)
check(one.rows == 1 and one.columns == 1 and one.width == 174 and one.height == 50, "no second group: as before, 174 x 50")
check(mixed.rows == 5 and mixed.columns == 1 and mixed.width == 174 and mixed.height == 5 * 34 + 16 + 9,
    "two groups: five rows and a nine pixel gap for the rule")
check(B.layout(0, 3).height == 3 * 34 + 16 and B.layout(2, 0).height == 2 * 34 + 16, "one group alone has no gap")
local _, y2 = B.rowOffset(2, 3)
local _, y3 = B.rowOffset(3, 3)
check(y2 == 8 + 34 and y3 == 8 + 2 * 34 + 9, "rows after the boundary sit below the rule's gap")
local rx, ry, rw = B.rulePoint(3)
check(rx == 8 and ry == 8 + 2 * 34 + 4 and rw == 158, "the rule runs the width of a row, in the middle of the gap")
check(B.rulePoint(nil) == nil, "no boundary, no rule")

local tall = B.layout(25)
check(tall.columns == 1 and tall.width == 158 + 16 and tall.height == 16 * 34 + 9 + 16 and tall.scrolls
    and tall.contentHeight == 25 * 34 + 16, "twenty-five rows stay one column, sixteen rows tall, and scroll")
check(B.layout(16).scrolls == false and B.layout(3, 3, nil, 100).height == 100, "sixteen fit; a smaller screen caps the height")
local x17, y17 = B.rowOffset(17)
check(x17 == 8 and y17 == 8 + 16 * 34, "the seventeenth row is below the sixteenth, in the same column")
check(B.rulePoint(17) ~= nil, "a boundary anywhere has its rule")
local _, yAfter = B.rowOffset(17, 17)
check(yAfter == 8 + 16 * 34 + 9, "and the gap")

--------------------------------------------------------------------------------
-- What is found
--------------------------------------------------------------------------------

local questie = button("LibDBIcon10_Questie", { texture("Interface\\Icons\\INV_Misc_Book_09") })
questie.icon = texture("Interface\\AddOns\\Questie\\Icons\\questie", "ARTWORK",
    { GetTexCoord = function() return 0.1, 0.9, 0.1, 0.9 end })
questie.dataObject = { OnTooltipShow = function(tip) tip:SetText("Questie says") end }
local details = button("LibDBIcon10_details", {})
details.icon = texture(133742)
local mine = button("MyAddonMinimapButton", rim("Interface\\Icons\\INV_Misc_Gear_01"))
local pinned = button("TomTomMinimapIcon1", rim("Interface\\Icons\\INV_Misc_Map_01"))     -- a map pin, not a button
local pins = button("HandyNotes_MinimapButton", rim("Interface\\Icons\\INV_Misc_Map_02"))  -- ditto
local blizzard = button("MinimapButtonBlizzard", rim("Interface\\Icons\\INV_Misc_Bag_01"))
local unnamed = button(nil, rim("Interface\\Icons\\INV_Misc_Bag_02"))
local hidden = button("HiddenMinimapButton", rim("Interface\\Icons\\INV_Misc_Bag_03"))
hidden.shown = false
local forbidden = button("ForbiddenMinimapButton", rim("Interface\\Icons\\INV_Misc_Bag_04"))
forbidden.IsForbidden = function() return true end
local protected = button("ProtectedMinimapButton", rim("Interface\\Icons\\INV_Misc_Bag_05"))
protected.IsProtected = function() return true, true end
local zoom = button("MinimapZoomIn", rim("Interface\\Icons\\INV_Misc_Bag_06"))          -- Blizzard's, no pattern
local odd = button("odd_Minimap_thing", rim("Interface\\Icons\\INV_Misc_Bag_07"))
local byId = button("ByIdMinimapButton", {
    texture(136467, "BACKGROUND"),                                                        -- the round disc, by file id
    texture(136468, "ARTWORK", { GetTextureFilePath = function() return "Interface\\Minimap\\UI-Minimap-Background" end }),
    texture(136469, "ARTWORK"),                                                           -- the icon
    texture(136470, "OVERLAY"),                                                           -- the border
})
local numbered = button("FooMinimapIcon12", rim("Interface\\Icons\\INV_Misc_Bag_08"))   -- a pin pool, not on any list
local atlased = button("AtlasMinimapIcon", { texture(nil, "ARTWORK", { GetAtlas = function() return "map-icon" end }) })
local plain = button("PlainMinimap", {}) -- no region to take an icon from

local children = { questie, mine, pinned, pins, blizzard, unnamed, hidden, forbidden, protected, zoom, odd, atlased,
    plain, details, byId, numbered }
local lib = {
    GetButtonList = function() return { "Questie", "details", "gone" } end,
    GetMinimapButton = function(_, name) return ({ Questie = questie, details = details })[name] end,
}
world = W.boot({ children = children, libs = { ["LibDBIcon-1.0"] = lib }, secure = { MinimapButtonBlizzard = true } }, addon)
B = world.env.Brassware
world.login()
local brassware = world.named("BrasswareMinimapButton")
children[#children + 1] = brassware

local found = B.others()
check(titles(found) == "Atlas,By Id,details,My Addon,odd,Plain,Questie",
    "found, by title and not by case, without Blizzard's, pins, hidden, forbidden, protected, unnamed or Brassware's own: "
        .. titles(found))
local byTitle = {}
for _, e in ipairs(found) do byTitle[e.title] = e end

check(byTitle.Questie and byTitle.Questie.icon == "Interface\\AddOns\\Questie\\Icons\\questie",
    "a LibDBIcon button's own icon is used, not the first texture in it")
check(byTitle.Questie.coords and byTitle.Questie.coords[1] == 0.1 and byTitle.Questie.coords[4] == 0.9,
    "with the crop it draws it with")
check(#found == 7, "the button the library lists and the scan also finds is listed once (and a name it lists with no button is skipped)")
check(byTitle.details and byTitle.details.icon == 133742, "an icon the client gives as a file id is kept as it is")
check(byTitle["My Addon"] and byTitle["My Addon"].icon == "Interface\\Icons\\INV_Misc_Gear_01",
    "a hand-made button's icon is the artwork, not its background or its border")
check(byTitle["By Id"] and byTitle["By Id"].icon == 136469,
    "an icon the client gives by id is told from the round disc under it by the layer and the file path")
check(byTitle.FooMinimapIcon12 == nil, "a numbered name is a pin pool, whoever draws it")
check(byTitle.odd ~= nil, "a name with Minimap between separators is a button, titled before it")
check(byTitle.Atlas and byTitle.Atlas.atlas == "map-icon", "an atlas icon is kept as an atlas")
local plainEntry = byTitle.Plain
check(plainEntry and plainEntry.icon == "Interface\\Icons\\INV_Misc_QuestionMark", "a button with no icon gets a question mark")

-- tooltips and clicks
check(byTitle["My Addon"].tooltip == nil, "a hand-made button has no tooltip of its own: the row shows its title")
local tip = world.env.GameTooltip
byTitle.Questie.tooltip(tip)
check(W.last(tip, "SetText")[1] == "Questie says", "a LibDBIcon button's own tooltip function fills the tooltip")
byTitle["My Addon"].onClick("RightButton")
check(#mine.clicks == 1 and mine.clicks[1][1] == mine and mine.clicks[1][2] == "RightButton" and mine.clicks[1][3] == false,
    "a click runs the button's own OnClick with the button, the mouse button and not-down")
local noClick = button("NoClickMinimapButton", rim("Interface\\Icons\\INV_Misc_Bag_01"))
noClick.scripts.OnClick = nil
local upped = {}
noClick.scripts.OnMouseUp = function(_, mouseButton) upped[#upped + 1] = mouseButton end
children[#children + 1] = noClick
for _, e in ipairs(B.others()) do if e.title == "No Click" then e.onClick("LeftButton") end end
check(upped[1] == "LeftButton", "a button with no OnClick is clicked through its OnMouseUp")
local clickOnly = button("ClickOnlyMinimapButton", rim("Interface\\Icons\\INV_Misc_Bag_01"))
clickOnly.scripts.OnClick = nil
children[#children + 1] = clickOnly
for _, e in ipairs(B.others()) do if e.title == "Click Only" then e.onClick("LeftButton") end end
check(W.count(clickOnly, "Click") == 1 and W.last(clickOnly, "Click")[1] == "LeftButton",
    "and with neither, through the button's Click")
children[#children] = nil
children[#children] = nil
-- a plain frame that is named like a button: a click does nothing and raises nothing
local plain = button("PlainMinimapButton", rim("Interface\\Icons\\INV_Misc_Bag_01"))
plain.scripts.OnClick = nil
plain.Click = nil
plain.HasScript = function() return false end
plain.GetScript = function() error("Frames have no OnClick") end
children[#children + 1] = plain
local clicked = false
for _, e in ipairs(B.others()) do if e.title == "Plain" then clicked = pcall(e.onClick, "LeftButton") end end
check(clicked, "a click on a row of a frame with no click script raises nothing")
children[#children] = nil

check(#W.boot({}, addon).env.Brassware.others() == 0, "no minimap children and no library: nothing found, no error")

-- a long list: one column, capped, and scrolled with the mouse wheel
do
    local many = {}
    for i = 1, 25 do many[#many + 1] = button("Many" .. i .. "x_Minimap_x", rim("Interface\\Icons\\INV_Misc_Bag_01")) end
    local long = W.boot({ children = many }, addon)
    local LB = long.env.Brassware
    LB.Register("halo", { title = "Halo", icon = "Interface\\AddOns\\Halo\\Media\\Halo", onClick = function() end })
    long.login()
    local rimLong = long.named("BrasswareMinimapButton")
    rimLong.center = { 900, 700 }
    rimLong.scripts.OnClick(rimLong, "LeftButton")
    local win = long.named("BrasswareFlyout")
    local size = W.last(win, "SetSize")
    check(size[2] == 16 * 34 + 9 + 16, "26 rows: the window is sixteen rows and a rule tall, not 26")
    check(win.scroll ~= nil and W.last(win.scroll, "SetScrollChild") ~= nil, "the rows are in a scroll frame")
    local first = long.cells()[1]
    check(first.parent == win.content, "a row is a child of the scrolled content")
    check(win.thumb ~= nil and win.thumb.shown == true, "a thin bar shows that it scrolls")
    win.scroll.scripts.OnMouseWheel(win.scroll, -1)
    check(W.last(win.scroll, "SetVerticalScroll")[1] == 68, "wheel down moves two rows")
    for _ = 1, 50 do win.scroll.scripts.OnMouseWheel(win.scroll, -1) end
    local content = 26 * 34 + 9 + 16
    check(W.last(win.scroll, "SetVerticalScroll")[1] == content - size[2], "and stops at the end of the list")
    for _ = 1, 50 do win.scroll.scripts.OnMouseWheel(win.scroll, 1) end
    check(W.last(win.scroll, "SetVerticalScroll")[1] == 0, "and back at the top")
end

-- a short list does not scroll
do
    local short = W.boot({ children = {} }, addon)
    short.env.Brassware.Register("halo", { title = "Halo", icon = "Interface\\AddOns\\Halo\\Media\\Halo", onClick = function() end })
    short.login()
    local rimShort = short.named("BrasswareMinimapButton")
    rimShort.center = { 900, 700 }
    rimShort.scripts.OnClick(rimShort, "LeftButton")
    local win = short.named("BrasswareFlyout")
    check(win.thumb.shown == false, "a short list shows no scroll bar")
    win.scroll.scripts.OnMouseWheel(win.scroll, -1)
    check(W.last(win.scroll, "SetVerticalScroll")[1] == 0, "and the wheel does nothing")
end

--------------------------------------------------------------------------------
-- The flyout: two groups and a rule
--------------------------------------------------------------------------------

local clicked = {}
local function ours(title)
    return { title = title, icon = "Interface\\AddOns\\" .. title .. "\\Media\\" .. title,
        onClick = function(mouseButton) clicked[#clicked + 1] = { title, mouseButton } end }
end
local kids = { mine, details, button("zeta_Minimap_x", rim("Interface\\Icons\\INV_Misc_Bag_01")) }
world = W.boot({ children = kids }, addon)
B = world.env.Brassware
B.Register("toaster", ours("Toaster"))
B.Register("almanac", ours("Almanac"))
world.login()
local rimButton = world.named("BrasswareMinimapButton")
rimButton.center = { 900, 700 }
rimButton.scripts.OnClick(rimButton, "LeftButton")
local flyout = world.named("BrasswareFlyout")
local cells = world.cells()
local labels = {}
for i = 1, #cells do if cells[i].shown then labels[#labels + 1] = cells[i].label.text end end
check(table.concat(labels, ",") == "Almanac,Toaster,details,My Addon,zeta",
    "ours first by title, then the others by title: " .. table.concat(labels, ","))
local size = W.last(flyout, "SetSize")
check(size[1] == 174 and size[2] == 5 * 34 + 16 + 9, "the window is five rows and a rule tall")
check(flyout.rule ~= nil and flyout.rule.shown == true, "the rule shows between the groups")
local rulePoint = W.last(flyout.rule, "SetPoint")
check(rulePoint[1] == "TOPLEFT" and rulePoint[4] == 2 and rulePoint[5] == -(2 + 2 * 34 + 4), "at the end of our group")
check(W.last(cells[3], "SetPoint")[5] == -(2 + 2 * 34 + 9), "the first of the others is below the rule")
check(W.last(cells[2], "SetPoint")[5] == -(2 + 34), "and ours are not moved")

-- a click on someone else's row: the flyout is closed first, then their script runs
mine.clicks = {}
local before
mine.scripts.OnClick = function() before = flyout.shown end
cells[4].scripts.OnClick(cells[4], "RightButton")
check(before == false and flyout.shown == false, "their button's script runs after the flyout has closed")

-- hovering: the title, or their own tooltip function
rimButton.scripts.OnClick(rimButton, "LeftButton")
cells = world.cells()
cells[4].scripts.OnEnter(cells[4])
check(W.last(world.env.GameTooltip, "SetText")[1] == "My Addon", "a row with no tooltip function shows its title")

-- it looks again every time it opens: a button that appeared since is there
flyout:Hide()
kids[#kids + 1] = button("LateMinimapButton", rim("Interface\\Icons\\INV_Misc_Bag_01"))
rimButton.scripts.OnClick(rimButton, "LeftButton")
labels = {}
for _, c in ipairs(world.cells()) do if c.shown then labels[#labels + 1] = c.label.text end end
check(table.concat(labels, ","):find("Late", 1, true) ~= nil, "a button created after login is listed the next time it opens")
check(W.last(flyout, "SetSize")[2] == 6 * 34 + 16 + 9, "and the window grows for it")

-- an icon: texture, crop, atlas
local row = world.cells()[3]
check(W.last(row.icon, "SetTexCoord") ~= nil, "a row sets its icon's crop")
flyout:Hide()

-- only the others: no rule, and it still opens
local only = W.boot({ children = { mine } }, addon)
only.login()
local onlyButton = only.named("BrasswareMinimapButton")
check(onlyButton.shown == false, "with none of ours registered the rim button stays away (it opens for our addons)")
only.env.SlashCmdList.BRASSWARE("")
local onlyFlyout = only.named("BrasswareFlyout")
check(onlyFlyout ~= nil and onlyFlyout.shown == true, "but /brassware still opens a list of the others")
check(onlyFlyout.rule.shown == false and W.last(onlyFlyout, "SetSize")[2] == 34 + 16, "with no rule, one row")
onlyFlyout:Hide()

-- only ours: no rule
local ourOnly = W.boot({}, addon)
ourOnly.env.Brassware.Register("halo", ours("Halo"))
ourOnly.login()
local ourButton = ourOnly.named("BrasswareMinimapButton")
ourButton.scripts.OnClick(ourButton, "LeftButton")
local ourFlyout = ourOnly.named("BrasswareFlyout")
check(ourFlyout.rule.shown == false and W.last(ourFlyout, "SetSize")[2] == 34 + 16, "only ours: no rule")

-- nothing at all: nothing opens
local empty = W.boot({}, addon)
empty.login()
empty.env.SlashCmdList.BRASSWARE("")
check(empty.named("BrasswareFlyout") == nil or empty.named("BrasswareFlyout").shown == false, "nothing to list: nothing opens")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
