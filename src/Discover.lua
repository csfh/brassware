-- The minimap buttons of addons that are not ours: Brassware.others() finds them so the flyout can list them under our
-- own entries (Flyout.lua). Listing touches nothing of theirs: a row copies the button's icon and, when clicked, runs
-- the button's own click script. The one place this file changes another addon's frame is tucking (below): it moves a
-- button under a see-through frame (shown, alpha 0, its mouse off), and hooks that button's SetParent to keep it there.
--
-- Two sources, looked at every time the flyout opens (buttons are made at any point after login):
--   * LibDBIcon-1.0, when some addon carries it: its list of buttons, which needs no guessing;
--   * the minimap's own children, kept to those whose name reads as a minimap button (the patterns below), which
--     catches the hand-made ones. Blizzard's own buttons are left out by name (the game's globals), and the pins that
--     map addons draw on the minimap by theirs.
-- A button counts only if it has a name, is shown, and is neither forbidden nor protected.
--
-- Its row's name is found, not kept in a table: the title its addon gives itself in its toc (looked up by the button's
-- name), else the label its LibDBIcon data object carries, else its name pulled apart into words.
--
-- Once the flyout lists them, the originals on the rim can go (Brassware.tuck, below, which Minimap.lua calls while
-- Brassware's own button is on the screen): a real, small button with a click script is moved under a see-through frame (shown, not hidden: a menu its addon opens from it
-- needs a visible owner; the button's own mouse is turned off, and given back).
-- Moving the parent is all that is done: the button keeps its shown flag and its anchors, so its addon's own Show and
-- Hide still mean what they did, and it goes back where it was. Anything that is not clearly a rim button stays.
--
--   Brassware.others()    { { id, name, title, frame, icon, atlas, coords, onClick, tooltip }, ... } by title
--   Brassware.tuck(on)    take the listed buttons off the rim (on) or give them back
--   Brassware.collect()   look again, and take in any that are new (while tucking)
--   Brassware.isTucked(button)

local _, Brassware = ...

local QUESTION_MARK = "Interface\\Icons\\INV_Misc_QuestionMark"

-- A child of the minimap is a button when its name has one of these.
local BUTTON_NAMES = { "MinimapButton", "MinimapFrame", "MinimapIcon", "[-_]Minimap[-_]", "Minimap$" }
-- ...unless it starts with one of these: the pins of map addons are children of the minimap too.
local PIN_NAMES = { "^HandyNotes", "^TomTom", "^HereBeDragons", "^Questie", "^GatherMate", "^EasyFind", "^[Pp]in" }
-- The stem is the name without these endings.
local STEM_ENDINGS = { "MinimapButton", "MinimapIcon", "MinimapFrame", "Minimap" }
-- A texture whose file name has one of these is the button's frame, not its icon.
local FRAME_ART = { "border", "background", "highlight", "tracking" }
-- Where the icon is drawn, best first: a hand-made button puts its round background below its icon, and its border
-- above it. The client may give a texture as a file id, so the layer is the first thing to go by, not the name.
local ICON_LAYERS = { "ARTWORK", "BORDER", "BACKGROUND" }

local MIN_SIZE, MAX_SIZE = 8, 64 -- a rim button is about 31 wide: anything else is not taken off the rim
local MAX_FIGHTS, FIGHT_WINDOW = 10, 1 -- more moves than this in this many seconds and the button is let go

local active = false -- tucking is on
local holder         -- the shown, see-through (alpha 0) frame tucked buttons sit under
local moving = false -- we are the one moving a button: its hook is to stay out of it
local tucked = {}    -- button -> { parent, level, strata, name, title, fights, since }
local released = {}  -- buttons left alone for good: let go, or unmovable
local guarded = {}   -- buttons we have hooked SetParent on

local function matchesAny(text, patterns)
    for _, pattern in ipairs(patterns) do
        if text:find(pattern) then return true end
    end
    return false
end

local function nameOf(frame)
    local name = frame.GetName and frame:GetName()
    if type(name) == "string" and name ~= "" then return name end
    return nil
end

local function usable(frame)
    if type(frame) ~= "table" or not frame.GetName then return false end
    if frame.IsForbidden and frame:IsForbidden() then return false end
    if frame.IsProtected and (frame:IsProtected()) then return false end
    return frame:IsShown() and true or false
end

-- Is this child of the minimap an addon's button by its name?
local function looksLikeButton(name)
    if name:find("^Brassware") then return false end
    if name:find("^LibDBIcon10_") then return true end
    if name:find("%d$") then return false end -- pools of pins and markers are numbered; a button is not
    if issecurevariable and issecurevariable(_G, name) then return false end -- a global of Blizzard's
    if matchesAny(name, PIN_NAMES) then return false end
    return matchesAny(name, BUTTON_NAMES)
end

-- The button's name without the library's prefix and the endings that say it is a minimap button.
local function stemOf(name)
    local stem = name:gsub("^LibDBIcon10_", "")
    stem = stem:gsub("[-_]Minimap[-_].*$", "")
    for _, ending in ipairs(STEM_ENDINGS) do
        local stripped = stem:gsub(ending .. "$", "")
        if stripped ~= stem then
            stem = stripped
            break
        end
    end
    stem = stem:gsub("[-_%s]+$", "")
    if stem == "" then return name end
    return stem
end


-- A version after the name ("Questie v12.16.0", "Foo (v1.2)", "Bar 1.2.3") is not part of it. A number with no dot and
-- no v ("Route 66") is, and a title that is nothing but a version is left as it is.
local function withoutVersion(text)
    local stripped = text
    stripped = stripped:gsub("%s*[%(%[]%s*[vV]?%d[%w%.%-_]*%s*[%)%]]$", "")
    stripped = stripped:gsub("%s+[vV]%d[%w%.%-_]*$", "")
    stripped = stripped:gsub("%s+%d+%.%d[%w%.%-_]*$", "")
    if stripped == "" then return text end
    return stripped
end

-- A name or a title as plain text: colour codes, inline textures and atlases taken out, spaces tidied, a trailing
-- version taken off. nil if nothing is left (or if it was not text at all).
local function clean(text)
    if type(text) ~= "string" then return nil end
    text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[%w_]+:", ""):gsub("|r", "")
    text = text:gsub("|T.-|t", ""):gsub("|A.-|a", "")
    text = text:gsub("%s+", " ")
    text = text:match("^%s*(.-)%s*$")
    if text == "" then return nil end
    return withoutVersion(text)
end

-- CamelCase and underscores as words: ForeverDungeonJournal -> Forever Dungeon Journal, ATTButton -> ATT Button.
local function words(text)
    text = text:gsub("[-_]+", " ")
    text = text:gsub("(%l)(%u)", "%1 %2")
    text = text:gsub("(%u)(%u%l)", "%1 %2")
    text = text:gsub("%s+", " ")
    return (text:match("^%s*(.-)%s*$"))
end

local titles = {} -- a name tried as an addon's name -> its toc title, or false: a title does not change in a session

local function titleOf(metadata, candidate)
    local known = titles[candidate]
    if known ~= nil then return known or nil end
    -- Most of the names tried are no addon's folder, and a client may answer that with an error instead of nil. Here
    -- that is the expected answer ("no title"), not a fault, and it must never stop the flyout from opening.
    local ok, value = pcall(metadata, candidate, "Title")
    local title = ok and clean(value) or nil
    titles[candidate] = title or false
    return title
end

-- The title the owning addon gives itself in its toc, found by trying the button's names as addon names.
local function addonTitle(candidates)
    local metadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    if not metadata then return nil end
    for _, candidate in ipairs(candidates) do
        local title = titleOf(metadata, candidate)
        if title then return title end
    end
    return nil
end

-- What a row calls a button: the owning addon's own title, else the label its data object carries (LibDBIcon keeps
-- the object on the button), else its name in words. `key` is the name the library lists it by, if it did.
local function nameFor(button, name, key)
    local stem = stemOf(key or name)
    local candidates, seen = {}, {}
    for _, candidate in ipairs({ key or "", (name:gsub("^LibDBIcon10_", "")), stem }) do
        if candidate ~= "" and not seen[candidate] then
            seen[candidate] = true
            candidates[#candidates + 1] = candidate
        end
    end
    local data = button.dataObject
    return addonTitle(candidates) or clean(type(data) == "table" and data.label) or words(stem)
end

-- What a texture region shows: a file (path or id) or an atlas, and how it is cropped.
local function look(region)
    if type(region) ~= "table" or not region.GetObjectType or region:GetObjectType() ~= "Texture" then return nil end
    local texture = region.GetTexture and region:GetTexture()
    local atlas = region.GetAtlas and region:GetAtlas()
    if type(atlas) ~= "string" or atlas == "" then atlas = nil end
    if texture == nil and atlas == nil then return nil end
    local coords
    if region.GetTexCoord then
        local values = { region:GetTexCoord() }
        if #values == 4 or #values == 8 then coords = values end
    end
    -- the file's path, for judging it by name, when the client gives it for a texture it shows by id
    local path = region.GetTextureFilePath and region:GetTextureFilePath()
    if type(path) ~= "string" then path = type(texture) == "string" and texture or nil end
    return { icon = texture, atlas = atlas, coords = coords, path = path }
end

local function isFrameArt(shown)
    if not shown.path then return false end
    local file = shown.path:match("[^\\/]+$") or shown.path
    return matchesAny(file:lower(), FRAME_ART)
end

-- The button's icon: the one the library keeps in `.icon`, or else the first texture on the artwork layer (then the
-- border, then the background layer) that is not by its name the button's frame. Highlight and overlay are never it.
local function iconOf(button)
    local direct = look(button.icon)
    if direct then return direct end
    if not button.GetRegions then return nil end
    local regions = { button:GetRegions() }
    for _, wanted in ipairs(ICON_LAYERS) do
        for _, region in ipairs(regions) do
            if type(region) == "table" and region.GetDrawLayer and region:GetDrawLayer() == wanted then
                local shown = look(region)
                if shown and not isFrameArt(shown) then return shown end
            end
        end
    end
    return nil
