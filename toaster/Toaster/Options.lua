-- Toaster's settings page: Options > AddOns > Toaster (and /toaster). A canvas page of our own, in the look of Atelier's:
--
--   header   the title, the master switch (Toasts on), Unlock / Lock the position, Reset
--   Toasts   the families of toast in five groups, a card each: its switch, what it shows, a Test button, and its finer
--            switches (greyed while the family or the master switch is off)
--   Display  where the stack hangs (Unlock / Lock, Reset position), how big the cards are, how long they stay, how
--            many show in the stack, and the minimap button; a sample card shows while this tab is open
--
-- Everything is applied as it is clicked and kept in ToastMixDB, each key by the file that owns it: hooks, options and
-- enabled (Core.lua), display and ui (this file), position (Anchor.lua), minimap (Minimap.lua), records and enemyLog
-- (the Records and PvP hooks).

local _, ns = ...
local Page = ns.Page
local L = Page.L

local PAD = L.GROUP
local CARD_PAD = L.INSET
local CHECK = 24                    -- a checkbox's width: what the text next to it starts after
local TEST_WIDTH = 60
local TWO_COLUMNS = 600             -- the cards go two to a row from this page width
local SCROLLBAR = 24
local CARD_FILL = { 0.09, 0.09, 0.10 }
local RULE = { 0.30, 0.24, 0.16 }   -- the line under a group's name: the frame's inner bronze
local MUTED = { 0.62, 0.62, 0.62 }

-- Finer switches, shown under their family. key -> ns.option(key).
local SUBOPTIONS = {
    xp = {
        { key = "xpGain", label = "Each gain", description = "A toast for each XP or honor gain (a quick burst adds up in one toast)." },
        { key = "xpMinute", label = "One-minute summary", description = "A minute after the first gain: the total, the pace per hour, time to level and kills." },
        { key = "almostThere", label = "Almost there", description = "Once per level, when one more gain like the last one would level you up." },
    },
    mail = {
        { key = "mailExpiring", label = "Mail about to expire", description = "At a mailbox: mail that expires within a day, how many hold items, and any cash on delivery." },
    },
    warnings = {
        { key = "hearthReady", label = "Hearthstone ready", description = "When your hearthstone's cooldown ends, with where home is." },
        { key = "ammoPet", label = "Ammo and pet", description = "Ammo running low or out, and a hunter pet turning content or unhappy." },
        { key = "instances", label = "Instance resets", description = "Instances reset (or not), and the game telling you that you entered too many instances recently." },
    },
    pvp = {
        { key = "enemies", label = "Enemy players nearby", description = "One card listing the players of the other faction whose nameplates are on screen. Needs enemy nameplates switched on." },
        { key = "pvpFlag", label = "PvP flag", description = "When you become PvP flagged, a countdown while the flag wears off, and when it has." },
    },
    combat = {
        { key = "buffsExpiring", label = "Buffs running out", description = "A minute before a buff of 5 minutes or more, or a weapon enchant, ends, and when it has." },
    },
    chat = {
        { key = "mentions", label = "Name mentioned", description = "Your name in guild, officer, party, raid, say or yell chat, with a Reply button." },
    },
    rest = {
        { key = "restedFull", label = "Rested XP full", description = "Once per stay in an inn or city, when your rested XP reaches its cap." },
    },
    social = {
        { key = "guildOnline", label = "Guild members online", description = "Guild members coming online, with their rank, level, class and zone." },
    },
    loot = {
        { key = "common", label = "Common (white) items", description = "Also show white items such as cloth, herbs, ore and reagents. Off: uncommon and better only." },
        { key = "currency", label = "Currency", description = "Currency you receive, with how much you now have and the cap if it has one." },
        { key = "junk", label = "Gray items: one-minute summary", description = "Gray items are never shown one by one; this sums them up each minute with what they sell for." },
    },
}

-- The families in groups, in the order they are shown; a family in none of them goes under "Other".
local GROUPS = {
    { name = "Progress", hooks = { "xp", "progress", "quests", "records", "session" } },
    { name = "Loot and Trade", hooks = { "loot", "mail" } },
    { name = "Social", hooks = { "social", "chat" } },
    { name = "Danger", hooks = { "combat", "warnings", "pvp" } },
    { name = "Town", hooks = { "rest", "trainer" } },
}

