-- Offline test for Halo: a stub game world, then the addon's files loaded into it in toc order.
--   lua5.1 test_halo.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local passed, failed = 0, 0

local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
local function near(a, b) return math.abs(a - b) < 1e-6 end

--------------------------------------------------------------------------------
-- Stub world
--------------------------------------------------------------------------------

-- Any method name works and is recorded; a few keep state the way the game's widgets do.
local CHILDREN = { Text = true, Slider = true, Low = true, High = true }
local function newObject()
    local o = { calls = {}, shown = true, scripts = {}, hooks = {}, events = {}, unregistered = {} }
    return setmetatable(o, { __index = function(t, name)
        if CHILDREN[name] then local c = newObject(); rawset(t, name, c); return c end
        return function(_, ...)
            local list = rawget(t, "calls")[name] or {}
            rawget(t, "calls")[name] = list
            list[#list + 1] = { ... }
            local a, b = ...
            if name == "Show" then t.shown = true
            elseif name == "Hide" then t.shown = false
            elseif name == "SetShown" then t.shown = a and true or false
            elseif name == "IsShown" then return t.shown
            elseif name == "SetScript" then t.scripts[a] = b
            elseif name == "HookScript" then t.hooks[a] = t.hooks[a] or {}; t.hooks[a][#t.hooks[a] + 1] = b
            elseif name == "RegisterUnitEvent" or name == "RegisterEvent" then t.events[a] = true; t.unregistered[a] = nil
            elseif name == "UnregisterEvent" then t.events[a] = nil; t.unregistered[a] = true
            elseif name == "UnregisterAllEvents" then t.events = {}
            elseif name == "SetText" then t.text = a
            elseif name == "GetText" then return t.text or ""
            elseif name == "SetChecked" then t.checked = a
            elseif name == "GetChecked" then return t.checked
            elseif name == "CreateTexture" or name == "CreateFontString" or name == "CreateMaskTexture" then return newObject()
            elseif name == "GetID" then return 1 end
        end
    end })
end
local function last(o, name) local l = o.calls[name]; return l and l[#l] end
local function count(o, name) return o.calls[name] and #o.calls[name] or 0 end

-- A secret value: it may be passed around, never compared or calculated with.
local SECRET = newproxy(true)
do
    local mt = getmetatable(SECRET)
    local function boom() error("attempt to use a secret value", 2) end
    mt.__lt, mt.__le, mt.__add, mt.__sub, mt.__mul, mt.__div, mt.__concat, mt.__eq = boom, boom, boom, boom, boom, boom, boom, boom
end
function issecretvalue(v) return rawequal(v, SECRET) end

local world
local function reset()
    world = {
        mouseover = nil,        -- { dead=, reaction= }
        target = false,
        cursor = { 800, 600 },
        scale = 1,
        mouselook = false,
        time = 100,
        casting = nil,          -- { duration = object, castID = }
        channeling = nil,       -- { duration = object }
        combat = false,
        gcd = nil,              -- a duration object
        inRange = true,
        health = 0.9,           -- what UnitHealthPercent hands back for the curve in use
        dead = false,
        tooltipOwner = nil,
        minimapStrata = "LOW",  -- the layer the minimap is drawn on
        spells = { Shoot = { spellID = 75, name = "Shoot" }, [75] = { spellID = 75, name = "Shoot" } },
    }
end
reset()

local frames = {}
UIParent = newObject()
rawset(UIParent, "GetEffectiveScale", function() return world.scale end)
WorldFrame = newObject()
GameTooltip = newObject()
Minimap = newObject() -- (Minimap.lua: the button sits on its rim)
rawset(Minimap, "GetWidth", function() return 140 end)
rawset(Minimap, "GetCenter", function() return 100, 100 end)
rawset(Minimap, "GetEffectiveScale", function() return 1 end)
rawset(Minimap, "GetFrameStrata", function() return world.minimapStrata end)
function CreateFrame(kind, name, _, template)
    local f = newObject()
    f.kind, f.template, f.name = kind, template, name
    frames[#frames + 1] = f
    return f
end
function GetMouseFoci() return { world.tooltipOwner } end
function UnitExists(unit)
    if unit == "mouseover" then return world.mouseover ~= nil end
    if unit == "target" then return world.target end
    return false
end
function UnitIsDead() return world.mouseover.dead end
function UnitReaction() return world.mouseover.reaction end
function UnitAffectingCombat() return world.combat end
function UnitIsDeadOrGhost() return world.dead end
function IsMouselooking() return world.mouselook end
function GetCursorPosition() return world.cursor[1], world.cursor[2] end
function GetTime() return world.time end
function UnitCastingDuration() return world.casting and world.casting.duration end
function UnitChannelDuration() return world.channeling and world.channeling.duration end
function UnitCastingInfo()
    local c = world.casting
    if c then return "Fireball", "", "", 0, 0, false, c.castID, false, 1 end
end
C_CurveUtil = { CreateCurve = function()
    local c = { points = {} }
    function c:SetType(t) self.type = t end
    function c:AddPoint(x, y) self.points[#self.points + 1] = { x, y } end
    return c
end }
Enum = { LuaCurveType = { Linear = "Linear" } }
function UnitHealthPercent(unit, predicted, theCurve) world.healthCurve = theCurve; return world.health end
C_Spell = {
    GetSpellCooldownDuration = function() return world.gcd end,
    GetSpellInfo = function(id) return world.spells[id] end,
    IsSpellInRange = function() return world.inRange end,
}
CANCEL = "Cancel"
StaticPopupDialogs = {}
StaticPopup_Show = function(name) world.popup = name end
SlashCmdList = {}
local registered
Settings = {
    RegisterCanvasLayoutCategory = function(panel, name) registered = { panel = panel, name = name }; return newObject() end,
    RegisterAddOnCategory = function() end,
    OpenToCategory = function(id) world.opened = id end,
}
HaloDB = nil

local ns = {}
for _, file in ipairs({ "Settings", "Page", "Core", "Options", "Minimap" }) do
    assert(loadfile(here .. "/../Halo/" .. file .. ".lua"))("Halo", ns)
end
local cfg = ns.cfg

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

check(cfg.get("size") == 1 and cfg.get("opacity") == 0.9 and cfg.get("thickness") == "medium", "defaults read as defaults")
check(cfg.get("enabled") == true and cfg.get("health") == 35 and cfg.get("idle") == 5 and cfg.get("rangeSpell") == "", "more defaults")

local heard = {}
cfg.listen(function(key) heard[#heard + 1] = key or "reset" end)

cfg.set("size", 1.5)
check(cfg.get("size") == 1.5 and HaloDB.size == 1.5, "a set value is read back and saved")
cfg.set("size", 99)
check(cfg.get("size") == 2, "a number above the limit is held at the limit")
cfg.set("size", 1)
check(HaloDB.size == nil, "a default is stored as nothing")
cfg.set("size", 0.7000000001)
check(HaloDB.size == 0.7, "a value is snapped to the slider's steps, without float dust")
cfg.set("opacity", 0.9)
check(HaloDB.opacity == nil, "...and the default stays nothing after snapping")
cfg.set("thickness", "bogus")
check(cfg.get("thickness") == "medium" and HaloDB.thickness == nil, "a choice that is not offered is the default")
cfg.set("health", 50)
check(cfg.get("health") == 50, "a choice that is offered is kept")
cfg.set("hover", false)
check(HaloDB.hover == false and cfg.get("hover") == false, "a switch turned off is saved as off, not as nothing")
cfg.set("hover", true)
check(HaloDB.hover == nil, "...and back on is nothing again")
cfg.set("hover", "yes")
check(cfg.get("hover") == true, "a switch only takes true or false")
cfg.set("rangeSpell", "  Shoot  ")
check(cfg.get("rangeSpell") == "Shoot", "text is trimmed")
cfg.set("nonsense", 1)
check(HaloDB.nonsense == nil, "an unknown key is ignored")
HaloDB.size = "huge"; HaloDB.idle = 7; HaloDB.snap = 3
check(cfg.get("size") == 1 and cfg.get("idle") == 5 and cfg.get("snap") == true, "a hand-edited file reads as defaults")
HaloDB.size = 0 / 0
check(cfg.get("size") == 1, "NaN reads as the default")
cfg.reset()
check(next(HaloDB) == nil and cfg.get("health") == 35, "reset empties the saved settings")
check(heard[1] == "size" and heard[#heard] == "reset", "listeners hear every set and a reset")

for _, key in ipairs(cfg.order) do check(cfg.spec[key] ~= nil, "order lists a known key: " .. key) end

--------------------------------------------------------------------------------
-- Start: the game logs in
--------------------------------------------------------------------------------

for _, f in ipairs(frames) do
    if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end
end
local T = Halo._test
local F = T.frames()
check(F.root ~= nil and F.driver ~= nil, "the ring is built at login")
check(registered and registered.name == "Halo", "the settings page is registered at login")
check(F.driver.scripts.OnUpdate ~= nil and F.root.scripts.OnUpdate == nil, "OnUpdate lives on the driver, not the hideable root")

-- The ring is drawn just under the layer the minimap is on, so it never covers the minimap or its rim buttons.
check(last(F.root, "SetFrameStrata")[1] == "BACKGROUND", "a minimap on LOW: the ring goes on BACKGROUND, under it")
world.minimapStrata = "MEDIUM"
T.event("PLAYER_ENTERING_WORLD")
check(last(F.root, "SetFrameStrata")[1] == "LOW", "the minimap moved to MEDIUM: the ring follows to LOW, when the world loads")
world.minimapStrata = "BACKGROUND"
T.event("PLAYER_ENTERING_WORLD")
check(last(F.root, "SetFrameStrata")[1] == "BACKGROUND", "a minimap on the lowest layer: the ring is on it too (there is none below)")
world.minimapStrata = "DIALOG"
T.event("PLAYER_ENTERING_WORLD")
check(last(F.root, "SetFrameStrata")[1] == "HIGH", "any layer: the one under it")
world.minimapStrata = "WHATEVER"
T.event("PLAYER_ENTERING_WORLD")
check(last(F.root, "SetFrameStrata")[1] == "TOOLTIP", "a layer the ring does not know: it stays on top, as it was, not lost")
world.minimapStrata = "LOW"
T.event("PLAYER_ENTERING_WORLD")
check(last(F.root, "SetFrameStrata")[1] == "BACKGROUND", "and comes down again when the minimap reports one it knows")
-- every frame of the ring, not just its root: a child made before the move does not take it for granted
rawset(F.root, "GetChildren", function() return F.inner, F.cast end)
rawset(F.inner, "GetChildren", function() return F.gcd end)
world.minimapStrata = "MEDIUM"
T.event("PLAYER_ENTERING_WORLD")
check(last(F.inner, "SetFrameStrata")[1] == "LOW" and last(F.cast, "SetFrameStrata")[1] == "LOW"
        and last(F.gcd, "SetFrameStrata")[1] == "LOW",
    "the ring's frames and theirs all move to the layer")
local moves = count(F.root, "SetFrameStrata")
T.event("PLAYER_ENTERING_WORLD")
check(count(F.root, "SetFrameStrata") == moves, "and nothing is set again while the layer is the same")
world.minimapStrata = "LOW"
T.event("PLAYER_ENTERING_WORLD")
check(last(F.root, "EnableMouse")[1] == false and last(F.inner, "EnableMouse")[1] == false, "the ring never takes the mouse")
check(GameTooltip.hooks.OnShow and GameTooltip.hooks.OnHide, "the world tooltip is watched")

local function frame(dt) T.update(dt or 0.016) end
local function settle() for _ = 1, 40 do frame(0.1) end end
local function events() local n = {} for e in pairs(F.driver.events) do n[#n + 1] = e end table.sort(n) return n end
local function has(e) return F.driver.events[e] == true end

--------------------------------------------------------------------------------
-- What is under the pointer
--------------------------------------------------------------------------------

check(Halo.classify() == "none", "nothing under the pointer is 'none'")
world.mouseover = { reaction = 2 };  check(Halo.classify() == "hostile",  "reaction 2 is hostile")
world.mouseover = { reaction = 3 };  check(Halo.classify() == "hostile",  "reaction 3 is hostile")
world.mouseover = { reaction = 4 };  check(Halo.classify() == "neutral",  "reaction 4 is neutral")
world.mouseover = { reaction = 5 };  check(Halo.classify() == "friendly", "reaction 5 is friendly")
world.mouseover = { reaction = 8 };  check(Halo.classify() == "friendly", "reaction 8 is friendly")
world.mouseover = { reaction = 2, dead = true }; check(Halo.classify() == "dead", "a dead hostile is 'dead', not hostile")
world.mouseover = { reaction = nil }; check(Halo.classify() == "none", "a unit with no reaction is 'none'")
world.mouseover = { reaction = SECRET }
local ok, kind = pcall(Halo.classify)
check(ok and kind == "none", "a secret reaction is no signal and no error")

-- Things in the world: a tooltip with the mouse over the world.
world.mouseover = nil
world.tooltipOwner = WorldFrame
GameTooltip.hooks.OnShow[1]()
check(Halo.classify() == "object", "a world tooltip with no unit is an object")
world.mouseover = { reaction = 2 }
check(Halo.classify() == "hostile", "a unit wins over the tooltip")
world.mouseover = nil
GameTooltip.hooks.OnHide[1]()
check(Halo.classify() == "none", "the tooltip hiding clears the object")
world.tooltipOwner = newObject()
GameTooltip.hooks.OnShow[1]()
check(Halo.classify() == "none", "a tooltip over a button is not an object")

-- Leaving a unit: the unit is gone at once, its tooltip fades after. The ring must not flash cyan in between.
world.tooltipOwner = WorldFrame
world.mouseover = { reaction = 2 }
GameTooltip.hooks.OnShow[1]()                 -- the game shows the unit's tooltip
world.mouseover = nil                         -- pointer leaves; the tooltip is still up (no OnHide yet)
check(Halo.classify() == "none", "leaving a unit: its fading tooltip is not an object")
-- An object's tooltip is up, then a unit comes under the pointer and goes again, the tooltip never hiding.
GameTooltip.hooks.OnHide[1]()
GameTooltip.hooks.OnShow[1]()
check(Halo.classify() == "object", "(an object under the pointer is cyan)")
world.mouseover = { reaction = 5 }
check(has("UPDATE_MOUSEOVER_UNIT"), "objects on: the mouseover event is listened to")
T.event("UPDATE_MOUSEOVER_UNIT")
world.mouseover = nil
check(Halo.classify() == "none", "a unit that came and went does not leave the object behind")
GameTooltip.hooks.OnHide[1]()

cfg.set("objects", false)
check(not has("UPDATE_MOUSEOVER_UNIT"), "objects off: the mouseover event is not listened to")
world.tooltipOwner = WorldFrame; GameTooltip.hooks.OnShow[1]()
check(Halo.classify() == "none", "objects off: a world tooltip is nothing")
cfg.set("objects", true)
GameTooltip.hooks.OnHide[1]()
cfg.set("hover", false)
world.mouseover = { reaction = 2 }
check(Halo.classify() == "none", "hover off: a hostile is nothing")
world.tooltipOwner = WorldFrame; GameTooltip.hooks.OnShow[1]()
check(Halo.classify() == "none", "hover off: a unit's own world tooltip does not make it an object")
GameTooltip.hooks.OnHide[1]()
cfg.set("hover", true)
world.mouseover = { reaction = SECRET }
world.tooltipOwner = WorldFrame; GameTooltip.hooks.OnShow[1]()
check(Halo.classify() == "none", "a unit with a secret reaction is not an object either")
GameTooltip.hooks.OnHide[1]()
world.mouseover = nil

--------------------------------------------------------------------------------
-- Following the pointer
--------------------------------------------------------------------------------

world.cursor, world.scale = { 800, 600 }, 0.5
frame()
local p = last(F.root, "SetPoint")
check(p and p[1] == "CENTER" and p[2] == UIParent and p[3] == "BOTTOMLEFT" and near(p[4], 1600) and near(p[5], 1200),
    "ring is anchored at cursor pixels divided by the UI scale")
check(count(F.root, "ClearAllPoints") == 0, "following never calls ClearAllPoints")

world.cursor, world.scale = { 100, 50 }, 1
frame()
p = last(F.root, "SetPoint")
check(near(p[4], 100) and near(p[5], 50), "ring follows a moved cursor at scale 1")

local before = count(F.root, "SetPoint")
world.mouselook = true
frame()
check(F.root.shown == false, "mouselook hides the ring")
frame()
check(count(F.root, "SetPoint") == before, "no SetPoint while mouselooking")
world.mouselook = false
frame()
check(F.root.shown == true, "ring comes back when mouselook ends")
check(count(F.root, "SetPoint") == before + 1, "ring re-anchors on the first frame back")

--------------------------------------------------------------------------------
-- Colour, snap, combat pulse, size and opacity
--------------------------------------------------------------------------------

local function ringColor() local c = last(F.ring, "SetVertexColor"); return c[1], c[2], c[3] end
settle()
local r, g, b = ringColor()
check(near(r, T.colors.none[1]) and near(g, T.colors.none[2]) and near(b, T.colors.none[3]), "idle ring settles on white")

world.mouseover = { reaction = 2 }
settle()
r, g, b = ringColor()
check(near(r, T.colors.hostile[1]) and near(g, T.colors.hostile[2]) and near(b, T.colors.hostile[3]),
    "hovering a hostile settles the ring on red")
check(near(last(F.dash, "SetVertexColor")[2], g), "the dashed ring wears the same colour")

world.mouseover = { reaction = 6 }
frame(0.01)
r, g = ringColor()
check(r < T.colors.hostile[1] and r > T.colors.friendly[1], "colour is part way after a short frame")
settle()
r, g, b = ringColor()
check(near(g, T.colors.friendly[2]), "...and settles on green for a friendly")

local function scaleNow() return last(F.inner, "SetScale")[1] end
world.mouseover = nil
settle()
check(near(scaleNow(), 1), "settled ring in peace has scale 1")
world.mouseover = { reaction = 2 }
frame(0.001)
check(scaleNow() > 1 + T.constants.SNAP * 0.9, "a change under the pointer snaps in from a larger ring")
frame(0.3)
check(near(scaleNow(), 1), "...and settles back within the snap time")

cfg.set("snap", false)
world.mouseover = nil
settle()
world.mouseover = { reaction = 5 }
frame(0.001)
check(near(scaleNow(), 1), "snap off: no pop when what is under the pointer changes")
cfg.set("snap", true)
world.mouseover = nil
settle()

local function swing(frames_)
    local lo, hi = math.huge, -math.huge
    for _ = 1, frames_ or 200 do frame(0.02); local sc = scaleNow(); lo, hi = math.min(lo, sc), math.max(hi, sc) end
    return hi - lo
end
check(has("PLAYER_REGEN_DISABLED"), "combat events are listened to")
T.event("PLAYER_REGEN_DISABLED")
check(swing() > 0.05, "in combat the ring pulses in size")
T.event("PLAYER_REGEN_ENABLED")
settle()
check(near(scaleNow(), 1), "out of combat the pulse eases away")

cfg.set("combat", false)
check(not has("PLAYER_REGEN_DISABLED") and not has("PLAYER_REGEN_ENABLED"), "combat off: its events are not listened to")
T.event("PLAYER_REGEN_DISABLED")
check(swing() < 0.001, "combat off: no pulse")
cfg.set("combat", true)
check(has("PLAYER_REGEN_DISABLED"), "combat back on: listening again")
T.event("PLAYER_REGEN_ENABLED")
settle()

cfg.set("size", 1.5)
frame()
check(near(scaleNow(), 1.5) and near(last(F.cast, "SetScale")[1], 1.5) and near(last(F.glowFrame, "SetScale")[1], 1.5),
    "size scales the ring, the cast ring and the glow")
cfg.set("size", 1)
cfg.set("opacity", 0.5)
frame()
check(near(last(F.inner, "SetAlpha")[1], 0.5), "opacity sets the ring's opacity")
cfg.set("opacity", 0.3)
T.event("PLAYER_REGEN_DISABLED")
local floor = math.huge
for _ = 1, 200 do frame(0.02); floor = math.min(floor, last(F.inner, "SetAlpha")[1]) end
check(floor > 0.05, "at the lowest opacity the combat pulse never reaches nothing (" .. floor .. ")")
T.event("PLAYER_REGEN_ENABLED")
settle()
cfg.set("opacity", 0.9)
cfg.set("thickness", "thick")
check(last(F.ring, "SetTexture")[1]:find("ring_thick") and last(F.dash, "SetTexture")[1]:find("dash_thick"),
    "thickness picks the ring and dash textures")
cfg.set("thickness", "medium")

--------------------------------------------------------------------------------
-- The rings sit tight against each other
--------------------------------------------------------------------------------

-- The radii (in texture pixels) where a drawn ring starts and ends, read from the .tga itself along its middle row.
local function drawnEdges(file)
    local fh = assert(io.open(here .. "/../Halo/Media/" .. file, "rb"))
    local data = fh:read("*a"); fh:close()
    local w = data:byte(13) + data:byte(14) * 256
    local h = data:byte(15) + data:byte(16) * 256
    local bottomUp = math.floor(data:byte(18) / 32) % 2 == 0
    local row = math.floor(h / 2)
    if bottomUp then row = h - 1 - row end
    local c, inner, outer = (w - 1) / 2, nil, nil
    for x = math.ceil(c), w - 1 do
        local a = data:byte(19 + (row * w + x) * 4 + 3)
        if a >= 128 then
            local d = x - c
            inner = inner or d
            outer = d
        end
    end
    return inner, outer, w
end

for thickness, edges in pairs(T.edges.ring) do
    local i, o = drawnEdges("ring_" .. thickness .. ".tga")
    check(math.abs(i - edges[1]) <= 1 and math.abs(o - edges[2]) <= 1,
        "ring_" .. thickness .. ".tga is drawn where Core thinks (" .. tostring(i) .. "-" .. tostring(o) .. " vs " .. edges[1] .. "-" .. edges[2] .. ")")
end
do
    local i, o = drawnEdges("gcd.tga")
    check(math.abs(i - T.edges.gcd[1]) <= 1 and math.abs(o - T.edges.gcd[2]) <= 1, "gcd.tga is drawn where Core thinks")
    i, o = drawnEdges("cast.tga")
    check(math.abs(i - T.edges.cast[1]) <= 1 and math.abs(o - T.edges.cast[2]) <= 1, "cast.tga is drawn where Core thinks")
end

-- In UI units: where each ring really is on screen, from the texture radii and the frame sizes.
for thickness, edges in pairs(T.edges.ring) do
    local g = T.geometry(thickness)
    local ringInner = T.constants.INNER / 2 * edges[1] / 64
    local ringOuter = T.constants.INNER / 2 * edges[2] / 64
    local gcdOuter = g.gcd / 2 * T.edges.gcd[2] / T.edges.gcdHalf
    local castInner = g.cast / 2 * T.edges.cast[1] / T.edges.castHalf
    check(near(ringInner - gcdOuter, T.constants.GAP), thickness .. ": the GCD arc is one gap inside the ring")
    check(near(castInner - ringOuter, T.constants.GAP), thickness .. ": the cast ring is one gap outside the ring")
end
check(near(T.geometry("thin").cast, T.geometry("thick").cast), "the cast ring is the same size for every thickness")

for _, thickness in ipairs({ "thin", "medium", "thick" }) do
    cfg.set("thickness", thickness)
    local g = T.geometry(thickness)
    check(near(last(F.gcd, "SetSize")[1], g.gcd) and near(last(F.cast, "SetSize")[1], g.cast), thickness .. ": the frames are sized from the geometry")
end
cfg.set("thickness", "medium")

-- The ring swells and snaps; the cast ring and the arc inside move with it, so the gaps never change.
T.event("PLAYER_REGEN_DISABLED")
local same = true
for _ = 1, 100 do
    frame(0.03)
    if not near(last(F.cast, "SetScale")[1], last(F.inner, "SetScale")[1]) then same = false end
end
check(same, "the cast ring scales with the ring while it pulses")
world.mouseover = { reaction = 2 }
frame(0.001)
check(near(last(F.cast, "SetScale")[1], last(F.inner, "SetScale")[1]), "...and while it snaps")
T.event("PLAYER_REGEN_ENABLED")
world.mouseover = nil
settle()

--------------------------------------------------------------------------------
-- Cast ring
--------------------------------------------------------------------------------

check(F.cast.shown == false, "cast ring starts hidden")
local fireball = { id = "duration-fireball" }

local function startCast(id, duration)
    world.casting = { duration = duration or { id = id }, castID = id }
    T.event("UNIT_SPELLCAST_START", id)
end
local function endCast() world.casting = nil end
local function flashing() return F.cast.shown == true end

world.casting = { duration = fireball, castID = "cast-0" }
T.event("UNIT_SPELLCAST_START", "cast-0")
check(F.cast.shown == true, "a cast shows the outer ring")
check(last(F.cooldown, "SetCooldownFromDurationObject")[1] == fireball,
    "the game's own duration object goes to the Cooldown, untouched")
check(last(F.cooldown, "SetReverse")[1] == true, "a cast fills the ring")
local pushed = { id = "pushed-back" }
world.casting.duration = pushed
T.event("UNIT_SPELLCAST_DELAYED")
check(last(F.cooldown, "SetCooldownFromDurationObject")[1] == pushed, "a pushed-back cast is re-read from the game")
world.casting = nil
T.event("UNIT_SPELLCAST_STOP")
check(F.cast.shown == false and count(F.cooldown, "Clear") > 0, "the ring hides and clears when the cast ends")

local drain = { id = "drain" }
world.channeling = { duration = drain }
T.event("UNIT_SPELLCAST_CHANNEL_START")
check(F.cast.shown == true and last(F.cooldown, "SetReverse")[1] == false, "a channel shows the ring and drains it")
check(last(F.cooldown, "SetCooldownFromDurationObject")[1] == drain, "the channel's own duration object")
world.channeling = nil
T.event("UNIT_SPELLCAST_CHANNEL_STOP")
check(F.cast.shown == false, "the ring hides when the channel ends")

-- Failure: flash only for the cast the ring showed, in either event order.
startCast("cast-A")
endCast()
T.event("UNIT_SPELLCAST_INTERRUPTED", "cast-A")
check(flashing(), "an interrupted cast keeps the ring up to flash")
local t = last(F.track, "SetVertexColor")
check(near(t[1], 1) and t[2] < 0.3, "the flash is red")
T.event("UNIT_SPELLCAST_STOP", "cast-A")      -- the game follows INTERRUPTED with STOP at once
check(flashing(), "the STOP that follows an interrupt does not cut the flash short")
frame(T.constants.FLASH_TIME + 0.05)
check(F.cast.shown == false, "the flash fades and the ring hides")

startCast("cast-B")
endCast()
T.event("UNIT_SPELLCAST_STOP", "cast-B")      -- STOP first this time
check(F.cast.shown == false, "STOP alone hides the ring")
T.event("UNIT_SPELLCAST_INTERRUPTED", "cast-B")
check(flashing(), "INTERRUPTED after STOP still flashes")
T.event("UNIT_SPELLCAST_FAILED", "cast-B")
frame(T.constants.FLASH_TIME + 0.05)
check(F.cast.shown == false, "a second failure event for the same cast does not flash it again")
T.event("UNIT_SPELLCAST_FAILED", "cast-B")
check(F.cast.shown == false, "...not even later")

T.event("UNIT_SPELLCAST_FAILED", "never-cast")
check(F.cast.shown == false, "FAILED with nothing shown does not flash")
T.event("UNIT_SPELLCAST_FAILED", nil)
check(F.cast.shown == false, "FAILED with no castGUID does not flash")

startCast("cast-C")
T.event("UNIT_SPELLCAST_FAILED", "cast-other")
check(F.cast.shown == true and last(F.track, "SetVertexColor")[4] < 0.3, "a failed second spell leaves the running cast alone")
endCast()
T.event("UNIT_SPELLCAST_STOP", "cast-C")
check(F.cast.shown == false, "a cast that just ends hides the ring without a flash")

-- Secrets: no error, no flash.
startCast(SECRET)
endCast()
ok = pcall(T.event, "UNIT_SPELLCAST_INTERRUPTED", SECRET)
check(ok and F.cast.shown == false, "a secret castGUID is no flash and no error")
startCast("cast-D")
endCast()
ok = pcall(T.event, "UNIT_SPELLCAST_INTERRUPTED", SECRET)
check(ok and F.cast.shown == false, "a secret event castGUID is no flash and no error")

-- Cast off: not listened to, not shown.
cfg.set("cast", false)
check(not has("UNIT_SPELLCAST_START") and not has("UNIT_SPELLCAST_CHANNEL_STOP"), "cast off: its events are not listened to")
world.casting = { duration = fireball, castID = "x" }
T.event("UNIT_SPELLCAST_START")
check(F.cast.shown == false, "cast off: the ring stays hidden")
world.casting = nil
cfg.set("cast", true)
check(has("UNIT_SPELLCAST_START"), "cast back on: listening again")

--------------------------------------------------------------------------------
-- Global cooldown
--------------------------------------------------------------------------------

check(has("SPELL_UPDATE_COOLDOWN"), "the cooldown event is listened to")
local gcdObject = { id = "gcd" }
world.gcd = gcdObject
T.event("SPELL_UPDATE_COOLDOWN")
check(last(F.gcd, "SetCooldownFromDurationObject")[1] == gcdObject, "the GCD arc takes the game's duration object for the GCD spell")
check(last(F.gcd, "SetReverse")[1] == true, "the GCD arc fills")
world.gcd = nil
T.event("SPELL_UPDATE_COOLDOWN")
check(count(F.gcd, "Clear") > 0, "no duration clears the arc")
cfg.set("gcd", false)
check(not has("SPELL_UPDATE_COOLDOWN"), "GCD off: its event is not listened to")
local n = count(F.gcd, "SetCooldownFromDurationObject")
world.gcd = gcdObject
T.event("SPELL_UPDATE_COOLDOWN")
check(count(F.gcd, "SetCooldownFromDurationObject") == n, "GCD off: the arc is not fed")
cfg.set("gcd", true)
world.gcd = nil

--------------------------------------------------------------------------------
-- Range
--------------------------------------------------------------------------------

world.target = true
frame()
check(count(F.ring, "SetAlphaFromBoolean") == 0, "no range spell: the ring is not touched")

cfg.set("rangeSpell", "Shoot")
check(has("SPELLS_CHANGED"), "a range spell: spellbook changes are listened to")
check(Halo.rangeSpellName() == "Shoot", "the spell is resolved by name")
world.inRange = false
frame()
local a1, a2, a3 = unpack(last(F.ring, "SetAlphaFromBoolean"))
local d1, d2, d3 = unpack(last(F.dash, "SetAlphaFromBoolean"))
check(a1 == false and a2 == 1 and a3 == 0 and d1 == false and d2 == 0 and d3 == 1, "the ring and the dashes trade places on the range check")
world.inRange = nil                          -- the game: this spell cannot be used on that target (a friendly, say)
local before = count(F.ring, "SetAlphaFromBoolean")
frame()
check(count(F.ring, "SetAlphaFromBoolean") == before and last(F.ring, "SetAlpha")[1] == 1 and last(F.dash, "SetAlpha")[1] == 0,
    "no statement about range: the solid ring, and nothing is passed to the widgets")
frame()
check(count(F.ring, "SetAlphaFromBoolean") == before, "...every frame")
world.inRange = false
frame()
check(count(F.ring, "SetAlphaFromBoolean") == before + 1, "(and a real answer is used again)")
world.inRange = SECRET
ok = pcall(frame)
check(ok and rawequal(last(F.ring, "SetAlphaFromBoolean")[1], SECRET), "a secret range goes straight to the widgets, no error")
world.inRange = true
world.target = false
frame()
check(last(F.ring, "SetAlpha")[1] == 1 and last(F.dash, "SetAlpha")[1] == 0, "no target: the solid ring is put back")
local m = count(F.ring, "SetAlphaFromBoolean")
frame()
check(count(F.ring, "SetAlphaFromBoolean") == m, "no target: the range is not asked")

cfg.set("rangeSpell", "75")
check(Halo.rangeSpellName() == "Shoot", "a spell ID works too")
cfg.set("rangeSpell", "Nonsense")
check(Halo.rangeSpellName() == nil, "a name the game does not know is no spell")
world.target = true
m = count(F.ring, "SetAlphaFromBoolean")
frame()
check(count(F.ring, "SetAlphaFromBoolean") == m, "an unknown spell is never asked about")
cfg.set("rangeSpell", "Shoot")
frame()
cfg.set("rangeSpell", "")
check(last(F.ring, "SetAlpha")[1] == 1 and last(F.dash, "SetAlpha")[1] == 0 and not has("SPELLS_CHANGED"),
    "emptying the spell puts the ring back and stops listening")
world.target = false

--------------------------------------------------------------------------------
-- Low health
--------------------------------------------------------------------------------

check(has("UNIT_HEALTH") and has("UNIT_MAXHEALTH") and has("PLAYER_DEAD"), "health events are listened to")
local c = world.healthCurve
check(c ~= nil and c.type == "Linear", "the glow reads health through a linear curve")
local pts = c.points
check(#pts == 4 and pts[1][1] == 0 and pts[1][2] == 1 and near(pts[2][1], 0.35) and pts[2][2] == 0.4
    and near(pts[3][1], 0.351) and pts[3][2] == 0 and pts[4][1] == 1 and pts[4][2] == 0, "the curve: full glow at 0, 40% at the threshold, nothing above")
world.health = 0.6
T.event("UNIT_HEALTH")
check(last(F.glow, "SetAlpha")[1] == 0.6, "the glow takes whatever the curve gives, as it is")
world.health = SECRET
ok = pcall(T.event, "UNIT_HEALTH")
check(ok and rawequal(last(F.glow, "SetAlpha")[1], SECRET), "a secret goes straight to the widget, no error")
world.dead = true
T.event("PLAYER_DEAD")
check(last(F.glow, "SetAlpha")[1] == 0, "no glow when dead")
world.dead = false
world.health = 0.5
T.event("PLAYER_ALIVE")
check(last(F.glow, "SetAlpha")[1] == 0.5, "the glow is back when alive")
cfg.set("health", 50)
check(near(world.healthCurve.points[2][1], 0.5), "a new threshold builds a new curve")
cfg.set("health", 0)
check(last(F.glow, "SetAlpha")[1] == 0 and not has("UNIT_HEALTH") and not has("PLAYER_DEAD"),
    "health off: no glow and its events are not listened to")
cfg.set("health", 35)

-- The heartbeat beats the frame, never the glow's strength.
local lo, hi = math.huge, -math.huge
for _ = 1, 100 do frame(0.02); local al = last(F.glowFrame, "SetAlpha")[1]; lo, hi = math.min(lo, al), math.max(hi, al) end
check(hi - lo > 0.3 and lo >= 0.45 - 1e-9 and hi <= 1 + 1e-9, "the glow's frame beats")

--------------------------------------------------------------------------------
-- Ripple when the pointer is still
--------------------------------------------------------------------------------

cfg.set("idle", 3)
world.cursor = { 10, 10 }
frame()
check(F.ripple.shown == false, "a moving pointer has no ripple")
for _ = 1, 20 do frame(0.1) end
check(F.ripple.shown == false, "still for 2 s of 3: no ripple yet")
for _ = 1, 20 do frame(0.1) end
check(F.ripple.shown == true, "still past the time: ripple")
local small, big = math.huge, 0
for _ = 1, 30 do frame(0.05); local v = last(F.ripple, "SetScale")[1]; small, big = math.min(small, v), math.max(big, v) end
check(big > small + 0.1, "the ripple spreads")
world.cursor = { 11, 10 }
frame()
check(F.ripple.shown == false, "moving the pointer stops the ripple")
cfg.set("idle", 0)
for _ = 1, 400 do frame(0.1) end
check(F.ripple.shown == false, "ripple off: never")
cfg.set("idle", 5)

--------------------------------------------------------------------------------
-- Tests (the Test buttons)
--------------------------------------------------------------------------------

cfg.set("cast", false); cfg.set("gcd", false); cfg.set("hover", false); cfg.set("health", 0); cfg.set("idle", 0)
Halo.demo("cast", 4)
frame(0.01)
check(F.cast.shown == true and last(F.cooldown, "SetCooldown")[2] == 3, "the cast test shows the cast ring even with cast switched off")
frame(3.3)
check(last(F.cooldown, "SetReverse")[1] == false, "...and then a channel")
frame(1)
check(F.cast.shown == false, "the test ends by itself and the ring goes back")

Halo.demo("gcd", 3)
frame(0.01)
check(last(F.gcd, "SetCooldown")[2] == 1.5, "the GCD test runs an arc with GCD switched off")
frame(3.2)

Halo.demo("hover", 6)
local colors = {}
for _ = 1, 60 do frame(0.1); local rr, gg = ringColor(); colors[string.format("%.1f,%.1f", rr, gg)] = true end
local distinct = 0 for _ in pairs(colors) do distinct = distinct + 1 end
check(distinct >= 4, "the hover test cycles the colours")
frame(2)

Halo.demo("range", 3)
local seenDash, seenRing = false, false
for _ = 1, 25 do
    frame(0.1)
    if last(F.dash, "SetAlpha")[1] == 1 then seenDash = true end
    if last(F.ring, "SetAlpha")[1] == 1 then seenRing = true end
end
check(seenDash and seenRing, "the range test swaps ring and dashes")
frame(1)

Halo.demo("health", 3)
frame(0.5)
check(last(F.glow, "SetAlpha")[1] > 0.3, "the health test lights the glow with health switched off")
frame(3)
check(last(F.glow, "SetAlpha")[1] == 0, "...and puts it out")

Halo.demo("idle", 3)
frame(0.5)
check(F.ripple.shown == true, "the ripple test ripples with ripple switched off")
frame(3)
check(F.ripple.shown == false, "...and stops")

Halo.demo("combat", 3)
check(swing(40) > 0.03, "the combat test pulses with combat off")
frame(3); settle()

Halo.demo(nil, 2)
frame(0.01)
check(F.cast.shown == true and last(F.gcd, "SetCooldown") ~= nil, "'test all' runs the signals together")
frame(2.5)
check(F.cast.shown == false and F.ripple.shown == false, "...and every one of them ends")

cfg.set("cast", true); cfg.set("gcd", true); cfg.set("hover", true); cfg.set("health", 35); cfg.set("idle", 5)

--------------------------------------------------------------------------------
-- On and off
--------------------------------------------------------------------------------

cfg.set("enabled", false)
check(F.driver.scripts.OnUpdate == nil and F.root.shown == false, "off: no OnUpdate and no ring")
check(#events() == 0, "off: no events listened to at all (" .. table.concat(events(), ",") .. ")")
cfg.set("enabled", true)
check(F.driver.scripts.OnUpdate ~= nil and has("PLAYER_ENTERING_WORLD") and has("UNIT_SPELLCAST_START"), "on again: running and listening")
frame()
check(F.root.shown == true, "on again: the ring is back")
check(last(F.driver, "RegisterUnitEvent")[2] == "player", "unit events are for the player only")

--------------------------------------------------------------------------------
-- The settings page
--------------------------------------------------------------------------------

local O = ns.Options
local rows = {}
for _, def in ipairs(O.page) do if def.key then rows[def.key] = def end end
for _, key in ipairs(cfg.order) do
    if key ~= "enabled" then check(rows[key] ~= nil, "the page has a row for " .. key) end
end
for key, def in pairs(rows) do
    check(cfg.spec[key] ~= nil, "every page row is a real setting: " .. key)
    check(def.tip and #def.tip > 20 and def.label, "row has a label and a tooltip: " .. key)
    if def.kind == "choice" then
        for _, option in ipairs(def.options) do
            local found = false
            for _, v in ipairs(cfg.spec[key].choices) do if v == option.value then found = true end end
            check(found, "a choice button is a value the setting accepts: " .. key .. "=" .. tostring(option.value))
        end
        check(#def.options == #cfg.spec[key].choices, "every value of " .. key .. " has a button")
    end
end

local control = {}
for _, ctl in ipairs(O.controls) do control[ctl.def.key] = ctl.widget end
check(#O.controls == 13, "one control for each of the thirteen rows")

O.refresh()
check(control.hover.checked == true and control.snap.checked == true, "a refresh sets the checks from the settings")
cfg.set("hover", false)
O.refresh()
check(control.hover.checked == false, "...and follows a change")
control.hover.scripts.OnClick({ GetChecked = function() return true end })
check(cfg.get("hover") == true, "clicking a check sets the setting")

local buttons = {}
for _, f in ipairs(frames) do if f.template == "UIPanelButtonTemplate" and f.scripts.OnClick then buttons[#buttons + 1] = f end end
local function buttonNamed(text) for _, bt in ipairs(buttons) do if bt.text == text then return bt end end end
buttonNamed("10 s").scripts.OnClick()
check(cfg.get("idle") == 10, "clicking a choice sets the setting")
buttonNamed("Thick").scripts.OnClick()
check(cfg.get("thickness") == "thick" and last(F.ring, "SetTexture")[1]:find("ring_thick"), "...and the ring follows live")
cfg.set("thickness", "medium")

local input = control.rangeSpell
input:SetText("Shoot")
input.scripts.OnEditFocusLost(input)
check(cfg.get("rangeSpell") == "Shoot" and Halo.rangeSpellName() == "Shoot", "committing the spell box sets the range spell")
O.refresh()
check(input.status.text == "Shoot", "the box says which spell the game found")
input:SetText("Nonsense")
input.scripts.OnEditFocusLost(input)
O.refresh()
check(input.status.text:find("not a spell"), "...and says so when it did not")
input:SetText("")
input.scripts.OnEditFocusLost(input)
O.refresh()
check(input.status.text == "", "an empty box says nothing")

local tests = 0
for _, bt in ipairs(buttons) do
    if bt.text == "Test" then
        tests = tests + 1
        bt.scripts.OnClick()
        frame(0.01)
    end
end
check(tests == 9, "a Test button on each of the nine signal rows (" .. tests .. ")")
Halo.demo(nil, 0.1); frame(1)

registered.panel.master.scripts.OnClick({ GetChecked = function() return false end })
check(cfg.get("enabled") == false and F.root.shown == false, "the master switch turns the ring off")
registered.panel.master.scripts.OnClick({ GetChecked = function() return true end })
check(cfg.get("enabled") == true, "...and on")
StaticPopupDialogs.HALO_RESET.OnAccept()
check(next(HaloDB) == nil, "Reset empties the settings")

cfg.set("size", 1.5)
SlashCmdList.HALO("reset")
check(next(HaloDB) == nil, "/halo reset resets")
SlashCmdList.HALO("test")
frame(0.01)
check(F.cast.shown == true, "/halo test runs the test")
frame(10)
SlashCmdList.HALO("")
check(world.opened == 1, "/halo opens the page")

--------------------------------------------------------------------------------
-- The minimap button
--------------------------------------------------------------------------------

local function buttonFrame()
    for _, f in ipairs(frames) do if f.name == "HaloMinimapButton" then return f end end
end
local button = buttonFrame()
check(button ~= nil and button.shown == true, "the minimap button is made at login and shown")
check(cfg.spec.minimap and cfg.spec.minimap.default == true, "the button is a setting, on by default")
do
    local source = assert(io.open(here .. "/../Halo/Minimap.lua")):read("*a")
    check(source:find('local ICON = "Interface\\\\AddOns\\\\Halo\\\\Media\\\\Halo"', 1, true),
        "the button shows Halo's own icon")
    check(io.open(here .. "/../Halo/Media/Halo.tga", "rb") ~= nil, "...and that file exists")
end
-- What /halo prints, without hiding the test's own output
local function said(fn)
    local out, real = nil, print
    print = function(...) out = table.concat({ ... }, " ") end
    fn()
    print = real
    return out
end
check(last(button, "SetPoint")[1] == "CENTER" and last(button, "SetPoint")[2] == Minimap, "it sits on the minimap")
check(last(button, "RegisterForClicks")[2] == "RightButtonUp", "it takes right-clicks as well as left")

world.opened = nil
button.scripts.OnClick(button, "LeftButton")
check(world.opened == 1, "a left-click opens the settings page")
world.opened = nil
button.scripts.OnClick(button, "RightButton")
check(world.opened == nil, "a right-click does not")
frame(0.01)
check(F.cast.shown == true, "a right-click runs every signal's test on the ring")
frame(10)

-- Dragging: the angle follows the cursor and is saved
world.cursor = { 100, 200 } -- straight above the minimap's centre
button.scripts.OnDragStart(button)
check(button.scripts.OnUpdate ~= nil, "dragging follows the cursor")
button.scripts.OnUpdate(button)
check(math.abs(HaloDB.minimapAngle - 90) < 0.001, "the angle is where the cursor is (90) and saved in HaloDB")
local at = last(button, "SetPoint")
check(math.abs(at[4]) < 0.001 and math.abs(at[5] - 75) < 0.001, "the button sits on the rim straight above the centre")
button.scripts.OnDragStop(button)
check(button.scripts.OnUpdate == nil, "letting go stops following")
world.cursor = { 0, 0 }

-- The switch
cfg.set("minimap", false)
check(button.shown == false and HaloDB.minimap == false, "turning the switch off hides the button")
cfg.set("minimap", true)
check(button.shown == true and HaloDB.minimap == nil, "turning it on shows it again")
local message = said(function() SlashCmdList.HALO("minimap") end)
check(button.shown == false and cfg.get("minimap") == false, "/halo minimap hides it")
check(message and message:find("hidden"), "and says so")
message = said(function() SlashCmdList.HALO("  MiniMap ") end)
check(button.shown == true and cfg.get("minimap") == true, "/halo minimap again shows it")
check(message and message:find("shown"), "and says so")
check(HaloDB.minimapAngle ~= nil, "hiding and showing keep where the button was")

-- The page row
O.refresh()
check(control.minimap ~= nil and rows.minimap.always == true, "the page has the switch")
check(control.minimap.checked == true, "...showing the setting")
control.minimap.scripts.OnClick({ GetChecked = function() return false end })
check(button.shown == false, "clicking the page's switch hides the button")
cfg.set("minimap", true)
cfg.set("enabled", false)
O.refresh()
check(last(control.minimap, "SetEnabled")[1] == true and last(control.hover, "SetEnabled")[1] == false,
    "with the ring off, the other rows grey out and the button's switch stays usable")
cfg.set("enabled", true)
O.refresh()

-- A reset: shown, back at the default place
cfg.set("minimap", false)
SlashCmdList.HALO("reset")
check(button.shown == true and HaloDB.minimapAngle == nil, "a reset shows the button and forgets where it was")
local reset = last(button, "SetPoint")
check(math.abs(reset[4] - 75 * math.cos(math.rad(340))) < 0.001 and math.abs(reset[5] - 75 * math.sin(math.rad(340))) < 0.001,
    "...at its default place (340 degrees)")

-- A damaged file
HaloDB.minimapAngle = "up"
cfg.set("minimap", true)
local bad = last(button, "SetPoint")
check(math.abs(bad[4] - 75 * math.cos(math.rad(340))) < 0.001, "an angle that is not a number reads as the default")
HaloDB.minimapAngle = 0 / 0
cfg.set("minimap", true)
bad = last(button, "SetPoint")
check(bad[4] == bad[4] and bad[5] == bad[5], "an angle of NaN does not put the button nowhere")
HaloDB.minimapAngle = nil

print(string.format("halo: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
