-- Swatch's gallery: a window that draws everything Swatch.lua registered, so you can see what Swatch offers before an
-- addon or Atelier asks for it by name. Status bars are drawn filled and tinted, backgrounds over a lighter panel,
-- borders as a small frame, the gloss laid over a tinted fill, the glows added onto a dark panel, and each font as a
-- line of its own text. Opened from the minimap button (Minimap.lua) or /swatch.
--
-- Plain frames only (a backdrop, a template-less scroll frame, our own close button): there is no Blizzard UI source
-- here to check a template against. The window is built on first open, never at load, so a mistake in it cannot stop
-- Swatch registering its media (Swatch.lua loads first).

local _, ns = ...

--------------------------------------------------------------------------------
-- What to draw: the registered media (ns.registered, filled by Swatch.lua) grouped into sections, in this order.
-- Pure; swatch/tools/test_gallery.lua checks it.
--------------------------------------------------------------------------------

local SECTIONS = {
    { key = "bars",        title = "Status bars",    kinds = { statusbar = true } },
    { key = "backgrounds", title = "Backgrounds",    kinds = { background = true } },
    { key = "borders",     title = "Borders",        kinds = { border = true } },
    { key = "overlays",    title = "Gloss and glow", kinds = { swatchsheen = true, swatchglint = true } },
    { key = "fonts",       title = "Fonts",          kinds = { font = true } },
}

-- registered: { { media type, name, path }, ... } -> { { key, title, items = { { kind, name, path }, ... } }, ... },
-- leaving out a section with nothing in it.
function ns.sections(registered)
    local out = {}
    for _, section in ipairs(SECTIONS) do
        local items = {}
        for _, entry in ipairs(registered or {}) do
            if section.kinds[entry[1]] then
                items[#items + 1] = { kind = entry[1], name = entry[2], path = entry[3] }
            end
        end
        if #items > 0 then out[#out + 1] = { key = section.key, title = section.title, items = items } end
    end
    return out
end

-- The edge size a border texture is made for (the notes beside each one in Swatch.lua), 8 when it is not listed.
local EDGE_SIZE = { ["Swatch Bevel"] = 8, ["Swatch Thick"] = 14, ["Swatch Frames"] = 16, ["Swatch Thin"] = 8 }
function ns.edgeSize(name) return EDGE_SIZE[name] or 8 end

-- How big to draw a glow: the glint and the edge line are tall thin strips (16 x 64), the edge glow is round (64 x 64).
local GLOW_SIZE = { ["Swatch Glint"] = { 7, 28 }, ["Swatch Edge Line"] = { 7, 28 }, ["Swatch Edge Glow"] = { 28, 28 } }

--------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------

local WIDTH, HEIGHT = 480, 520
local CONTENT_WIDTH = 440
local LABEL_WIDTH = 190
local SAMPLE_X = LABEL_WIDTH + 10
local SAMPLE_WIDTH = 220
local HEADING_HEIGHT = 24
local SECTION_GAP = 12
local WHEEL_STEP = 48
local ROW_HEIGHT = { bars = 22, backgrounds = 28, borders = 38, overlays = 34, fonts = 24 }

local AMBER = { 0.95, 0.72, 0.2 } -- the tint the greyscale bars and the gloss are drawn with
local TROUGH = { 0.05, 0.05, 0.08, 1 }

local window

-- Each draws one sample at (SAMPLE_X, y) in the scroll child. y is negative: down from the top.
local SAMPLE = {}

function SAMPLE.bars(parent, item, y)
    local bar = CreateFrame("StatusBar", nil, parent)
    bar:SetSize(SAMPLE_WIDTH, 14)
    bar:SetPoint("TOPLEFT", parent, "TOPLEFT", SAMPLE_X, y - 4)
    local trough = bar:CreateTexture(nil, "BACKGROUND")
    trough:SetAllPoints(bar)
    trough:SetColorTexture(unpack(TROUGH))
    bar:SetStatusBarTexture(item.path)
    bar:SetStatusBarColor(AMBER[1], AMBER[2], AMBER[3])
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0.7)
end

function SAMPLE.backgrounds(parent, item, y)
    local panel = parent:CreateTexture(nil, "BACKGROUND")
    panel:SetSize(SAMPLE_WIDTH, 22)
    panel:SetPoint("TOPLEFT", parent, "TOPLEFT", SAMPLE_X, y - 3)
    panel:SetColorTexture(0.32, 0.32, 0.36, 1) -- lighter, so a dark trough shows
    local texture = parent:CreateTexture(nil, "ARTWORK")
    texture:SetAllPoints(panel)
    texture:SetTexture(item.path)
end

function SAMPLE.borders(parent, item, y)
    local frame = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    frame:SetSize(120, 28)
    frame:SetPoint("TOPLEFT", parent, "TOPLEFT", SAMPLE_X + 4, y - 5)
    frame:SetBackdrop({ edgeFile = item.path, edgeSize = ns.edgeSize(item.name) })
    if item.name == "Swatch Bevel" then frame:SetBackdropBorderColor(AMBER[1], AMBER[2], AMBER[3], 1) end -- tinted
