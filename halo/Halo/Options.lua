-- Options: the settings page (Esc > Options > AddOns > Halo, or /halo). In the look of Toaster's: the game's own
-- templates, a Test button for each signal, changes applied as they are made. The pointer is over this page while you
-- use it, so the ring itself is the live preview of its size, opacity and thickness.
--
--   /halo            open the page
--   /halo test       run every signal's test together
--   /halo reset      every setting back to how a fresh install has it
--   /halo minimap    hide or show the minimap button (also a switch at the bottom of the page)

local _, ns = ...
local Page, cfg = ns.Page, ns.cfg
local L = Page.L

local PAD = 16
local LABEL = 190           -- width of a row's label
local ROW = 30

local panel
local controls = {}         -- key -> { widget = , kind = }, so a refresh can set them from the settings

local function percent(value) return string.format("%d%%", math.floor(value * 100 + 0.5)) end

local THICKNESS = { { value = "thin", label = "Thin" }, { value = "medium", label = "Medium" }, { value = "thick", label = "Thick" } }
local HEALTH = { { value = 0, label = "Off" }, { value = 25, label = "25%" }, { value = 35, label = "35%" }, { value = 50, label = "50%" } }
local IDLE = { { value = 0, label = "Off" }, { value = 3, label = "3 s" }, { value = 5, label = "5 s" }, { value = 10, label = "10 s" } }

-- Each row of the page, top to bottom. kind: slider, choice, check or input. test = the signal Halo.demo shows.
local PAGE = {
    { section = "Ring" },
    { key = "size", kind = "slider", label = "Size", format = percent,
      tip = "How big the ring is. The cast ring and the glow scale with it." },
    { key = "opacity", kind = "slider", label = "Opacity", format = percent,
      tip = "How solid the ring is when nothing is happening." },
    { key = "thickness", kind = "choice", label = "Thickness", options = THICKNESS,
      tip = "How heavy the ring's line is. Thin is easy on the eye; thick is easy to find." },

    { section = "What the ring shows" },
    { key = "hover", kind = "check", label = "Colour by what is under the pointer", test = "hover",
      tip = "Red for something hostile, yellow neutral, green friendly, grey dead. White when nothing is there. Hovering a unit frame counts too." },
    { key = "objects", kind = "check", label = "Cyan for things you can use", test = "hover",
      tip = "Mailboxes, nodes, corpses and the like: anything in the world the game shows a tooltip for that is not a unit. The cyan can stay a moment after you move off, until the game hides its tooltip." },
    { key = "snap", kind = "check", label = "Snap when it changes", test = "hover",
      tip = "The ring pops in a little larger when what is under the pointer changes, so you notice without looking." },
    { key = "combat", kind = "check", label = "Pulse in combat", test = "combat",
      tip = "The ring breathes while you are in combat." },
    { key = "cast", kind = "check", label = "Cast ring", test = "cast",
      tip = "An outer ring that fills as you cast and drains as you channel (crafting too). It flashes red when your cast fails or is interrupted." },
    { key = "gcd", kind = "check", label = "Global cooldown arc", test = "gcd",
      tip = "A thin ring inside the pointer ring that fills over the global cooldown." },
    { key = "rangeSpell", kind = "input", label = "Dashes out of range of", test = "range",
      tip = "A spell name or ID. While you have a target, the ring breaks into dashes when that spell cannot reach it. Empty turns it off. Use one that fits how you fight, for example your main attack." },
    { key = "health", kind = "choice", label = "Low health glow below", options = HEALTH, test = "health",
      tip = "A red glow behind the ring that beats, stronger the lower your health is. Below this share of your health." },
    { key = "idle", kind = "choice", label = "Ripple when still for", options = IDLE, test = "idle",
      tip = "When the pointer has not moved for this long, rings spread out from it until it moves: here it is." },

    { section = "Minimap" },
    -- always: it works whether the ring is on or not (the master switch greys the other rows out)
    { key = "minimap", kind = "check", label = "Minimap button", always = true,
      tip = "A button on the minimap's edge: click for these settings, right-click to test every signal, drag to move it round the rim. Also /halo minimap." },
}

local function section(parent, text, above)
    local title = parent:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    if above then title:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -L.GROUP) else title:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0) end
    title:SetText(text)
    local rule = parent:CreateTexture(nil, "ARTWORK")
    rule:SetColorTexture(0.43, 0.34, 0.22, 1)
    rule:SetHeight(1)
    rule:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -L.GAP / 2)
    rule:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    return title, rule
end

local function row(parent, above, gapAbove)
    local r = CreateFrame("Frame", nil, parent)
    r:SetHeight(ROW)
    r:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -(gapAbove or 0))
    r:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    r:EnableMouse(true) -- (so the row can show its tooltip)
    return r
end

local function label(r, text)
    local fs = r:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    fs:SetPoint("LEFT", r, "LEFT", 0, 0)
    fs:SetWidth(LABEL)
    fs:SetJustifyH("LEFT")
    fs:SetText(text)
    return fs
end

