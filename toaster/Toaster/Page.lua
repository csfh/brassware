-- Page: the small kit the settings page (Options.lua) is made of, in the game's own templates, with the spacing and the
-- bronze frame of Atelier's page so the two look alike. (Atelier has its own copy of the tabs and the frame: Toaster
-- must not need Atelier, which only optionally needs it, so the two are kept in step by hand.)
--
--   Page.L                          the spacing: GAP 8 (neighbours), GROUP 16 (groups apart), INSET 10 (inside a box)
--   Page.button(parent, width, text)
--   Page.check(parent, text, tooltip)   a checkbox with its label; :SetOn(enabled) greys it out (and its label)
--   Page.slider(parent, width, spec, format, onChange)   the game's minimal slider with steppers; :Set(value) moves it
--                                       without calling onChange. spec = { min, max, step }, format(value) its label
--   Page.tabbedBox(panel, defs, opts)   a strip of tabs on a framed box, one page per tab:
--                                       tabs.strip (anchor it), tabs.box (anchor it), tabs.pages[key], tabs:Select(key),
--                                       tabs:Current(). opts = { saved = fn, save = fn, onSelect = fn(key, page) }

local _, ns = ...
local Page = {}
ns.Page = Page

local L = { GAP = 8, GROUP = 16, INSET = 10, CONTROL = 22 }
Page.L = L

local BOX_FILL = { 0.05, 0.05, 0.06 }
local BOX_LINES = { { 0.43, 0.34, 0.22 }, { 0.30, 0.24, 0.16 } } -- outer, inner: the tabs' bronze
local BOX_SEAM = 8 -- the seam under the chosen tab stops this far in from the tab's sides
local TAB_PADDING, TAB_MIN_WIDTH, TAB_GAP = 15, 70, 5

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

-- A strip of tabs and, under it, a framed box holding one page per tab. The chosen tab opens into the box (a gap in the
-- box's top line under it), so tab and box read as one piece.
function Page.tabbedBox(panel, defs, opts)
    opts = opts or {}
    local tabs = { pages = {}, buttons = {}, keys = {} }
    local current

    local box = CreateFrame("Frame", nil, panel)
    tabs.box = box
    local fill = box:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    fill:SetColorTexture(BOX_FILL[1], BOX_FILL[2], BOX_FILL[3], 1)
    for k, color in ipairs(BOX_LINES) do
        local o = k - 1
        local function line(a, ax, ay, b, bx, by, width, height)
            local t = box:CreateTexture(nil, "BORDER")
            t:SetColorTexture(color[1], color[2], color[3], 1)
            t:SetPoint(a, box, a, ax, ay)
            t:SetPoint(b, box, b, bx, by)
            if width then t:SetWidth(width) end
            if height then t:SetHeight(height) end
        end
        line("TOPLEFT", o, -o, "TOPRIGHT", -o, -o, nil, 1)
        line("BOTTOMLEFT", o, o, "BOTTOMRIGHT", -o, o, nil, 1)
        line("TOPLEFT", o, -o, "BOTTOMLEFT", o, o, 1, nil)
        line("TOPRIGHT", -o, -o, "BOTTOMRIGHT", -o, o, 1, nil)
    end
    local edge = #BOX_LINES
    local seam = box:CreateTexture(nil, "OVERLAY")
    seam:SetColorTexture(BOX_FILL[1], BOX_FILL[2], BOX_FILL[3], 1)
    seam:Hide()

    local container = CreateFrame("Frame", nil, box)
    container:SetPoint("TOPLEFT", box, "TOPLEFT", edge + L.INSET, -(edge + L.INSET))
    container:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -(edge + L.INSET), edge + L.INSET)

    tabs.strip = CreateFrame("Frame", nil, panel)
    tabs.strip:SetHeight(32)

    local function paint(button, selected)
        if selected then PanelTemplates_SelectTab(button) else PanelTemplates_DeselectTab(button) end
    end

    for i, def in ipairs(defs) do
        tabs.keys[i] = def.key
        local page = CreateFrame("Frame", nil, container)
        page:SetAllPoints()
        page:Hide()
        tabs.pages[def.key] = page

        local button = CreateFrame("Button", nil, tabs.strip, "PanelTopTabButtonTemplate")
        button:SetText(def.label)
        -- the template's own OnShow would deselect it: size it, then put the selection back
        button:SetScript("OnShow", function(self)
            PanelTemplates_TabResize(self, TAB_PADDING, nil, TAB_MIN_WIDTH)
            paint(self, current == def.key)
        end)
        button:GetScript("OnShow")(button)
        if i == 1 then button:SetPoint("TOPLEFT", tabs.strip, "TOPLEFT", 0, 0)
        else button:SetPoint("LEFT", tabs.buttons[i - 1], "RIGHT", TAB_GAP, 0) end
        button:SetScript("OnClick", function() tabs:Select(def.key) end)
        tabs.buttons[i] = button
    end
    tabs.strip.Tabs = tabs.buttons -- what the PanelTemplates_ helpers look for
    PanelTemplates_SetNumTabs(tabs.strip, #tabs.buttons)
    box:SetPoint("TOPLEFT", tabs.buttons[1], "BOTTOMLEFT", 0, 0)

    local function known(key)
        for _, each in ipairs(tabs.keys) do if each == key then return key end end
        return tabs.keys[1]
    end

    function tabs:Current() return current end

    function tabs:Select(key)
        key = known(key)
        current = key
        for i, each in ipairs(tabs.keys) do
            tabs.pages[each]:SetShown(each == key)
            paint(tabs.buttons[i], each == key)
            if each == key then
                seam:ClearAllPoints()
                -- (the first tab starts at the box's corner: the seam stays clear of the corner's border)
                local inset = i == 1 and math.max(BOX_SEAM, edge) or BOX_SEAM
                seam:SetPoint("TOPLEFT", tabs.buttons[i], "BOTTOMLEFT", inset, 1)
                seam:SetPoint("BOTTOMRIGHT", tabs.buttons[i], "BOTTOMRIGHT", -BOX_SEAM, -edge - 1)
                seam:Show()
            end
        end
        if opts.save then opts.save(key) end
        if opts.onSelect then opts.onSelect(key, tabs.pages[key]) end
    end

    return tabs
end
