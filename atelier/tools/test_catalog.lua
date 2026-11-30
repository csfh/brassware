-- Offline test for Atelier's catalog module: Catalog.lua, Types.lua and Api.lua loaded into a bare ns, with Store
-- stubbed down to what the catalog and Declare call.
--   lua5.1 test_catalog.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local dir = here .. "/../Atelier/"
local passed, failed = 0, 0

local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end

local ns = {}
local function load(file) assert(loadfile(dir .. file))("Atelier", ns) end
load("Catalog.lua") -- alone first: it needs nothing else loaded
check(ns.Catalog and ns.Catalog.each and ns.Catalog.find, "Catalog.lua defines the module on its own")
load("Types.lua")

-- What Store sees when Declare tells it a path arrived: the catalog's answer for that path at that moment.
local seen = {}
ns.Store = {
    declared = function(path) seen[path] = ns.Catalog.info()[path] end,
    usable = function() return true end, target = function(o) return o end, kind = function() return "FontString" end,
    attach = function() end,
}
load("Api.lua")

--------------------------------------------------------------------------------
-- The shipped data
--------------------------------------------------------------------------------

local count, first = 0, nil
for group, item in ns.Catalog.each() do
    check(group.items and item.paths, "each gives a group and an item")
    count = count + 1
    first = first or item
end
check(count > 0 and first, "each walks the shipped items")

local path = first.paths[1]
local group, item = ns.Catalog.find(path)
check(item == first and group.items[1] == first, "find gives the group and the item of a path")
check(ns.Catalog.find("no.such.path") == nil, "find gives nothing for an unknown path")
check(ns.Catalog.info()[path].label == first.label and ns.Catalog.info()[path].kind == first.kind,
    "info carries the item's label and kind")

--------------------------------------------------------------------------------
-- Adding invalidates by itself
--------------------------------------------------------------------------------

check(ns.Catalog.find("@T/added") == nil and ns.Catalog.info()["@T/added"] == nil,
    "a path is unknown before it is added")
ns.Catalog.add({ area = "Test", unit = "player",
    items = { { kind = "Texture", label = "Added", paths = { "@T/added" } } } })
check(ns.Catalog.find("@T/added") ~= nil, "add: find sees the new path with no call to invalidate")
check(ns.Catalog.info()["@T/added"].unit == "player", "add: info sees it, with its group's unit")

local joined = ns.Catalog.join("Picked", { kind = "Texture", label = "J1", paths = { "@T/j1" }, picked = true })
check(joined.area == "Picked" and ns.Catalog.find("@T/j1") == joined, "join makes the group of an area")
check(ns.Catalog.info()["@T/j1"].type == nil, "join: a picked item is in no type")
local again = ns.Catalog.join("Picked", { kind = "Texture", label = "J2", paths = { "@T/j2" }, picked = true })
check(again == joined and #joined.items == 2, "join adds to the group that is there")
check(ns.Catalog.find("@T/j2") == joined, "join: find sees the second item with no call to invalidate")

--------------------------------------------------------------------------------
-- A picked declaration is in no type from the first moment anything reads it
--------------------------------------------------------------------------------

local plain = ns.Registry.declare("T", "plain", { area = "Test", label = "Plain", kind = "FontString" })
check(seen[plain] and seen[plain].type == "text", "declare: an ordinary FontString is the kind's root type")

local picked = ns.Registry.declare("T", "picked",
    { area = "Test (this session)", label = "Picked", kind = "FontString" }, true)
check(seen[picked] ~= nil, "declare tells Store")
check(seen[picked].type == nil, "declare: a picked item has no type when Store first reconciles it")

-- the public call has no way to ask for it
local viaApi = Atelier.Declare("T", "viaApi", { area = "Test", label = "Via api", kind = "FontString", picked = true })
check(seen[viaApi].type == "text", "Atelier.Declare ignores a picked field in the spec")

-- a mistake raises at the addon that made it: the message carries this file's name and line, not Api.lua's
local function raised(call)
    local ok, err = pcall(call)
    return not ok and tostring(err)
end
local here_name = "test_catalog%.lua:%d+: Atelier: "
local bad = {
    kind = function() Atelier.Declare("T", "bad", { area = "Test", label = "Bad", kind = "Nope" }) end,
    spec = function() Atelier.Declare("T", "bad", "not a table") end,
    area = function() Atelier.Declare("T", "bad", { label = "Bad", kind = "Texture" }) end,
    type = function()
        Atelier.Declare("T", "bad", { area = "Test", label = "Bad", kind = "Texture", type = "nope" })
    end,
    slash = function() Atelier.Declare("a/b", "bad", { area = "Test", label = "Bad", kind = "Texture" }) end,
    clash = function() Atelier.Declare("T", "plain", { area = "Test", label = "Plain", kind = "Texture" }) end,
}
for name, call in pairs(bad) do
    local err = raised(call)
    check(err and err:find(here_name), "Declare's " .. name .. " error points at the caller: " .. tostring(err))
end

--------------------------------------------------------------------------------
-- A bar's centre, left and right texts are one rule
--------------------------------------------------------------------------------

local barText = ns.Catalog.barText
check(type(barText) == "function", "a bar's three texts are built by one function")
if type(barText) == "function" then
    local centre = barText("Health", "centre", "HealthBarText")
    check(centre.kind == "FontString" and centre.type == "barText"
        and centre.label == "Health Text (centre)" and centre.paths[1] == "HealthBarText" and #centre.paths == 1,
        "one bar text is a font string named for its side")
    local left = barText("Mana", "left", { "L1", "L2" })
    check(left.label == "Mana Text (left)" and left.paths[1] == "L1" and left.paths[2] == "L2",
        "a list of paths stays the list")
    check(barText("Health", "right", "RightText").label == "Health Text (right)", "the right side keeps its name")
end

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
