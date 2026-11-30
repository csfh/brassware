-- Settings: what can be changed, its limits, and where it is saved (HaloDB).
--
-- Nothing is stored that equals the default, so the saved file holds only what was changed and a changed default
-- reaches everyone who never touched it. A value of the wrong type or outside its limits reads as the default
-- (a hand-edited or old file can never put the ring in a state it cannot leave). Three kinds of setting:
--   switch   true / false                              (default = true)
--   range    a number { min, max, step }               (the slider; set() snaps to the step)
--   choice   one of a list                             (a switch with a value: 0 or the first entry is "off")
--   text     a string
--
-- ns.cfg.get(key)  ns.cfg.set(key, value)  ns.cfg.reset()  ns.cfg.spec[key]
-- ns.cfg.listen(fn): fn(key) after every set (key nil after a reset); Core applies the change live.

local _, ns = ...

local cfg = {}
ns.cfg = cfg

local SPEC = {
    enabled    = { default = true },
    size       = { default = 1,    min = 0.6, max = 2,   step = 0.1 },
    opacity    = { default = 0.9,  min = 0.3, max = 1,   step = 0.05 },
    thickness  = { default = "medium", choices = { "thin", "medium", "thick" } },

    hover      = { default = true },    -- the ring's colour follows what is under the pointer
    objects    = { default = true },    -- ...and things you can interact with count (cyan)
    snap       = { default = true },    -- the ring pops in larger when what is under the pointer changes
    combat     = { default = true },    -- pulse in combat
    cast       = { default = true },    -- the outer cast ring
    gcd        = { default = true },    -- the global cooldown arc inside the ring
    rangeSpell = { default = "" },      -- the ring breaks into dashes when the target is out of this spell's range
    health     = { default = 35, choices = { 0, 25, 35, 50 } },  -- red glow below this % of your health; 0 = off
    idle       = { default = 5,  choices = { 0, 3, 5, 10 } },    -- a ripple after this many seconds still; 0 = off

    minimap    = { default = true },    -- the minimap button (Minimap.lua)
}
-- Where the button sits is HaloDB.minimapAngle, written by its drag: not a setting, but a reset clears it with the rest.
cfg.spec = SPEC
cfg.order = { "enabled", "size", "opacity", "thickness", "hover", "objects", "snap", "combat", "cast", "gcd",
    "rangeSpell", "health", "idle", "minimap" }

local listeners = {}
function cfg.listen(fn) listeners[#listeners + 1] = fn end
local function changed(key) for _, fn in ipairs(listeners) do fn(key) end end

local function db()
    if type(HaloDB) ~= "table" then HaloDB = {} end
    return HaloDB
end

local function member(list, value)
    for _, each in ipairs(list) do if each == value then return true end end
    return false
end

-- A value as it would be read: the stored one if it is sound, else the default.
local function sound(spec, value)
    if value == nil then return spec.default end
    if spec.choices then return member(spec.choices, value) and value or spec.default end
    -- (written out: `type(v) == "boolean" and v or default` would read a stored false as the default)
    if type(spec.default) == "boolean" then
        if type(value) == "boolean" then return value end
        return spec.default
    end
    if type(spec.default) == "string" then
        if type(value) == "string" then return value end
        return spec.default
    end
    if type(value) ~= "number" or value ~= value then return spec.default end
    return math.min(spec.max, math.max(spec.min, value))
end

function cfg.get(key)
    local spec = SPEC[key]
    return sound(spec, db()[key])
end

-- Rounds a number to the setting's own steps (the slider's thumb can land between them).
local function snapped(spec, value)
    return math.floor((value - spec.min) / spec.step + 0.5) * spec.step + spec.min
end

function cfg.set(key, value)
    local spec = SPEC[key]
    if not spec then return end
    if spec.step and type(value) == "number" and value == value then
        value = snapped(spec, value)
        -- (the arithmetic leaves dust like 0.7000000000000001)
        value = tonumber(string.format("%.4f", value))
    end
    value = sound(spec, value)
    if type(value) == "string" then value = value:match("^%s*(.-)%s*$") end
    -- (not `value ~= default and value or nil`: that turns a stored false into nothing)
    if value == spec.default then db()[key] = nil else db()[key] = value end
    changed(key)
end

function cfg.reset()
    HaloDB = {}
    changed(nil)
end
