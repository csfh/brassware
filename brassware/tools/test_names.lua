-- Offline test for the names the flyout gives other addons' buttons (Discover.lua). A name is found, not looked up in a
-- table of ours: the title the owning addon gives itself in its toc (found by the button's name), else the label the
-- button's data object carries, else the button's own name pulled apart into words. Against a stub game, so it shows
-- the order and the cleaning; it cannot show which addons the real client knows by those names.
--   lua5.1 brassware/tools/test_names.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local addon = here .. "/../Brassware/"
local W = dofile(here .. "/world.lua")

local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end

local function button(name, extra)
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
    for k, v in pairs(extra or {}) do b[k] = v end
    return b
end

-- What the toc of each addon says its Title is.
local ADDONS = {
    Questie = "Questie",
    Leatrix_Maps = "|cff33ff99Leatrix|r Maps |TInterface\\Icons\\INV_Misc_Map_01:14|t",
    BugSack = "BugSack",
    Plain = "|cffff0000|r",                 -- nothing but colour codes
    Blank = "   ",
    Masque = "|cnNORMAL_FONT_COLOR:Masque|r",
    Details = "Details! Damage Meter",
}

local lib = {}
local libButtons = {
    Leatrix_Maps = button("LibDBIcon10_Leatrix_Maps"),
    Fancy = button("LibDBIcon10_Fancy", { dataObject = { label = "Fancy Label" } }),
    Plain = button("LibDBIcon10_Plain", { dataObject = { label = false } }),
    Leatrix_Plus = button("LibDBIcon10_Leatrix_Plus"),
    Details = button("LibDBIcon10_Details", { dataObject = { label = "Not this" } }),
    Masque = button("LibDBIcon10_Masque"),
    Blank = button("LibDBIcon10_Blank", { dataObject = { label = "  " } }),
}
local order = { "Leatrix_Maps", "Fancy", "Plain", "Leatrix_Plus", "Details", "Masque", "Blank" }
lib.GetButtonList = function() return order end
lib.GetMinimapButton = function(_, key) return libButtons[key] end

local children = {
    button("BugSackMinimapButton"),                   -- a hand-made button whose addon is found by its name
    button("ForeverDungeonJournalMinimapButton"),     -- nothing known: pulled apart
    button("ATTButtonMinimapIcon"),                   -- an acronym
    button("AllTheThingsMinimapButton"),
    button("some_Minimap_thing"),
    button("RareScannerMinimapButton"),
}

local function titlesOf(config)
    config.children, config.libs, config.addons = children, { ["LibDBIcon-1.0"] = lib }, ADDONS
    local world = W.boot(config, addon)
    local list = world.env.Brassware.others()
    local out = {}
    for _, e in ipairs(list) do out[#out + 1] = e.title end
    return table.concat(out, "|"), list
end

local joined = titlesOf({})
local expected = table.concat({
    "All The Things", "ATT Button", "BugSack", "Details! Damage Meter", "Fancy Label", "Forever Dungeon Journal",
    "Leatrix Maps", "Leatrix Plus", "Masque", "Plain", "Rare Scanner", "some",
    "Blank",
}, "|")
-- by title, not by case
local expectedSorted = {}
for title in expected:gmatch("[^|]+") do expectedSorted[#expectedSorted + 1] = title end
table.sort(expectedSorted, function(a, b) return a:lower() < b:lower() end)
check(joined == table.concat(expectedSorted, "|"), "every name is readable, in order: " .. joined)

local _, list = titlesOf({})
local byName = {}
for _, e in ipairs(list) do byName[e.name] = e.title end
check(byName.LibDBIcon10_Leatrix_Maps == "Leatrix Maps", "a toc title is cleaned of colour codes and inline icons")
check(byName.LibDBIcon10_Masque == "Masque", "including the named colour codes the newer clients use")
check(byName.LibDBIcon10_Details == "Details! Damage Meter", "the toc title wins over the data object's label")
check(byName.BugSackMinimapButton == "BugSack", "a hand-made button finds its addon by its name, without its ending")
check(byName.LibDBIcon10_Fancy == "Fancy Label", "no toc title: the data object's label")
check(byName.LibDBIcon10_Plain == "Plain", "a title that is only colour codes, and no label: the name in words")
check(byName.LibDBIcon10_Blank == "Blank", "a blank title and a blank label are no name at all")
check(byName.LibDBIcon10_Leatrix_Plus == "Leatrix Plus", "underscores are spaces")
check(byName.ForeverDungeonJournalMinimapButton == "Forever Dungeon Journal", "CamelCase is split into words")
check(byName.ATTButtonMinimapIcon == "ATT Button", "and an acronym stays whole")
check(byName.some_Minimap_thing == "some", "a name with Minimap between separators is titled by what is before it")

-- the same through the newer call
local newer = titlesOf({ newApi = true })
check(newer == joined, "C_AddOns.GetAddOnMetadata is used when the global is gone")
-- and with neither
local none, noneList = titlesOf({ nometa = true })
local by = {}
for _, e in ipairs(noneList) do by[e.name] = e.title end
check(by.LibDBIcon10_Leatrix_Maps == "Leatrix Maps" and by.BugSackMinimapButton == "Bug Sack"
        and by.LibDBIcon10_Details == "Not this",
    "with no metadata call at all the label and the words still give names: " .. none)

-- A client that raises an error for an addon it does not know must not stop the flyout: the name is just not found.
local raising = W.boot({ children = children, libs = { ["LibDBIcon-1.0"] = lib }, addons = ADDONS, raises = true }, addon)
local okList, raised = pcall(raising.env.Brassware.others)
check(okList and #raised == 13, "an addon the client raises on is no name, not an error: the list still comes")
local fallback = {}
if okList then for _, e in ipairs(raised) do fallback[e.name] = e.title end end
check(fallback.LibDBIcon10_Fancy == "Fancy Label" and fallback.ForeverDungeonJournalMinimapButton == "Forever Dungeon Journal"
        and fallback.LibDBIcon10_Leatrix_Maps == "Leatrix Maps",
    "and each falls back to its label or its words (a title the client does give is still used)")
local calls = raising.metadataCalls
raising.env.Brassware.others()
raising.env.Brassware.others()
check(raising.metadataCalls == calls, "a title does not change in a session: it is asked for once, found or not")

-- A toc title that carries the addon's version ("Questie v12.16.0") is the addon's name without it.
local function titleFor(text)
    local one = button("LibDBIcon10_K")
    local world = W.boot({
        libs = { ["LibDBIcon-1.0"] = { GetButtonList = function() return { "K" } end, GetMinimapButton = function() return one end } },
        addons = { K = text },
    }, addon)
    return world.env.Brassware.others()[1].title
end
check(titleFor("Questie v12.16.0") == "Questie", "a trailing version with a v is taken off")
check(titleFor("|cff33ff99Questie|r |cffaaaaaav12.16.0|r") == "Questie", "also when it is coloured")
check(titleFor("Foo (v1.2.3)") == "Foo" and titleFor("Foo [2.0]") == "Foo", "in brackets too")
check(titleFor("Bar 1.2.3") == "Bar", "a bare dotted version too")
check(titleFor("Route 66") == "Route 66" and titleFor("Details 2") == "Details 2", "a number that is part of the name stays")
check(titleFor("Vision v2") == "Vision" and titleFor("Vivid") == "Vivid", "a name that starts with a v is not mistaken for a version")
check(titleFor("v1.2.3") == "v1.2.3", "a title that is only a version is kept, not emptied")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
