-- Tabs: a strip of tab buttons and one page per tab; choosing a tab shows its page and hides the others. Generic (it
-- knows nothing of Atelier's pages), used by Editor.lua.
--
--   local tabs = Tabs.create(parent, container, defs, { saved = fn, save = fn, onSelect = fn })
--       parent      the frame the strip is made in; the caller anchors tabs.strip
--       container   the frame the pages fill (one page each, all of its size); the caller anchors it
--       defs        { { key = "studio", label = "Studio" } ... }, in order
--       saved()     the key chosen last time (any unknown key falls back to the first tab)
--       save(key)   called when the user, or Select, chooses a tab
--       onSelect(key, page)   after the page is shown
--   tabs.pages[key]   the page frame (build its content in it, once)
--   tabs:Select(key)  show that page (the first one for an unknown key); tabs:Current() is the key shown
--   tabs:Refresh()    run onSelect again for the page shown (it may have to show something else now)
--
-- The tab buttons are the game's own PanelTopTabButtonTemplate, sized to their text with the PanelTemplates_ helpers.

local _, ns = ...
local Tabs = {}
ns.Tabs = Tabs

local TAB_PADDING, TAB_MIN_WIDTH, TAB_GAP = 15, 70, 5

function Tabs.create(parent, container, defs, opts)
    opts = opts or {}
    local tabs = { pages = {}, buttons = {}, keys = {} }
    local current

    tabs.strip = CreateFrame("Frame", nil, parent)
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
        end
        if opts.save then opts.save(key) end
        if opts.onSelect then opts.onSelect(key, tabs.pages[key]) end
    end

    function tabs:Refresh()
        self:Select(current or (opts.saved and opts.saved()))
    end

    return tabs
end
