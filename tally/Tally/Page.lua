-- Page: Tally's settings page, in the game's Settings panel (Options > AddOns > Tally), and the /tally command.
--
-- The widgets (button, tooltip, check, slider) are copies of Toaster's Page.lua, which Halo copied too: no addon may
-- need another, so each carries its own and they are kept in step by hand. Not copied: Toaster's tabbed box, which
-- this one page has no use for.
--
--   Page.button(parent, width, text)
--   Page.check(parent, text, tooltip)    a checkbox with its label; :SetOn(enabled) greys it out (and its label)
--   Page.slider(parent, width, spec, format, onChange)   the game's minimal slider with steppers; :Set(value) moves it
--                                        without calling onChange. spec = { min, max, step }, format(value) its label
--
--   /tally          opens this page          /tally reset     starts the Gold per hour session over

local _, Tally = ...
local Page = {}
Tally.Page = Page

local L = { GAP = 8, GROUP = 16, CONTROL = 22 }
Page.L = L
local PAD = 16
local MUTED = { 0.6, 0.6, 0.65 }

function Page.button(parent, width, text)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width, L.CONTROL)
    b:SetText(text or "")
    return b
end

local function tooltip(frame, title, text)
    if not text or text == "" then return end
    frame:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if title then GameTooltip:SetText(title) end
        GameTooltip:AddLine(text, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    frame:HookScript("OnLeave", function() GameTooltip:Hide() end)
end
Page.tooltip = tooltip

function Page.check(parent, text, tip)
    local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    c:SetSize(24, 24)
    c.Text:SetText(text)
    c.Text:SetFontObject("GameFontHighlight")
    function c:SetOn(enabled)
        self:SetEnabled(enabled and true or false)
        self.Text:SetAlpha(enabled and 1 or 0.45)
    end
    tooltip(c, text, tip)
    return c
end

-- The slider the Settings panel itself uses; if this client lacks it, the older one.
function Page.slider(parent, width, spec, format, onChange)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetSize(width, 26)
    local quiet = false
    local ok, slider = pcall(CreateFrame, "Frame", nil, holder, "MinimalSliderWithSteppersTemplate")
    if ok and slider and slider.Init then
        slider:SetPoint("LEFT")
        slider:SetPoint("RIGHT")
        slider:SetHeight(20)
        local mixin = MinimalSliderWithSteppersMixin
        local right = mixin and mixin.Label and mixin.Label.Right
        slider:Init(spec.min, spec.min, spec.max, math.floor((spec.max - spec.min) / spec.step + 0.5),
            right and { [right] = format } or nil)
        local event = mixin and mixin.Event
        if event and slider.RegisterCallback then
            slider:RegisterCallback(event.OnValueChanged, function(_, value)
                if not quiet then onChange(value) end
            end, holder)
        end
        function holder:Set(value)
            quiet = true
            slider.Slider:SetValue(value)
            if slider.FormatValue then slider:FormatValue(value) end
            quiet = false
        end
        function holder:SetOn(enabled) if slider.SetEnabled then slider:SetEnabled(enabled and true or false) end end
    else
        local plain = CreateFrame("Slider", nil, holder, "OptionsSliderTemplate")
        plain:SetPoint("LEFT"); plain:SetPoint("RIGHT")
        plain:SetMinMaxValues(spec.min, spec.max)
        plain:SetValueStep(spec.step)
        plain:SetObeyStepOnDrag(true)
        plain.Text:SetText(""); plain.Low:SetText(""); plain.High:SetText("")
        plain:SetScript("OnValueChanged", function(_, value)
            if not quiet then onChange(value) end
        end)
        function holder:Set(value) quiet = true; plain:SetValue(value); quiet = false end
        function holder:SetOn(enabled) plain:SetEnabled(enabled and true or false) end
    end
    return holder
end

--------------------------------------------------------------------------------
-- The page
--------------------------------------------------------------------------------

local STATES = {
    { key = "xp", label = "Experience", tip = "Level progress, with the rested bonus. Skipped at max level." },
    { key = "reputation", label = "Reputation", tip = "The faction you are watching. Skipped when you watch none." },
    { key = "honor", label = "Honor",
      tip = "Honor progress and level. Skipped when the game reports no honor to earn." },
    { key = "gold", label = "Gold per hour", tip = "What you earn per hour this session, and the session's total." },
}
local STEP = { min = 1, max = 100, step = 1 }

local category, panel
local checks = {}
local slider, minimapCheck

local function muted(text) text:SetTextColor(MUTED[1], MUTED[2], MUTED[3]) end

local function refresh()
    if not panel then return end
    local db = Tally.db()
    local on = 0
    for _, state in ipairs(STATES) do if db.enabled[state.key] ~= false then on = on + 1 end end
    for _, state in ipairs(STATES) do
        local enabled = db.enabled[state.key] ~= false
        checks[state.key]:SetChecked(enabled)
        checks[state.key]:SetOn(not (enabled and on == 1)) -- the last one on cannot be switched off
    end
    slider:Set(db.goldStep)
    minimapCheck:SetChecked(Tally.isMinimapButtonShown()) -- (Minimap.lua)
end

local function heading(text, anchor, gap)
    local h = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -gap)
    h:SetText(text)
    return h
