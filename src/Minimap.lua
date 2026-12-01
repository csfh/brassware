-- Brassware's one minimap button: an icon on the minimap's edge that opens the flyout (Flyout.lua) holding every
-- registered addon's button and, under a rule, the minimap buttons of other addons. Left-click opens or closes it, drag
-- moves the button round the rim. Where it sits and whether it shows are kept in BrasswareDB (angle, hide);
-- /brassware minimap hides it or brings it back, and /brassware opens the flyout whether the button shows or not. The
-- button is only on the screen while some of our addons has a button in it: with nothing registered there is nothing
-- of ours to open (other addons' buttons alone do not bring it).
--
-- While this button is on the screen the other addons' buttons are taken off the rim (Discover.lua), so they are not
-- drawn twice; hiding this button, or /brassware rim (BrasswareDB.keepRim), gives them back.
--
-- The rim button itself (the icon and its border, its place on the rim, the drag) is a copy of the other addons'
-- Minimap.lua: no addon may need another, so each carries its own and they are kept in step by hand. What is
-- Brassware's own: a click opens the flyout, the button follows the registry (Brassware.listen), it takes the other
-- addons' buttons off the rim and looks again for new ones (two timers, and LibDBIcon's IconCreated), and
-- /brassware rim.

local _, Brassware = ...

local ICON = "Interface\\AddOns\\Brassware\\Media\\Brassware"
local DEFAULT_ANGLE = 225 -- degrees, counter-clockwise from the right: lower left (alone, it is the only button)
local RIM = 5 -- how far outside the minimap's edge the button's centre sits

local button

-- BrasswareDB is read when the button is made at login, never when this file loads: the game applies saved variables
-- after the files have run.
local function db()
    BrasswareDB = type(BrasswareDB) == "table" and BrasswareDB or {}
    return BrasswareDB
end

local function angle()
    local saved = tonumber(db().angle)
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
    db().angle = math.deg((math.atan2 or math.atan)(dy, dx)) % 360
    place()
end

-- Shown unless the player hid it, and only while some addon has a button in it.
local function update()
    if not button then return end
    local show = not db().hide and #Brassware.visible() > 0
    local wasShown = button:IsShown()
    button:SetShown(show)
    if wasShown and not show then Brassware.hideFlyout() end -- (not when it was never up: /brassware opens the flyout then)
    -- Other addons' buttons are in the flyout while this button is on the screen (and the player has not asked to
    -- keep them on the rim): there they are not drawn twice; without it they are the only way in, so they stay.
    Brassware.tuck(show and not db().keepRim)
end

local function create()
    button = CreateFrame("Button", "BrasswareMinimapButton", Minimap)
    button:SetSize(40, 40)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    button:RegisterForClicks("LeftButtonUp")
    button:RegisterForDrag("LeftButton")

    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetSize(31, 31)
    background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    background:SetPoint("CENTER")

    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetSize(26, 26)
    icon:SetTexture(ICON)
    icon:SetPoint("CENTER")
    local mask = button:CreateMaskTexture()
    mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(icon)
    icon:AddMaskTexture(mask)

    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetSize(64, 64)
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetPoint("TOPLEFT")

    -- Pressed: the icon dips a pixel, as Blizzard's own minimap buttons do.
    button:SetScript("OnMouseDown", function() icon:SetPoint("CENTER", 1, -1) end)
    button:SetScript("OnMouseUp", function() icon:SetPoint("CENTER") end)

    button:SetScript("OnClick", function(self)
        GameTooltip:Hide()
        Brassware.toggleFlyout(self) -- (Flyout.lua)
    end)

    button:SetScript("OnDragStart", function(self)
        self:LockHighlight()
        GameTooltip:Hide()
        Brassware.hideFlyout()
        self:SetScript("OnUpdate", follow)
    end)
    button:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
        self:UnlockHighlight()
        icon:SetPoint("CENTER")
    end)

    button:SetScript("OnEnter", function(self)
        if Brassware.isFlyoutShown() then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("Brassware")
        for _, entry in ipairs(Brassware.visible()) do GameTooltip:AddLine(entry.title, 0.8, 0.8, 0.8) end
        GameTooltip:AddLine("Click: open the buttons", 1, 1, 1)
        GameTooltip:AddLine("Drag: move round the minimap", 1, 1, 1)
        GameTooltip:AddLine("/brassware minimap: hide or show this button", 0.6, 0.6, 0.6)
        GameTooltip:AddLine("/brassware rim: keep other addons' buttons on the rim or in the list", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)

    place()
end

Brassware.listen(update)

-- At login: every addon has loaded (so every entry that is coming is registered) and BrasswareDB is there.
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    if not Minimap or button then return end
    create()
    update()
    -- Addons make their buttons at any point after login: look again a little later, and when LibDBIcon makes one.
    if C_Timer and C_Timer.After then
        C_Timer.After(1, Brassware.collect)
        C_Timer.After(5, Brassware.collect)
    end
    local stub = rawget(_G, "LibStub")
    local library = stub and stub("LibDBIcon-1.0", true)
    if library and library.RegisterCallback then
        library.RegisterCallback(Brassware, "LibDBIcon_IconCreated", function() Brassware.collect() end)
    end
end)

SLASH_BRASSWARE1 = "/brassware"
SlashCmdList.BRASSWARE = function(message)
    local word = tostring(message or ""):lower():match("^%s*(%S*)")
    if word == "help" then
        print("Brassware: /brassware opens the buttons.")
        print("Brassware: /brassware minimap hides or shows the minimap button.")
        print("Brassware: /brassware rim keeps other addons' buttons on the rim, or in the flyout while the minimap button shows.")
        print("Brassware: /brassware help lists these commands.")
    elseif word == "minimap" then
        local hide = not db().hide
        db().hide = hide or nil
        update()
        print("Brassware: the minimap button is " .. (hide and "hidden" or "shown") .. ".")
    elseif word == "rim" then
        local keep = not db().keepRim
        db().keepRim = keep or nil
        update()
        print("Brassware: other addons' buttons " .. (keep and "stay on the minimap's rim." or "go in the flyout while this button shows."))
    elseif word == "" then
        Brassware.toggleFlyout(button and button:IsShown() and button or nil)
    else
        print("Brassware: unknown command '" .. word .. "'. Type /brassware help for the list.")
    end
end