local TABS = { { key = "toasts", label = "Toasts" }, { key = "display", label = "Display" } }

local function waitText(v)
    v = math.floor(v + 0.5)
    return v == 0 and "Off" or v < 60 and ("%d s"):format(v) or ("%d:%02d min"):format(math.floor(v / 60), v % 60)
end

local SLIDERS = {
    { key = "size", label = "Size", format = function(v) return ("%d%%"):format(v * 100 + 0.5) end,
      tip = "How big the cards are, text and all. 100% is the default size." },
    { key = "duration", label = "Time on screen", format = function(v) return ("%d%%"):format(v * 100 + 0.5) end,
      tip = "How long the cards stay, as a share of their usual time. Cards that stay until you dismiss them, and countdowns, are not changed." },
    { key = "stack", label = "Cards in the stack", format = function(v) return ("%d"):format(v + 0.5) end,
      tip = "How many cards show at once when several are waiting; the others wait behind them. Hovering the stack fans all of them out." },
}

local REPEATS = {
    { key = "again", label = "Same player again", format = waitText,
      tip = "How long to wait before showing another toast about the same player: friends and guild members coming online, group joins and leaves, whispers and mentions. Off shows every one. A whisper that arrives while its card is still up always updates the card." },
    { key = "enemyAgain", label = "Enemy player again", format = waitText,
      tip = "How long an enemy player must have been out of range before coming back brings the enemy card forward again. Counted from when they left, so someone going in and out of range stays quiet. Off shows every arrival." },
}

local category, panel, tabs
local cards, unlockButtons, sliders, checks = {}, {}, {}, {}
local refresh

local function muted(fs) fs:SetTextColor(MUTED[1], MUTED[2], MUTED[3]) end

local function db()
    ToastMixDB.ui = type(ToastMixDB.ui) == "table" and ToastMixDB.ui or {}
    return ToastMixDB.ui
end

--------------------------------------------------------------------------------
-- The Toasts tab
--------------------------------------------------------------------------------

local function newHeading(content, text)
    local h = { text = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge"),
        rule = content:CreateTexture(nil, "ARTWORK") }
    h.text:SetText(text)
    h.text:SetJustifyH("LEFT")
    h.rule:SetColorTexture(RULE[1], RULE[2], RULE[3], 1)
    h.rule:SetHeight(1)
    return h
end

