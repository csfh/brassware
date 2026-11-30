-- Picker: choose an element by pointing at it. "Pick element" on Atelier's page (or /atl pick) closes the Settings
-- window and lets you point at anything on the screen: the part under the cursor is outlined, with its name beside the
-- cursor. Scroll to step through everything under the cursor (the smallest first, like the Studio's stage), click to
-- choose, Esc or right-click to cancel. The Settings window then opens again on the Elements tab with that element
-- chosen, ready to customise.
--
-- What is under the cursor is worked out here, from every frame the game has (EnumerateFrames) and the textures and
-- texts they hold: visible, not fully transparent, and holding the cursor in their rectangle. The game's own click is
-- kept off the interface by a transparent frame over the whole screen while picking, so nothing is pressed by the pick.
-- A part whose rectangle is empty, or that the game does not let addons touch, is not offered. A frame of the whole
-- screen (UIParent, WorldFrame, a backdrop of full size) is not offered either: it is under everything.
--
-- A picked element that has a stable name (Paths.lua) joins the catalog, under "Picked", and its overrides are kept like
-- any other's, across reloads (restore() puts the "Picked" list back at login). One without a stable name (a pooled
-- icon, an unnamed region) is offered for this session only, as a registered item (Api.lua), under a name no other
-- session uses; restore() drops what an earlier session set on one.
--
-- A picked element belongs to no type (item.picked: Types.lua typeOf gives it none), so the look's types, such as the
-- "All Text" of the active preset, do not change it by being picked: only what you set on it yourself does.

local _, ns = ...
local Picker = {}
ns.Picker = Picker

local INTERVAL = 0.05    -- seconds between looks at what is under the cursor
local MOVED = 2          -- pixels the cursor must move before it is looked at again
local MAX_CHOICES = 40
local GROUP = "Picked"
local SESSION_GROUP = "Picked (this session)"
local ACCENT = { 0.35, 0.75, 1 }

local active, overlay, outline, label, text
local choices, index = {}, 1
local lastX, lastY, elapsed = nil, nil, 0
local ours = {}          -- our own frames: never offered
local sessionCount = 0

local function say(message) print("|cffffd100Atelier:|r " .. message) end

local secret = ns.secret -- (Secret.lua)

--------------------------------------------------------------------------------
-- What is under the cursor
--------------------------------------------------------------------------------

-- { left, bottom, width, height } in UIParent's units, or nil. A region has no scale of its own: it takes its parent's.
local function rectOf(object)
    local left, bottom, width, height = object:GetRect()
    if type(left) ~= "number" or type(width) ~= "number" or secret(left, bottom, width, height) then return nil end
    local owner = object.GetEffectiveScale and object or (object.GetParent and object:GetParent())
    local scale = owner and owner.GetEffectiveScale and owner:GetEffectiveScale() or 1
    if secret(scale) or type(scale) ~= "number" or scale <= 0 then return nil end
    local k = scale / UIParent:GetEffectiveScale()
    return { left * k, bottom * k, width * k, height * k }
end

local function holds(rect, x, y, margin)
    margin = margin or 0
    return x >= rect[1] - margin and x <= rect[1] + rect[3] + margin and y >= rect[2] - margin and y <= rect[2] + rect[4] + margin
end

local function visible(object)
    if not object:IsVisible() then return false end
    local alpha = object.GetEffectiveAlpha and object:GetEffectiveAlpha() or 1
    return type(alpha) ~= "number" or secret(alpha) or alpha > 0
end