end

-- A click on the row does what a click on the button does: its own script, as the game would have run it.
-- (a plain Frame has no OnClick script and no Click method: asking would raise, so it is asked first, and a script is
-- looked for in the order a click would reach it.)
local function scriptOf(button, name)
    if not button.GetScript then return nil end
    if button.HasScript and not button:HasScript(name) then return nil end
    local ok, script = pcall(button.GetScript, button, name)
    return ok and script or nil
end

local function clickOf(button)
    return function(mouseButton)
        local onClick = scriptOf(button, "OnClick")
        if onClick then
            Brassware.callGuarded(onClick, button, mouseButton, false)
            return
        end
        for _, name in ipairs({ "OnMouseUp", "OnMouseDown" }) do
            local script = scriptOf(button, name)
            if script then
                Brassware.callGuarded(script, button, mouseButton)
                return
            end
        end
        if button.Click then button:Click(mouseButton) end
    end
end

local function entryFor(button, name, title)
    local shown = iconOf(button) or { icon = QUESTION_MARK }
    local data = button.dataObject -- LibDBIcon keeps the addon's data object on its button
    local tooltip
    if type(data) == "table" and type(data.OnTooltipShow) == "function" then
        tooltip = function(tip) data.OnTooltipShow(tip) end
    end
    return {
        id = "frame:" .. name, name = name, title = title, frame = button,
        icon = shown.icon, atlas = shown.atlas, coords = shown.coords, onClick = clickOf(button), tooltip = tooltip,
    }