local function newCard(content, hook)
    local card = CreateFrame("Frame", nil, content)
    card.hook = hook
    local fill = card:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    fill:SetColorTexture(CARD_FILL[1], CARD_FILL[2], CARD_FILL[3], 1)

    card.check = Page.check(card, "", nil)
    card.check:SetPoint("TOPLEFT", card, "TOPLEFT", CARD_PAD - 4, -CARD_PAD + 2)
    card.check:SetScript("OnClick", function(self)
        ns.setHookEnabled(hook.name, self:GetChecked())
        refresh()
    end)
    card.name = card:CreateFontString(nil, "ARTWORK", "GameFontHighlightLarge")
    card.name:SetJustifyH("LEFT")
    card.name:SetJustifyV("MIDDLE")
    card.name:SetText(hook.label)
    card.description = card:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    card.description:SetJustifyH("LEFT")
    card.description:SetJustifyV("TOP")
    card.description:SetSpacing(2)
    card.description:SetText(hook.description or "")
    muted(card.description)

    -- a click anywhere on the name switches the family too
    card.nameButton = CreateFrame("Button", nil, card)
    card.nameButton:SetAllPoints(card.name)
    card.nameButton:SetScript("OnClick", function() card.check:Click() end)

    if hook.preview then
        card.test = Page.button(card, TEST_WIDTH, "Test")
        card.test:SetPoint("TOPRIGHT", card, "TOPRIGHT", -CARD_PAD, -CARD_PAD)
        card.test:SetScript("OnClick", function() ns.previewHook(hook.name) end)
        Page.tooltip(card.test, "Test", "Shows a sample of what this family makes, whether it is on or not.")
    end

    card.subs = {}
    for _, sub in ipairs(SUBOPTIONS[hook.name] or {}) do
        local c = Page.check(card, sub.label, sub.description)
        c:SetScript("OnClick", function(self)
            ns.setOption(sub.key, self:GetChecked())
        end)
        c.key = sub.key
        c.width = CHECK + c.Text:GetStringWidth() + L.GAP
        card.subs[#card.subs + 1] = c
    end
    return card
end

-- Put a card's parts in place for a card `width` wide and give back its height.
local function layoutCard(card, width)
    local left = CARD_PAD + CHECK - 2          -- where the name, the description and the finer switches start
    local textWidth = width - left - CARD_PAD
    local nameWidth = textWidth - (card.test and (TEST_WIDTH + L.GAP) or 0)

    card.name:ClearAllPoints()
    card.name:SetPoint("TOPLEFT", card, "TOPLEFT", left, -CARD_PAD)
    card.name:SetWidth(nameWidth)
    local headHeight = math.max(L.CONTROL, card.name:GetStringHeight())
    card.name:SetHeight(headHeight)

    local y = CARD_PAD + headHeight + 2
    card.description:ClearAllPoints()
    card.description:SetPoint("TOPLEFT", card, "TOPLEFT", left, -y)
    card.description:SetWidth(textWidth)
    y = y + card.description:GetStringHeight()

    if #card.subs > 0 then
        y = y + L.GAP
        local x, rowTop = 0, y
        for _, c in ipairs(card.subs) do
            if x > 0 and x + c.width > textWidth then x = 0; rowTop = rowTop + CHECK end
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", card, "TOPLEFT", left + x - 4, -rowTop)
            x = x + c.width + L.GAP
        end
        y = rowTop + CHECK
    end
    y = y + CARD_PAD
    card:SetSize(width, y)
    return y
end

local function layoutToasts(content, width)
    if not width or width <= 0 then return end
    local columns = width >= TWO_COLUMNS and 2 or 1
    local cardWidth = math.floor((width - (columns - 1) * L.GAP) / columns)
    local y = 0
    for _, group in ipairs(content.groups) do
        group.heading.text:ClearAllPoints()
        group.heading.text:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
        group.heading.rule:ClearAllPoints()
        group.heading.rule:SetPoint("TOPLEFT", group.heading.text, "BOTTOMLEFT", 0, -L.GAP / 2)
        group.heading.rule:SetPoint("RIGHT", content, "RIGHT", 0, 0)
        y = y + group.heading.text:GetStringHeight() + L.GAP / 2 + 1 + L.GAP

        local rowHeight = 0
        for i, card in ipairs(group.cards) do
            local column = (i - 1) % columns
            local h = layoutCard(card, cardWidth)
            rowHeight = math.max(rowHeight, h)
            card:ClearAllPoints()
            card:SetPoint("TOPLEFT", content, "TOPLEFT", column * (cardWidth + L.GAP), -y)
            if column == columns - 1 or i == #group.cards then
                -- the row is done: cards of a row are as tall as the tallest
                for j = i - column, i do group.cards[j]:SetHeight(rowHeight) end
                y = y + rowHeight + L.GAP
                rowHeight = 0
            end
        end
        y = y + L.GROUP - L.GAP
    end
    content:SetHeight(math.max(y, 1))
end

local function buildToasts(page)
    local scroll = CreateFrame("ScrollFrame", "ToasterSettingsScroll", page, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", page, "TOPLEFT")
    scroll:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -SCROLLBAR, 0)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(400, 1)
    scroll:SetScrollChild(content)
    content.groups = {}

    local placed, byName = {}, {}
    for _, hook in ipairs(ns.hookList()) do byName[hook.name] = hook end
    local function add(name, hooks)
        local group = { heading = newHeading(content, name), cards = {} }
        for _, hookName in ipairs(hooks) do
            local hook = byName[hookName]
            if hook and not placed[hookName] then
                placed[hookName] = true
                local card = newCard(content, hook)
                group.cards[#group.cards + 1] = card
                cards[#cards + 1] = card
            end
        end
        if #group.cards > 0 then content.groups[#content.groups + 1] = group end
    end
    for _, group in ipairs(GROUPS) do add(group.name, group.hooks) end
    local rest = {}
    for _, hook in ipairs(ns.hookList()) do
        if not placed[hook.name] then rest[#rest + 1] = hook.name end
    end
    if #rest > 0 then add("Other", rest) end

    scroll:SetScript("OnSizeChanged", function(_, width)
        content:SetWidth(math.max(300, width or 400))
        layoutToasts(content, content:GetWidth())
    end)
    page.content, page.scroll = content, scroll
    page:SetScript("OnShow", function() layoutToasts(content, content:GetWidth()) end)
end

--------------------------------------------------------------------------------
-- The Display tab
--------------------------------------------------------------------------------

local function newSection(page, text, above)
    local title = page:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    if above then title:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -L.GROUP)
    else title:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0) end
    title:SetText(text)
    local rule = page:CreateTexture(nil, "ARTWORK")
    rule:SetColorTexture(RULE[1], RULE[2], RULE[3], 1)
    rule:SetHeight(1)
    rule:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -L.GAP / 2)
    rule:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    return rule
end

local function setDisplay(key, value)
    ToastMixDB.display = type(ToastMixDB.display) == "table" and ToastMixDB.display or {}
    local spec = ns.DISPLAY[key]
    -- on the slider's own steps (the thumb can land between them), and the default is stored as nothing
    value = math.floor((value - spec.min) / spec.step + 0.5) * spec.step + spec.min
    ToastMixDB.display[key] = value ~= spec.default and value or nil
    ns.applyDisplay()
end

local function buildDisplay(page)
    local positionRule = newSection(page, "Position")
    unlockButtons.display = Page.button(page, 150, "Unlock position")
    unlockButtons.display:SetPoint("TOPLEFT", positionRule, "BOTTOMLEFT", 0, -L.GAP)
    unlockButtons.display:SetScript("OnClick", function() ns.setUnlocked(not ns.isUnlocked()) end)
    local resetPosition = Page.button(page, 150, "Reset position")
    resetPosition:SetPoint("LEFT", unlockButtons.display, "RIGHT", L.GAP, 0)
    resetPosition:SetScript("OnClick", function() ns.resetAnchor() end)
    local help = page:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    help:SetPoint("TOPLEFT", unlockButtons.display, "BOTTOMLEFT", 0, -L.GAP)
    help:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    help:SetJustifyH("LEFT")
    help:SetText("Unlock shows a box where the toasts appear: drag it, right-click it to put it back. Also /toaster unlock, lock and reset.")
    muted(help)

    local function sliderRows(defs, rule)
        local previous = rule
        for _, def in ipairs(defs) do
            local row = CreateFrame("Frame", nil, page)
            row:SetHeight(L.CONTROL + L.GAP)
            row:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, previous == rule and -L.GAP or 0)
            row:SetPoint("RIGHT", page, "RIGHT", 0, 0)
            local label = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
            label:SetPoint("LEFT", row, "LEFT", 0, 0)
            label:SetWidth(170)
            label:SetJustifyH("LEFT")
            label:SetText(def.label)
            local spec = ns.DISPLAY[def.key]
            local slider = Page.slider(row, 300, spec, def.format, function(value) setDisplay(def.key, value) end)
            slider:SetPoint("LEFT", label, "RIGHT", L.GAP, 0)
            Page.tooltip(row, def.label, def.tip)
            sliders[def.key] = slider
            previous = row
        end
        return previous
    end
    local last = sliderRows(SLIDERS, newSection(page, "Appearance", help))
    local previous = sliderRows(REPEATS, newSection(page, "Repeats", last))

    local minimapRule = newSection(page, "Minimap", previous)
    checks.minimap = Page.check(page, "Show the minimap button", -- (Minimap.lua)
        "The toaster on the minimap's edge. Left-click opens these settings, right-click clears every toast, drag to move it.")
    checks.minimap:SetPoint("TOPLEFT", minimapRule, "BOTTOMLEFT", -4, -L.GAP)
    checks.minimap:SetScript("OnClick", function(self) ns.setMinimapButtonShown(self:GetChecked()) end)