local function build(parent)
    local last, lastRule, first
    for _, def in ipairs(PAGE) do
        if def.section then
            local title, rule = section(parent, def.section, last)
            last, lastRule, first = title, rule, true
        else
            local r = row(parent, lastRule or last, first and L.GAP or 0)
            first = false
            local widget
            if def.kind == "check" then
                widget = Page.check(r, def.label, def.tip)
                widget:SetPoint("LEFT", r, "LEFT", -4, 0)
                widget:SetScript("OnClick", function(self) cfg.set(def.key, self:GetChecked()) end)
            else
                local text = label(r, def.label)
                Page.tooltip(r, def.label, def.tip)
                if def.kind == "slider" then
                    widget = Page.slider(r, 280, cfg.spec[def.key], def.format, function(value) cfg.set(def.key, value) end)
                elseif def.kind == "choice" then
                    widget = Page.choice(r, def.options, function(value) cfg.set(def.key, value) end)
                else
                    widget = Page.input(r, 190, function(value) cfg.set(def.key, value) end)
                    local status = r:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
                    status:SetPoint("LEFT", widget, "RIGHT", L.GAP, 0)
                    widget.status = status
                end
                widget:SetPoint("LEFT", text, "RIGHT", L.GAP, 0)
            end
            if def.test then
                local test = Page.button(r, 60, "Test")
                test:SetPoint("RIGHT", r, "RIGHT", 0, 0)
                test:SetScript("OnClick", function() ns.Halo.demo(def.test) end)
                Page.tooltip(test, "Test", "Shows this on the ring for a few seconds, whether it is switched on or not.")
            end
            controls[#controls + 1] = { def = def, widget = widget }
            last, lastRule = r, nil
        end
    end
end

-- What the range spell field says about what was typed.
local function rangeStatus(widget)
    local text = cfg.get("rangeSpell")
    local name = ns.Halo.rangeSpellName and ns.Halo.rangeSpellName()
    if text == "" then
        widget.status:SetText("")
    elseif name then
        widget.status:SetText(name)
    else
        widget.status:SetText("not a spell the game knows")
    end
end

local function refresh()
    if not panel then return end
    local on = cfg.get("enabled")
    panel.master:SetChecked(on)
    for _, c in ipairs(controls) do
        local value = cfg.get(c.def.key)
        if c.def.kind == "check" then c.widget:SetChecked(value) else c.widget:Set(value) end
        c.widget:SetOn(c.def.always or on)
        if c.def.kind == "input" then rangeStatus(c.widget) end
    end
end

StaticPopupDialogs["HALO_RESET"] = {
    text = "Reset every Halo setting to how a fresh install has it?",
    button1 = "Reset",
    button2 = CANCEL,
    OnAccept = function() cfg.reset(); refresh() end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

local category

local function createPanel()
    panel = CreateFrame("Frame", "HaloSettingsPanel")
    panel:Hide()

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", PAD, -PAD)
    title:SetText("Halo")
    local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
    sub:SetText("A ring round the mouse pointer that you can always find, and that carries information.")
    sub:SetTextColor(0.7, 0.7, 0.7)

    local reset = Page.button(panel, 80, "Reset...")
    reset:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD, -PAD)
    reset:SetScript("OnClick", function() StaticPopup_Show("HALO_RESET") end)
    local testAll = Page.button(panel, 80, "Test all")
    testAll:SetPoint("RIGHT", reset, "LEFT", -L.GAP, 0)
    testAll:SetScript("OnClick", function() ns.Halo.demo(nil) end)
    Page.tooltip(testAll, "Test everything", "Shows every signal on the ring together for a few seconds, switched on or not. Also /halo test.")

    panel.master = Page.check(panel, "Halo on",
        "The master switch. Off, there is no ring; every setting below is kept for when you turn it on again.")
    panel.master:SetPoint("TOPLEFT", sub, "BOTTOMLEFT", -4, -L.GAP)
    panel.master:SetScript("OnClick", function(self) cfg.set("enabled", self:GetChecked()); refresh() end)

    local body = CreateFrame("Frame", nil, panel)
    body:SetPoint("TOPLEFT", panel.master, "BOTTOMLEFT", 4, -L.GROUP)
    body:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -PAD, PAD)
    build(body)

    -- the game's own callbacks for a page: shown (and when its settings are reread), the panel's Defaults button
    panel.OnRefresh = function() refresh() end
    panel.OnCommit = function() end
    panel.OnDefault = function() cfg.reset(); refresh() end
    panel:SetScript("OnShow", refresh)
end

local function open()
    if category and Settings and Settings.OpenToCategory then Settings.OpenToCategory(category:GetID()) end
end

SLASH_HALO1 = "/halo"
SlashCmdList.HALO = function(message)
    local word = (message or ""):lower():match("^%s*(%S*)")
    if word == "test" then
        ns.Halo.demo(nil)
    elseif word == "reset" then
        cfg.reset()
        refresh()
    elseif word == "minimap" then
        local show = not cfg.get("minimap")
        cfg.set("minimap", show)
        refresh()
        print("Halo: the minimap button is " .. (show and "shown" or "hidden") .. ".")
    else
        open()
    end
end

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    if not (Settings and Settings.RegisterCanvasLayoutCategory) then return end
    createPanel()
    category = Settings.RegisterCanvasLayoutCategory(panel, "Halo")
    Settings.RegisterAddOnCategory(category)
end)

ns.openSettings = open -- (Minimap.lua)
ns.Options = { refresh = refresh, controls = controls, page = PAGE }