end

function Brassware.others()
    local list, seen = {}, {}
    -- `key` is the name LibDBIcon lists the button by; `title` is given for a button already tucked (named before)
    local function add(button, name, key, title)
        if seen[button] or not usable(button) then return end
        seen[button] = true
        list[#list + 1] = entryFor(button, name, title or nameFor(button, name, key))
    end

    local stub = rawget(_G, "LibStub")
    local library = stub and stub("LibDBIcon-1.0", true)
    if library and library.GetButtonList and library.GetMinimapButton then
        for _, key in ipairs(library:GetButtonList() or {}) do
            local button = library:GetMinimapButton(key)
            if button then add(button, nameOf(button) or ("LibDBIcon10_" .. key), key) end
        end
    end

    if Minimap and Minimap.GetChildren then
        for _, child in ipairs({ Minimap:GetChildren() }) do
            local name = type(child) == "table" and not (child.IsForbidden and child:IsForbidden()) and nameOf(child)
            if name and looksLikeButton(name) then add(child, name) end
        end
    end

    -- the ones taken off the rim are no longer children of the minimap: they are kept in mind
    for button, record in pairs(tucked) do add(button, record.name, nil, record.title) end

    table.sort(list, Brassware.byTitle)
    return list
end

--------------------------------------------------------------------------------
-- Taking them off the rim
--------------------------------------------------------------------------------

local function tuckable(button)
    if released[button] then return false end
    local kind = button:GetObjectType()
    if kind ~= "Button" and kind ~= "CheckButton" then return false end
    local width = button:GetWidth()
    if type(width) ~= "number" or width < MIN_SIZE or width > MAX_SIZE then return false end
    return button:GetScript("OnClick") ~= nil or button:GetScript("OnMouseUp") ~= nil
end

-- Back where its addon last had it, with the strata and level it had.
local function untuck(button)
    local record = tucked[button]
    if not record then return end
    tucked[button] = nil
    button:SetParent(record.parent or Minimap)
    if record.mouse ~= nil and button.EnableMouse then button:EnableMouse(record.mouse) end
    button:SetFrameStrata(record.strata)
    button:SetFrameLevel(record.level)
end

-- An addon that puts its button back at once, again and again, is not to be argued with: it is let go.
local function release(button)
    released[button] = true
    untuck(button)
end

-- Its addon moves a tucked button: it goes straight back under the holder, and when it is given back it goes
-- where the addon last put it.
local function guard(button)
    if guarded[button] then return end
    guarded[button] = true
    hooksecurefunc(button, "SetParent", function(self, parent)
        local record = tucked[self]
        if not record or moving or parent == holder then return end
        record.parent = parent
        local now = GetTime and GetTime() or 0
        if now - record.since > FIGHT_WINDOW then record.since, record.fights = now, 0 end
        record.fights = record.fights + 1
        if record.fights > MAX_FIGHTS then
            release(self)
            return
        end
        moving = true
        self:SetParent(holder)
        moving = false
    end)
end

local function tuck(entry)
    local button = entry.frame
    if tucked[button] or not hooksecurefunc or not tuckable(button) then return end
    -- The holder is SHOWN and see-through, not hidden: a menu an addon opens from its tucked button (the game's menu
    -- closes itself when its owner is not visible) must have a visible owner. The buttons cannot be clicked there.
    holder = holder or CreateFrame("Frame", nil, UIParent)
    holder:SetAlpha(0)
    holder:Show()
    local record = {
        parent = button:GetParent(), level = button:GetFrameLevel(), strata = button:GetFrameStrata(),
        name = entry.name, title = entry.title, fights = 0, since = 0,
        mouse = button.IsMouseEnabled and (button:IsMouseEnabled() and true or false) or nil,
    }
    guard(button)
    button:SetParent(holder)
    if button:GetParent() ~= holder then
        released[button] = true -- its addon keeps it where it is (it has made SetParent do nothing): leave it
        return
    end
    if button.EnableMouse then button:EnableMouse(false) end
    tucked[button] = record
end

function Brassware.collect()
    if not active then return end
    for _, entry in ipairs(Brassware.others()) do tuck(entry) end
end

function Brassware.tuck(on)
    active = on and true or false
    if active then
        Brassware.collect()
        return
    end
    local all = {}
    for button in pairs(tucked) do all[#all + 1] = button end
    for _, button in ipairs(all) do untuck(button) end
end

function Brassware.isTucked(button) return tucked[button] ~= nil end
