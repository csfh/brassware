-- Brassware: a place for our addons' minimap buttons. This file is the registry the others talk to; Flyout.lua draws
-- the entries and Minimap.lua is the one button that opens them.
--
-- An addon that finds Brassware (the global, checked at PLAYER_LOGIN, when every addon has loaded) registers a button
-- here instead of drawing its own on the minimap's rim:
--
--   Brassware.Register(id, { title = "Halo", icon = "Interface\\AddOns\\Halo\\Media\\Halo",
--                            onClick = function(mouseButton) end,      -- "LeftButton" or "RightButton"
--                            tooltip = function(tooltip) end })        -- fills GameTooltip (optional)
--   Brassware.SetShown(id, on)     the addon's own "show the button" switch; an entry starts shown
--   Brassware.Unregister(id)
--   Brassware.Entries()            { { id, title, icon, shown }, ... } by title, a copy
--
-- Register answers true, or nil for an entry it cannot use (no id, no icon, no click). Registering an id again
-- replaces the entry and keeps whether it was shown. Nothing here needs another addon or saved data, so it works
-- before the button exists (Register and SetShown can come first) and an addon never has to wait for Brassware.
-- The addons need nothing from it: without Brassware each one keeps its own button on the rim.
-- Discover.lua adds Brassware.others(): the minimap buttons of addons that are not ours, which the flyout lists below ours.

local _, Brassware = ...
Brassware = Brassware or {}
_G.Brassware = Brassware

Brassware.VERSION = 1

local entries = {} -- id -> { id, title, icon, onClick, tooltip, shown }
local listeners = {}

-- Calls fn(...) with its error handed to the game's error handler, so it does not unwind into the caller. Other addons'
-- code runs through it (a listener, a row's click or tooltip): their error must not leave ours half done.
local function callGuarded(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        local handler = geterrorhandler and geterrorhandler()
        if handler then handler(err) end
    end
end
Brassware.callGuarded = callGuarded

-- fn() after any change to the entries (Minimap.lua and Flyout.lua redraw).
function Brassware.listen(fn) listeners[#listeners + 1] = fn end

-- one listener's error must not unwind into the addon that registered (its login would stop half done)
local function changed()
    for _, fn in ipairs(listeners) do callGuarded(fn) end
end

local function nonEmptyString(value) return type(value) == "string" and value ~= "" end

function Brassware.Register(id, def)
    if not nonEmptyString(id) or type(def) ~= "table" then return nil end
    if not nonEmptyString(def.icon) or type(def.onClick) ~= "function" then return nil end
    local old = entries[id]
    entries[id] = {
        id = id,
        title = nonEmptyString(def.title) and def.title or id,
        icon = def.icon,
        onClick = def.onClick,
        tooltip = type(def.tooltip) == "function" and def.tooltip or nil,
        shown = old == nil or old.shown,
    }
    changed()
    return true
end

function Brassware.Unregister(id)
    if entries[id] == nil then return false end
    entries[id] = nil
    changed()
    return true
end

function Brassware.SetShown(id, on)
    local entry = entries[id]
    if not entry then return false end
    entry.shown = on and true or false
    changed()
    return true
end

function Brassware.byTitle(a, b)
    local x, y = a.title:lower(), b.title:lower()
    if x ~= y then return x < y end
    return a.id < b.id
end

-- The entries that are shown, by title (the live tables: Flyout.lua reads onClick and tooltip from them).
function Brassware.visible()
    local list = {}
    for _, entry in pairs(entries) do
        if entry.shown then list[#list + 1] = entry end
    end
    table.sort(list, Brassware.byTitle)
    return list
end

function Brassware.Entries()
    local list = {}
    for _, entry in pairs(entries) do list[#list + 1] = entry end
    table.sort(list, Brassware.byTitle)
    for i, entry in ipairs(list) do
        list[i] = { id = entry.id, title = entry.title, icon = entry.icon, shown = entry.shown }
    end
    return list
end