end

local function createPanel()
    panel = CreateFrame("Frame", "TallySettingsPanel")
    panel:Hide()

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", PAD, -PAD)
    title:SetText("Tally")
    local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
    sub:SetText("One bar over the stock one: click through experience, reputation, honor and gold per hour.")
    muted(sub)

    local states = heading("States in the cycle", sub, L.GROUP)
    local above = states
    for _, state in ipairs(STATES) do
        local check = Page.check(panel, state.label, state.tip .. " At least one state stays on.")
        check:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, above == states and -6 or -2)
        check:SetScript("OnClick", function(self)
            if not Tally.setEnabled(state.key, self:GetChecked()) then self:SetChecked(true) end
            refresh()
            Tally.update()
        end)
        checks[state.key] = check
        above = check
    end

    local gold = heading("Gold per hour", above, L.GROUP)
    local stepLabel = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    stepLabel:SetPoint("TOPLEFT", gold, "BOTTOMLEFT", 0, -6)
    stepLabel:SetText("The bar fills with every")
    slider = Page.slider(panel, 260, STEP, function(value) return ("%d gold"):format(value) end, function(value)
        Tally.db().goldStep = math.floor(value + 0.5)
        Tally.update()
    end)
    slider:SetPoint("TOPLEFT", stepLabel, "BOTTOMLEFT", 0, -4)
    Page.tooltip(slider, "Gold bar fill",
        "The Gold per hour bar fills with every this many gold of the session's gain, then starts over.")
    local reset = Page.button(panel, 160, "Reset gold session")
    reset:SetPoint("TOPLEFT", slider, "BOTTOMLEFT", 0, -L.GAP)
    reset:SetScript("OnClick", function() Tally.resetGold() end)
    Page.tooltip(reset, "Reset the session",
        "Starts the Gold per hour session over now. Also shift-right-click on the bar, or /tally reset.")

    local minimap = heading("Minimap", reset, L.GROUP)
    minimapCheck = Page.check(panel, "Show the minimap button", "A button on the minimap's rim that opens this page.")
    minimapCheck:SetPoint("TOPLEFT", minimap, "BOTTOMLEFT", 0, -6)
    minimapCheck:SetScript("OnClick", function(self)
        Tally.setMinimapButtonShown(self:GetChecked())
    end)

    panel.OnRefresh = refresh
    panel.OnCommit = function() end
    panel.OnDefault = function()
        Tally.resetSettings()
        Tally.refreshMinimapButton()
        refresh()
        Tally.update()
    end
    panel:SetScript("OnShow", refresh)
end

function Tally.registerSettings()
    if not (Settings and Settings.RegisterCanvasLayoutCategory and TallyDB) then return end
    createPanel()
    category = Settings.RegisterCanvasLayoutCategory(panel, "Tally")
    Settings.RegisterAddOnCategory(category)
end

function Tally.openSettings()
    if category and Settings and Settings.OpenToCategory then
        Settings.OpenToCategory(category:GetID())
    end
end

SLASH_TALLY1 = "/tally"
SlashCmdList.TALLY = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "reset" then
        Tally.resetGold()
        print("|cff55ff55Tally|r gold per hour session started over")
    elseif msg == "" then
        Tally.openSettings()
    else
        print("|cff55ff55Tally|r /tally - settings; /tally reset - start the gold per hour session over")
    end
end
