-- Halo's minimap button: an icon on the minimap's edge. Left-click opens the settings, right-click runs every signal's
-- test on the ring (the same as /halo test), drag moves it round the rim. Whether it shows is the setting "minimap"
-- (the switch on the page, /halo minimap); where it sits is HaloDB.minimapAngle, written by the drag. A reset of the
-- settings clears both: the button is back at its default place.
--
-- Brassware (optional): when it is installed, this button is registered with it and lives in its one minimap button
-- instead of on the rim (see join). Without Brassware nothing changes. While grouped, the saved angle and the switch
-- keep their meaning (the switch decides whether Halo's button is in Brassware's flyout) and removing Brassware
-- brings the rim button back where it was.
--
-- A copy of Tally's Minimap.lua (itself Toaster's and Atelier's), changed in the icon, in where the switch and the
-- angle are kept (the settings, and HaloDB.minimapAngle, which is read with a guard against a saved value that is not
-- a number), in the clicks and in the words: no addon may need another, so each carries its own and they are kept in
-- step by hand.

local _, ns = ...
local cfg = ns.cfg

local ICON = "Interface\\AddOns\\Halo\\Media\\Halo"
local DEFAULT_ANGLE = 340 -- degrees, counter-clockwise from the right: just below the right edge
local RIM = 5 -- how far outside the minimap's edge the button's centre sits

local ID = "Halo" -- what Brassware calls this button
local button
local grouped -- true once Brassware holds the button instead (join, below)

-- The saved angle if it is a number, else the default (a hand-edited file can never put the button out of reach).
local function angle()
    local saved = type(HaloDB) == "table" and tonumber(HaloDB.minimapAngle)
    if not saved or saved ~= saved or saved == math.huge or saved == -math.huge then return DEFAULT_ANGLE end
    return saved
end

local function place()
    local radians = math.rad(angle())
    local x, y = math.cos(radians), math.sin(radians)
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
    if type(HaloDB) ~= "table" then HaloDB = {} end
    HaloDB.minimapAngle = math.deg((math.atan2 or math.atan)(dy, dx)) % 360
    place()
end

-- What a click does and what the tooltip says: the same on the rim and in Brassware's flyout.
local function onClick(mouseButton)
    if mouseButton == "RightButton" then
        if ns.Halo and ns.Halo.demo then ns.Halo.demo(nil) end -- (Core.lua)
    elseif ns.openSettings then
        ns.openSettings() -- (Options.lua)
    end
end

local function fillTooltip(tip)
    tip:SetText("Halo")
    tip:AddLine("Left-click: settings", 1, 1, 1)
    tip:AddLine("Right-click: test every signal", 1, 1, 1)
    if not grouped then tip:AddLine("Drag: move round the minimap", 1, 1, 1) end
    tip:AddLine("/halo minimap: hide or show this button" .. (grouped and " in Brassware" or ""), 0.6, 0.6, 0.6)
end

local function create()
    button = CreateFrame("Button", "HaloMinimapButton", Minimap)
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
    grouped = group.Register(ID, { title = "Halo", icon = ICON, onClick = onClick, tooltip = fillTooltip }) == true
    return grouped
end

-- The switch was changed, or every setting was reset (key nil): the button follows.
cfg.listen(function(key)
    if key ~= nil and key ~= "minimap" then return end
    if button then place() end
    setShown(cfg.get("minimap"))
end)

-- At login, once HaloDB is loaded.
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    if not Minimap or button or grouped then return end
    if join() then
        setShown(cfg.get("minimap"))
        return
    end
    create()
    button:SetShown(cfg.get("minimap"))
end)
