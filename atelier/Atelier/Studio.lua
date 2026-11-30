-- Studio: a stage on Atelier's page that shows a whole frame another addon offered (Atelier.Template, Api.lua), so
-- the look can be judged on the frame as a whole, and its parts picked there instead of from the selector.
--
-- The frame on the stage is a sample the addon builds for it (once, the first time it is shown). Every part the build
-- bound (Atelier.Bind) is an element of the catalog like any other, with the same override as the addon's real frames,
-- so a change made on the page shows on the sample at once, and a part is editable even when no real frame is on
-- screen.
--
-- Clicking the stage picks a part: of everything visible under the cursor, the smallest first (a title before the card
-- it sits on); clicking again at the same spot steps to the next one behind it, and round to the first. The outline on
-- hover is the part the click will pick; the gold one is the part the page shows now.

local _, ns = ...
local Studio = {}
ns.Studio = Studio

local L = ns.Layout
local PAD = L.INSET + 2 -- the sample's margin inside the stage
local MIN_HEIGHT, MAX_HEIGHT = 90, 200
local SAME_SPOT = 3 -- a click closer than this (screen pixels) to the last one steps to the next part

local stage, hit, hover, selected
local current -- { template, frame, parts = { { path, object, label } ... } }
local instances = {} -- template path -> current's table, or { failed = true }
local selectedPath
local pickPart, onChange -- set by create: choose a part's path in the editor; the choice changed
local last = { key = nil, index = 0, x = 0, y = 0 }

--------------------------------------------------------------------------------
-- What is under the cursor
--------------------------------------------------------------------------------

-- left, bottom, right, top in screen pixels (the units GetCursorPosition gives), or nil while it has no place yet.
-- Coordinates are in the units of the object's scale; a region has none of its own and takes its parent's.
local function bounds(object)
    local owner = object.GetEffectiveScale and object or (object.GetParent and object:GetParent())
    local scale = owner and owner.GetEffectiveScale and owner:GetEffectiveScale() or 1
    local left, bottom, width, height = object:GetRect()
    if not left then return nil end
    return left * scale, bottom * scale, (left + width) * scale, (bottom + height) * scale
end

