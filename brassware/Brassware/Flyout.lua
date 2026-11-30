-- Brassware's flyout: the small list that opens from the minimap button, one row for each registered addon
-- (Brassware.lua) with its round icon and its name, then a rule, then a row for every other minimap button the game
-- has (Discover.lua); each group by name. Left or right click on a row reaches that addon's own handler, just as on
-- its own rim button; hovering a row shows the addon's own tooltip. A list longer than sixteen rows wraps into
-- columns, and the rows are as wide as the longest name needs (158 to 268 pixels).
--
-- It closes when a row is clicked (before the addon's handler runs, so the window the addon opens is not covered), on
-- Escape, when the Brassware button is clicked again, and a moment after the pointer has been over it and left.
-- Nothing covers the screen behind it, so a click in the world is never swallowed.
--
-- Plain frames only, built on first use (see Minimap.lua).

local _, Brassware = ...

--------------------------------------------------------------------------------
-- Where things go (pure; brassware/tools/test_brassware.lua checks it)
--------------------------------------------------------------------------------

local ROW = 34        -- one row's height
local PAD = 8
local LIST_WIDTH = 158 -- a row's least width: room for the icon and a short title
local MAX_LIST_WIDTH = 268 -- and its most: a longer title is cut short with an ellipsis, so the flyout stays on screen
local ROW_EDGES = 44  -- what a row needs beside its title: the icon, the gap after it and the edges
local MAX_ROWS = 16   -- rows in a column before the list wraps into the next
local COLUMN_GAP = 6
local RULE = 9        -- the height the rule between the two groups takes
local ICON = 28
local AWAY = 0.8      -- seconds with the pointer off the flyout and its button before it closes

-- Rows are numbered 1 up: ours first (`count` of them), then the others (`other`). `boundary` is the number of the
-- first of the others when both groups exist, or nil: the rule goes just above it, unless it begins a column, where
-- the column break does the same job.
local function ruleInColumn(boundary)
    return boundary ~= nil and (boundary - 1) % MAX_ROWS > 0
end

-- How wide a row is for the widest title in it (in pixels): the title and its edges, but not under 158 or over 268.
function Brassware.rowWidth(titleWidth)
    return math.min(MAX_LIST_WIDTH, math.max(LIST_WIDTH, math.ceil(titleWidth or 0) + ROW_EDGES))
end

-- How big the flyout is for this many rows of ours and of the others, each `rowWidth` wide.
function Brassware.layout(count, other, rowWidth)
    rowWidth = rowWidth or LIST_WIDTH
    count, other = math.max(0, count or 0), math.max(0, other or 0)
    local total = math.max(1, count + other)
    local boundary = (count > 0 and other > 0) and (count + 1) or nil
    local columns = math.ceil(total / MAX_ROWS)
    local tallest = 0
    for column = 1, columns do
        local first, last = (column - 1) * MAX_ROWS + 1, math.min(column * MAX_ROWS, total)
        local height = (last - first + 1) * ROW
        if ruleInColumn(boundary) and boundary > first and boundary <= last then height = height + RULE end
        tallest = math.max(tallest, height)
    end
    return {
        rows = total, columns = columns,
        width = columns * rowWidth + (columns - 1) * COLUMN_GAP + 2 * PAD, height = tallest + 2 * PAD,
    }
end

-- Where row i (1-based) starts from the flyout's top left: x right, y down (positive numbers).
function Brassware.rowOffset(i, boundary, rowWidth)
    local column, inColumn = math.floor((i - 1) / MAX_ROWS), (i - 1) % MAX_ROWS
    local y = PAD + inColumn * ROW
    if ruleInColumn(boundary) and i >= boundary and column == math.floor((boundary - 1) / MAX_ROWS) then
        y = y + RULE
    end
    return PAD + column * ((rowWidth or LIST_WIDTH) + COLUMN_GAP), y
end

-- Where the rule goes (x, y, width) for this boundary, or nil when there is none: in the middle of the gap under the
-- last row of ours.
function Brassware.rulePoint(boundary, rowWidth)
    if not ruleInColumn(boundary) then return nil end
    local x, y = Brassware.rowOffset(boundary - 1, nil, rowWidth)
    return x, y + ROW + math.floor(RULE / 2), rowWidth or LIST_WIDTH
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
        entry.tooltip(GameTooltip)
    else
        GameTooltip:SetText(entry.title)
    end
    GameTooltip:Show()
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
        if entry then entry.onClick(mouseButton) end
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
            row = newRow(window, i)
            rows[i] = row
        end
        row.entry = entry
        row.label:SetText(entry.title)
        local measure = row.label.GetUnboundedStringWidth or row.label.GetStringWidth
        widest = math.max(widest, measure(row.label) or 0)
    end
    local rowWidth = Brassware.rowWidth(widest)
    local size = Brassware.layout(#ours, #others, rowWidth)
    window:SetSize(size.width, size.height)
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
        local x, y = Brassware.rowOffset(i, boundary, rowWidth)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", window, "TOPLEFT", x, -y)
        row:Show()
    end
    for i = #list + 1, #rows do
        rows[i].entry = nil
        rows[i]:Hide()
    end
    local ruleX, ruleY, ruleWidth = Brassware.rulePoint(boundary, rowWidth)
    if ruleX then
        window.rule:ClearAllPoints()
        window.rule:SetPoint("TOPLEFT", window, "TOPLEFT", ruleX, -ruleY)
        window.rule:SetSize(ruleWidth, 1)
        window.rule:Show()
    else
        window.rule:Hide()
    end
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

    -- The rule between our addons and the others (placed in refresh).
    window.rule = window:CreateTexture(nil, "ARTWORK")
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
