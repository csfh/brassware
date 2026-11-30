-- PresetList: the Presets tab. Every preset (None, the built-in ones, yours) as a row: what it sets, whether this
-- client has the media it needs, and Apply, Duplicate, Rename, Delete (the last two on your own only). The chosen
-- preset is tinted, with "(edited)" when the look has moved off it. The bar above the tabs (Editor.lua) works on
-- the chosen preset; this list works on any of them.

local _, ns = ...
local PresetList = {}
ns.PresetList = PresetList

local L = ns.Layout
local ROW = 52 -- a row's height (48) and the gap under it (4)
local PAD = 10 -- inside a row
local BUTTON_WIDTH, BUTTON_GAP = 76, L.GAP

local page, scroll, content
local rows = {}
local actions -- { apply(name), changed(), say(text) }

-- The rename dialog (the game's StaticPopup: GetEditBoxText and StaticPopup_Hide, as its own dialogs use them). It
-- renames `renaming`, set when a row's Rename is clicked.
local renaming

local function renameTo(dialog)
    local ok, result = ns.Presets.rename(renaming, dialog:GetEditBoxText())
    if actions then
        if not ok then actions.say(result) end
        actions.changed()
    end
end

StaticPopupDialogs["ATELIER_RENAME_PRESET"] = {
    text = "Rename the preset %s to:",
    button1 = ACCEPT,
    button2 = CANCEL,
    hasEditBox = 1,
    maxLetters = 40,
    timeout = 0,
    whileDead = 1,
    hideOnEscape = 1,
    OnShow = function(dialog)
        local box = dialog:GetEditBox()
        box:SetText(renaming or "")
        box:HighlightText()
    end,
    OnAccept = renameTo,
    EditBoxOnEnterPressed = function(box)
        renameTo(box:GetParent())
        StaticPopup_Hide("ATELIER_RENAME_PRESET")
    end,
    EditBoxOnEscapePressed = function() StaticPopup_Hide("ATELIER_RENAME_PRESET") end,
}

local function count(t)
    local n = 0
    for _, values in pairs(t or {}) do if next(values) then n = n + 1 end end
    return n
end

-- "3 types, 12 elements" (what a preset sets), with the media this client lacks.
local function summary(p)
    local text = ("Sets %d types, %d elements"):format(count(p.types), count(p.elements))
    local ok, missing = ns.Presets.available(p)
    if not ok then text = text .. "  |cffff9933missing: " .. table.concat(missing, ", ") .. "|r" end
    return text
end

local function button(parent, text)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(BUTTON_WIDTH, L.CONTROL)
    b:SetText(text)
    return b
end

local function makeRow(index)
    local row = CreateFrame("Frame", nil, content)
    row:SetHeight(ROW - 4)
    row.tint = row:CreateTexture(nil, "BACKGROUND")
    row.tint:SetAllPoints()
    row.name = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    row.name:SetPoint("TOPLEFT", PAD, -9)
    row.name:SetJustifyH("LEFT")
    row.info = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    row.info:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -4)
    row.info:SetJustifyH("LEFT")

    row.delete = button(row, "Delete")
    row.delete:SetPoint("RIGHT", -PAD, 0)
    row.rename = button(row, "Rename")
    row.rename:SetPoint("RIGHT", row.delete, "LEFT", -BUTTON_GAP, 0)
    row.duplicate = button(row, "Duplicate")
    row.duplicate:SetPoint("RIGHT", row.rename, "LEFT", -BUTTON_GAP, 0)
    row.apply = button(row, "Apply")
    row.apply:SetPoint("RIGHT", row.duplicate, "LEFT", -BUTTON_GAP, 0)
    -- the texts stop short of the buttons
    row.name:SetPoint("RIGHT", row.apply, "LEFT", -L.GAP, 0)
    row.info:SetPoint("RIGHT", row.apply, "LEFT", -L.GAP, 0)
    rows[index] = row
    return row
end

-- Draw the list again (when the page is shown; calls while it is not shown do nothing, as it draws on show).
function PresetList.refresh()
    if not (page and page:IsVisible()) then return end
    local selected, edited = ns.Presets.selected(), ns.Presets.edited()
    local entries = { { none = true } }
    for _, p in ipairs(ns.Presets.list()) do entries[#entries + 1] = p end

    for i, p in ipairs(entries) do
        local row = rows[i] or makeRow(i)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(i - 1) * ROW)
        row:SetPoint("RIGHT", content, "RIGHT")
        local chosen = (p.none and selected == nil) or (selected ~= nil and selected.name == p.name)
        row.tint:SetColorTexture(1, 1, 1, chosen and 0.10 or 0.03)
        local label = p.none and "None" or p.name
        if p.builtin then label = label .. "  |cff888888built-in|r" end
        if chosen and edited then label = label .. "  |cffff9933(edited)|r" end
        row.name:SetText(label)
        row.info:SetText(p.none and "Nothing set: every part as the game draws it" or summary(p))

        local name = p.name
        row.apply:SetScript("OnClick", function() actions.apply(not p.none and name or nil) end)
        row.duplicate:SetShown(not p.none)
        row.rename:SetShown(not p.none)
        row.delete:SetShown(not p.none)
        row.duplicate:SetScript("OnClick", function()
            local ok, result = ns.Presets.duplicate(name)
            actions.say(ok and ("copied to " .. result .. ".") or result)
            actions.changed()
        end)
        local own = not p.none and not p.builtin
        row.rename:SetEnabled(own)
        row.delete:SetEnabled(own)
        row.rename:SetScript("OnClick", function()
            renaming = name
            StaticPopup_Show("ATELIER_RENAME_PRESET", name)
        end)
        row.delete:SetScript("OnClick", function()
            if ns.Presets.delete(name) then
                actions.say(("deleted %s; what it set is still shown, under None."):format(name))
            end
            actions.changed()
        end)
        row:Show()
    end
    for i = #entries + 1, #rows do rows[i]:Hide() end
    content:SetHeight(math.max(1, #entries * ROW))
end

-- Builds the list in `host`, the Presets page. `acts`: apply(name or nil) chooses a preset, changed() the presets
-- or the look changed (the page redraws), say(text) tells the user something.
function PresetList.create(host, acts)
    page, actions = host, acts
    scroll = CreateFrame("ScrollFrame", "AtelierPresetScroll", page, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", page, "TOPLEFT")
    scroll:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -24, 0)
    content = CreateFrame("Frame", nil, scroll)
    content:SetSize(400, 1)
    scroll:SetScrollChild(content)
    scroll:SetScript("OnSizeChanged", function(_, width) content:SetWidth(math.max(300, width or 400)) end)
    page:SetScript("OnShow", PresetList.refresh)
end