-- Every offerable part at (x, y), in UIParent units, the smallest first. `frames` is an iterator of frames
-- (EnumerateFrames), so a test can hand in its own.
function Picker.stackAt(frames, x, y, screenW, screenH)
    local found, seen = {}, {}
    local function add(object, rect)
        if rect[3] <= 0 or rect[4] <= 0 then return end
        local ok, usable = pcall(ns.Store.usable, object)
        if not (ok and usable) then return end
        object = ns.Store.target(object) -- a bar's fill is the bar
        if seen[object] or ours[object] then return end
        seen[object] = true
        found[#found + 1] = { object = object, area = rect[3] * rect[4], order = #found }
    end

    local function consider(frame)
        if ours[frame] or frame == UIParent or frame == WorldFrame then return end
        if frame.IsForbidden and frame:IsForbidden() then return end
        if not visible(frame) then return end
        local rect = rectOf(frame)
        if rect then
            if holds(rect, x, y) and not (rect[3] >= screenW and rect[4] >= screenH) then add(frame, rect) end
        end
        -- its textures and texts, which may reach a little beyond it
        if frame.GetRegions and (not rect or holds(rect, x, y, 64)) then
            for _, region in ipairs({ frame:GetRegions() }) do
                if region.GetRect and visible(region) then
                    local regionRect = rectOf(region)
                    if regionRect and holds(regionRect, x, y) then add(region, regionRect) end
                end
            end
        end
    end

    for frame in frames do
        pcall(consider, frame) -- (an object the game forbids raises when touched: that one is just not offered)
        if #found >= MAX_CHOICES * 4 then break end
    end
    table.sort(found, function(a, b)
        if a.area ~= b.area then return a.area < b.area end
        return a.order < b.order
    end)
    local list = {}
    for i = 1, math.min(#found, MAX_CHOICES) do list[i] = found[i].object end
    return list
end

local function allFrames()
    local frame
    return function()
        frame = EnumerateFrames(frame)
        return frame
    end
end

--------------------------------------------------------------------------------
-- Names
--------------------------------------------------------------------------------

local KIND_NAME = { Texture = "Texture", StatusBar = "Bar", FontString = "Text", Frame = "Frame" }

-- "Texture  PlayerFrame.PlayerFrameContainer.FrameTexture" and whether the name is a stable one.
local function describe(object)
    local path, name = ns.Paths.describe(object)
    local kind = KIND_NAME[ns.Store.kind(object)] or "?"
    if #name > 64 then name = "..." .. name:sub(-61) end
    return kind, name, path ~= nil
end

-- The last two parts of a path, for the picker list: "PlayerFrameContainer -> FrameTexture".
local function shortName(path)
    local parts = {}
    for part in path:gmatch("[^%.]+") do parts[#parts + 1] = part end
    if #parts <= 1 then return path end
    return parts[#parts - 1] .. " -> " .. parts[#parts]
end

--------------------------------------------------------------------------------
-- The overlay
--------------------------------------------------------------------------------

local function line(parent, a, b, width, height)
    local t = parent:CreateTexture(nil, "BORDER")
    t:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 1)
    t:SetPoint(a); t:SetPoint(b)
    if width then t:SetWidth(width) end
    if height then t:SetHeight(height) end
end

local function show()
    local object = choices[index]
    if not object then
        outline:Hide()
        text:SetText("Nothing here to pick\nEsc or right-click: cancel")
    else
        local ok, rect = pcall(rectOf, object)
        if ok and rect then
            outline:ClearAllPoints()
            outline:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", rect[1], rect[2])
            outline:SetSize(rect[3], rect[4])
            outline:Show()
        else
            outline:Hide()
        end
        local kind, name, stable = describe(object)
        text:SetText(("%s  %s%s\n|cff999999%d of %d   scroll: next   click: pick   Esc: cancel|r"):format(
            kind, name, stable and "" or "  |cffff9933(this session only)|r", index, #choices))
    end
    local w, h = text:GetStringWidth() + 16, text:GetStringHeight() + 12
    label:SetSize(w, h)
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    x, y = x / scale + 18, y / scale + 18
    x = math.max(4, math.min(x, UIParent:GetWidth() - w - 4))
    y = math.max(4, math.min(y, UIParent:GetHeight() - h - 4))
    label:ClearAllPoints()
    label:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x, y)
end

local function look()
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    choices = Picker.stackAt(allFrames(), x / scale, y / scale, UIParent:GetWidth(), UIParent:GetHeight())
    index = 1
    show()
end

local finish, cancel -- (below)

local function create()
    overlay = CreateFrame("Frame", "AtelierPickerOverlay", UIParent)
    overlay:SetAllPoints(UIParent)
    overlay:SetFrameStrata("TOOLTIP")
    overlay:SetFrameLevel(9000)
    overlay:EnableMouse(true)
    overlay:EnableMouseWheel(true)
    overlay:EnableKeyboard(true)
    overlay:SetPropagateKeyboardInput(true)
    overlay:Hide()
    ours[overlay] = true

    outline = CreateFrame("Frame", nil, overlay)
    outline:SetFrameLevel(9001)
    ours[outline] = true
    local fill = outline:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    fill:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.18)
    line(outline, "TOPLEFT", "TOPRIGHT", nil, 1)
    line(outline, "BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
    line(outline, "TOPLEFT", "BOTTOMLEFT", 1, nil)
    line(outline, "TOPRIGHT", "BOTTOMRIGHT", 1, nil)

    label = CreateFrame("Frame", nil, overlay)
    label:SetFrameLevel(9002)
    ours[label] = true
    local back = label:CreateTexture(nil, "BACKGROUND")
    back:SetAllPoints()
    back:SetColorTexture(0.04, 0.04, 0.05, 0.92)
    text = label:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("TOPLEFT", 8, -6)
    text:SetJustifyH("LEFT")
    text:SetSpacing(3)

    overlay:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < INTERVAL then return end
        elapsed = 0
        local x, y = GetCursorPosition()
        if lastX and math.abs(x - lastX) < MOVED and math.abs(y - lastY) < MOVED then return end
        lastX, lastY = x, y
        look()
    end)
    overlay:SetScript("OnMouseWheel", function(_, delta)
        if #choices < 2 then return end
        index = (index - (delta > 0 and 1 or -1) - 1) % #choices + 1
        show()
    end)
    overlay:SetScript("OnMouseUp", function(_, button)
        if button == "LeftButton" then finish() else cancel() end
    end)
    overlay:SetScript("OnKeyDown", function(self, key)
        if key == "ESCAPE" then
            self:SetPropagateKeyboardInput(false)
            cancel()
        else
            self:SetPropagateKeyboardInput(true)
        end
    end)
    overlay:RegisterEvent("PLAYER_REGEN_DISABLED")
    overlay:SetScript("OnEvent", function()
        if active then
            say("picking stopped: the game does not let addons open its settings in combat. Type /atl to continue.")
            Picker.stop()
        end
    end)
end

function Picker.stop()
    if not active then return end
    active = false
    overlay:Hide()
    choices, lastX, lastY = {}, nil, nil
end

--------------------------------------------------------------------------------
-- Taking a pick into the catalog
--------------------------------------------------------------------------------

-- The path an element is edited under, adding it to the catalog if it is not in it; nil and a reason if it cannot be.
function Picker.adopt(object)
    object = ns.Store.target(object)
    local ok, why = ns.Store.usable(object)
    if not ok then return nil, why end
    local kind = ns.Store.kind(object)
    local path = ns.Paths.describe(object)
    if path then
        if ns.Catalog.find(path) then return path end
        ns.Catalog.join(GROUP, { kind = kind, label = shortName(path), paths = { path }, picked = true })
        ns.Store.declared(path)
        return path -- (a picked element is in no type: Types.lua typeOf; only its own overrides change it)
    end
    -- no stable name: a registered item bound to this very object, for this session
    sessionCount = sessionCount + 1
    local key = ("picked%d_%d"):format(time(), sessionCount) -- (never a name an earlier session used: see restore)
    local _, name = ns.Paths.describe(object)
    local okDeclare, declared = pcall(ns.Registry.declare, "Atelier", key,
        { area = SESSION_GROUP, label = (name ~= "?" and name or kind) .. " #" .. sessionCount, kind = kind }, true)
    if not okDeclare then return nil, tostring(declared) end
    local okBind, err = pcall(Atelier.Bind, "Atelier", key, object)
    if not okBind then return nil, tostring(err) end
    return declared
end

-- Put the "Picked" list back at login: every element the saved look sets that no catalog item names (a path the editor
-- found for you last time). Its kind is what its edit recorded.
function Picker.restore()
    local d = AtelierDB
    if not d then return end
    -- what was set on a this-session pick means nothing now (the object is gone, and its name is never used again)
    for _, saved in ipairs({ d.look and d.look.elements or {}, d.edits or {} }) do
        for path in pairs(saved) do
            if type(path) == "string" and path:find("^@Atelier/picked") then saved[path] = nil end
        end
    end
    local paths = {}
    for path in pairs(d.look and d.look.elements or {}) do paths[path] = true end
    for path in pairs(d.edits or {}) do paths[path] = true end
    for path in pairs(paths) do
        if type(path) == "string" and path:sub(1, 1) ~= "@" and not ns.Catalog.find(path) then
            local edit = d.edits and d.edits[path]
            local kind = edit and edit.kind
            if kind == "Texture" or kind == "FontString" or kind == "StatusBar" or kind == "Frame" then
                ns.Catalog.join(GROUP, { kind = kind, label = shortName(path), paths = { path }, picked = true })
            end
        end
    end
end

--------------------------------------------------------------------------------
-- Start, finish, cancel
--------------------------------------------------------------------------------

local function closeSettings()
    local panel = _G.SettingsPanel
    if panel and panel:IsShown() then pcall(HideUIPanel or panel.Hide, panel) end
end

local function reopen()
    ns.Editor.openTab("elements")
    -- the game may refuse to open it from here (it is protected in some states): say so rather than leave you waiting
    C_Timer.After(0.3, function()
        if _G.SettingsPanel and not _G.SettingsPanel:IsShown() then say("type /atl to open the page.") end
    end)
end

function finish()
    local object = choices[index]
    Picker.stop()
    if not object then ns.Editor.open(); return end
    local path, why = Picker.adopt(object)
    if not path then
        say("can't edit that one: " .. tostring(why) .. ".")
        reopen()
        return
    end
    ns.Editor.select(path) -- first: the page, when it shows, finds it chosen
    reopen()
end

function cancel()
    Picker.stop()
    ns.Editor.open() -- where it was
end

function Picker.start()
    if active then return end
    if InCombatLockdown and InCombatLockdown() then
        say("can't pick in combat: the game does not let addons open its settings then.")
        return
    end
    if not overlay then create() end
    closeSettings()
    active, lastX, lastY, elapsed = true, nil, nil, INTERVAL
    choices, index = {}, 1
    overlay:Show()
    look()
end
