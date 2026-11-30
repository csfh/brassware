-- Page: the small kit the settings page (Options.lua) is made of, in the game's own templates. The widgets are
-- Toaster's, copied (Halo must not need Toaster), plus a choice (a row of buttons, one lit) and a text input.
--
--   Page.L                              the spacing: GAP 8 (neighbours), GROUP 16 (groups apart), CONTROL 22 (height)
--   Page.button(parent, width, text)
--   Page.tooltip(frame, title, text)
--   Page.check(parent, text, tooltip)   a checkbox with its label; :SetOn(enabled) greys it out (and its label)
--   Page.slider(parent, width, spec, format, onChange)   the game's minimal slider with steppers; :Set(value) moves it
--                                       without calling onChange. spec = { min, max, step }, format(value) its label
--   Page.choice(parent, options, onChange)   options = { { value, label }, ... }: a button each, the chosen one lit.
--                                       :Set(value) lights one without calling onChange; :SetOn(enabled)
--   Page.input(parent, width, onCommit)  a one-line text box; onCommit(text) when it is left with a changed text.
--                                       :Set(text) puts text in it without calling onCommit; :SetOn(enabled)
--                                       (Enter and Escape leave the box; leaving commits, Escape after restoring the old text)

local _, ns = ...
local Page = {}
ns.Page = Page

local L = { GAP = 8, GROUP = 16, INSET = 10, CONTROL = 22 }
Page.L = L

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
        local right = MinimalSliderWithSteppersMixin and MinimalSliderWithSteppersMixin.Label and MinimalSliderWithSteppersMixin.Label.Right
        slider:Init(spec.min, spec.min, spec.max, math.floor((spec.max - spec.min) / spec.step + 0.5),
            right and { [right] = format } or nil)
        local event = MinimalSliderWithSteppersMixin and MinimalSliderWithSteppersMixin.Event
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

local CHOICE_WIDTH = 64

function Page.choice(parent, options, onChange)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetSize(#options * (CHOICE_WIDTH + 4), L.CONTROL)
    local buttons = {}
    for i, option in ipairs(options) do
        local b = Page.button(holder, CHOICE_WIDTH, option.label)
        if i == 1 then b:SetPoint("LEFT", holder, "LEFT", 0, 0) else b:SetPoint("LEFT", buttons[i - 1], "RIGHT", 4, 0) end
        b:SetScript("OnClick", function()
            holder:Set(option.value)
            onChange(option.value)
        end)
        buttons[i] = b
    end
    function holder:Set(value)
        for i, option in ipairs(options) do
            if option.value == value then buttons[i]:LockHighlight() else buttons[i]:UnlockHighlight() end
        end
    end
    function holder:SetOn(enabled)
        for _, b in ipairs(buttons) do b:SetEnabled(enabled and true or false) end
    end
    return holder
end

function Page.input(parent, width, onCommit)
    local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    box:SetSize(width, L.CONTROL)
    box:SetAutoFocus(false)
    box:SetFontObject("GameFontHighlight")
    box:SetTextInsets(6, 6, 0, 0)
    local saved = ""
    -- Enter and Escape only leave the box; leaving is what commits (Escape puts the old text back first).
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    box:SetScript("OnEscapePressed", function(self) self:SetText(saved); self:ClearFocus() end)
    box:SetScript("OnEditFocusLost", function(self)
        local text = self:GetText()
        if text ~= saved then
            saved = text
            onCommit(text)
        end
    end)
    function box:Set(text)
        saved = text or ""
        self:SetText(saved)
    end
    function box:SetOn(enabled)
        self:SetEnabled(enabled and true or false)
        self:SetAlpha(enabled and 1 or 0.45)
    end
    return box
end