end

function SAMPLE.overlays(parent, item, y)
    local panel = parent:CreateTexture(nil, "BACKGROUND")
    panel:SetSize(SAMPLE_WIDTH, 28)
    panel:SetPoint("TOPLEFT", parent, "TOPLEFT", SAMPLE_X, y - 3)
    panel:SetColorTexture(unpack(TROUGH))
    if item.kind == "swatchsheen" then
        -- The gloss is laid over a fill: a tinted one, like a bar.
        local fill = parent:CreateTexture(nil, "ARTWORK")
        fill:SetAllPoints(panel)
        fill:SetColorTexture(AMBER[1], AMBER[2], AMBER[3], 1)
        local sheen = parent:CreateTexture(nil, "OVERLAY")
        sheen:SetAllPoints(panel)
        sheen:SetTexture(item.path)
    else
        -- The glows are drawn additively, tinted, on the dark panel.
        local size = GLOW_SIZE[item.name] or { 28, 28 }
        local glow = parent:CreateTexture(nil, "ARTWORK")
        glow:SetSize(size[1], size[2])
        glow:SetPoint("CENTER", panel, "CENTER")
        glow:SetTexture(item.path)
        glow:SetBlendMode("ADD")
        glow:SetVertexColor(AMBER[1], AMBER[2], AMBER[3], 1)
    end
end

function SAMPLE.fonts(parent, item, y)
    local text = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlight") -- a font to fall back to
    text:SetPoint("TOPLEFT", parent, "TOPLEFT", SAMPLE_X, y - 3)
    text:SetWidth(SAMPLE_WIDTH + 10)
    text:SetJustifyH("LEFT")
    text:SetWordWrap(false)
    pcall(text.SetFont, text, item.path, 14, "")
    text:SetText("The quick brown fox 0123456789")
end

-- Fills the scroll child with every section and returns the height it needed.
local function populate(child)
    local sections = ns.sections(ns.registered)
    local y = 0
    if #sections == 0 then
        local none = child:CreateFontString(nil, "ARTWORK", "GameFontDisable")
        none:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -4)
        none:SetText("Swatch has registered nothing yet. Restart the game so it learns its files.")
        return 40
    end
    for _, section in ipairs(sections) do
        local heading = child:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        heading:SetPoint("TOPLEFT", child, "TOPLEFT", 0, y - 4)
        heading:SetText(section.title)
        y = y - HEADING_HEIGHT
        for _, item in ipairs(section.items) do
            local name = child:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
            name:SetPoint("TOPLEFT", child, "TOPLEFT", 6, y - 5)
            name:SetWidth(LABEL_WIDTH - 6)
            name:SetJustifyH("LEFT")
            name:SetWordWrap(false)
            name:SetText(item.name)
            SAMPLE[section.key](child, item, y)
            y = y - ROW_HEIGHT[section.key]
        end
        y = y - SECTION_GAP
    end
    return -y
end

local function create()
    local frame = CreateFrame("Frame", "SwatchGallery", UIParent, "BackdropTemplate")
    frame:SetSize(WIDTH, HEIGHT)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
    frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    frame:SetBackdropColor(0.06, 0.06, 0.09, 0.96)
    frame:SetBackdropBorderColor(0.7, 0.6, 0.35, 1)
    if UISpecialFrames then table.insert(UISpecialFrames, "SwatchGallery") end -- Escape closes it (named frames only)

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -14)
    title:SetText("Swatch")
    local note = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    note:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -34)
    note:SetText("Everything Swatch registers with LibSharedMedia. Scroll for more.")

    local close = CreateFrame("Button", nil, frame)
    close:SetSize(22, 22)
    close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -8)
    local mark = close:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    mark:SetPoint("CENTER", close, "CENTER")
    mark:SetText("x")
    local lit = close:CreateTexture(nil, "HIGHLIGHT")
    lit:SetAllPoints(close)
    lit:SetColorTexture(1, 1, 1, 0.15)
    close:SetScript("OnClick", function() frame:Hide() end)

    local scroll = CreateFrame("ScrollFrame", nil, frame)
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -56)
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -14, 14)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local range = self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(math.max(0, math.min(range, (self:GetVerticalScroll() or 0) - delta * WHEEL_STEP)))
    end)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetWidth(CONTENT_WIDTH) -- a scroll child needs a size of its own
    child:SetHeight(1)
    scroll:SetScrollChild(child)
    child:SetHeight(populate(child))
    return frame
end

-- Builds the window the first time, then shows or hides it.
function ns.toggleGallery()
    if not window then
        window = create()
        window:Show()
    elseif window:IsShown() then
        window:Hide()
    else
        window:Show()
    end
end
