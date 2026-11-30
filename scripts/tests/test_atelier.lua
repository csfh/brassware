-- Offline test for Tally's Atelier hookup (Atelier.lua): Atelier's own Catalog.lua, Types.lua and Api.lua loaded for
-- real (only its Store is stubbed), then Tally loaded in toc order on top. Declare raises on an unknown type or a type
-- of another kind, so a mistake in Tally's parts fails here as it would when the addon loads in the game.
--   lua5.1 brassware/scripts/tests/test_atelier.lua        (from anywhere; the repositories sit side by side)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local wow = here .. "/../../.."
local addon = wow .. "/tally/src/"
local atelierDir = wow .. "/atelier/src/"
local passed, failed = 0, 0

local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
local function is(got, want, what)
    check(got == want, ("%s: got %s, wanted %s"):format(what, tostring(got), tostring(want)))
end

local W = dofile(wow .. "/tally/tools/world.lua")

-- Atelier, for real
local ns = {}
local atelierEnv = setmetatable({}, { __index = _G }) -- Api.lua sets the global Atelier: here, this table's
local function loadAtelier(file)
    local chunk = assert(loadfile(atelierDir .. file))
    setfenv(chunk, atelierEnv)
    chunk("Atelier", ns)
end
local KIND = {
    texture = "Texture", fontstring = "FontString", StatusBar = "StatusBar", Frame = "Frame", Button = "Frame",
}
local attached = {}
loadAtelier("Catalog.lua")
loadAtelier("Types.lua")
ns.Store = {
    declared = function() end, usable = function() return true end, target = function(object) return object end,
    kind = function(object) return KIND[object.kind] end,
    attach = function(path, object) attached[#attached + 1] = { path = path, object = object } end,
}
loadAtelier("Api.lua")
local api = atelierEnv.Atelier

local EXPECTED = {
    ["fill.xp"] = { "StatusBar", "xpBar" }, ["fill.reputation"] = { "StatusBar", "reputationBar" },
    ["fill.honor"] = { "StatusBar", "honorBar" }, ["fill.gold"] = { "StatusBar", "goldBar" },
    face = { "Texture", "background" }, border = { "Frame", "boxEdge" }, gloss = { "Texture", "texture" },
    spark = { "Texture", "glow" }, label = { "FontString", "label" }, percent = { "FontString", "barText" },
    extra = { "FontString", "barText" }, numbers = { "FontString", "barText" },
}

--------------------------------------------------------------------------------
-- What Tally declares
--------------------------------------------------------------------------------

local w = W.boot({ atelier = api }, addon) -- loading raises if Atelier refuses a part
local declared = 0
for key, want in pairs(EXPECTED) do
    local item = ns.Registry.item("@Tally/" .. key)
    check(item ~= nil, key .. " is declared")
    if item then
        declared = declared + 1
        is(item.kind, want[1], key .. " kind")
        is(ns.typeOf(item), want[2], key .. " type")
        is(item.addon, "Tally", key .. " belongs to Tally")
    end
end
is(declared, 12, "all twelve parts are declared")
check(ns.Types.within("xpBar", "bar") and ns.Types.within("xpBar", "trackingBar"),
    "a state's bar is a tracking bar, which is a bar")
check(not ns.Types.within("xpBar", "healthBar"), "and not a unit frame's health bar")
local area
for group in ns.Catalog.each() do if group.area == "Tally -> Status Bar" then area = true end end
check(area, "they sit in one area of Atelier's list")

--------------------------------------------------------------------------------
-- The real bar is bound
--------------------------------------------------------------------------------

w.boot()
local bar = w.tally.bar
local bound = {}
for _, entry in ipairs(attached) do bound[entry.path] = entry.object end
local ours = {
    ["@Tally/fill.xp"] = bar.fills.xp, ["@Tally/fill.reputation"] = bar.fills.reputation,
    ["@Tally/fill.honor"] = bar.fills.honor, ["@Tally/fill.gold"] = bar.fills.gold, ["@Tally/face"] = bar.face,
    ["@Tally/border"] = bar.overlay, ["@Tally/gloss"] = bar.gloss, ["@Tally/spark"] = bar.spark,
    ["@Tally/label"] = bar.label, ["@Tally/percent"] = bar.percent, ["@Tally/extra"] = bar.extra,
    ["@Tally/numbers"] = bar.numbers,
}
for path, object in pairs(ours) do is(bound[path], object, path .. " is bound to the real bar's part") end
check(bound["@Tally/rested"] == nil, "the rested ghost is Tally's alone, not offered")

--------------------------------------------------------------------------------
-- The studio's samples
--------------------------------------------------------------------------------

local labels = {}
for i, template in ipairs(ns.Templates.list) do labels[i] = template.label end
is(table.concat(labels, ","), "Tally: Experience,Tally: Reputation,Tally: Honor,Tally: Gold per hour",
    "one sample per state")

local WANT = {
    ["sample.xp"] = { label = "XP \194\183 LV 12", fill = "xp", value = 0.24 },
    ["sample.reputation"] = { label = "REP \194\183 Stormwind \194\183 Friendly", fill = "reputation" },
    ["sample.honor"] = { label = "HONOR \194\183 LV 3", fill = "honor", value = 0.4 },
    ["sample.gold"] = { label = "GOLD/HR", fill = "gold", value = 0.3 },
}
for _, template in ipairs(ns.Templates.list) do
    local key = template.path:match("@Tally/(.+)")
    local want = WANT[key]
    local parent = W.newObject("parent")
    local ok, frame, captured = ns.Registry.capture(template.build, parent)
    check(ok, key .. " builds without error: " .. tostring(frame))
    if ok then
        is(#captured, 12, key .. ": every part is bound while it builds (so the studio can pick it)")
        local byPath = {}
        for _, entry in ipairs(captured) do byPath[entry.path] = entry.object end
        is(byPath["@Tally/label"].text, want.label, key .. " shows its state")
        local shown
        for state in pairs(EXPECTED) do
            local fill = state:match("^fill%.(.+)")
            if fill and byPath["@Tally/" .. state].shown then shown = fill end
        end
        is(shown, want.fill, key .. ": only its own fill is visible")
        if want.value then is(byPath["@Tally/fill." .. want.fill].value, want.value, key .. " fill value") end
        check(W.last(frame, "EnableMouse") and W.last(frame, "EnableMouse")[1] == false, key .. " cannot be clicked")
        check(frame.scripts.OnClick == nil and frame.scripts.OnUpdate == nil and frame.scripts.OnEvent == nil,
            key .. " listens to nothing")
        local size = W.last(frame, "SetSize")
        check(size and size[1] == 571 and size[2] == 17, key .. " has the stock bar's size")
        check(frame ~= bar.frame and frame.parent == parent, key .. " is a bar of its own, under the studio's parent")
        is(W.count(frame, "SetFrameStrata"), 0,
            key .. " forces no strata (the Settings panel is HIGH, so it takes its parent's)")
    end
end
check(#attached > 12, "the samples' parts are bound to the same items as the real bar's (they share an override)")

--------------------------------------------------------------------------------
-- Without Atelier, and with an older one
--------------------------------------------------------------------------------

local alone = W.boot({}, addon)
alone.boot()
check(alone.tally.bar ~= nil, "without Atelier the bar is unaffected")
check(pcall(alone.tally.offer, alone.tally.bar), "and offering its parts does nothing, quietly")

local fakeDeclared, fakeBound, fakeTemplates = {}, 0, 0
local old = {
    TYPES = { { key = "bar" }, { key = "background" }, { key = "boxEdge" }, { key = "texture" }, { key = "glow" },
        { key = "label" }, { key = "barText" } },
    Declare = function(_, key, spec) fakeDeclared[key] = spec end,
    Bind = function() fakeBound = fakeBound + 1 end,
    Template = function() fakeTemplates = fakeTemplates + 1 end,
}
local older = W.boot({ atelier = old }, addon)
older.boot()
is(fakeDeclared["fill.xp"].type, "bar", "an Atelier without the state types gets All Bars, not an error at load")
is(fakeDeclared["fill.gold"].type, "bar", "for each state")
is(fakeDeclared.border.type, "boxEdge", "and the types it has are used as they are")
is(fakeBound, 12, "the real bar is still bound")
is(fakeTemplates, 4, "and the samples still offered")

local noTemplates = { TYPES = old.TYPES, Declare = old.Declare, Bind = old.Bind }
local fewer = W.boot({ atelier = noTemplates }, addon)
fewer.boot()
check(fewer.tally.bar ~= nil, "an Atelier without Template is fine too")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
