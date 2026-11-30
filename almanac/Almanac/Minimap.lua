-- Almanac's minimap button: an icon on the minimap's edge. Left-click opens the viewer (Viewer.lua), drag moves it
-- round the rim. Where it sits and whether it shows are kept in AlmanacDB.settings.minimap. Almanac has no settings
-- page, so /almanac minimap is the way to hide the button and to bring it back; /almanac opens the viewer.
--
-- Brassware (optional): when it is installed, this button is registered with it and lives in its one minimap button
-- instead of on the rim (see join). Without Brassware nothing changes. While grouped, the saved angle and hide switch
-- here are left alone, so removing Brassware brings the rim button back where it was.
--
-- A copy of Swatch's Minimap.lua (itself Tally's, Toaster's and Atelier's), changed only in the icon, the saved
-- table, the click and the words: no addon may need another, so each carries its own and they are kept in step by hand.

local _, Almanac = ...
local ui = Almanac.ui -- (Viewer.lua)

local ICON = "Interface\\AddOns\\Almanac\\Media\\Almanac"
local DEFAULT_ANGLE = 110 -- degrees, counter-clockwise from the right: top (Swatch 155, Toaster 200, Atelier 245, ...)
local RIM = 5 -- how far outside the minimap's edge the button's centre sits

local ID = "Almanac" -- what Brassware calls this button
local button
local grouped -- true once Brassware holds the button instead (join, below)

-- Beside Core.lua's own setting (maxSnapshots), in the table the snapshots are saved in. Core.lua fills in the rest of
-- AlmanacDB when it takes a snapshot; this only makes sure the tables it needs are there.
local function db()
    AlmanacDB = type(AlmanacDB) == "table" and AlmanacDB or {}
    AlmanacDB.settings = type(AlmanacDB.settings) == "table" and AlmanacDB.settings or {}
    AlmanacDB.settings.minimap = type(AlmanacDB.settings.minimap) == "table" and AlmanacDB.settings.minimap or {}
    return AlmanacDB.settings.minimap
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
local function onClick() ui.toggleViewer() end -- (Viewer.lua)

local function fillTooltip(tip)
    tip:SetText("Almanac")
    local model = ui.model()
    tip:AddLine(model.lines[1], 0.8, 0.8, 0.8)
    if #model.rows > 0 then tip:AddDoubleLine("Sections", #model.rows, 0.8, 0.8, 0.8, 1, 1, 1) end
    tip:AddLine("Left-click: the latest snapshot", 1, 1, 1)
    if not grouped then tip:AddLine("Drag: move round the minimap", 1, 1, 1) end
    tip:AddLine("/almanac minimap: hide or show this button" .. (grouped and " in Brassware" or ""), 0.6, 0.6, 0.6)
end

local function create()
    button = CreateFrame("Button", "AlmanacMinimapButton", Minimap)
    button:SetSize(31, 31)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    button:RegisterForClicks("LeftButtonUp")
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
    grouped = group.Register(ID, { title = "Almanac", icon = ICON, onClick = onClick, tooltip = fillTooltip }) == true
    return grouped
end

function ui.isMinimapButtonShown() return not db().hide end

function ui.setMinimapButtonShown(on)
    db().hide = not on or nil
    if on and not button and not grouped and Minimap then create() end
    setShown(on)
end

-- At login (AlmanacDB is loaded by then, and so is every other addon).
local function createMinimapButton()
    if not Minimap or button or grouped then return end
    if join() then
        setShown(ui.isMinimapButtonShown())
        return
    end
    create()
    button:SetShown(ui.isMinimapButtonShown())
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    createMinimapButton()
end)

SLASH_ALMANAC1 = "/almanac"
SlashCmdList.ALMANAC = function(message)
    local word = tostring(message or ""):lower():match("^%s*(%S*)")
    if word == "minimap" then
        local show = not ui.isMinimapButtonShown()
        ui.setMinimapButtonShown(show)
        print("Almanac: the minimap button is " .. (show and "shown" or "hidden") .. ".")
    else
        ui.toggleViewer()
    end
end
