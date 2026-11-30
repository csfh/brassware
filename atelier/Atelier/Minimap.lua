-- Atelier's minimap button: the workshop icon on the minimap's edge. Left-click opens Atelier's settings page,
-- right-click its Media tab, drag moves it round the rim. Where it sits and whether it shows are kept in
-- AtelierDB.minimap; the checkbox on the settings page and /atelier minimap switch it on and off.
--
-- Brassware (optional): when it is installed, this button is registered with it and lives in its one minimap button
-- instead of on the rim (see join). Without Brassware nothing changes. While grouped, the saved angle and hide switch
-- here are left alone, so removing Brassware brings the rim button back where it was.

local _, ns = ...

local ICON = "Interface\\AddOns\\Atelier\\Media\\Atelier"
local DEFAULT_ANGLE = 245 -- degrees, counter-clockwise from the right: lower left of the rim, clear of Toaster's (200)
local RIM = 5 -- how far outside the minimap's edge the button's centre sits

local ID = "Atelier" -- what Brassware calls this button
local button
local grouped -- true once Brassware holds the button instead (join, below)

local function db()
    AtelierDB.minimap = type(AtelierDB.minimap) == "table" and AtelierDB.minimap or {}
    return AtelierDB.minimap
end

local function place()
    local angle = math.rad(tonumber(db().angle) or DEFAULT_ANGLE)
    local x, y = math.cos(angle), math.sin(angle)
    local half = Minimap:GetWidth() / 2 + RIM
    if GetMinimapShape and GetMinimapShape() == "SQUARE" then
        -- On a square minimap, run along the edge rather than round a circle inside it.
        local diagonal = math.sqrt(2 * half * half) - 10
        x = math.max(-half, math.min(x * diagonal, half))
        y = math.max(-half, math.min(y * diagonal, half))
    else
        x, y = x * half, y * half
    end
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function follow()
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    local dx, dy = cx / scale - mx, cy / scale - my
    db().angle = math.deg((math.atan2 or math.atan)(dy, dx)) % 360
    place()
end

-- What a click does and what the tooltip says: the same on the rim and in Brassware's flyout.
local function onClick(mouseButton)
    if mouseButton == "RightButton" then
        if ns.Editor then ns.Editor.openTab("media") end -- (Editor.lua)
    elseif ns.Editor then ns.Editor.open() end -- (Editor.lua)
end

local function fillTooltip(tip)
    tip:SetText("Atelier")
    tip:AddLine("Left-click: settings", 1, 1, 1)
    tip:AddLine("Right-click: browse media", 1, 1, 1)
    if not grouped then tip:AddLine("Drag: move round the minimap", 1, 1, 1) end
end

local function create()
    button = CreateFrame("Button", "AtelierMinimapButton", Minimap)
    button:SetSize(31, 31)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:RegisterForDrag("LeftButton")

    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetSize(24, 24)
    background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    background:SetPoint("CENTER")

    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20)
    icon:SetTexture(ICON)
    icon:SetPoint("CENTER")
    local mask = button:CreateMaskTexture()
    mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(icon)
    icon:AddMaskTexture(mask)

    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetSize(50, 50)
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetPoint("TOPLEFT")

    -- Pressed: the icon dips a pixel, as Blizzard's own minimap buttons do.
    button:SetScript("OnMouseDown", function() icon:SetPoint("CENTER", 1, -1) end)
    button:SetScript("OnMouseUp", function() icon:SetPoint("CENTER") end)

    button:SetScript("OnClick", function(_, mouseButton) onClick(mouseButton) end)

    button:SetScript("OnDragStart", function(self)
        self:LockHighlight()
        GameTooltip:Hide()
        self:SetScript("OnUpdate", follow)
    end)
    button:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
        self:UnlockHighlight()
        icon:SetPoint("CENTER")
    end)

    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        fillTooltip(GameTooltip)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)

    place()
end

-- The one place that shows or hides the button, wherever it lives.
local function setShown(on)
    on = on and true or false
    local group = rawget(_G, "Brassware")
    if grouped and group then group.SetShown(ID, on) elseif button then button:SetShown(on) end
end

-- Brassware is checked at login, when every addon has loaded, so load order does not matter.
local function join()
    local group = rawget(_G, "Brassware")
    if not (group and group.Register) then return false end
    grouped = group.Register(ID, { title = "Atelier", icon = ICON, onClick = onClick, tooltip = fillTooltip }) == true
    return grouped
end

function ns.isMinimapButtonShown() return not (AtelierDB and AtelierDB.minimap and AtelierDB.minimap.hide) end

function ns.setMinimapButtonShown(on)
    if not AtelierDB then return end
    db().hide = not on or nil
    if on and not button and not grouped and Minimap then create() end
    setShown(on)
end

-- At login, once AtelierDB is loaded (Store.lua, at ADDON_LOADED).
local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    if not AtelierDB or not Minimap or button or grouped then return end
    if join() then
        setShown(ns.isMinimapButtonShown())
        return
    end
    create()
    button:SetShown(ns.isMinimapButtonShown())
end)
