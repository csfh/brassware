-- Catalog: the interface elements the editor offers, by area. Each path is followed from _G through the keys
-- Blizzard's own UI files give each part (checked against the Forever client's UI source, 1.60.1), so the same element
-- is found again on every load. A status bar's fill has no path of its own: choose the bar, whose texture and colour
-- are the fill's.
--
-- An item can stand for several elements of the same kind (every party member's health bar, every action button's
-- hotkey): `paths` lists them all, and the editor and presets change them together. `kind` is what the element is
-- (Texture, FontString, StatusBar), for the selector's "Texture: ..." prefix. `loads` names a Blizzard addon that
-- loads on demand: the element exists only after it has. Party members, boss frames and target of target exist only
-- some of the time; whatever is missing gets its overrides as soon as it appears.
--
-- `unit` (or `units`, one per path) is the unit an area shows, for colours that follow it (class, health, power type,
-- reaction: Dynamic.lua). `type` says what an item is (Types.lua): a Name, a Hotkey, Frame Art, an Icon ... The look
-- can set a property on every element of a type at once, and on every type under it ("All Text", "Number").
--
-- Health and mana bars have three texts, and the game's Status Text option decides which are on screen: the centre
-- one in "Numeric value" and "Percentage" modes, left (percent) and right (number) in "Both".

local _, ns = ...

