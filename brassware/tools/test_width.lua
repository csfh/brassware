-- Offline test for how wide the flyout is: as wide as its longest name needs, between 158 and 268 pixels, with every
-- row, the rule and the columns following. Against a stub game that gives a letter seven pixels; the real font's
-- widths are not known here.
--   lua5.1 brassware/tools/test_width.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local addon = here .. "/../Brassware/"
local W = dofile(here .. "/world.lua")

local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end

local function button(name)
    local b = W.newObject("button")
    b.GetName = function() return name end
    b.GetObjectType = function() return "Button" end
    b.width = 31
    b.scripts.OnClick = function() end
    local icon = W.newObject("texture")
    icon.GetObjectType = function() return "Texture" end
    icon.GetTexture = function() return "Interface\\Icons\\INV_Misc_Gear_01" end
    icon.GetDrawLayer = function() return "ARTWORK" end
    b.GetRegions = function() return icon end
    return b
end

--------------------------------------------------------------------------------
-- Width
--------------------------------------------------------------------------------

local B = W.boot({}, addon).env.Brassware
check(B.rowWidth(50) == 158 and B.rowWidth(nil) == 158, "short names keep the 158 pixel row")
check(B.rowWidth(200) == 244, "a longer one makes the row wider: its text, and room for the icon and the edges")
check(B.rowWidth(900) == 268, "up to 268, so the flyout stays on the screen")
check(B.layout(2, 3, 244).width == 244 + 16 and B.layout(2, 3, 244).height == B.layout(2, 3).height,
    "the window is as wide as the row, and no taller for it")
check(B.layout(25, 0, 200).width == 2 * 200 + 6 + 16, "columns are as wide as the row too")
local ex = B.rowOffset(21, nil, 200)
check(ex == 8 + 200 + 6, "and the next column starts a row's width on")
local _, _, ruleWidth = B.rulePoint(3, 200)
check(ruleWidth == 200, "and the rule is as wide as the row")

local function opened(addons)
    local world = W.boot({ children = { button("BugSackMinimapButton") }, addons = addons }, addon)
    world.env.Brassware.Register("halo", { title = "Halo", icon = "Interface\\AddOns\\Halo\\Media\\Halo",
        onClick = function() end })
    world.login()
    local rim = world.named("BrasswareMinimapButton")
    rim.scripts.OnClick(rim, "LeftButton")
    local flyout = world.named("BrasswareFlyout")
    return world, flyout, world.cells()
end
local _, shortFlyout, shortCells = opened({ BugSack = "BugSack" })
check(W.last(shortFlyout, "SetSize")[1] == 174 and W.last(shortCells[1], "SetSize")[1] == 158,
    "short names: the window and rows are as they were")
local _, wideFlyout, wideCells = opened({ BugSack = "Details! Damage Meter" }) -- 21 letters, 147 pixels
check(W.last(wideFlyout, "SetSize")[1] == 191 + 16, "a long name: the window is wider (207)")
check(W.last(wideCells[1], "SetSize")[1] == 191 and W.last(wideCells[2], "SetSize")[1] == 191, "and every row with it, ours too")
check(W.last(wideFlyout.rule, "SetSize")[1] == 191, "and the rule")
local _, cappedFlyout = opened({ BugSack = string.rep("x", 80) })
check(W.last(cappedFlyout, "SetSize")[1] == 268 + 16, "a name too long for the screen is held to 268 (and cut with an ellipsis)")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
