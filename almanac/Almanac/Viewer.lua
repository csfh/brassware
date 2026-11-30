-- Almanac's viewer: a window that shows this character's newest snapshot at a glance: when it was taken and why, and
-- one row per section with how much it holds (or the error that cost the section). Opened from the minimap button
-- (Minimap.lua) or /almanac. It only reads: the snapshots themselves are still written for agents and other addons.
--
-- Plain frames only (a backdrop, a template-less scroll frame, our own close button): there is no Blizzard UI source
-- here to check a template against. The window is built on first open, never at load, so a mistake in it cannot stop
-- the snapshots (Core.lua loads first).

local _, Almanac = ...

local ui = {}
Almanac.ui = ui

--------------------------------------------------------------------------------
-- What to show (pure; almanac/tools/test_viewer.lua checks it)
--------------------------------------------------------------------------------

-- "3 minutes ago": seconds -> words.
function ui.age(seconds)
    seconds = tonumber(seconds) or 0
    if seconds < 0 then seconds = 0 end
    local function unit(n, word) return n .. " " .. word .. (n == 1 and "" or "s") .. " ago" end
    if seconds < 60 then return "just now" end
    if seconds < 3600 then return unit(math.floor(seconds / 60), "minute") end
    if seconds < 86400 then return unit(math.floor(seconds / 3600), "hour") end
    return unit(math.floor(seconds / 86400), "day")
end

local function count(value)
    local n = 0
    for _ in pairs(value) do n = n + 1 end
    return n
end

