-- Atelier: the Media tab of its page: everything registered with LibSharedMedia-3.0, one type at a time down the left,
-- each entry with a live preview (a filled status bar, a tiled background, a framed border, a line of text, a play button), its name and
-- path, and a warning when the client does not know the file (it was added since the client started, or the path is
-- wrong). Click an entry to put a ready-to-paste Fetch line in the box at the bottom.
--
-- Atelier embeds no library: it reads whichever LibSharedMedia another addon (Swatch, SharedMedia, ...) loaded, and
-- reads it when the tab is shown, so media registered by addons that load later still show.
--
-- The page is Editor.lua's (Options > AddOns > Atelier, the Media tab); it hands this file the frame to fill.

local ADDON, ns = ...

local L = ns.Layout
local SIDEBAR = 150
local SCROLLBAR = 24 -- what a scroll frame leaves on its right for its bar
local FOOTER = 48 -- the Fetch line and its caption, and the gap above them
local ROW_HEIGHT = 46
local PREVIEW_W, PREVIEW_H = 240, 30

local TINTS = { -- the colour a status bar, border or custom texture is shown in; cycled with the Tint button
    { "White", 1, 1, 1 },
    { "Health", 0.20, 0.80, 0.25 },
    { "Mana", 0.00, 0.44, 0.87 },
    { "XP", 0.58, 0.00, 0.55 },
    { "Gold", 1.00, 0.82, 0.00 },
}
local EDGE_SIZES = { 8, 12, 16, 24 }
local SAMPLE = "The quick brown fox jumps over the lazy dog 0123456789"

local state = { type = "statusbar", tint = 2, edge = 1, filter = "" }
local LSM, frame

local function lsm()
    if not LSM and LibStub then LSM = LibStub("LibSharedMedia-3.0", true) end
    return LSM
end
ns.lsm = lsm

-- Whether the client knows a file. Paths only: numbers are file IDs, empty means "None". nil when it cannot tell.
-- Media is often registered without an extension (the game finds the .blp or .tga itself), so try those too.
local isKnownFile = C_UIFileAsset and C_UIFileAsset.IsKnownFile
local function known(path)
    if type(path) ~= "string" or path == "" or not isKnownFile then return nil end
    local candidates = { path }
    if not path:match("%.%w+$") then candidates = { path, path .. ".blp", path .. ".tga" } end
    local answered = false
    for _, candidate in ipairs(candidates) do
        local ok, result = pcall(isKnownFile, candidate)
        if ok and result then return true end
        answered = answered or ok
    end
    if answered then return false end
end
ns.known = known

