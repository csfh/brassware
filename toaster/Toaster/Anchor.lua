-- Toaster's position: where the stack hangs from. Unlocked (/toaster unlock, or "Unlock position" in the settings) a
-- translucent box covers the top card's place with a sample toast under it: drag the box to move the stack, right-click
-- to put it back, Lock (or /toaster lock) to finish. The position is kept in ToastMixDB.position as the offset of the
-- stack's top centre from the top centre of the screen (screen units); unlocking itself is not saved.

local _, ns = ...

local HEIGHT = 80      -- the box: about one card
local EDGE = 8         -- the stack keeps this far inside the screen's sides and top
local SNAP = 10        -- within this of the centre line the stack snaps to it
local SAMPLE_ID = "anchor"

local mover, unlocked, wantSample

-- The saved position, or the default (centred, TOP_OFFSET below the top).
local function position()
    local p = ToastMixDB and ToastMixDB.position
    if type(p) == "table" and type(p.x) == "number" and type(p.y) == "number" then return p.x, p.y end
    return 0, ns.TOP_OFFSET
end

local function clamp(x, y)
    local half = math.max((UIParent:GetWidth() - ns.WIDTH * ns.scale()) / 2 - EDGE, 0)
    x = math.max(-half, math.min(x, half))
    if math.abs(x) < SNAP then x = 0 end
    y = math.max(-(UIParent:GetHeight() - HEIGHT * ns.scale() - EDGE), math.min(y, -EDGE))
    return x, y
end

local function place(x, y)
    ns.container:ClearAllPoints()
    ns.container:SetPoint("TOP", UIParent, "TOP", x / ns.scale(), y / ns.scale()) -- (offsets are in the container's own units)
end

-- At login (Core.lua), once ToastMixDB is loaded.
function ns.applyAnchor()
    place(clamp(position()))
    if mover then mover:SetHeight(HEIGHT * ns.scale()) end -- (the box is about one card, at the cards' size)
end

local function follow(self)
    local cx, cy = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    place(clamp(self.startX + (cx - self.cursorX) / scale, self.startY + (cy - self.cursorY) / scale))
end

local function save(x, y)
    if ToastMixDB then ToastMixDB.position = { x = x, y = y } end
end

local function reset()
    if ToastMixDB then ToastMixDB.position = nil end
    place(position())
end

local function create()
    mover = CreateFrame("Button", "ToasterAnchor", UIParent)
    mover:SetFrameStrata("FULLSCREEN_DIALOG")
    mover:SetFrameLevel(500) -- over the cards (100 and up)
    mover:SetHeight(HEIGHT)
    mover:SetPoint("TOPLEFT", ns.container, "TOPLEFT")
    mover:SetPoint("TOPRIGHT", ns.container, "TOPRIGHT")
    mover:RegisterForClicks("RightButtonUp")
    mover:RegisterForDrag("LeftButton")
    mover:Hide()

    local fill = mover:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    fill:SetColorTexture(0.2, 0.55, 1, 0.22)
    for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true },
                            { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
        local line = mover:CreateTexture(nil, "BORDER")
        line:SetColorTexture(0.4, 0.7, 1, 0.9)
        line:SetPoint(side[1]); line:SetPoint(side[2])
        if side[3] then line:SetHeight(1) else line:SetWidth(1) end
    end

    local label = mover:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("TOPLEFT", mover, "BOTTOMLEFT", 2, -6)
    label:SetText("Drag to move, right-click to reset")

    local lock = CreateFrame("Button", nil, mover, "UIPanelButtonTemplate")
    lock:SetSize(70, 20)
    lock:SetPoint("TOPRIGHT", mover, "BOTTOMRIGHT", 0, -4)
    lock:SetText("Lock")
    lock:SetScript("OnClick", function() ns.setUnlocked(false) end)

    mover:SetScript("OnDragStart", function(self)
        local x, y = position()
        self.startX, self.startY = x, y
        self.cursorX, self.cursorY = GetCursorPosition()
        self:SetScript("OnUpdate", follow)
    end)
    mover:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
        follow(self)
        local _, _, _, x, y = ns.container:GetPoint()
        save(x * ns.scale(), y * ns.scale())
    end)
    mover:SetScript("OnClick", reset)
end

function ns.isUnlocked() return unlocked and true or false end

-- The sample card shows while the position is unlocked, and while the settings page asks for one (its Display tab).
local function syncSample()
    if unlocked or wantSample then
        ToastMix.info(ns.title("toast position"), {
            id = SAMPLE_ID, duration = 0, dismissible = false, icon = false,
            description = ns.hint("Your toasts appear here"),
        })
    else
        ToastMix.dismiss(SAMPLE_ID)
    end
end

function ns.setSample(on)
    on = on and true or false
    if on == (wantSample or false) then return end
    wantSample = on
    syncSample()
end

function ns.setUnlocked(on)
    on = on and true or false
    if on == (unlocked or false) then return end
    unlocked = on
    if on then
        if not mover then create() end
        mover:SetHeight(HEIGHT * ns.scale())
        mover:Show()
    elseif mover then
        mover:Hide()
    end
    syncSample()
    if ns.refreshUnlockSetting then ns.refreshUnlockSetting() end
end

function ns.resetAnchor() reset() end
