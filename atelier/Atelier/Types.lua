-- Types: what each element is (a Name, a Hotkey, a Border, an Icon ...), so the look can set a property on every
-- element of a type at once. Every catalog item and every item another addon declares (Api.lua) has one.
--
-- Types form a tree, one root per kind of element: "All Text" reaches every font string, "Number" every number, and
-- "Hotkey" only hotkeys. The look keeps values per type (AtelierDB.look.types, see Store.lua); an element shows its
-- type's value, else the nearest ancestor's, and its own override wins over all of them.
--
-- The list follows what the interface has: the catalog's elements (Catalog.lua) and what addons register (Toaster's
-- toasts, Tally's status bar). Borders come in two kinds that take different properties: drawn as a picture (Frame
-- Art and its children, Icon Border, Tab: a texture's file, tint and greyscale) and drawn as a box edge (Box Edge: a
-- backdrop's edge file, size and colours).

local _, ns = ...
local Types = {}
ns.Types = Types

-- key, label, kind, parent; listed parents first, in the order the editor shows them
local LIST = {
    { "text", "All Text", "FontString" },
    { "name", "Name", "FontString", "text" },
    { "title", "Title", "FontString", "text" },
    { "body", "Body Text", "FontString", "text" },
    { "label", "Label", "FontString", "text" },
    { "location", "Location", "FontString", "text" },
    { "level", "Level", "FontString", "text" },
    { "number", "Number", "FontString", "text" },
    { "barText", "Bar Text", "FontString", "number" },
    { "hotkey", "Hotkey", "FontString", "number" },
    { "count", "Stack Count", "FontString", "number" },
    { "timer", "Timer", "FontString", "number" },

    { "bar", "All Bars", "StatusBar" },
    { "healthBar", "Health Bar", "StatusBar", "bar" },
    { "powerBar", "Power Bar", "StatusBar", "bar" },
    { "castBar", "Cast Bar", "StatusBar", "bar" },
    { "trackingBar", "Tracking Bar", "StatusBar", "bar" },
    { "xpBar", "Experience Bar", "StatusBar", "trackingBar" },
    { "reputationBar", "Reputation Bar", "StatusBar", "trackingBar" },
    { "honorBar", "Honor Bar", "StatusBar", "trackingBar" },
    { "goldBar", "Gold Bar", "StatusBar", "trackingBar" },

    { "texture", "All Textures", "Texture" },
    { "frameArt", "Frame Art", "Texture", "texture" },
    { "unitFrameBorder", "Unit Frame Border", "Texture", "frameArt" },
    { "barBorder", "Bar Border", "Texture", "frameArt" },
    { "minimapBorder", "Minimap Border", "Texture", "frameArt" },
    { "buttonBorder", "Button Border", "Texture", "frameArt" },
    { "iconBorder", "Icon Border", "Texture", "texture" },
    { "tab", "Tab", "Texture", "texture" },
    { "background", "Background", "Texture", "texture" },
    { "icon", "Icon", "Texture", "texture" },
    { "portrait", "Portrait", "Texture", "texture" },
    { "glow", "Spark / Glow", "Texture", "texture" },

    { "frame", "All Frames", "Frame" },
    { "boxEdge", "Box Edge", "Frame", "frame" },
}

local BY_KEY, ORDER, ROOT, CHAIN = {}, {}, {}, {}
local EMPTY = {} -- an unknown type has no ancestors; one shared list, never written
for _, entry in ipairs(LIST) do
    local key, label, kind, parent = unpack(entry)
    assert(not BY_KEY[key], "Atelier: type listed twice: " .. key)
    assert(parent == nil or (BY_KEY[parent] and BY_KEY[parent].kind == kind), "Atelier: bad parent for " .. key)
    BY_KEY[key] = { key = key, label = label, kind = kind, parent = parent }
    ORDER[#ORDER + 1] = key
    if not parent then ROOT[kind] = key end
    -- Root first. Parents are listed first, so the parent's chain is already here. A look asks for the same chains
    -- once per catalog path (Store.typePaths, wanted); building them again walked and allocated the same few keys.
    local chain = {}
    if parent then
        local above = CHAIN[parent]
        for i = 1, #above do chain[i] = above[i] end
    end
    chain[#chain + 1] = key
    CHAIN[key] = chain
end
Types.ORDER = ORDER

function Types.get(key) return BY_KEY[key] end

-- The type and its ancestors, root first. The list is shared; nothing writes into it.
function Types.chain(key)
    return CHAIN[key] or EMPTY
end

-- How deep a type sits (a root is 0).
function Types.depth(key) return #Types.chain(key) - 1 end

-- Whether `key` is `ancestor` or below it.
function Types.within(key, ancestor)
    for _, k in ipairs(Types.chain(key)) do if k == ancestor then return true end end
    return false
end

-- The label with its ancestors below the root: "Number -> Hotkey"; a root is its own label.
function Types.path(key)
    local chain, labels = Types.chain(key), {}
    for i = (#chain > 1 and 2 or 1), #chain do labels[#labels + 1] = BY_KEY[chain[i]].label end
    return table.concat(labels, " -> ")
end

-- An item's type: its own, else its kind's root; none for a picked one (Picker.lua), which only its own overrides change.
function ns.typeOf(item)
    if item.picked then return nil end
    return item.type or ROOT[item.kind]
end