-- The visible parts at a point, the smallest first, ties in the order they were bound.
function Studio.stackAt(parts, x, y)
    local stack = {}
    for index, part in ipairs(parts) do
        if part.object:IsVisible() then
            local l, b, r, t = bounds(part.object)
            if l and x >= l and x <= r and y >= b and y <= t then
                stack[#stack + 1] = { part = part, area = (r - l) * (t - b), index = index }
            end
        end
    end
    table.sort(stack, function(a, b)
        if a.area ~= b.area then return a.area < b.area end
        return a.index < b.index
    end)
    for i, entry in ipairs(stack) do stack[i] = entry.part end
    return stack
end

local function stackKey(stack)
    local names = {}
    for i, part in ipairs(stack) do names[i] = part.path end
    return table.concat(names, "|")
end

-- Which of the stack a click here picks: the next after the last click's when it was on this very stack, near here.
function Studio.nextIndex(stack, x, y)
    if #stack == 0 then return nil end
    if last.key == stackKey(stack) and math.abs(x - last.x) <= SAME_SPOT and math.abs(y - last.y) <= SAME_SPOT then
        return last.index % #stack + 1
    end
    return 1
end

--------------------------------------------------------------------------------
-- Outlines
--------------------------------------------------------------------------------

local function makeOutline(parent, r, g, b)
    local box = CreateFrame("Frame", nil, parent)
    box:Hide()
    box.edges = {}
    for i = 1, 4 do
        box.edges[i] = box:CreateTexture(nil, "OVERLAY")
        box.edges[i]:SetColorTexture(r, g, b, 1)
    end
    local e, T = box.edges, 2
    function box:Follow(object)
        for i = 1, 4 do e[i]:ClearAllPoints() end
        e[1]:SetPoint("TOPLEFT", object, "TOPLEFT"); e[1]:SetPoint("TOPRIGHT", object, "TOPRIGHT"); e[1]:SetHeight(T)
        e[2]:SetPoint("BOTTOMLEFT", object, "BOTTOMLEFT"); e[2]:SetPoint("BOTTOMRIGHT", object, "BOTTOMRIGHT")
        e[2]:SetHeight(T)
        e[3]:SetPoint("TOPLEFT", object, "TOPLEFT"); e[3]:SetPoint("BOTTOMLEFT", object, "BOTTOMLEFT"); e[3]:SetWidth(T)
        e[4]:SetPoint("TOPRIGHT", object, "TOPRIGHT"); e[4]:SetPoint("BOTTOMRIGHT", object, "BOTTOMRIGHT")
        e[4]:SetWidth(T)
        self:Show()
    end
    return box
end

-- The gold outline round the part the page shows (the first part of that path, if it is on the stage and visible).
local function showSelected()
    if not (selected and current) then return end
    for _, part in ipairs(current.parts) do
        if part.path == selectedPath and part.object:IsVisible() then selected:Follow(part.object); return end
    end
    selected:Hide()
end

function Studio.setSelected(path)
    selectedPath = path
    showSelected()
end

--------------------------------------------------------------------------------
-- The stage
--------------------------------------------------------------------------------

-- Size the stage to the sample: shrunk to fit the width and the height limit (never enlarged), as tall as the sample
-- is, within limits.
local function fit()
    if not current then return end
    local frame = current.frame
    local width, height = frame:GetSize()
    local scale = 1
    local availableWidth, availableHeight = stage:GetWidth() - 2 * PAD, MAX_HEIGHT - 2 * PAD
    if width > 0 and availableWidth > 0 then scale = math.min(scale, availableWidth / width) end
    if height > 0 then scale = math.min(scale, availableHeight / height) end
    if frame:GetScale() ~= scale then frame:SetScale(scale) end
    local wanted = math.min(MAX_HEIGHT, math.max(MIN_HEIGHT, height * scale + 2 * PAD))
    if stage:GetHeight() ~= wanted then stage:SetHeight(wanted) end
end

local function fail(template, why)
    instances[template.path] = { failed = true }
    geterrorhandler()(("Atelier: template %s of %s: %s"):format(template.label, template.addon, tostring(why)))
end

-- The sample of a template, built the first time (nil if it cannot be).
local function instanceOf(template)
    local made = instances[template.path]
    if made then return not made.failed and made or nil end
    local ok, frame, captured = ns.Registry.capture(template.build, stage)
    if not ok then fail(template, frame); return nil end
    if type(frame) ~= "table" or type(frame.GetObjectType) ~= "function" or not frame.SetPoint then
        fail(template, "build must return the frame it made"); return nil
    end
    local parts = {}
    for _, each in ipairs(captured) do
        local item = ns.Registry.item(each.path)
        parts[#parts + 1] = { path = each.path, object = each.object, label = item and item.label or each.path }
    end
    frame:SetParent(stage)
    frame:ClearAllPoints()
    frame:SetPoint("CENTER", stage, "CENTER")
    made = { template = template, frame = frame, parts = parts }
    instances[template.path] = made
    return made
end

local function chosen()
    local path = AtelierDB and AtelierDB.studio
    return path and ns.Templates.byPath[path] or nil
end

-- Whether a frame is on the stage now (its sample was built and is shown).
function Studio.active() return current ~= nil end

-- Whether an element is a part of the sample on the stage: the page shows only those on the Studio tab.
function Studio.hasPath(path)
    for _, part in ipairs(current and current.parts or {}) do
        if part.path == path then return true end
    end
    return false
end

-- Show what is chosen (building it the first time) and hide what was shown. True if the sample on stage changed, so
-- the page must look for its elements again: they may have just come to exist.
function Studio.sync()
    if not stage then return false end
    local template = chosen()
    local before = current
    if current and (not template or current.template ~= template) then
        current.frame:Hide()
        current = nil
    end
    if template and not current then
        current = instanceOf(template)
        if current then current.frame:Show() end
    end
    if not current then
        stage:Hide()
        stage:SetHeight(1)
        hover:Hide()
        selected:Hide()
    else
        stage:Show()
        hit:SetFrameLevel(stage:GetFrameLevel() + 200) -- over the sample, whatever level the page gave the stage
        fit()
        showSelected()
    end
    stage.dropdown:GenerateMenu() -- its text names the choice, and the addon that offers it may have loaded since
    return current ~= before
end

local function choose(template)
    if not AtelierDB then return end
    AtelierDB.studio = template and template.path or nil
    Studio.sync()
    if onChange then onChange() end
end

local function menu(_, root)
    root:CreateRadio("None", function() return chosen() == nil end, function() choose(nil) end)
    for _, template in ipairs(ns.Templates.list) do
        root:CreateRadio(("%s: %s"):format(template.addon, template.label), function() return chosen() == template end,
            function() choose(template) end)
    end
    if #ns.Templates.list == 0 then
        root:CreateTitle("No addon offers a frame yet (Atelier.Template).")
    end
end

local function describe(stack, index)
    GameTooltip:SetOwner(hit, "ANCHOR_CURSOR_RIGHT")
    GameTooltip:SetText(stack[index].label)
    if #stack > 1 then
        GameTooltip:AddLine(("%d of %d under the cursor; click again for the next."):format(index, #stack), 0.7, 0.7, 0.7)
    end
    GameTooltip:Show()
end

-- Builds, in `page` (the Studio tab), the dropdown that chooses a template at the top and the stage under it. Returns
-- the stage: it has no height while nothing is chosen, so what is anchored under it moves up.
--   pick(path)   a part was clicked
--   changed()    another sample is on stage
function Studio.create(page, pick, changed)
    pickPart, onChange = pick, changed

    stage = CreateFrame("Frame", nil, page, "BackdropTemplate")
    stage:SetHeight(1)
    stage:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    stage:SetBackdropColor(0.03, 0.03, 0.04, 0.95)
    stage:SetBackdropBorderColor(0.3, 0.3, 0.35, 1)
    stage:Hide()
    stage:SetScript("OnUpdate", fit) -- the sample may lay itself out again

    -- Over everything on the stage, so no part of the sample takes a click itself.
    hit = CreateFrame("Button", nil, stage)
    hit:SetAllPoints()
    hit:SetFrameLevel(stage:GetFrameLevel() + 200)
    hover = makeOutline(hit, 1, 1, 1)
    selected = makeOutline(hit, 1, 0.82, 0)

    local shownKey
    hit:SetScript("OnUpdate", function(self)
        if not (current and self:IsMouseOver()) then return end
        local x, y = GetCursorPosition()
        local stack = Studio.stackAt(current.parts, x, y)
        local index = Studio.nextIndex(stack, x, y)
        if not index then
            hover:Hide()
            GameTooltip:Hide()
            shownKey = nil
            return
        end
        local key = stackKey(stack) .. "#" .. index
        if key ~= shownKey then
            shownKey = key
            hover:Follow(stack[index].object)
            describe(stack, index)
        end
    end)
    hit:SetScript("OnLeave", function()
        hover:Hide()
        GameTooltip:Hide()
        shownKey = nil
    end)
    hit:SetScript("OnClick", function()
        if not current then return end
        local x, y = GetCursorPosition()
        local stack = Studio.stackAt(current.parts, x, y)
        local index = Studio.nextIndex(stack, x, y)
        if not index then return end
        last = { key = stackKey(stack), index = index, x = x, y = y }
        shownKey = nil
        if pickPart then pickPart(stack[index].path) end
    end)

    local dropdown = CreateFrame("DropdownButton", nil, page, "WowStyle1DropdownTemplate")
    dropdown:SetPoint("TOPLEFT", page, "TOPLEFT")
    dropdown:SetPoint("TOPRIGHT", page, "TOPRIGHT")
    dropdown:SetDefaultText("Choose a frame")
    dropdown:SetSelectionText(function()
        local template = chosen()
        return template and ("%s %s"):format(template.addon, template.label) or "Choose a frame"
    end)
    dropdown:SetupMenu(menu)
    stage:SetPoint("TOPLEFT", dropdown, "BOTTOMLEFT", 0, -L.GAP)
    stage:SetPoint("TOPRIGHT", dropdown, "BOTTOMRIGHT", 0, -L.GAP)
    stage.dropdown = dropdown
    return stage
end