-- "Pattern%d" for each number from..to
local function family(pattern, from, to)
    local list = {}
    for i = from, to do list[#list + 1] = pattern:format(i) end
    return list
end

local function units(prefix, from, to) return family(prefix .. "%d", from, to) end

-- every button of the stock action bars, then `suffix` on each ("ActionButton1" .. ".Name")
local BUTTONS = {}
for _, bar in ipairs({
    { "ActionButton", 12 }, { "MultiBarBottomLeftButton", 12 }, { "MultiBarBottomRightButton", 12 },
    { "MultiBarRightButton", 12 }, { "MultiBarLeftButton", 12 }, { "MultiBar5Button", 12 }, { "MultiBar6Button", 12 },
    { "MultiBar7Button", 12 }, { "StanceButton", 10 }, { "PetActionButton", 10 },
}) do
    for i = 1, bar[2] do BUTTONS[#BUTTONS + 1] = bar[1] .. i end
end
local function buttons(suffix)
    local list = {}
    for i, name in ipairs(BUTTONS) do list[i] = name .. suffix end
    return list
end

-- The centre, left and right text of a health or mana bar, named the same way everywhere.
-- `paths` is one global, or a list of them (every party member, every boss).
local function barText(noun, side, paths)
    if type(paths) == "string" then paths = { paths } end
    return { kind = "FontString", type = "barText", label = noun .. " Text (" .. side .. ")", paths = paths }
end

local CHAT_WINDOWS = (Constants and Constants.ChatFrameConstants and Constants.ChatFrameConstants.MaxChatWindows)
    or NUM_CHAT_WINDOWS or 10

local P = "PlayerFrame.PlayerFrameContent.PlayerFrameContentMain."
local T = "TargetFrame.TargetFrameContent.TargetFrameContentMain."
local F = "FocusFrame.TargetFrameContent.TargetFrameContentMain."
local B = "Boss%dTargetFrame.TargetFrameContent.TargetFrameContentMain."
local PM = "PartyFrame.MemberFrame%d."

ns.CATALOG = {
    { area = "Unit Frame -> Player", unit = "player", items = {
        { kind = "StatusBar", type = "healthBar", label = "Health Bar", paths = { P .. "HealthBarsContainer.HealthBar" } },
        { kind = "Texture", type = "background", label = "Health Bar Background", paths = { P .. "HealthBarsContainer.HealthBar.Background" } },
        barText("Health", "centre", P .. "HealthBarsContainer.HealthBarText"),
        barText("Health", "left", P .. "HealthBarsContainer.LeftText"),
        barText("Health", "right", P .. "HealthBarsContainer.RightText"),
        { kind = "StatusBar", type = "powerBar", label = "Mana Bar", paths = { P .. "ManaBarArea.ManaBar" } },
        barText("Mana", "centre", P .. "ManaBarArea.ManaBar.ManaBarText"),
        barText("Mana", "left", P .. "ManaBarArea.ManaBar.LeftText"),
        barText("Mana", "right", P .. "ManaBarArea.ManaBar.RightText"),
        { kind = "FontString", type = "name", label = "Name", paths = { "PlayerName" } },
        { kind = "FontString", type = "level", label = "Level", paths = { "PlayerLevelText" } },
        { kind = "Texture", type = "unitFrameBorder", label = "Frame Art", paths = { "PlayerFrame.PlayerFrameContainer.FrameTexture" } },
        { kind = "Texture", type = "portrait", label = "Portrait", paths = { "PlayerFrame.PlayerFrameContainer.PlayerPortrait" } },
    } },
    { area = "Unit Frame -> Target", unit = "target", items = {
        { kind = "StatusBar", type = "healthBar", label = "Health Bar", paths = { T .. "HealthBarsContainer.HealthBar" } },
        barText("Health", "centre", T .. "HealthBarsContainer.HealthBarText"),
        barText("Health", "left", T .. "HealthBarsContainer.LeftText"),
        barText("Health", "right", T .. "HealthBarsContainer.RightText"),
        { kind = "StatusBar", type = "powerBar", label = "Mana Bar", paths = { T .. "ManaBar" } },
        barText("Mana", "centre", T .. "ManaBar.ManaBarText"),
        barText("Mana", "left", T .. "ManaBar.LeftText"),
        barText("Mana", "right", T .. "ManaBar.RightText"),
        { kind = "FontString", type = "name", label = "Name", paths = { T .. "Name" } },
        { kind = "FontString", type = "level", label = "Level", paths = { T .. "LevelText" } },
        { kind = "Texture", type = "unitFrameBorder", label = "Frame Art", paths = { "TargetFrame.TargetFrameContainer.FrameTexture" } },
        { kind = "Texture", type = "portrait", label = "Portrait", paths = { "TargetFrame.TargetFrameContainer.Portrait" } },
    } },
    { area = "Unit Frame -> Target of Target", unit = "targettarget", items = {
        { kind = "StatusBar", type = "healthBar", label = "Health Bar", paths = { "TargetFrameToT.HealthBar" } },
        { kind = "StatusBar", type = "powerBar", label = "Mana Bar", paths = { "TargetFrameToT.ManaBar" } },
        { kind = "FontString", type = "name", label = "Name", paths = { "TargetFrameToT.Name" } },
        { kind = "Texture", type = "unitFrameBorder", label = "Frame Art", paths = { "TargetFrameToT.FrameTexture" } },
        { kind = "Texture", type = "portrait", label = "Portrait", paths = { "TargetFrameToT.Portrait" } },
    } },
    { area = "Unit Frame -> Focus", unit = "focus", items = {
        { kind = "StatusBar", type = "healthBar", label = "Health Bar", paths = { F .. "HealthBarsContainer.HealthBar" } },
        { kind = "StatusBar", type = "powerBar", label = "Mana Bar", paths = { F .. "ManaBar" } },
        { kind = "FontString", type = "name", label = "Name", paths = { F .. "Name" } },
        { kind = "Texture", type = "unitFrameBorder", label = "Frame Art", paths = { "FocusFrame.TargetFrameContainer.FrameTexture" } },
        { kind = "Texture", type = "portrait", label = "Portrait", paths = { "FocusFrame.TargetFrameContainer.Portrait" } },
    } },
    { area = "Unit Frame -> Pet", unit = "pet", items = {
        { kind = "StatusBar", type = "healthBar", label = "Health Bar", paths = { "PetFrameHealthBar" } },
        barText("Health", "centre", "PetFrameHealthBarText"),
        barText("Health", "left", "PetFrameHealthBarTextLeft"),
        barText("Health", "right", "PetFrameHealthBarTextRight"),
        { kind = "StatusBar", type = "powerBar", label = "Mana Bar", paths = { "PetFrameManaBar" } },
        barText("Mana", "centre", "PetFrameManaBarText"),
        barText("Mana", "left", "PetFrameManaBarTextLeft"),
        barText("Mana", "right", "PetFrameManaBarTextRight"),
        { kind = "FontString", type = "name", label = "Name", paths = { "PetName" } },
        { kind = "Texture", type = "unitFrameBorder", label = "Frame Art", paths = { "PetFrameTexture" } },
        { kind = "Texture", type = "portrait", label = "Portrait", paths = { "PetPortrait" } },
    } },
    { area = "Unit Frame -> Party", units = units("party", 1, 4), items = {
        { kind = "StatusBar", type = "healthBar", label = "Health Bar", paths = family(PM .. "HealthBarContainer.HealthBar", 1, 4) },
        barText("Health", "centre", family(PM .. "HealthBarContainer.CenterText", 1, 4)),
        barText("Health", "left", family(PM .. "HealthBarContainer.LeftText", 1, 4)),
        barText("Health", "right", family(PM .. "HealthBarContainer.RightText", 1, 4)),
        { kind = "StatusBar", type = "powerBar", label = "Mana Bar", paths = family(PM .. "ManaBar", 1, 4) },
        barText("Mana", "centre", family(PM .. "ManaBar.CenterText", 1, 4)),
        barText("Mana", "left", family(PM .. "ManaBar.LeftText", 1, 4)),
        barText("Mana", "right", family(PM .. "ManaBar.RightText", 1, 4)),
        { kind = "FontString", type = "name", label = "Name", paths = family(PM .. "Name", 1, 4) },
        { kind = "Texture", type = "portrait", label = "Portrait", paths = family(PM .. "Portrait", 1, 4) },
    } },
    { area = "Unit Frame -> Boss", units = units("boss", 1, 5), items = {
        { kind = "StatusBar", type = "healthBar", label = "Health Bar", paths = family(B .. "HealthBarsContainer.HealthBar", 1, 5) },
        barText("Health", "centre", family(B .. "HealthBarsContainer.HealthBarText", 1, 5)),
        barText("Health", "left", family(B .. "HealthBarsContainer.LeftText", 1, 5)),
        barText("Health", "right", family(B .. "HealthBarsContainer.RightText", 1, 5)),
        { kind = "StatusBar", type = "powerBar", label = "Mana Bar", paths = family(B .. "ManaBar", 1, 5) },
        { kind = "FontString", type = "name", label = "Name", paths = family(B .. "Name", 1, 5) },
    } },
    { area = "Cast Bar -> Player", unit = "player", items = {
        { kind = "StatusBar", type = "castBar", label = "Bar", paths = { "PlayerCastingBarFrame" } },
        { kind = "FontString", type = "label", label = "Spell Name", paths = { "PlayerCastingBarFrame.Text" } },
        { kind = "FontString", type = "timer", label = "Cast Time", paths = { "PlayerCastingBarFrame.CastTimeText" } },
        { kind = "Texture", type = "icon", label = "Icon", paths = { "PlayerCastingBarFrame.Icon" } },
        { kind = "Texture", type = "barBorder", label = "Border", paths = { "PlayerCastingBarFrame.Border" } },
        { kind = "Texture", type = "glow", label = "Spark", paths = { "PlayerCastingBarFrame.Spark" } },
    } },
    { area = "Minimap", items = {
        { kind = "FontString", type = "location", label = "Zone Text", paths = { "MinimapZoneText" } },
        { kind = "Texture", type = "minimapBorder", label = "Border Ring", paths = { "MinimapCompassTexture" } },
        { kind = "FontString", type = "location", label = "Coordinates", paths = { "MinimapCluster.MinimapContainer.PlayerCoords.CoordText" } },
        { kind = "FontString", type = "timer", label = "Clock Text", paths = { "TimeManagerClockTicker" }, loads = "Blizzard_TimeManager" },
    } },
    -- the buttons' texts by their global names ($parentHotKey ...), which every kind of button has wherever its
    -- template puts the text
    { area = "Action Bars", items = {
        { kind = "FontString", type = "hotkey", label = "Hotkey", paths = buttons("HotKey") },
        { kind = "FontString", type = "count", label = "Count", paths = buttons("Count") },
        { kind = "FontString", type = "label", label = "Macro Name", paths = buttons("Name") },
        { kind = "Texture", type = "icon", label = "Icon", paths = buttons(".icon") },
        { kind = "Texture", type = "buttonBorder", label = "Button Art", paths = buttons(".NormalTexture") },
        { kind = "Texture", type = "iconBorder", label = "Border", paths = buttons(".Border") },
    } },
    { area = "Chat", items = {
        { kind = "Texture", type = "background", label = "Background", paths = family("ChatFrame%d.Background", 1, CHAT_WINDOWS) },
        { kind = "FontString", type = "label", label = "Tab Text", paths = family("ChatFrame%dTab.Text", 1, CHAT_WINDOWS) },
        { kind = "Texture", type = "tab", label = "Tab (left)", paths = family("ChatFrame%dTab.Left", 1, CHAT_WINDOWS) },
        { kind = "Texture", type = "tab", label = "Tab (middle)", paths = family("ChatFrame%dTab.Middle", 1, CHAT_WINDOWS) },
        { kind = "Texture", type = "tab", label = "Tab (right)", paths = family("ChatFrame%dTab.Right", 1, CHAT_WINDOWS) },
    } },
    { area = "Tooltip", items = {
        { kind = "StatusBar", type = "healthBar", label = "Health Bar", paths = { "GameTooltip.StatusBar" } },
        { kind = "FontString", type = "title", label = "First Line", paths = { "GameTooltipTextLeft1" } },
        { kind = "FontString", type = "body", label = "Second Line", paths = { "GameTooltipTextLeft2" } },
    } },
    { area = "Messages", items = {
        { kind = "FontString", type = "title", label = "Objective Tracker Title", paths = { "ObjectiveTrackerFrame.Header.Text" } },
        { kind = "Texture", type = "background", label = "Objective Tracker Header", paths = { "ObjectiveTrackerFrame.Header.Background" } },
        { kind = "FontString", type = "location", label = "Zone Name (on entering)", paths = { "ZoneTextString" } },
        { kind = "FontString", type = "location", label = "Subzone Name (on entering)", paths = { "SubZoneTextString" } },
    } },
}

-- The unit the i-th element of an item in `group` shows, or nil.
function ns.unitOf(group, i)
    if group.units then return group.units[i] end
    return group.unit
end

--------------------------------------------------------------------------------
-- The catalog module: the one way in and out of ns.CATALOG
--------------------------------------------------------------------------------
-- Everything that adds to the catalog or reads it goes through here, so what is derived from it (a path's group and
-- item, its type, its unit) is dropped by the add that changes it and never by a caller remembering to. An item goes
-- in complete: its `picked` flag (Types.lua typeOf: a picked element is in no type) is part of what it is when it
-- arrives, because the first thing that sees it may already be reconciling its look.
--
--   barText(noun, side, paths)   one text of a bar (centre, left or right); paths is one global or a list
--   add(group)         a new group, { area, unit, items = { item ... } }
--   join(area, item)   an item into the group of that area (made if there is none): the "Picked" list
--   each()             for group, item in Catalog.each(): every item, in catalog order
--   find(path)         the group and item a path belongs to, or nil
--   info()             path -> { label, kind, type, unit } for every path (read it, never write it)
--   pathsUnder(t)      path -> true for t and every type under it (shared; read it, never write it)
--   itemsUnder(t)      the items of those types, in catalog order (shared; read it, never write it)
--
-- Needs nothing else loaded while the data is read or added to (tools/test_catalog.lua loads this file alone).
-- info, pathsUnder and itemsUnder read ns.typeOf when first asked, and the last two also read Types.chain (Types.lua).
-- A look and the type menu ask once per type, so the sets are kept until the next add instead of walked again.

local Catalog = {}
ns.Catalog = Catalog
Catalog.barText = barText

-- Derived from ns.CATALOG and dropped by the next add: path index, per-path info, and which paths and items
-- sit under each type.
local byPath, infos, underPaths, underItems

local function index()
    if not byPath then
        byPath = {}
        for _, group in ipairs(ns.CATALOG) do
            for _, item in ipairs(group.items) do
                for i, path in ipairs(item.paths) do
                    if not byPath[path] then byPath[path] = { group = group, item = item, i = i } end
                end
            end
        end
    end
    return byPath
end

local function dropDerived()
    byPath, infos, underPaths, underItems = nil, nil, nil, nil
end

function Catalog.add(group)
    ns.CATALOG[#ns.CATALOG + 1] = group
    dropDerived()
    return group
end

function Catalog.join(area, item)
    for _, group in ipairs(ns.CATALOG) do
        if group.area == area then
            table.insert(group.items, item)
            dropDerived()
            return group
        end
    end
    return Catalog.add({ area = area, items = { item } })
end

function Catalog.each()
    local g, i = 1, 0
    return function()
        while ns.CATALOG[g] do
            i = i + 1
            local item = ns.CATALOG[g].items[i]
            if item then return ns.CATALOG[g], item end
            g, i = g + 1, 0
        end
    end
end

function Catalog.find(path)
    local entry = index()[path]
    if entry then return entry.group, entry.item end
end

function Catalog.info()
    if not infos then
        infos = {}
        for path, entry in pairs(index()) do
            local item = entry.item
            infos[path] = {
                label = item.label, kind = item.kind, type = ns.typeOf(item), unit = ns.unitOf(entry.group, entry.i),
            }
        end
    end
    return infos
end

-- One walk fills both. A path belongs to the first item that names it, as info does; an item belongs to its type
-- and every type above that. Empty answers are one shared table each, so a miss does not allocate.
local NO_PATHS, NO_ITEMS = {}, {}

local function typeIndex()
    if underPaths then return end
    underPaths, underItems = {}, {}
    local seen = {}
    for _, group in ipairs(ns.CATALOG) do
        for _, item in ipairs(group.items) do
            local typ = ns.typeOf(item)
            local chain = typ and ns.Types.chain(typ)
            if chain and chain[1] then
                local fresh = {}
                for _, path in ipairs(item.paths) do
                    if not seen[path] then
                        seen[path] = true
                        fresh[#fresh + 1] = path
                    end
                end
                for i = 1, #chain do
                    local ancestor = chain[i]
                    local items = underItems[ancestor]
                    if not items then
                        items = {}
                        underItems[ancestor] = items
                    end
                    items[#items + 1] = item
                    if fresh[1] then
                        local set = underPaths[ancestor]
                        if not set then
                            set = {}
                            underPaths[ancestor] = set
                        end
                        for f = 1, #fresh do set[fresh[f]] = true end
                    end
                end
            else
                for _, path in ipairs(item.paths) do seen[path] = true end
            end
        end
    end
end

function Catalog.pathsUnder(t)
    typeIndex()
    return underPaths[t] or NO_PATHS
end

function Catalog.itemsUnder(t)
    typeIndex()
    return underItems[t] or NO_ITEMS
end
