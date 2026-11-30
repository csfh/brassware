-- Editor: Atelier's page in the game's Settings (Options > AddOns > Atelier, or /atelier, /atl).
--
-- At the top, the preset: None (nothing overridden), a built-in, or one of yours. Choosing one shows exactly that look;
-- "(edited)" says the look differs from it. Save puts the look into the chosen preset (yours only), Save as makes a
-- new one. Everything you change shows at once and is kept (across reloads too), whether saved in a preset or not.
--
-- Below, tabs (Tabs.lua):
--   Studio    a stage with a sample of a whole frame an addon offered (Atelier.Template, Studio.lua): click a part to
--             edit it, and the properties are under the stage
--   Elements  one catalog element at a time, "Texture: Unit Frame -> Player -> Health Bar", and its properties
--             ("Pick element" in the header, Picker.lua, closes the page, lets you point at anything on screen, and opens
--             it again here with that element chosen; picked elements are listed under "Picked")
--   Types     one type at a time ("All Text", "Number -> Hotkey"), and its properties
--   Presets   every preset, with Apply, Duplicate, Rename and Delete (PresetList.lua)
--   Media     everything registered with LibSharedMedia (Atelier.lua)
-- The properties are one editor (the inspector) that moves to the tab shown: an element chosen on Studio or Elements is
-- the same one on both, a type chosen on Types stays there. Studio shows an element only if it is a part of the sample.
--
-- A type's page sets a property on every element of that type at once, and on every type under it; a value a type
-- above sets shows unticked, with that type named. Size, position, scale and visibility are an element's own only.
--
-- Choosing an element shows its properties. Nothing about an element is touched unless the look sets it: every
-- property row has an Override box (the element's own override, which wins over its types); a value from a type shows
-- unticked, with the type named. Ticking takes the value shown as the override (so nothing changes until you change
-- it), clearing it falls back to its types, else to the original. Each override sets only its own value. Copy takes the
-- element's own overrides; Paste puts them on another element of the same kind. Reset removes the element's own
-- overrides.
--
-- One catalog item can stand for many elements (every party member's health bar, every action button's hotkey). They
-- are changed together: the page shows the first one on screen, and every change goes to all of them, put on as soon
-- as each appears. A colour that follows a unit follows each element's own unit.

local _, ns = ...
local Editor = {}
ns.Editor = Editor

local L = ns.Layout
local PAD = L.GROUP
local BOX_INSET, BOX_SEAM = L.INSET, 8 -- the tab box: padding inside its border, seam inset from the tab's sides
local BOX_FILL = { 0.05, 0.05, 0.06 }
local BOX_LINES = { { 0.43, 0.34, 0.22 }, { 0.30, 0.24, 0.16 } } -- outer, inner: the tabs' bronze
local PRESET_WIDTH, NAME_INSET = 260, 5 -- the preset chooser; an edit box's art starts NAME_INSET left of its frame (InputBoxTemplate)
local PICK_WIDTH = 110 -- the Pick element button in the header
local MODE_WIDTH = 150 -- the colour's Fixed/Follows dropdown, with the swatch after it
local NUMBER_WIDTH = 120 -- a number control: box, minus, plus
local SCROLLBAR = 24 -- what a scroll frame leaves on its right for its bar
local ROW = 28
local CHECK_X, LABEL_X, CONTROL_X = 0, 28, 172 -- (the label's width is CONTROL_X - LABEL_X - GAP)
local KIND_PREFIX = { Texture = "Texture", StatusBar = "Texture", FontString = "Text", Frame = "Frame" }

local panel, category, tabs
local reload -- (below)
local pendingTab -- a tab asked for (openTab) before the page was shown
local memory = {} -- the choices made: { item, group } on Studio/Elements, { type } on Types
local current, currentPath, currentItem, currentArea
local currentType -- a type's page (current is then the first element of it on screen, for reading values)
local clipboard -- { kind, label, props }

local BLEND_MODES = { { "BLEND", "Blend" }, { "ADD", "Add" }, { "MOD", "Modulate" }, { "ALPHAKEY", "Alpha key" },
    { "DISABLE", "Opaque" } }
local ALIGNMENTS = { { "LEFT", "Left" }, { "CENTER", "Centre" }, { "RIGHT", "Right" } }
local OUTLINES = { { "", "None" }, { "OUTLINE", "Outline" }, { "THICKOUTLINE", "Thick outline" },
    { "MONOCHROME", "Monochrome" }, { "OUTLINE, MONOCHROME", "Outline, monochrome" } }

local function say(text) print("|cffffd100Atelier:|r " .. text) end

local function selectorLabel(group, item)
    local text = ("%s: %s -> %s"):format(KIND_PREFIX[item.kind] or item.kind or "?", group.area, item.label)
    if #item.paths > 1 then text = text .. (" (x%d)"):format(#item.paths) end
    return text
end

-- A value for the i-th element of the current item: a colour that follows a unit follows that element's unit.
local function retarget(value, group, i)
    if ns.Dynamic.isDynamic(value) then
        local unit = ns.unitOf(group, i)
        return unit and { mode = value.mode, unit = unit } or nil
    end
    return value
end

local function anyPath(item, test)
    for _, path in ipairs(item and item.paths or {}) do if test(path) then return true end end
    return false
end

local function hasOwn(path) return next(ns.Store.own(path)) ~= nil end

-- The element the page shows for an item: the first one on screen (else the first, to name it).
local function primary(item)
    for _, path in ipairs(item.paths) do
        local object = ns.Store.element(path)
        if object then return path, object end
    end
    return item.paths[1], nil
end

--------------------------------------------------------------------------------
-- Controls, pooled by kind: rebuilding the page after each change makes nothing new
--------------------------------------------------------------------------------

local pools, used = {}, {}

local function acquire(kind, make)
    pools[kind] = pools[kind] or {}
    local item = table.remove(pools[kind]) or make()
    item.poolKind = kind
    used[#used + 1] = item
    item:Show()
    return item
end

local function releaseAll()
    for _, item in ipairs(used) do
        item:Hide()
        item:ClearAllPoints()
        table.insert(pools[item.poolKind], item)
    end
    used = {}
end

local function button(parent, width, text)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width, L.CONTROL)
    b:SetText(text or "")
    return b
end

local function makeRow()
    local row = CreateFrame("Frame", nil, panel.content)
    row:SetHeight(ROW)
    row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    row.check:SetSize(24, 24)
    row.check:SetPoint("LEFT", CHECK_X, 0)
    row.label = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    row.label:SetPoint("LEFT", LABEL_X, 0)
    row.label:SetWidth(CONTROL_X - LABEL_X - L.GAP)
    row.label:SetJustifyH("LEFT")
    row.hint = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    row.hint:SetPoint("RIGHT", row, "RIGHT", -L.GAP, 0)
    row.hint:SetJustifyH("RIGHT")
    return row
end

local function makeNote()
    local f = CreateFrame("Frame", nil, panel.content)
    f.text = f:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    f.text:SetPoint("TOPLEFT")
    f.text:SetPoint("RIGHT")
    f.text:SetJustifyH("LEFT")
    f.text:SetWordWrap(true)
    return f
end

local function makeNumber()
    local n = CreateFrame("Frame", nil, panel.content)
    n:SetSize(NUMBER_WIDTH, L.CONTROL)
    n.box = CreateFrame("EditBox", nil, n, "InputBoxTemplate")
    n.box:SetSize(56, 20)
    n.box:SetPoint("LEFT", NAME_INSET, 0) -- (so its art, not its frame, starts at the control's x)
    n.box:SetAutoFocus(false)
    n.minus = button(n, 24, "-")
    n.minus:SetPoint("LEFT", n.box, "RIGHT", L.GAP / 2, 0)
    n.plus = button(n, 24, "+")
    n.plus:SetPoint("LEFT", n.minus, "RIGHT", L.GAP / 2, 0)
    n.box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    n.box:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
        local value = tonumber(self:GetText())
        if value and n.onSet then n.onSet(value) end
    end)
    n.minus:SetScript("OnClick", function() if n.value and n.onSet then n.onSet(n.value - n.step) end end)
    n.plus:SetScript("OnClick", function() if n.value and n.onSet then n.onSet(n.value + n.step) end end)
    return n
end

local function makeSwatch()
    local s = CreateFrame("Button", nil, panel.content, "BackdropTemplate")
    s:SetSize(44, 20)
    s:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    s:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
    return s
end

local function makeCheck()
    local c = CreateFrame("CheckButton", nil, panel.content, "UICheckButtonTemplate")
    c:SetSize(24, 24)
    return c
end

local function makeDropdown()
    local d = CreateFrame("DropdownButton", nil, panel.content, "WowStyle1DropdownTemplate")
    d:SetWidth(240)
    d:SetSelectionText(function() return d.text or "" end)
    return d
end

--------------------------------------------------------------------------------
-- The page
--------------------------------------------------------------------------------

local rebuild, y

local function overridden(key)
    if currentType then return ns.Store.typeValues(currentType)[key] ~= nil end
    return ns.Store.own(currentPath)[key] ~= nil
end

-- the value a row shows: what the look puts there (own override, or a type's value), else what the game has now
local function valueOf(key)
    local value
    if currentType then value = ns.Store.typeValue(currentType, key) else value = ns.Store.props(currentPath)[key] end
    if value ~= nil then return value end
    return current and ns.Store.get(current, key)
end

-- One own value of the type shown, or one own override on every element of the current item (nil removes it), shown
-- at once and kept.
local function setAll(key, value)
    if currentType then
        ns.Store.setType(currentType, key, value)
        return
    end
    for i, path in ipairs(currentItem.paths) do
        if value == nil then
            ns.Store.setOwn(path, key, nil)
        else
            local v = retarget(value, currentArea, i)
            if v ~= nil then ns.Store.setOwn(path, key, v) end
        end
    end
end

local function set(key, value)
    if not panel.inspector:IsVisible() or not (currentPath or currentType) then return end -- a colour picker answering late
    setAll(key, value)
    rebuild()
end

local function toggleOverride(key, on)
    if on then
        local value = valueOf(key)
        if value == nil then
            say("the game does not report this value, so it cannot be taken as a starting point.")
        else
            set(key, value)
            return
        end
    else
        setAll(key, nil)
    end
    rebuild()
end

-- Where a row's value comes from when it is not the page's own: the type above that sets it.
local function source(key)
    if currentType then
        local value, from = ns.Store.typeValue(currentType, key)
        if value ~= nil and from ~= currentType then return "from " .. ns.Types.get(from).label end
    elseif currentPath then
        local from = ns.Store.source(currentPath, key)
        if from then return "from type: " .. ns.Types.get(from).label end
    end
    return ""
end

local function note(text, color)
    local n = acquire("note", makeNote)
    n:SetPoint("TOPLEFT", 0, -y)
    n:SetPoint("RIGHT", panel.content, "RIGHT")
    n.text:SetText(color and (color .. text .. "|r") or text)
    local height = math.max(18, (n.text:GetStringHeight() or 12) + 6)
    n:SetHeight(height)
    y = y + height
end

-- A property row: the Override box and label, and the control `build(row, enabled)` puts after them.
local function propertyRow(key, text, build, enabled)
    local row = acquire("row", makeRow)
    row:SetPoint("TOPLEFT", 0, -y)
    row:SetPoint("RIGHT", panel.content, "RIGHT")
    y = y + ROW
    local on = overridden(key)
    row.label:SetText(text)
    row.label:SetFontObject(on and "GameFontHighlight" or "GameFontDisable")
    row.hint:SetText(on and "" or source(key))
    row.check:SetChecked(on)
    row.check:SetEnabled(enabled ~= false)
    row.check:SetScript("OnClick", function(self) toggleOverride(key, self:GetChecked()) end)
    build(row, on and enabled ~= false)
end

local function at(row, control, x)
    control:SetParent(row)
    control:SetPoint("LEFT", row, "LEFT", x or CONTROL_X, 0)
end

local function number(row, x, value, step, enabled, onSet)
    local n = acquire("number", makeNumber)
    at(row, n, x)
    n.value, n.step, n.onSet = value, step, onSet
    n.box:SetText(value and tostring(math.floor(value * 100 + 0.5) / 100) or "?")
    n.box:SetEnabled(enabled)
    n.minus:SetEnabled(enabled and value ~= nil)
    n.plus:SetEnabled(enabled and value ~= nil)
    return n
end

-- A colour swatch at x on a row that opens the colour picker: get() is the colour now, onSet(colour) takes a new one.
local function swatch(row, x, get, enabled, onSet)
    local s = acquire("swatch", makeSwatch)
    at(row, s, x)
    local c = get()
    if type(c) == "table" and c.r then s:SetBackdropColor(c.r, c.g, c.b, c.a or 1) else s:SetBackdropColor(0, 0, 0, 0) end
    s:SetEnabled(enabled)
    s:SetAlpha(enabled and 1 or 0.5)
    s:SetScript("OnClick", function()
        local now = get()
        local start = type(now) == "table" and now.r and now or { r = 1, g = 1, b = 1, a = 1 }
        local function apply()
            local r, g, b = ColorPickerFrame:GetColorRGB()
            local a = ColorPickerFrame.GetColorAlpha and ColorPickerFrame:GetColorAlpha() or 1
            onSet({ r = r, g = g, b = b, a = a })
        end
        ColorPickerFrame:SetupColorPickerAndShow({
            r = start.r, g = start.g, b = start.b, opacity = start.a or 1, hasOpacity = true,
            swatchFunc = apply, opacityFunc = apply,
            cancelFunc = function() onSet({ r = start.r, g = start.g, b = start.b, a = start.a }) end,
        })
    end)
end

local function colorControl(key, text, dynamic)
    local unit
    if dynamic and currentArea then
        for i, path in ipairs(currentItem.paths) do
            if path == currentPath then unit = ns.unitOf(currentArea, i) end
        end
    end
    local modes = dynamic and (unit ~= nil or currentType ~= nil)
    propertyRow(key, text, function(row, enabled)
        local now = valueOf(key)
        local x = CONTROL_X
        if modes then -- a choice of fixed colour or one that follows the unit (on a type: each element's own)
            local d = acquire("dropdown", makeDropdown)
            d:SetWidth(MODE_WIDTH)
            at(row, d)
            local mode = type(now) == "table" and now.mode or nil
            d.text = "Fixed colour"
            for _, m in ipairs(ns.Dynamic.MODES) do if m[1] == mode then d.text = m[2] end end
            d:SetupMenu(function(_, root)
                root:CreateRadio("Fixed colour", function() local v = valueOf(key); return not (type(v) == "table" and v.mode) end,
                    function() set(key, ns.Store.get(current, key) or { r = 1, g = 1, b = 1, a = 1 }) end)
                for _, m in ipairs(ns.Dynamic.MODES) do
                    root:CreateRadio(m[2], function() local v = valueOf(key); return type(v) == "table" and v.mode == m[1] end,
                        function() set(key, { mode = m[1], unit = unit }) end)
                end
            end)
            d:OverrideText(d.text)
            d:SetEnabled(enabled)
            if mode then return end -- a dynamic colour has nothing to pick
            x = CONTROL_X + MODE_WIDTH + L.GAP
        end
        swatch(row, x, function() return valueOf(key) end, enabled, function(c) set(key, c) end)
    end)
end

local function numberControl(key, text, step, low, high)
    propertyRow(key, text, function(row, enabled)
        number(row, CONTROL_X, valueOf(key), step, enabled, function(value)
            if low then value = math.max(low, value) end
            if high then value = math.min(high, value) end
            set(key, value)
        end)
    end)
end

local function checkControl(key, text, enabled)
    propertyRow(key, text, function(row, on)
        local c = acquire("check", makeCheck)
        at(row, c)
        c:SetChecked(valueOf(key) and true or false)
        c:SetEnabled(on)
        c:SetScript("OnClick", function(self) set(key, self:GetChecked() and true or false) end)
    end, enabled)
end

local function choiceControl(key, text, options)
    propertyRow(key, text, function(row, enabled)
        local d = acquire("dropdown", makeDropdown)
        d:SetWidth(240)
        at(row, d)
        local now = valueOf(key)
        d.text = tostring(now)
        for _, option in ipairs(options) do if option[1] == now then d.text = option[2] end end
        d:SetupMenu(function(_, root)
            for _, option in ipairs(options) do
                root:CreateRadio(option[2], function() return valueOf(key) == option[1] end,
                    function() set(key, option[1]) end)
            end
        end)
        d:OverrideText(d.text)
        d:SetEnabled(enabled)
    end)
end

-- a file from LibSharedMedia (one or more media types), shown by name
local function mediaControl(key, text, mediaTypes)
    propertyRow(key, text, function(row, enabled)
        local d = acquire("dropdown", makeDropdown)
        d:SetWidth(240)
        at(row, d)
        local now = valueOf(key)
        if type(now) == "table" then
            d.text = now.name or (now.atlas and ("atlas " .. now.atlas)) or tostring(now.path or "?")
        else
            d.text = "?"
        end
        d:SetupMenu(function(_, root)
            root:SetScrollMode(360)
            local lsm = ns.lsm and ns.lsm()
            if not lsm then root:CreateTitle("LibSharedMedia is not loaded"); return end
            for _, mediaType in ipairs(mediaTypes) do
                if #mediaTypes > 1 then root:CreateTitle(mediaType) end
                local hash = lsm:HashTable(mediaType) or {}
                for _, name in ipairs(lsm:List(mediaType) or {}) do
                    local path = hash[name]
                    if type(path) == "string" and path ~= "" then
                        root:CreateRadio(name,
                            function() local v = valueOf(key); return type(v) == "table" and v.name == name end,
                            function() set(key, { media = mediaType, name = name, path = path }) end)
                    end
                end
            end
        end)
        d:OverrideText(d.text)
        d:SetEnabled(enabled)
    end)
end

local function pairControl(key, text, fields, step)
    propertyRow(key, text, function(row, enabled)
        local v = valueOf(key) or {}
        number(row, CONTROL_X, v[fields[1]], step, enabled, function(value)
            set(key, { [fields[1]] = value, [fields[2]] = v[fields[2]] or 0 })
        end)
        number(row, CONTROL_X + NUMBER_WIDTH + L.GAP, v[fields[2]], step, enabled, function(value)
            set(key, { [fields[1]] = v[fields[1]] or 0, [fields[2]] = value })
        end)
    end)
end

local function layoutNumber(key, text, step, low)
    return function(ok)
        propertyRow(key, text, function(row, enabled)
            number(row, CONTROL_X, valueOf(key), step, enabled, function(v)
                set(key, low and math.max(low, v) or v)
            end)
        end, ok)
    end
end

local CONTROLS = {
    file = function() mediaControl("file", "Texture", { "statusbar", "background" }) end,
    color = function() colorControl("color", "Tint") end,
    desaturated = function() checkControl("desaturated", "Greyscale") end,
    blend = function() choiceControl("blend", "Blend mode", BLEND_MODES) end,
    fontFile = function() mediaControl("fontFile", "Font", { "font" }) end,
    fontSize = function() numberControl("fontSize", "Font size", 1, 4, 64) end,
    fontOutline = function() choiceControl("fontOutline", "Outline", OUTLINES) end,
    justifyH = function() choiceControl("justifyH", "Alignment", ALIGNMENTS) end,
    textColor = function() colorControl("textColor", "Text colour", true) end,
    shadowColor = function() colorControl("shadowColor", "Shadow colour") end,
    shadowOffset = function() pairControl("shadowOffset", "Shadow offset", { "x", "y" }, 1) end,
    barTexture = function() mediaControl("barTexture", "Bar texture", { "statusbar" }) end,
    barColor = function() colorControl("barColor", "Bar colour", true) end,
    edgeFile = function() mediaControl("edgeFile", "Border", { "border" }) end,
    edgeSize = function() numberControl("edgeSize", "Border size", 1, 1, 64) end,
    borderColor = function() colorControl("borderColor", "Border colour") end,
    bgColor = function() colorControl("bgColor", "Background colour") end,
    alpha = function() numberControl("alpha", "Opacity", 0.05, 0, 1) end,
}

-- size, position, scale and visibility: only where the element allows it (see Store.layoutAllowed)
local LAYOUT_CONTROLS = {
    scale = layoutNumber("scale", "Scale", 0.05, 0.1),
    width = layoutNumber("width", "Width", 1, 1),
    height = layoutNumber("height", "Height", 1, 1),
    offsetX = layoutNumber("offsetX", "Position x", 1),
    offsetY = layoutNumber("offsetY", "Position y", 1),
    shown = function(ok) checkControl("shown", "Visible", ok) end,
}

--------------------------------------------------------------------------------
-- Types: every element of a type at once
--------------------------------------------------------------------------------

-- The catalog items of a type and of the types under it.
local function typeItems(t)
    local list = {}
    for _, item in ns.Catalog.each() do
        if ns.Types.within(ns.typeOf(item), t) then list[#list + 1] = item end
    end
    return list
end

local function typeCount(t)
    local n = 0
    for _, item in ipairs(typeItems(t)) do n = n + #item.paths end
    return n
end

-- The first element of a type on screen, to read values from; nil when none is.
local function typeSample(t)
    for _, item in ipairs(typeItems(t)) do
        local _, object = primary(item)
        if object then return object end
    end
end

-- Whether an item is a part of the sample on the Studio stage.
local function inSample(item)
    for _, path in ipairs(item.paths) do
        if ns.Studio.hasPath(path) then return true end
    end
    return false
end

-- What the tab shown edits, from what was chosen (and again when the element may have appeared since: a sample on the
-- stage, a card on screen).
reload = function()
    local key = tabs and tabs:Current()
    currentType, currentItem, currentArea, currentPath, current = nil, nil, nil, nil, nil
    if key == "types" then
        currentType = memory.type
        current = currentType and typeSample(currentType)
    elseif memory.item and (key ~= "studio" or inSample(memory.item)) then
        currentItem, currentArea = memory.item, memory.group
        currentPath, current = primary(memory.item)
    end
end

local function typeLabel(t, count)
    return ("Type: %s (%d)"):format(ns.Types.path(t), count or typeCount(t))
end

local function typeRows()
    local t = ns.Types.get(currentType)
    note(("Everything set here goes on every %s at once (%d), and on every type under it: the nearest type wins, and "
        .. "an element's own override wins over all of them. Size, position, scale and visibility are set per element.")
        :format(t.label, typeCount(currentType)))
    local ok, missing = ns.Presets.available({ types = { [currentType] = ns.Store.typeValues(currentType) } })
    if not ok then
        note("Not registered, so left out for now: " .. table.concat(missing, ", ") .. ".", "|cffff9933")
    end
    if not current then
        note("Nothing of this type is on screen right now, so it cannot be changed here. What is set on it is put on "
            .. "as soon as each element appears.", "|cffff9933")
        return
    end
    y = y + L.GAP
    for _, key in ipairs(ns.Store.keys(current)) do
        if CONTROLS[key] and not ns.Store.PROPS[key].layout then CONTROLS[key]() end
    end
end

--------------------------------------------------------------------------------
-- The preset bar
--------------------------------------------------------------------------------

local function own(p) return p and not p.builtin end

local function updatePresetBar()
    local p = ns.Presets.selected()
    local edited = ns.Presets.edited()
    local text = (p and p.name or "None") .. (edited and "  |cffff9933(edited)|r" or "")
    panel.preset.text = text
    panel.preset:GenerateMenu()
    panel.preset:OverrideText(text)
    panel.savePreset:SetEnabled(own(p) and true or false)
    panel.rename:SetEnabled(own(p) and true or false)
    panel.delete:SetEnabled(own(p) and true or false)
    ns.PresetList.refresh() -- (does nothing unless its tab is shown)
end

-- Choose a preset (nil: None): its look replaces the one shown.
local function choosePreset(name)
    local p = ns.Presets.selected()
    local was = ns.Presets.edited() and (p and p.name or "None")
    ns.Presets.select(name)
    if was then say(("discarded the unsaved changes to %s."):format(was)) end
    reload()
    rebuild()
end

local function presetMenu(_, root)
    root:CreateRadio("None", function() return ns.Presets.selected() == nil end, function() choosePreset(nil) end)
    for _, p in ipairs(ns.Presets.list()) do
        local ok, missing = ns.Presets.available(p)
        local text = p.name .. (p.builtin and "  |cff888888built-in|r" or "")
        if not ok then text = "|cff888888" .. p.name .. "  (missing " .. table.concat(missing, ", ") .. ")|r" end
        root:CreateRadio(text, function() local s = ns.Presets.selected(); return s and s.name == p.name end,
            function() choosePreset(p.name) end)
    end
end

--------------------------------------------------------------------------------

-- What the properties say while nothing is chosen on the tab shown.
local function hint()
    local key = tabs and tabs:Current()
    if key == "studio" then
        if ns.Studio.active() then return "Click a part of the sample above to edit it; click again for the one behind it." end
        return "Choose a frame in the menu at the top right of this page to see it here."
    elseif key == "types" then
        return "Choose a type above. What is set on it goes on every element of that type."
    end
    return "Choose an element above. Nothing is changed until you tick Override on one of its properties."
end

rebuild = function()
    if not panel then return end
    ns.Studio.setSelected(currentItem and currentPath or nil)
    updatePresetBar()
    if not panel.inspector:IsVisible() then return end -- the Presets and Media tabs have no properties
    releaseAll()
    y = 0
    panel.elements:GenerateMenu() -- their texts name the choice
    panel.types:GenerateMenu()
    local element = currentItem ~= nil
    local path = element and currentPath or nil
    local any = element and anyPath(currentItem, hasOwn)
    if currentType then any = next(ns.Store.typeValues(currentType)) ~= nil end
    panel.reset:SetText(currentType and "Reset type" or "Reset element")
    panel.reset:SetEnabled(any and true or false)
    panel.copy:SetEnabled((path and hasOwn(path)) and true or false)
    panel.paste:SetEnabled(element and current ~= nil and clipboard ~= nil and clipboard.kind == ns.Store.kind(current))

    if currentType then
        typeRows()
        panel.content:SetHeight(math.max(1, y))
        return
    end
    if not path then
        note(hint())
        panel.content:SetHeight(y)
        return
    end
    local named = #currentItem.paths > 1 and (path .. ("  and %d more like it"):format(#currentItem.paths - 1)) or path
    local itemType = ns.typeOf(currentItem)
    note(named .. "    Type: " .. (itemType and ns.Types.path(itemType) or "none (only its own overrides apply)"), "|cff888888")
    if not current then
        local where = currentItem.loads and (" It appears once " .. currentItem.loads .. " has loaded.") or ""
        note("Not on screen right now, so it cannot be changed." .. where, "|cffff9933")
        if any or next(ns.Store.props(path)) then note("What the look sets on it is put on as soon as it appears.") end
        panel.content:SetHeight(y)
        return
    end
    if ns.Store.contested(path) then
        note("Another addon keeps changing this back; Atelier has stopped re-applying it. Change it here to try again.",
            "|cffff5555")
    end
    y = y + L.GAP

    local layoutOK, why = ns.Store.layoutAllowed(current)
    for _, key in ipairs(ns.Store.keys(current)) do
        if CONTROLS[key] then CONTROLS[key]() elseif LAYOUT_CONTROLS[key] then LAYOUT_CONTROLS[key](layoutOK) end
    end
    if not layoutOK then note("Size, position, scale and visibility: " .. why .. ".") end
    panel.content:SetHeight(math.max(1, y))
end

local function choose(group, item)
    memory.group, memory.item = group, item
    reload()
    rebuild()
end

-- A part clicked on the studio's stage (Studio.lua): the page shows that element.
function Editor.select(path)
    local group, item = ns.Catalog.find(path)
    if item then choose(group, item) end
end

local function chooseType(t)
    memory.type = t
    reload()
    rebuild()
end

local function elementMenu(_, root)
    root:SetScrollMode(420)
    for group, item in ns.Catalog.each() do
        local text = selectorLabel(group, item)
        if anyPath(item, hasOwn) then text = text .. "  |cff55dd55overridden|r"
        elseif not anyPath(item, ns.Paths.resolve) then text = "|cff888888" .. text .. "  (not loaded)|r" end
        root:CreateRadio(text, function() return item == currentItem end, function() choose(group, item) end)
    end
end

local function typeMenu(_, root)
    root:SetScrollMode(420)
    for _, t in ipairs(ns.Types.ORDER) do
        local count = typeCount(t)
        if count > 0 then
            local text = string.rep("   ", ns.Types.depth(t)) .. typeLabel(t, count)
            if next(ns.Store.typeValues(t)) then text = text .. "  |cff55dd55set|r"
            elseif not typeSample(t) then text = "|cff888888" .. text .. "  (not loaded)|r" end
            root:CreateRadio(text, function() return currentType == t end, function() chooseType(t) end)
        end
    end
end

local function copyOverrides()
    clipboard = { kind = ns.Store.kind(current), props = ns.Store.copy(ns.Store.own(currentPath)) }
    say(("copied the overrides of %s."):format(selectorLabel(currentArea, currentItem)))
    rebuild()
end

local function pasteOverrides()
    if not clipboard or not current then return end
    local applies = {}
    local layoutOK = ns.Store.layoutAllowed(current)
    for _, key in ipairs(ns.Store.keys(current)) do
        if layoutOK or not ns.Store.PROPS[key].layout then applies[key] = true end
    end
    local skipped = 0
    for key, value in pairs(clipboard.props) do
        local index = 1 -- a colour that follows a unit follows this element's unit instead
        for i, path in ipairs(currentItem.paths) do if path == currentPath then index = i end end
        value = retarget(value, currentArea, index)
        if value ~= nil and applies[key] then setAll(key, value) else skipped = skipped + 1 end
    end
    if skipped > 0 then say(("%d copied override(s) do not apply here and were left out."):format(skipped)) end
    rebuild()
end

local TABS = {
    { key = "studio", label = "Studio" },
    { key = "elements", label = "Elements" },
    { key = "types", label = "Types" },
    { key = "presets", label = "Presets" },
    { key = "media", label = "Media" },
}

-- The inspector under a page's picker (nil: at the top of the page).
local function attachInspector(page, picker)
    local inspector = panel.inspector
    inspector:SetParent(page)
    inspector:ClearAllPoints()
    if picker then inspector:SetPoint("TOPLEFT", picker, "BOTTOMLEFT", 0, -L.GAP)
    else inspector:SetPoint("TOPLEFT", page, "TOPLEFT") end
    inspector:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT")
    inspector:Show()
end

-- A tab was shown: the inspector goes to it, and it shows what was chosen for it.
local function activate(key, page)
    if ColorPickerFrame:IsShown() then ColorPickerFrame:Hide() end -- its callbacks belong to the rows of the last tab
    if key == "studio" then
        ns.Studio.sync() -- before reload: whether the element is a part of the sample depends on the sample
        attachInspector(page, panel.stage)
    elseif key == "elements" then
        attachInspector(page, panel.elements)
    elseif key == "types" then
        attachInspector(page, panel.types)
    end
    reload()
    rebuild()
end

local function createPanel()
    panel = CreateFrame("Frame", "AtelierSettingsPanel")
    panel:Hide()

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", PAD, -PAD)
    title:SetText("Atelier")
    local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4) -- (a title over its line: a text pair)
    sub:SetText("Override how parts of the interface look. Changes show at once and are kept; a preset saves a whole look.")

    -- Pick element (Picker.lua): the page closes, point at anything on the screen, and it opens again with that chosen
    local pick = button(panel, PICK_WIDTH, "Pick element")
    pick:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD, -PAD)
    pick:SetScript("OnClick", function() ns.Picker.start() end)
    pick:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Pick element")
        GameTooltip:AddLine("Closes this window so you can point at anything on the screen. Scroll to step through what is under the cursor, click to choose it, Esc to cancel. This window then opens with that element ready to change.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    pick:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local minimap = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate") -- (Minimap.lua has the rest)
    minimap:SetSize(24, 24)
    minimap:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD - PICK_WIDTH - L.GAP - 110, -PAD + 4)
    minimap.Text:SetText("Minimap button")
    minimap:SetScript("OnShow", function(self) self:SetChecked(ns.isMinimapButtonShown()) end)
    minimap:SetScript("OnClick", function(self) ns.setMinimapButtonShown(self:GetChecked()) end)

    -- the preset: chooser, Save, Delete; then a name, Save as, Rename
    panel.preset = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
    panel.preset:SetPoint("TOPLEFT", sub, "BOTTOMLEFT", 0, -L.GROUP)
    panel.preset:SetWidth(PRESET_WIDTH)
    panel.preset:SetSelectionText(function() return panel.preset.text or "" end)
    panel.preset:SetupMenu(presetMenu)
    panel.savePreset = button(panel, 80, "Save")
    panel.savePreset:SetPoint("LEFT", panel.preset, "RIGHT", L.GAP, 0)
    panel.savePreset:SetScript("OnClick", function()
        local p = ns.Presets.selected()
        local ok, result = ns.Presets.overwrite(p and p.name, ns.Store.look())
        say(ok and ("saved " .. result .. ".") or result)
        rebuild()
    end)
    panel.delete = button(panel, 80, "Delete")
    panel.delete:SetPoint("LEFT", panel.savePreset, "RIGHT", L.GAP, 0)
    panel.delete:SetScript("OnClick", function()
        local p = ns.Presets.selected()
        if p and ns.Presets.delete(p.name) then say(("deleted %s; what it set is still shown, under None."):format(p.name)) end
        rebuild()
    end)

    panel.name = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
    -- as wide as the chooser above it (less the box's own inset), so Save as and Rename sit under Save and Delete
    panel.name:SetSize(PRESET_WIDTH - NAME_INSET, L.CONTROL)
    panel.name:SetPoint("TOPLEFT", panel.preset, "BOTTOMLEFT", NAME_INSET, -L.GAP)
    panel.name:SetAutoFocus(false)
    panel.name:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    panel.name:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    local nameHint = panel.name:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    nameHint:SetPoint("LEFT", 2, 0)
    nameHint:SetText("new name")
    panel.name:SetScript("OnTextChanged", function(self) nameHint:SetShown(self:GetText() == "") end)
    panel.saveAs = button(panel, 80, "Save as")
    panel.saveAs:SetPoint("LEFT", panel.name, "RIGHT", L.GAP, 0)
    panel.saveAs:SetScript("OnClick", function()
        local p = ns.Presets.selected()
        local name = panel.name:GetText()
        if name:match("^%s*$") then name = ns.Presets.freeName(p and (p.name .. " copy") or "My look") end
        local ok, result = ns.Presets.save(name, ns.Store.look())
        say(ok and ("saved as " .. result .. ".") or result)
        if ok then panel.name:SetText("") end
        rebuild()
    end)
    panel.rename = button(panel, 80, "Rename")
    panel.rename:SetPoint("LEFT", panel.saveAs, "RIGHT", L.GAP, 0)
    panel.rename:SetScript("OnClick", function()
        local p = ns.Presets.selected()
        local ok, result = ns.Presets.rename(p and p.name, panel.name:GetText())
        if not ok then say(result) else panel.name:SetText("") end
        rebuild()
    end)

    -- the tabs, and the pages under them, in a framed box the tabs sit on: the chosen tab opens into it (a gap in the
    -- box's top line under that tab), so tab and box read as one piece
    local box = CreateFrame("Frame", nil, panel)
    local container = CreateFrame("Frame", nil, box)
    local seamDepth, cornerWidth = 1, 0 -- the box's top border: how far down it reaches, its corner's width (set below)
    tabs = ns.Tabs.create(panel, container, TABS, {
        saved = function() return AtelierDB and AtelierDB.tab end,
        save = function(key) if AtelierDB then AtelierDB.tab = key end end,
        onSelect = function(key, page)
            for i, each in ipairs(tabs.keys) do
                if each == key then
                    panel.seam:ClearAllPoints()
                    -- (the first tab starts at the box's corner: the seam stays clear of the corner's art)
                    local inset = i == 1 and math.max(BOX_SEAM, cornerWidth) or BOX_SEAM
                    panel.seam:SetPoint("TOPLEFT", tabs.buttons[i], "BOTTOMLEFT", inset, 1)
                    panel.seam:SetPoint("BOTTOMRIGHT", tabs.buttons[i], "BOTTOMRIGHT", -BOX_SEAM, -seamDepth - 1)
                    panel.seam:Show()
                end
            end
            activate(key, page)
        end,
    })
    tabs.strip:SetPoint("TOPLEFT", panel.name, "BOTTOMLEFT", -NAME_INSET, -L.GROUP)
    tabs.strip:SetPoint("RIGHT", panel, "RIGHT", -PAD, 0)
    box:SetPoint("TOPLEFT", tabs.buttons[1], "BOTTOMLEFT", 0, 0)
    box:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -PAD, PAD)

    local fill = box:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    fill:SetColorTexture(BOX_FILL[1], BOX_FILL[2], BOX_FILL[3], 1)
    -- the border: the tabs' own bronze, a bright line inside a dim one (read off the tab art as the game draws it; the
    -- atlas files are not in the client source)
    for k, color in ipairs(BOX_LINES) do
        local o = k - 1
        local function line(a, ax, ay, b, bx, by, width, height)
            local t = box:CreateTexture(nil, "BORDER")
            t:SetColorTexture(color[1], color[2], color[3], 1)
            t:SetPoint(a, box, a, ax, ay)
            t:SetPoint(b, box, b, bx, by)
            if width then t:SetWidth(width) end
            if height then t:SetHeight(height) end
        end
        line("TOPLEFT", o, -o, "TOPRIGHT", -o, -o, nil, 1)
        line("BOTTOMLEFT", o, o, "BOTTOMRIGHT", -o, o, nil, 1)
        line("TOPLEFT", o, -o, "BOTTOMLEFT", o, o, 1, nil)
        line("TOPRIGHT", -o, -o, "BOTTOMRIGHT", -o, o, 1, nil)
    end
    local edge = #BOX_LINES
    container:ClearAllPoints()
    container:SetPoint("TOPLEFT", box, "TOPLEFT", edge + BOX_INSET, -(edge + BOX_INSET))
    container:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -(edge + BOX_INSET), edge + BOX_INSET)
    seamDepth, cornerWidth = edge, edge
    panel.seam = box:CreateTexture(nil, "OVERLAY") -- the box's fill over its top line, under the chosen tab
    panel.seam:SetColorTexture(BOX_FILL[1], BOX_FILL[2], BOX_FILL[3], 1)
    panel.seam:Hide()

    -- Each tab holds everything it works with: Studio the frame chooser and the stage, Elements and Types a dropdown each
    panel.stage = ns.Studio.create(tabs.pages.studio, Editor.select, function()
        reload()
        rebuild()
    end)

    panel.elements = CreateFrame("DropdownButton", nil, tabs.pages.elements, "WowStyle1DropdownTemplate")
    panel.elements:SetPoint("TOPLEFT", tabs.pages.elements, "TOPLEFT")
    panel.elements:SetPoint("TOPRIGHT", tabs.pages.elements, "TOPRIGHT")
    panel.elements:SetDefaultText("Choose an element")
    panel.elements:SetSelectionText(function()
        return currentItem and selectorLabel(currentArea, currentItem) or "Choose an element"
    end)
    panel.elements:SetupMenu(elementMenu)

    panel.types = CreateFrame("DropdownButton", nil, tabs.pages.types, "WowStyle1DropdownTemplate")
    panel.types:SetPoint("TOPLEFT", tabs.pages.types, "TOPLEFT")
    panel.types:SetPoint("TOPRIGHT", tabs.pages.types, "TOPRIGHT")
    panel.types:SetDefaultText("Choose a type")
    panel.types:SetSelectionText(function() return currentType and typeLabel(currentType) or "Choose a type" end)
    panel.types:SetupMenu(typeMenu)

    ns.PresetList.create(tabs.pages.presets, {
        apply = choosePreset,
        changed = function()
            reload()
            rebuild()
        end,
        say = say,
    })
    ns.createBrowser(tabs.pages.media)

    -- the inspector: the properties and their buttons, one for the tabs that edit something; activate() moves it
    local inspector = CreateFrame("Frame", nil, tabs.pages.studio)
    panel.inspector = inspector
    panel.scroll = CreateFrame("ScrollFrame", "AtelierSettingsScroll", inspector, "UIPanelScrollFrameTemplate")
    panel.scroll:SetPoint("TOPLEFT", inspector, "TOPLEFT")
    panel.scroll:SetPoint("BOTTOMRIGHT", inspector, "BOTTOMRIGHT", -SCROLLBAR, L.CONTROL + L.GAP)
    panel.content = CreateFrame("Frame", nil, panel.scroll)
    panel.content:SetSize(400, 1)
    panel.scroll:SetScrollChild(panel.content)
    panel.scroll:SetScript("OnSizeChanged", function(_, width) panel.content:SetWidth(math.max(300, width or 400)) end)

    local function bottom(text, width, onClick, anchor)
        local b = button(inspector, width, text)
        if anchor then b:SetPoint("LEFT", anchor, "RIGHT", L.GAP, 0) else b:SetPoint("BOTTOMLEFT", 0, 0) end
        b:SetScript("OnClick", onClick)
        return b
    end
    panel.reset = bottom("Reset element", 120, function()
        if currentType then ns.Store.clearType(currentType) end
        for _, path in ipairs(currentItem and currentItem.paths or {}) do ns.Store.clearOwn(path) end
        rebuild()
    end)
    panel.copy = bottom("Copy overrides", 130, copyOverrides, panel.reset)
    panel.paste = bottom("Paste overrides", 130, pasteOverrides, panel.copy)

    panel:SetScript("OnShow", function()
        local key = pendingTab or tabs:Current() or (AtelierDB and AtelierDB.tab)
        pendingTab = nil
        tabs:Select(key) -- (the Studio's sample is built here the first time: the addon that offers it has loaded by now)
    end)
    panel:SetScript("OnHide", function()
        if ColorPickerFrame:IsShown() then ColorPickerFrame:Hide() end -- its callbacks find the page closed
    end)

    category = Settings.RegisterCanvasLayoutCategory(panel, "Atelier")
    Settings.RegisterAddOnCategory(category)
end

function Editor.open()
    if category then Settings.OpenToCategory(category:GetID()) end
end

-- Open the page on one of its tabs ("studio", "elements", "types", "presets", "media"). A page that is not shown yet
-- takes the tab when it is.
function Editor.openTab(key)
    if not category then return end
    if panel:IsShown() then
        tabs:Select(key)
    else
        pendingTab = key
    end
    Settings.OpenToCategory(category:GetID())
end

-- /atelier (or /atl) opens the page; /atelier pick starts the picker; /atelier minimap shows or hides the minimap button.
SLASH_ATELIER1, SLASH_ATELIER2 = "/atelier", "/atl"
SlashCmdList.ATELIER = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "pick" and ns.Picker then
        ns.Picker.start()
    elseif msg == "minimap" then
        ns.setMinimapButtonShown(not ns.isMinimapButtonShown())
        say("minimap button " .. (ns.isMinimapButtonShown() and "shown" or "hidden; /atelier minimap brings it back"))
    else
        Editor.open()
    end
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, _, addon)
    if addon ~= "Atelier" then return end
    self:UnregisterEvent("ADDON_LOADED")
    if Settings and Settings.RegisterCanvasLayoutCategory then createPanel() end
end)
