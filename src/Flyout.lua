-- Brassware's flyout: the small list that opens from the minimap button, one row for each registered addon
-- (Brassware.lua) with its round icon and its name, then a rule, then a row for every other minimap button the game
-- has (Discover.lua); each group by name. Left or right click on a row reaches that addon's own handler, just as on
-- its own rim button; hovering a row shows the addon's own tooltip. It is one column: a list longer than sixteen rows
-- (or than the screen has room for) scrolls with the mouse wheel, a thin bar at its edge showing where it is. The rows
-- are as wide as the longest name needs (158 to 268 pixels).
--
-- It closes when a row is clicked (before the addon's handler runs, so the window the addon opens is not covered), on
-- Escape, when the Brassware button is clicked again, and a moment after the pointer has been over it and left.
-- Nothing covers the screen behind it, so a click in the world is never swallowed.
--
-- Plain frames only, built on first use (see Minimap.lua).

local _, Brassware = ...

--------------------------------------------------------------------------------
-- Where things go (pure; tools/test_brassware.lua checks it)
--------------------------------------------------------------------------------

local ROW = 34        -- one row's height
local PAD = 8
local LIST_WIDTH = 158 -- a row's least width: room for the icon and a short title
local MAX_LIST_WIDTH = 268 -- and its most: a longer title is cut short with an ellipsis, so the flyout stays on screen
local ROW_EDGES = 44  -- what a row needs beside its title: the icon, the gap after it and the edges
local MAX_ROWS = 16   -- rows in view before the list scrolls
local RULE = 9        -- the height the rule between the two groups takes
local ICON = 28
local AWAY = 0.8      -- seconds with the pointer off the flyout and its button before it closes
local INSET = 6       -- the scrolling area is this far inside the window, clear of its border
local SCREEN_SHARE = 0.8 -- the most of the screen's height the flyout takes

-- Rows are numbered 1 up: ours first (`count` of them), then the others (`other`). `boundary` is the number of the
-- first of the others when both groups exist, or nil: the rule goes just above it.

-- How wide a row is for the widest title in it (in pixels): the title and its edges, but not under 158 or over 268.
function Brassware.rowWidth(titleWidth)
    return math.min(MAX_LIST_WIDTH, math.max(LIST_WIDTH, math.ceil(titleWidth or 0) + ROW_EDGES))
end

-- How big the flyout is for this many rows of ours and of the others, each `rowWidth` wide: one column, as tall as the
-- rows need but not over `maxHeight` (sixteen rows and a rule by default); `scrolls` says it is cut short, and
-- `contentHeight` is what the rows need.
function Brassware.layout(count, other, rowWidth, maxHeight)
    rowWidth = rowWidth or LIST_WIDTH
    count, other = math.max(0, count or 0), math.max(0, other or 0)
    local total = math.max(1, count + other)
    local gap = (count > 0 and other > 0) and RULE or 0
    local contentHeight = total * ROW + gap + 2 * PAD
    maxHeight = maxHeight or (MAX_ROWS * ROW + RULE + 2 * PAD)
    return {
        rows = total, columns = 1, width = rowWidth + 2 * PAD, contentHeight = contentHeight,
        height = math.min(contentHeight, maxHeight), scrolls = contentHeight > maxHeight,
    }
end

-- Where row i (1-based) starts from the top left of the list's content: x right, y down (positive numbers).
function Brassware.rowOffset(i, boundary)
    local y = PAD + (i - 1) * ROW
    if boundary ~= nil and i >= boundary then y = y + RULE end
    return PAD, y
end

-- Where the rule goes (x, y, width) for this boundary, or nil when there is none: in the middle of the gap under the
-- last row of ours.
function Brassware.rulePoint(boundary, rowWidth)
    if boundary == nil then return nil end
    local x, y = Brassware.rowOffset(boundary - 1, nil)
    return x, y + ROW + math.floor(RULE / 2), rowWidth or LIST_WIDTH
end

-- How far the list may scroll (pixels) when `view` of its `content` height is showing, and where the scroll bar's thumb
-- goes: its top as a share of the track and its height as one.
function Brassware.scrollRange(content, view)
    return math.max(0, (content or 0) - (view or 0))
end

-- Which corner of the flyout meets which corner of the button, from where the button is on the screen (its centre
-- bx, by; the screen's cx, cy): the flyout opens away from the nearest edges, so it is never pushed off screen.
-- Returns flyout point, button point, vertical offset.
function Brassware.flyoutPoints(bx, by, cx, cy)
    local side = bx >= cx and "RIGHT" or "LEFT"
    if by >= cy then return "TOP" .. side, "BOTTOM" .. side, -2 end
    return "BOTTOM" .. side, "TOP" .. side, 2
end

--------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------

local window, anchorButton
local rows = {}  -- the pool of row buttons
local tipSide = "ANCHOR_RIGHT" -- which side a row's tooltip opens on: away from the screen edge the flyout is nearest
local tipOwner   -- the row whose tooltip is up: only then is a tooltip ours to hide (it may be anyone else's)

local function fillTooltip(row)
    local entry = row.entry
    tipOwner = row
    GameTooltip:SetOwner(row, tipSide)
    if entry.tooltip then
        Brassware.callGuarded(entry.tooltip, GameTooltip)
    else
        GameTooltip:SetText(entry.title)
    end
    GameTooltip:Show()
end

-- The scroll position, kept inside what the content allows, and the thumb that shows it.
local function setScroll(value)
    if not (window and window.scroll) then return end
    local view = window.scroll.viewHeight or 0
    local max = Brassware.scrollRange(window.contentHeight, view)
    value = math.min(max, math.max(0, value or 0))
    window.scroll:SetVerticalScroll(value)
    window.scroll.offset = value
    local thumb = window.thumb
    if not thumb then return end
    if max <= 0 or view <= 0 then
        thumb:Hide()
        return
    end
    local track = view
    local height = math.max(20, math.floor(track * view / (view + max)))
    thumb:SetHeight(height)
    thumb:ClearAllPoints()
    thumb:SetPoint("TOPRIGHT", window, "TOPRIGHT", -2, -(INSET + math.floor((track - height) * value / max)))
    thumb:Show()
end

local function newRow(parent, index)
    local row = CreateFrame("Button", "BrasswareFlyoutButton" .. index, parent)
    row:SetSize(LIST_WIDTH, ROW)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    local lit = row:CreateTexture(nil, "HIGHLIGHT")
    lit:SetAllPoints(row)
    lit:SetColorTexture(1, 1, 1, 0.12)

    local icon = row:CreateTexture(nil, "ARTWORK")
    icon:SetSize(ICON, ICON)
    icon:SetPoint("LEFT", row, "LEFT", 4, 0)
    local mask = row:CreateMaskTexture()
    mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(icon)
    icon:AddMaskTexture(mask)
    row.icon = icon

    local label = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    label:SetPoint("LEFT", icon, "RIGHT", 8, 0)
    label:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    row.label = label

    -- Pressed: the icon dips a pixel, as Blizzard's own minimap buttons do.
    row:SetScript("OnMouseDown", function() icon:SetPoint("LEFT", row, "LEFT", 5, -1) end)
    row:SetScript("OnMouseUp", function() icon:SetPoint("LEFT", row, "LEFT", 4, 0) end)

    row:SetScript("OnClick", function(self, mouseButton)
        local entry = self.entry
        if tipOwner then GameTooltip:Hide() end
        tipOwner = nil
        window:Hide() -- first: the window the addon opens must not sit under this one
        if entry then Brassware.callGuarded(entry.onClick, mouseButton) end
    end)
    row:SetScript("OnEnter", fillTooltip)
    row:SetScript("OnLeave", function(self)
        if tipOwner == self then
            tipOwner = nil
            GameTooltip:Hide()
        end
    end)
    return row
end

-- Lays the entries out in the window: ours, a rule, the others. Returns how many rows there are.
local function refresh()
    if not window then return 0 end
    local list, ours = {}, Brassware.visible()
    for _, entry in ipairs(ours) do list[#list + 1] = entry end
    local others = Brassware.others()
    for _, entry in ipairs(others) do list[#list + 1] = entry end
    if #list == 0 then
        window:Hide()
        return 0
    end
    local boundary = (#ours > 0 and #others > 0) and (#ours + 1) or nil
    -- Names first: how wide the rows must be depends on the widest of them as drawn.
    local widest = 0
    for i, entry in ipairs(list) do
        local row = rows[i]
        if not row then
            row = newRow(window.content, i)
            rows[i] = row
        end
        row.entry = entry
        row.label:SetText(entry.title)
        local measure = row.label.GetUnboundedStringWidth or row.label.GetStringWidth
        widest = math.max(widest, measure(row.label) or 0)
    end
    local rowWidth = Brassware.rowWidth(widest)
    -- not taller than the screen has room for (the list scrolls instead)
    local screen = UIParent and UIParent.GetHeight and UIParent:GetHeight()
    local maxHeight = type(screen) == "number" and screen > 0 and math.floor(screen * SCREEN_SHARE) or nil
    if maxHeight then maxHeight = math.min(maxHeight, MAX_ROWS * ROW + RULE + 2 * PAD) end
    local size = Brassware.layout(#ours, #others, rowWidth, maxHeight)
    window:SetSize(size.width, size.height)
    window.contentHeight = size.contentHeight - 2 * INSET -- (what the scrolling area holds)
    window.scroll.viewHeight = size.height - 2 * INSET
    window.content:SetSize(size.width - 2 * INSET, size.contentHeight - 2 * INSET)
    for i, entry in ipairs(list) do
        local row = rows[i]
        row:SetSize(rowWidth, ROW)
        if entry.atlas then
            row.icon:SetAtlas(entry.atlas) -- sets the crop itself
        else
            row.icon:SetTexture(entry.icon)
            if entry.coords then
                row.icon:SetTexCoord(unpack(entry.coords))
            else
                row.icon:SetTexCoord(0, 1, 0, 1) -- the row may have shown a cropped icon before
            end
        end
        local x, y = Brassware.rowOffset(i, boundary)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", window.content, "TOPLEFT", x - INSET, -(y - INSET))
        row:Show()
    end
    for i = #list + 1, #rows do
        rows[i].entry = nil
        rows[i]:Hide()
    end
    local ruleX, ruleY, ruleWidth = Brassware.rulePoint(boundary, rowWidth)
    if ruleX then
        window.rule:ClearAllPoints()
        window.rule:SetPoint("TOPLEFT", window.content, "TOPLEFT", ruleX - INSET, -(ruleY - INSET))
        window.rule:SetSize(ruleWidth, 1)
        window.rule:Show()
    else
        window.rule:Hide()
    end
    setScroll(window.scroll.offset or 0) -- (kept in range: the list may have got shorter)
    return #list
end

local function create()
    window = CreateFrame("Frame", "BrasswareFlyout", UIParent, "BackdropTemplate")
    window:SetFrameStrata("DIALOG")
    window:SetClampedToScreen(true)
    window:EnableMouse(true)
    window:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    window:SetBackdropColor(0.06, 0.06, 0.09, 0.96)
    window:SetBackdropBorderColor(0.7, 0.6, 0.35, 1)
    if UISpecialFrames then table.insert(UISpecialFrames, "BrasswareFlyout") end -- Escape closes it (named frames only)

    -- The rows sit in a scrolling area inside the window; the mouse wheel moves it, a thin bar at the edge shows where it is.
    window.scroll = CreateFrame("ScrollFrame", nil, window)
    window.scroll:SetPoint("TOPLEFT", window, "TOPLEFT", INSET, -INSET)
    window.scroll:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -INSET, INSET)
    window.content = CreateFrame("Frame", nil, window.scroll)
    window.content:SetSize(1, 1)
    window.scroll:SetScrollChild(window.content)
    window.thumb = window:CreateTexture(nil, "OVERLAY")
    window.thumb:SetWidth(3)
    window.thumb:SetColorTexture(0.7, 0.6, 0.35, 0.7)
    window.thumb:Hide()
    local function wheel(_, delta) setScroll((window.scroll.offset or 0) - (delta or 0) * ROW * 2) end
    window.scroll:EnableMouseWheel(true)
    window.scroll:SetScript("OnMouseWheel", wheel)
    window:EnableMouseWheel(true)
    window:SetScript("OnMouseWheel", wheel)

    -- The rule between our addons and the others (placed in refresh).
    window.rule = window.content:CreateTexture(nil, "ARTWORK")
    window.rule:SetColorTexture(0.7, 0.6, 0.35, 0.6)
    window.rule:Hide()

    -- A moment after the pointer was over the flyout (or the button that opened it) and left, it closes. A flyout
    -- opened by /brassware with the pointer elsewhere waits until the pointer has been over it once.
    window:SetScript("OnUpdate", function(self, elapsed)
        local over = self:IsMouseOver() or (anchorButton ~= nil and anchorButton:IsMouseOver())
        if over then
            self.entered, self.away = true, 0
        elseif self.entered then
            self.away = (self.away or 0) + elapsed
            if self.away >= AWAY then self:Hide() end
        end
    end)
    window:SetScript("OnHide", function(self)
        self.entered, self.away = nil, 0
        -- Only a tooltip one of our rows put up: after an auto-close the visible tooltip is usually someone else's
        -- (a unit in the world, another addon's frame), and Halo watches GameTooltip show and hide.
        if tipOwner then
            tipOwner = nil
            GameTooltip:Hide()
        end
    end)
    window:Hide()
end

function Brassware.isFlyoutShown() return window ~= nil and window:IsShown() end

function Brassware.hideFlyout()
    if window then window:Hide() end
end

-- Opens the flyout by `anchor` (the Brassware button), or closes it if it is open. With no button on the screen it
-- opens in the middle of it.
function Brassware.toggleFlyout(anchor)
    if not window then create() end
    if window:IsShown() then
        window:Hide()
        return
    end
    window.scroll.offset = 0 -- opens at the top
    Brassware.collect() -- a button that has appeared or been shown since the last look leaves the rim as it is listed
    if refresh() == 0 then return end
    anchorButton = anchor
    window:ClearAllPoints()
    local bx, by = nil, nil
    if anchor and anchor.GetCenter then bx, by = anchor:GetCenter() end
    if bx and by then
        local cx, cy = UIParent:GetCenter()
        local mine, theirs, offset = Brassware.flyoutPoints(bx, by, cx or 0, cy or 0)
        window:SetPoint(mine, anchor, theirs, 0, offset)
        -- a tooltip opens away from the edge the flyout is nearest: to the left of a flyout on the right
        tipSide = mine:find("RIGHT", 1, true) and "ANCHOR_LEFT" or "ANCHOR_RIGHT"
    else
        window:SetPoint("CENTER", UIParent, "CENTER")
        tipSide = "ANCHOR_RIGHT"
    end
    window:Show()
end

-- Entries come and go while it is open: redraw.
Brassware.listen(function()
    if window and window:IsShown() then refresh() end
end)