local function sortedTypes()
    local types = {}
    for mediaType in pairs(lsm().MediaTable) do types[#types + 1] = mediaType end
    table.sort(types)
    return types
end

local function entries(mediaType)
    local list = {}
    local hash = lsm():HashTable(mediaType) or {}
    local filter = state.filter:lower()
    for _, name in ipairs(lsm():List(mediaType) or {}) do
        local path = hash[name]
        local text = (name .. " " .. tostring(path)):lower()
        if filter == "" or text:find(filter, 1, true) then list[#list + 1] = { name = name, path = path } end
    end
    return list
end

local function tint() local t = TINTS[state.tint]; return t[2], t[3], t[4] end

--------------------------------------------------------------------------------
-- Rows. Each row carries every kind of preview and shows the one its type needs.
--------------------------------------------------------------------------------

local function createRow(parent)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(ROW_HEIGHT)

    row.highlight = row:CreateTexture(nil, "BACKGROUND")
    row.highlight:SetAllPoints()
    row.highlight:SetColorTexture(1, 1, 1, 0.06)
    row.highlight:Hide()
    row:SetScript("OnEnter", function(self) self.highlight:Show() end)
    row:SetScript("OnLeave", function(self) self.highlight:Hide() end)

    local preview = CreateFrame("Frame", nil, row)
    preview:SetSize(PREVIEW_W, PREVIEW_H)
    preview:SetPoint("LEFT", L.GAP, 0)
    row.preview = preview

    -- a dark well behind bars, textures and text
    row.well = preview:CreateTexture(nil, "BACKGROUND")
    row.well:SetAllPoints()
    row.well:SetColorTexture(0.05, 0.05, 0.07, 1)

    row.bar = CreateFrame("StatusBar", nil, preview)
    row.bar:SetPoint("TOPLEFT", 2, -6)
    row.bar:SetPoint("BOTTOMRIGHT", -2, 6)
    row.bar:SetMinMaxValues(0, 1)
    row.bar:SetValue(0.7)

    row.texture = preview:CreateTexture(nil, "ARTWORK")
    row.texture:SetPoint("TOPLEFT", 2, -2)
    row.texture:SetPoint("BOTTOMRIGHT", -2, 2)

    row.border = CreateFrame("Frame", nil, preview, "BackdropTemplate")
    row.border:SetAllPoints()

    row.sample = preview:CreateFontString(nil, "ARTWORK")
    row.sample:SetPoint("LEFT", 6, 0)
    row.sample:SetPoint("RIGHT", -6, 0)
    row.sample:SetJustifyH("LEFT")
    row.sample:SetWordWrap(false)

    row.play = CreateFrame("Button", nil, preview, "UIPanelButtonTemplate")
    row.play:SetSize(80, 22)
    row.play:SetPoint("LEFT", 4, 0)
    row.play:SetText("Play")

    row.name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    row.name:SetPoint("TOPLEFT", preview, "TOPRIGHT", L.GAP + 4, -1)
    row.name:SetPoint("RIGHT", row, "RIGHT", -L.GAP, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)

    row.path = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    row.path:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -4)
    row.path:SetPoint("RIGHT", row, "RIGHT", -L.GAP, 0)
    row.path:SetJustifyH("LEFT")
    row.path:SetWordWrap(false)

    row:SetScript("OnClick", function(self)
        frame.output:SetText(('LibStub("LibSharedMedia-3.0"):Fetch("%s", "%s")'):format(self.mediaType, self.entry.name))
        frame.output:SetFocus()
        frame.output:HighlightText()
    end)
    return row
end

local function showRow(row, mediaType, entry)
    row.mediaType, row.entry = mediaType, entry
    local path = entry.path
    local r, g, b = tint()
    local empty = path == nil or path == ""

    row.bar:Hide(); row.texture:Hide(); row.border:Hide(); row.sample:Hide(); row.play:Hide()
    row.well:Show()
    row.sample:SetFontObject("GameFontHighlight") -- reset what a font preview set on this (reused) row

    if empty then
        row.sample:SetFontObject("GameFontDisable")
        row.sample:SetText("(none)")
        row.sample:Show()
    elseif mediaType == "statusbar" then
        row.bar:SetStatusBarTexture(path)
        row.bar:SetStatusBarColor(r, g, b)
        row.bar:Show()
    elseif mediaType == "background" then
        row.texture:SetTexture(path, "REPEAT", "REPEAT")
        row.texture:SetHorizTile(true)
        row.texture:SetVertTile(true)
        row.texture:SetVertexColor(1, 1, 1)
        row.texture:SetBlendMode("BLEND")
        row.texture:Show()
    elseif mediaType == "border" then
        local edge = EDGE_SIZES[state.edge]
        row.well:Hide()
        row.border:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = path, edgeSize = edge,
            insets = { left = edge / 4, right = edge / 4, top = edge / 4, bottom = edge / 4 },
        })
        row.border:SetBackdropColor(0.05, 0.05, 0.07, 1)
        row.border:SetBackdropBorderColor(r, g, b, 1)
        row.border:Show()
    elseif mediaType == "font" then
        local ok, loaded = pcall(row.sample.SetFont, row.sample, path, 14)
        if ok and loaded then
            row.sample:SetText(SAMPLE)
            row.sample:SetTextColor(1, 1, 1)
        else
            row.sample:SetFontObject("GameFontRed")
            row.sample:SetText("font failed to load")
        end
        row.sample:Show()
    elseif mediaType == "sound" then
        row.play:SetScript("OnClick", function()
            PlaySoundFile(path, "Master")
        end)
        row.play:SetEnabled(PlaySoundFile ~= nil) -- greyed out if this client has no way to play a file
        row.play:Show()
    else
        -- a custom type (a gloss, a spark): show the texture stretched, tinted, and added like a glow when it is one
        row.texture:SetTexture(path)
        row.texture:SetHorizTile(false)
        row.texture:SetVertTile(false)
        row.texture:SetVertexColor(r, g, b)
        local additive = mediaType:find("glint") or mediaType:find("spark") or mediaType:find("glow")
        row.texture:SetBlendMode(additive and "ADD" or "BLEND")
        row.texture:Show()
    end

    row.name:SetText(entry.name)
    local isKnown = known(path)
    local where = type(path) == "number" and ("file ID " .. path) or (empty and "" or tostring(path))
    if isKnown == false then
        row.path:SetText("|cffff5555missing (restart the client after adding files):|r " .. where)
    else
        row.path:SetText(where)
    end