-- One short phrase for what a section holds, without knowing the section: a list is "N entries"; a table of fields
-- names its biggest lists ("completed 312, log 24"), or counts its fields when it has none.
function ui.summarize(value)
    if type(value) ~= "table" then return tostring(value) end
    local n = #value
    if n > 0 then return n .. (n == 1 and " entry" or " entries") end
    local lists = {}
    for key, child in pairs(value) do
        if type(child) == "table" and #child > 0 then lists[#lists + 1] = { tostring(key), #child } end
    end
    if #lists > 0 then
        table.sort(lists, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
        local parts = {}
        for i = 1, math.min(3, #lists) do parts[i] = lists[i][1] .. " " .. lists[i][2] end
        return table.concat(parts, ", ")
    end
    local fields = count(value)
    if fields == 0 then return "empty" end
    return fields .. (fields == 1 and " field" or " fields")
end

-- snapshot: the newest one (or nil); now: epoch seconds; info: { kept, keep, characters } for the footer line.
-- Returns { lines = { header text, ... }, rows = { { name, text, failed }, ... } }.
function ui.describe(snapshot, now, info)
    info = info or {}
    if type(snapshot) ~= "table" then
        return {
            lines = { "No snapshot yet.", "Almanac takes the first one 8 seconds after the world loads." },
            rows = {},
        }
    end
    local lines = {}
    local when = snapshot.localTime or snapshot.utc or "an unknown time"
    local age = snapshot.time and now and (" (" .. ui.age(now - snapshot.time) .. ")") or ""
    lines[1] = (snapshot.character and (snapshot.character .. ": ") or "") .. "taken " .. when .. age
    local game = type(snapshot.game) == "table" and snapshot.game.version
    lines[2] = "Why: " .. tostring(snapshot.trigger or "unknown") .. (game and (", game " .. tostring(game)) or "")
    if info.kept then
        lines[3] = ("%d of %d snapshots kept for this character"):format(info.kept, info.keep or info.kept)
            .. (info.characters and info.characters > 1 and (", %d characters saved"):format(info.characters) or "")
    end

    local rows = {}
    local names = {}
    for name in pairs(type(snapshot.data) == "table" and snapshot.data or {}) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        local ok, text = pcall(ui.summarize, snapshot.data[name])
        rows[#rows + 1] = { name = name, text = ok and text or "unreadable", failed = not ok }
    end
    local failed = {}
    for name in pairs(type(snapshot.errors) == "table" and snapshot.errors or {}) do failed[#failed + 1] = name end
    table.sort(failed)
    for _, name in ipairs(failed) do
        local message = tostring(snapshot.errors[name]):gsub("%s+", " ")
        if #message > 70 then message = message:sub(1, 67) .. "..." end
        rows[#rows + 1] = { name = name, text = "failed: " .. message, failed = true }
    end
    return { lines = lines, rows = rows }
end

-- Gathers what describe needs from the live addon.
function ui.model()
    local snapshot = Almanac.GetLatest()
    local info
    if snapshot then
        local key = Almanac.characterKey()
        local char = AlmanacDB and AlmanacDB.characters and AlmanacDB.characters[key]
        info = {
            kept = char and char.order and #char.order or 1,
            keep = AlmanacDB and AlmanacDB.settings and AlmanacDB.settings.maxSnapshots,
            characters = #Almanac.Characters(),
        }
    end
    return ui.describe(snapshot, time(), info)
end

--------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------

local WIDTH, HEIGHT = 460, 480
local CONTENT_WIDTH = 420
local NAME_WIDTH = 140
local ROW_HEIGHT = 20
local WHEEL_STEP = 40

local window, scroll, child, title, header
local rows = {} -- the pool of row texts: { name = fontstring, text = fontstring }

local function row(i)
    local r = rows[i]
    if not r then
        r = { name = child:CreateFontString(nil, "ARTWORK", "GameFontNormal"),
            text = child:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall") }
        r.name:SetWidth(NAME_WIDTH)
        r.name:SetJustifyH("LEFT")
        r.name:SetWordWrap(false)
        r.text:SetWidth(CONTENT_WIDTH - NAME_WIDTH - 10)
        r.text:SetJustifyH("LEFT")
        r.text:SetWordWrap(false)
        rows[i] = r
    end
    return r
end

-- Draws the newest snapshot: the header lines and a row per section, reusing the pooled texts.
local function render()
    local model = ui.model()
    for i = 1, 3 do
        header[i]:SetText(model.lines[i] or "")
    end
    for i, entry in ipairs(model.rows) do
        local r = row(i)
        local y = -((i - 1) * ROW_HEIGHT) - 4
        r.name:ClearAllPoints()
        r.name:SetPoint("TOPLEFT", child, "TOPLEFT", 4, y)
        r.name:SetText(entry.name)
        r.text:ClearAllPoints()
        r.text:SetPoint("TOPLEFT", child, "TOPLEFT", NAME_WIDTH + 14, y - 2)
        r.text:SetText(entry.text)
        if entry.failed then r.text:SetTextColor(1, 0.4, 0.4, 1) else r.text:SetTextColor(0.85, 0.85, 0.85, 1) end
        r.name:Show()
        r.text:Show()
    end
    for i = #model.rows + 1, #rows do
        rows[i].name:Hide()
        rows[i].text:Hide()
    end
    child:SetHeight(math.max(1, #model.rows * ROW_HEIGHT + 8))
    local range = scroll:GetVerticalScrollRange() or 0
    if (scroll:GetVerticalScroll() or 0) > range then scroll:SetVerticalScroll(range) end
end

local function create()
    local frame = CreateFrame("Frame", "AlmanacViewer", UIParent, "BackdropTemplate")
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
    if UISpecialFrames then table.insert(UISpecialFrames, "AlmanacViewer") end -- Escape closes it (named frames only)

    title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -14)
    title:SetText("Almanac")
    header = {}
    for i = 1, 3 do
        header[i] = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        header[i]:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -34 - (i - 1) * 15)
        header[i]:SetWidth(WIDTH - 32)
        header[i]:SetJustifyH("LEFT")
        header[i]:SetWordWrap(false)
    end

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

    scroll = CreateFrame("ScrollFrame", nil, frame)
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -88)
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -14, 14)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local range = self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(math.max(0, math.min(range, (self:GetVerticalScroll() or 0) - delta * WHEEL_STEP)))
    end)
    child = CreateFrame("Frame", nil, scroll)
    child:SetWidth(CONTENT_WIDTH) -- a scroll child needs a size of its own
    child:SetHeight(1)
    scroll:SetScrollChild(child)
    frame:Hide() -- a new frame starts shown; toggleViewer shows it once it has something to draw
    return frame
end

-- Builds the window the first time, then shows or hides it; every time it opens it reads the newest snapshot.
function ui.toggleViewer()
    if not window then window = create() end
    if window:IsShown() then
        window:Hide()
    else
        render()
        window:Show()
    end
end

-- A snapshot taken while the window is open: show it.
Almanac.OnSnapshot(function()
    if window and window:IsShown() then render() end
end)
