-- Offline test for Atelier's text alignment (Store.lua, the justifyH property): a font string is aligned by moving its
-- anchors so the text sits against the side asked for, and put back when it returns to how it was. Store.lua loaded
-- with the few game globals it touches, one font string for it to edit. What it shows: the sequence of writes a player
-- makes (centre, then right, then back to the left) lands each time, also on a font string whose position the game
-- does not let an addon change (it sits under a protected frame, as an action button's hotkey does); there only the
-- justification is set. It cannot show how any of it looks.
--
-- Also the nearest type value (Store.typeValue): a type's own value, else the nearest ancestor's. A third argument,
-- accept(value), skips a value it rejects so the ancestor shows instead.
--   lua5.1 test_align.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local dir = here .. "/../Atelier/"
local passed, failed = 0, 0

local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end

-- A font string: justification and one anchor, both kept as the game keeps them.
local function fontString(config)
    local parent = { GetObjectType = function() return "Frame" end }
    local o = { justify = config.justify or "LEFT", points = { { "LEFT", parent, "LEFT", 4, 0 } }, parent = parent }
    function o:GetObjectType() return "FontString" end
    function o:GetParent() return self.parent end
    function o:GetJustifyH() return self.justify end
    function o:SetJustifyH(j) self.justify = j end
    function o:GetNumPoints() return #self.points end
    function o:GetPoint(i) local p = self.points[i]; if p then return p[1], p[2], p[3], p[4], p[5] end end
    function o:ClearAllPoints() self.points = {} end
    function o:SetPoint(point, relativeTo, relativePoint, x, y)
        self.points[#self.points + 1] = { point, relativeTo, relativePoint, x, y }
    end
    function o:GetWidth() return 80 end
    function o:GetStringWidth() return 80 end -- as wide as its text: no box of its own, so it may be aligned
    function o:IsProtected() return config.protected == true end
    function o:IsAnchoringRestricted() return false end
    return o
end

local function load(object)
    AtelierDB = { edits = {}, look = { types = {}, elements = {} }, debug = {} }
    local noop = function() end
    local frame = setmetatable({}, { __index = function() return noop end })
    CreateFrame = function() return frame end
    hooksecurefunc = noop
    C_Timer = { After = noop }
    issecretvalue = nil
    local ns = { Registry = { objects = function() return { object } end } }
    local function file(name) assert(loadfile(dir .. name))("Atelier", ns) end
    file("Secret.lua")
    file("Store.lua")
    return ns.Store
end

local function errors()
    local list = AtelierDB.debug.log or {}
    local out = {}
    for _, entry in ipairs(list) do out[#out + 1] = tostring(entry.what or entry[1] or "?") .. ": " .. tostring(entry.detail or entry[2] or "") end
    return table.concat(out, "; ")
end

--------------------------------------------------------------------------------
-- A font string the addon may move
--------------------------------------------------------------------------------

local free = fontString({})
local Store = load(free)
Store.write("text", "justifyH", "CENTER", "Text", "FontString")
check(free.justify == "CENTER" and #free.points == 2, "centre: the text is centred and anchored on both sides")
Store.write("text", "justifyH", "RIGHT", "Text", "FontString")
check(free.justify == "RIGHT", "then right: the justification follows")
Store.write("text", "justifyH", "LEFT", "Text", "FontString")
check(free.justify == "LEFT" and #free.points == 1 and free.points[1][1] == "LEFT" and free.points[1][4] == 4,
    "and back to how it was: the one anchor it had, put back")
check(errors() == "", "with nothing logged as an error: " .. errors())

--------------------------------------------------------------------------------
-- A font string the game does not let an addon move (protected)
--------------------------------------------------------------------------------

local locked = fontString({ protected = true })
Store = load(locked)
Store.write("hotkey", "justifyH", "CENTER", "Hotkey", "FontString")
check(locked.justify == "CENTER", "protected: the first justification is set")
check(#locked.points == 1 and locked.points[1][4] == 4, "and its anchor is left alone")
Store.write("hotkey", "justifyH", "RIGHT", "Hotkey", "FontString")
check(locked.justify == "RIGHT", "protected, a second write: the justification follows, not stuck on the first")
Store.write("hotkey", "justifyH", "LEFT", "Hotkey", "FontString")
check(locked.justify == "LEFT", "and a third")
check(#locked.points == 1 and locked.points[1][4] == 4, "its anchor was never touched")
check(errors() == "", "with nothing logged as an error: " .. errors())

--------------------------------------------------------------------------------
-- The nearest type's value for one key
--------------------------------------------------------------------------------

-- All Text (12) -> Number (14) -> Hotkey (18). The hotkey's colour follows a unit; All Text's is a fixed red.
-- A stack count sits under Number and sets nothing of its own.
AtelierDB = { edits = {}, look = { types = {
    text = { fontSize = 12, textColor = { r = 1, g = 0, b = 0, a = 1 } },
    number = { fontSize = 14 },
    hotkey = { fontSize = 18, textColor = { mode = "class" } },
}, elements = {} }, debug = {} }
local nearNs = {}
local function nearFile(name) assert(loadfile(dir .. name))("Atelier", nearNs) end
nearFile("Secret.lua")
nearFile("Types.lua")
nearFile("Store.lua")
local Nearest = nearNs.Store
nearNs.Paths = { resolve = function() return nil end }
nearNs.Catalog = {
    info = function()
        return { ActionButton1HotKey = { type = "hotkey", label = "Hotkey", kind = "FontString" } }
    end,
    -- The hotkey sits under Hotkey, Number and All Text, as Catalog.pathsUnder would say.
    pathsUnder = function(t)
        if nearNs.Types.within("hotkey", t) then return { ActionButton1HotKey = true } end
        return {}
    end,
}

-- a fixed colour can be shown; one that follows a unit cannot, when the element has no unit
local function fixedColor(value) return type(value) ~= "table" or value.mode == nil end

local size, sizeFrom = Nearest.typeValue("hotkey", "fontSize")
check(size == 18 and sizeFrom == "hotkey", "a hotkey's own font size wins over Number and All Text")

local inherited, inheritedFrom = Nearest.typeValue("hotkey", "textColor", fixedColor)
check(inheritedFrom == "text" and type(inherited) == "table" and inherited.r == 1 and inherited.g == 0
    and inherited.b == 0 and inherited.a == 1,
    "a colour the hotkey cannot show is skipped, so All Text's red is the one")

local countSize, countFrom = Nearest.typeValue("count", "fontSize")
check(countSize == 14 and countFrom == "number", "a stack count with no size of its own shows Number's")

check(Nearest.source("ActionButton1HotKey", "textColor") == "text",
    "the source of that colour is All Text, not the hotkey")

Nearest.setType("hotkey", "fontSize", 20)
local shown = Nearest.props("ActionButton1HotKey")
check(shown.fontSize == 20, "what the hotkey shows uses its own size")
check(type(shown.textColor) == "table" and shown.textColor.r == 1 and shown.textColor.mode == nil,
    "and All Text's red, not the colour that follows a unit")

AtelierDB.look.types.text.textColor = { mode = "class" }
check(Nearest.typeValue("hotkey", "textColor", fixedColor) == nil,
    "when every type's colour follows a unit, there is no colour")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