end

--------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------

local function refresh()
    if not frame or not frame:IsVisible() then return end
    if not lsm() then
        frame.empty:SetText("LibSharedMedia-3.0 is not loaded: enable an addon that provides it, such as Swatch.")
        frame.empty:Show()
        return
    end

    -- sidebar: one button per type, with its count
    local types = sortedTypes()
    if not lsm().MediaTable[state.type] then state.type = types[1] end
    for i, mediaType in ipairs(types) do
        local button = frame.typeButtons[i]
        if not button then
            button = CreateFrame("Button", nil, frame.sidebar)
            button:SetSize(SIDEBAR - L.GAP, L.CONTROL)
            button:SetPoint("TOPLEFT", 0, -(i - 1) * (L.CONTROL + 2))
            button.bg = button:CreateTexture(nil, "BACKGROUND")
            button.bg:SetAllPoints()
            button.label = button:CreateFontString(nil, "ARTWORK", "GameFontNormal")
            button.label:SetPoint("LEFT", 8, 0)
            button.label:SetPoint("RIGHT", -6, 0)
            button.label:SetJustifyH("LEFT")
            button:SetScript("OnClick", function(self)
                state.type = self.mediaType
                frame.scroll:SetVerticalScroll(0)
                refresh()
            end)
            frame.typeButtons[i] = button
        end
        button.mediaType = mediaType
        local count = #(lsm():List(mediaType) or {})
        button.label:SetText(("%s  |cff888888%d|r"):format(mediaType, count))
        local selected = mediaType == state.type
        button.bg:SetColorTexture(1, 0.82, 0, selected and 0.18 or 0)
        button.label:SetFontObject(selected and "GameFontHighlight" or "GameFontNormal")
        button:Show()
    end
    for i = #types + 1, #frame.typeButtons do frame.typeButtons[i]:Hide() end

    -- the controls that apply to this type
    frame.tintButton:SetText("Tint: " .. TINTS[state.tint][1])
    frame.tintButton:SetShown(state.type ~= "font" and state.type ~= "sound" and state.type ~= "background")
    frame.edgeButton:SetText("Edge: " .. EDGE_SIZES[state.edge])
    frame.edgeButton:SetShown(state.type == "border")

    -- rows
    local list = entries(state.type)
    local width = frame.scroll:GetWidth()
    for i, entry in ipairs(list) do
        local row = frame.rows[i]
        if not row then
            row = createRow(frame.content)
            frame.rows[i] = row
        end
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)
        row:SetWidth(width)
        showRow(row, state.type, entry)
        row:Show()
    end
    for i = #list + 1, #frame.rows do frame.rows[i]:Hide() end
    frame.content:SetSize(width, math.max(1, #list * ROW_HEIGHT))
    frame.empty:SetText(#list == 0 and "Nothing matches." or "")
    frame.empty:SetShown(#list == 0)
    frame.status:SetText(("%d %s"):format(#list, #list == 1 and "entry" or "entries"))
end

-- Fills the Media page (`page`, a frame the Editor made): search, tint and edge size along the top, the types down the
-- left, the entries, and the Fetch line for the clicked one at the bottom.
function ns.createBrowser(page)
    frame = page

    local search = CreateFrame("EditBox", "AtelierFrameSearch", frame, "SearchBoxTemplate")
    search:SetSize(220, 20)
    search:SetPoint("TOPLEFT", SIDEBAR + 5, -1) -- (its art starts 5 left of its frame, InputBoxTemplate; 20 high on a 22 row)
    search:HookScript("OnTextChanged", function(self)
        state.filter = self:GetText() or ""
        frame.scroll:SetVerticalScroll(0)
        refresh()
    end)

    frame.tintButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    frame.tintButton:SetSize(110, L.CONTROL)
    frame.tintButton:SetPoint("LEFT", search, "RIGHT", L.GAP, 0)
    frame.tintButton:SetScript("OnClick", function()
        state.tint = state.tint % #TINTS + 1
        refresh()
    end)

    frame.edgeButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    frame.edgeButton:SetSize(90, L.CONTROL)
    frame.edgeButton:SetPoint("LEFT", frame.tintButton, "RIGHT", L.GAP, 0)
    frame.edgeButton:SetScript("OnClick", function()
        state.edge = state.edge % #EDGE_SIZES + 1
        refresh()
    end)

    frame.status = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    frame.status:SetPoint("TOPRIGHT", 0, -6)

    -- types down the left
    frame.sidebar = CreateFrame("Frame", nil, frame)
    frame.sidebar:SetPoint("TOPLEFT")
    frame.sidebar:SetPoint("BOTTOMLEFT", 0, FOOTER)
    frame.sidebar:SetWidth(SIDEBAR)
    frame.typeButtons = {}

    -- entries
    frame.scroll = CreateFrame("ScrollFrame", "AtelierFrameScroll", frame, "UIPanelScrollFrameTemplate")
    frame.scroll:SetPoint("TOPLEFT", SIDEBAR, -(L.CONTROL + L.GAP))
    frame.scroll:SetPoint("BOTTOMRIGHT", -SCROLLBAR, FOOTER)
    frame.content = CreateFrame("Frame", nil, frame.scroll)
    frame.content:SetSize(1, 1)
    frame.scroll:SetScrollChild(frame.content)
    frame.scroll:SetScript("OnSizeChanged", refresh) -- the rows are as wide as the list
    frame.rows = {}

    frame.empty = frame:CreateFontString(nil, "ARTWORK", "GameFontDisable")
    frame.empty:SetPoint("CENTER", frame.scroll, "CENTER")

    -- the Fetch line for the clicked entry, selected so Ctrl+C copies it
    local hint = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    hint:SetPoint("BOTTOMLEFT", 0, L.CONTROL + 4) -- (a text pair with the box under it)
    hint:SetText("Click an entry, then Ctrl+C:")
    frame.output = CreateFrame("EditBox", "AtelierFrameOutput", frame, "InputBoxTemplate")
    frame.output:SetHeight(L.CONTROL)
    frame.output:SetPoint("BOTTOMLEFT", 5, 0) -- (its art starts 5 left of its frame, InputBoxTemplate)
    frame.output:SetPoint("BOTTOMRIGHT")
    frame.output:SetAutoFocus(false)
    frame.output:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

    frame:SetScript("OnShow", refresh)
end

-- New media while the tab is shown: redraw once, after this frame's burst of registrations.
local pending = false
local function onRegistered()
    if pending or not frame or not frame:IsVisible() then return end
    pending = true
    C_Timer.After(0, function()
        pending = false
        refresh()
    end)
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function()
    if lsm() then lsm().RegisterCallback(ADDON, "LibSharedMedia_Registered", onRegistered) end
end)
