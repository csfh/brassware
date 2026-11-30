-- Api: other addons offer their own UI objects to Atelier, so the editor lists them next to Blizzard's and the look
-- (types, presets, overrides) reaches them the same way.
--
-- Three calls, from an addon with `## OptionalDeps: Atelier` (so Atelier has loaded first), behind `if Atelier then`:
--
--   Atelier.Declare(addon, key, spec)   once, at load: what the item is, before any object of it exists
--       addon  your addon's folder name; key  a stable name of your choosing, unique in your addon ("toast.title")
--       spec = { area = "Toaster -> Toast", label = "Title", kind = "FontString", type = "title", unit = "player" }
--       kind   Texture, FontString, StatusBar or Frame (a frame with a backdrop gets the border fields)
--       type   optional: what it is, one of Types.lua's of the same kind (name, title, hotkey, icon, boxEdge ...);
--              the look sets a property on every element of a type at once. Without one: the kind's root (All Text)
--       unit   optional: the unit it shows, for colours that follow one (class, health, power, reaction)
--   Atelier.Bind(addon, key, object)    each object of the item, whenever it is made (every pooled card's title)
--
-- A third call offers a whole frame to the studio on Atelier's page, to see it there and click its parts to edit them:
--
--   Atelier.Template(addon, key, { label = "Toast", build = function(parent) ... return frame end })
--       once, at load, after its parts are Declared. build(parent) makes one sample of the frame, with sample content,
--       as a child of parent, and returns it. It must be a sample of its own (never one the addon shows or pools) and
--       not clickable: the studio puts the clicks on top. Every Atelier.Bind made while it builds is a part of the
--       sample: those parts are what the studio lets you pick, and they share their item's override with the real
--       frames, so a change shows on the sample at once. The frame may do its own layout (an OnUpdate); the studio
--       follows its size. build runs once, when the template is first shown.
--
-- Atelier.TYPES lists the types, { { key, label, kind, parent } ... }, parents first. It is a copy: changing it does
-- nothing.
--
-- Each raises an error on a mistake (an unknown kind or type, a type of another kind, a key bound before it is
-- declared, an object of another kind), so it shows while the addon is written rather than as an edit that silently
-- does nothing.
--
-- An item is saved under "@addon/key", never under its area or label, so those can be renamed without losing what was
-- set on it. Every object bound to an item shares that one path: an override reaches the objects that exist and every
-- one bound later, in this session or the next. What an override replaced (its original) is read from the first object
-- bound, so the objects of one item should start out alike; when an override is removed, they all get that back.

local _, ns = ...

local KINDS = { Texture = true, FontString = true, StatusBar = true, Frame = true }

local Registry = {}
ns.Registry = Registry

local items = {} -- path -> { item = catalog item, objects = { object ... } }

local function pathOf(addon, key) return "@" .. addon .. "/" .. key end

-- Templates offered to the studio (Studio.lua reads these): list in the order offered, byPath for a saved choice.
local Templates = { list = {}, byPath = {} }
ns.Templates = Templates

-- The catalog item of a registered path (nil for any other path).
function Registry.item(path)
    local entry = type(path) == "string" and items[path]
    return entry and entry.item or nil
end

-- Runs fn(...) and returns, besides pcall's results, every { path, object } bound while it ran (a template's build).
local capturing
function Registry.capture(fn, ...)
    local outer, list = capturing, {}
    capturing = list
    local ok, result = pcall(fn, ...)
    capturing = outer
    return ok, result, list
end

-- The objects bound to a registered path (possibly none yet), or nil for a path that is not registered.
function Registry.objects(path)
    local entry = type(path) == "string" and items[path]
    return entry and entry.objects or nil
end

local function check(value, what, level)
    if type(value) ~= "string" or value == "" then
        error(("Atelier: %s must be a non-empty string"):format(what), level)
    end
end

local api = {}
api.version = 2
api.TYPES = {}
for _, key in ipairs(ns.Types.ORDER) do
    local t = ns.Types.get(key)
    api.TYPES[#api.TYPES + 1] = { key = t.key, label = t.label, kind = t.kind, parent = t.parent }
end

-- Declare's work, with the one thing the public call must not offer: `picked`, an item the editor adopted for this
-- session (Picker.lua), which is in no type. It is part of the item before the catalog sees it, so nothing reconciles
-- it as a kind's root first. Errors point at the addon that called api.Declare, one frame up from here (a tail call
-- would drop that frame in Lua 5.1 and the message its file and line).
local function declare(addon, key, spec, picked)
    check(addon, "addon", 4)
    check(key, "key", 4)
    if addon:find("/", 1, true) then error("Atelier: addon must not contain '/'", 3) end
    if type(spec) ~= "table" then error("Atelier: Declare needs a spec table", 3) end
    check(spec.area, "spec.area", 4)
    check(spec.label, "spec.label", 4)
    if not KINDS[spec.kind] then error("Atelier: spec.kind must be Texture, FontString, StatusBar or Frame", 3) end
    if spec.type ~= nil then
        local t = ns.Types.get(spec.type)
        if not t then error(("Atelier: unknown type %s (see Atelier.TYPES)"):format(tostring(spec.type)), 3) end
        if t.kind ~= spec.kind then
            error(("Atelier: type %s is for a %s, not a %s"):format(t.key, t.kind, spec.kind), 3)
        end
    end
    if spec.unit ~= nil then check(spec.unit, "spec.unit", 4) end

    local path = pathOf(addon, key)
    local entry = items[path]
    if entry then
        if entry.item.kind ~= spec.kind then
            error(("Atelier: %s is already declared as a %s"):format(path, entry.item.kind), 3)
        end
        return path
    end
    -- a group of its own, so the unit belongs to this item alone
    local item = {
        kind = spec.kind, type = spec.type, label = spec.label, paths = { path }, addon = addon, picked = picked,
    }
    ns.Catalog.add({ area = spec.area, unit = spec.unit, items = { item } })
    items[path] = { item = item, objects = {} }
    ns.Store.declared(path)
    return path
end
Registry.declare = declare

function api.Declare(addon, key, spec)
    local path = declare(addon, key, spec)
    return path
end

function api.Bind(addon, key, object)
    check(addon, "addon", 3)
    check(key, "key", 3)
    local path = pathOf(addon, key)
    local entry = items[path]
    if not entry then error(("Atelier: %s is bound before it is declared"):format(path), 2) end
    local ok, why = ns.Store.usable(object)
    if not ok then error(("Atelier: %s: %s"):format(path, why), 2) end
    object = ns.Store.target(object)
    local kind = ns.Store.kind(object)
    if kind ~= entry.item.kind then error(("Atelier: %s is a %s, not a %s"):format(path, entry.item.kind, kind), 2) end
    if capturing then capturing[#capturing + 1] = { path = path, object = object } end
    for _, each in ipairs(entry.objects) do if each == object then return end end
    entry.objects[#entry.objects + 1] = object
    ns.Store.attach(path, object)
end

function api.Template(addon, key, spec)
    check(addon, "addon", 3)
    check(key, "key", 3)
    if addon:find("/", 1, true) then error("Atelier: addon must not contain '/'", 2) end
    if type(spec) ~= "table" then error("Atelier: Template needs a spec table", 2) end
    check(spec.label, "spec.label", 3)
    if type(spec.build) ~= "function" then error("Atelier: spec.build must be a function", 2) end
    local path = pathOf(addon, key)
    if Templates.byPath[path] then return path end
    local template = { path = path, addon = addon, label = spec.label, build = spec.build }
    Templates.list[#Templates.list + 1] = template
    Templates.byPath[path] = template
    return path
end

Atelier = api