end

--------------------------------------------------------------------------------
-- The page
--------------------------------------------------------------------------------

function refresh()
    if not panel then return end
    local master = ns.isMasterEnabled()
    panel.master:SetChecked(master)
    for _, card in ipairs(cards) do
        local on = ns.isHookEnabled(card.hook.name)
        card.check:SetChecked(on)
        card:SetAlpha(master and 1 or 0.55)
        card.name:SetAlpha(on and 1 or 0.7)
        for _, c in ipairs(card.subs) do
            c:SetChecked(ns.option(c.key))
            c:SetOn(on and master)
        end
    end
    for key, slider in pairs(sliders) do slider:Set(ns.display(key)) end
    if checks.minimap then checks.minimap:SetChecked(ns.isMinimapButtonShown()) end
    local text = ns.isUnlocked() and "Lock position" or "Unlock position"
    for _, b in pairs(unlockButtons) do b:SetText(text) end
end

-- Anchor.lua: the position was unlocked or locked (the buttons, a slash command).
function ns.refreshUnlockSetting() refresh() end

StaticPopupDialogs["TOASTER_RESET"] = {
    text = "Reset every Toaster setting? Which toasts show, the position, size and timing all go back to how a fresh install has them.",
    button1 = "Reset",
    button2 = CANCEL,
    OnAccept = function()
        ns.resetAll()
        refresh()
    end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

local function createPanel()
    panel = CreateFrame("Frame", "ToasterSettingsPanel")
    panel:Hide()

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", PAD, -PAD)
    title:SetText("Toaster")
    local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4) -- (a title over its line: a text pair)
    sub:SetText("Choose which events get a toast, and where and how they show.")
    muted(sub)

    -- right to left: Reset, Unlock, and the master switch
    local reset = Page.button(panel, 80, "Reset...")
    reset:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD, -PAD)
    reset:SetScript("OnClick", function() StaticPopup_Show("TOASTER_RESET") end)
    unlockButtons.header = Page.button(panel, 130, "Unlock position")
    unlockButtons.header:SetPoint("RIGHT", reset, "LEFT", -L.GAP, 0)
    unlockButtons.header:SetScript("OnClick", function() ns.setUnlocked(not ns.isUnlocked()) end)
    Page.tooltip(unlockButtons.header, "Move the toasts",
        "Shows a box where the toasts appear: drag it to move them, right-click it to put them back. Also /toaster unlock, lock and reset. Not remembered between sessions.")
    panel.master = Page.check(panel, "Toasts on",
        "The master switch. Off, no toast shows; the switches below keep their settings for when you turn it on again.")
    panel.master:SetPoint("RIGHT", unlockButtons.header, "LEFT", -L.GAP - panel.master.Text:GetStringWidth() - 4, 0)
    panel.master:SetScript("OnClick", function(self)
        ns.setMasterEnabled(self:GetChecked())
        refresh()
    end)

    tabs = Page.tabbedBox(panel, TABS, {
        saved = function() return db().tab end,
        save = function(key) db().tab = key end,
        onSelect = function(key)
            ns.setSample(key == "display") -- (Anchor.lua) a card to see the size and timing on
        end,
    })
    tabs.strip:SetPoint("TOPLEFT", sub, "BOTTOMLEFT", 0, -L.GROUP)
    tabs.strip:SetPoint("RIGHT", panel, "RIGHT", -PAD, 0)
    tabs.box:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -PAD, PAD)

    buildToasts(tabs.pages.toasts)
    buildDisplay(tabs.pages.display)

    -- the game's own callbacks for a page: shown (and when its settings are reread), the panel's Defaults button
    panel.OnRefresh = function() refresh() end
    panel.OnCommit = function() end
    panel.OnDefault = function() ns.resetAll(); refresh() end
    panel:SetScript("OnShow", function()
        local first = db().tab
        refresh()
        tabs:Select(first)
    end)
    panel:SetScript("OnHide", function() ns.setSample(false) end)
end

function ns.registerSettings()
    if not (Settings and Settings.RegisterCanvasLayoutCategory and ToastMixDB) then return end
    createPanel()
    category = Settings.RegisterCanvasLayoutCategory(panel, "Toaster")
    Settings.RegisterAddOnCategory(category)
end

function ns.openSettings()
    if category and Settings and Settings.OpenToCategory then
        Settings.OpenToCategory(category:GetID())
    end
end
