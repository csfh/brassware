-- Contract test: the nine addons and Brassware. Loads each addon's real Minimap.lua against a stub game and a fake
-- Brassware, and checks what the addon does with it:
--   grouped    (Brassware is there and takes the entry): one Register with the right id, title, icon, click and tooltip;
--              no button of its own on the rim; its show/hide switch (and a reset, where there is one) reaches
--              SetShown; a button hidden last time registers hidden; clicks reach the addon's own handlers; the
--              tooltip has no "Drag" line; the rim button's saved angle is left alone
--   refused    (Register answers nil): the addon keeps its own rim button
--   alone      (no Brassware at all): the rim button is exactly as it was: made at login, shown, clicks and tooltip
--              work, the switch shows and hides it
-- It is also the only test of the Atelier and Toaster buttons. What it cannot show: that the client lets the entries
-- appear in the flyout (see brassware/tools/test_brassware.lua for Brassware's side) or how any of it looks.
--   lua5.1 brassware/scripts/tests/test_addons.lua        (from anywhere; the repositories sit side by side)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local repo = here .. "/../../.."
local W = dofile(repo .. "/brassware/tools/world.lua")

local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end

-- Swatch's tokens and Views (UI.lua, UIKit.lua, View*.lua, in its toc's order), loaded into an addon's world first, as
-- the game would for an addon that depends on Swatch (`views = true` below): its Minimap.lua is then a few lines of
-- Swatch.Views.MinimapButton, and this test checks the View does what the addon's own button did.
local function loadSwatchViews(env)
    local ns = { registered = {} }
    for line in io.lines(repo .. "/swatch/src/Swatch.toc") do
        local file = line:match("^([%w_]+%.lua)%s*$")
        if file and (file == "UI.lua" or file == "UIKit.lua" or file:find("^View")) then
            local chunk = assert(loadfile(repo .. "/swatch/src/" .. file))
            setfenv(chunk, env)
            chunk("Swatch", ns)
        end
    end
end

--------------------------------------------------------------------------------
-- What each addon's Minimap.lua needs around it, and how to drive it
--------------------------------------------------------------------------------

local SPECS = {
    {
        name = "Almanac", path = "almanac/src/Minimap.lua", icon = "Interface\\AddOns\\Almanac\\Media\\Almanac",
        make = function(hits, globals)
            globals.AlmanacDB = {}
            local ns = { ui = {
                toggleViewer = function() hits.left = (hits.left or 0) + 1 end,
                model = function() return { lines = { "Tester: taken just now" }, rows = {} } end,
            },
                -- Core.lua's saved table, which Minimap.lua asks for (Core.lua is not loaded here).
                Database = function()
                    globals.AlmanacDB = type(globals.AlmanacDB) == "table" and globals.AlmanacDB or {}
                    globals.AlmanacDB.settings = type(globals.AlmanacDB.settings) == "table" and globals.AlmanacDB.settings or {}
                    return globals.AlmanacDB
                end }
            return ns, {}, ns.ui
        end,
        savedHidden = function(globals) globals.AlmanacDB = { settings = { minimap = { hide = true, angle = 33 } } } end,
        angleOf = function(globals) return globals.AlmanacDB.settings and globals.AlmanacDB.settings.minimap.angle end,
        switch = function(_, api, on) api.setMinimapButtonShown(on) end,
        shownNow = function(_, api) return api.isMinimapButtonShown() end,
        login = "PLAYER_LOGIN",
    },
    {
        name = "Atelier", path = "atelier/src/Minimap.lua", icon = "Interface\\AddOns\\Atelier\\Media\\Atelier",
        make = function(hits)
            local ns = { Editor = {
                open = function() hits.left = (hits.left or 0) + 1 end,
                openTab = function(tab) hits.right = (hits.right or 0) + 1; hits.tab = tab end,
            } }
            return ns, { AtelierDB = {} }, ns
        end,
        savedHidden = function(globals) globals.AtelierDB = { minimap = { hide = true, angle = 33 } } end,
        angleOf = function(globals) return globals.AtelierDB.minimap and globals.AtelierDB.minimap.angle end,
        switch = function(_, api, on) api.setMinimapButtonShown(on) end,
        shownNow = function(_, api) return api.isMinimapButtonShown() end,
        login = "PLAYER_LOGIN", right = true,
    },
    {
        name = "Automaton", path = "automaton/src/Minimap.lua", icon = "Interface\\AddOns\\Automaton\\Media\\Automaton",
        make = function(hits, globals)
            globals.AutomatonDB = { minimap = {} }
            local ns = { openSettings = function() hits.left = (hits.left or 0) + 1 end }
            ns.db = function() return globals.AutomatonDB end
            return ns, { AutomatonDB = globals.AutomatonDB }, ns
        end,
        savedHidden = function(globals) globals.AutomatonDB = { minimap = { hide = true, angle = 33 } } end,
        angleOf = function(globals) return globals.AutomatonDB.minimap.angle end,
        switch = function(_, api, on) api.setMinimapButtonShown(on) end,
        reset = function(_, api, globals) globals.AutomatonDB.minimap = {}; api.refreshMinimapButton() end,
        shownNow = function(_, api) return api.isMinimapButtonShown() end,
        login = function(_, api) api.createMinimapButton() end, -- (Events.lua calls it at PLAYER_LOGIN)
    },
    {
        name = "Garrison", path = "garrison/src/Minimap.lua", icon = "Interface\\AddOns\\Garrison\\Media\\Garrison",
        make = function(hits, globals)
            globals.GarrisonDB = { minimap = {} }
            local ns = { openSettings = function() hits.left = (hits.left or 0) + 1 end }
            ns.db = function() return globals.GarrisonDB end
            return ns, { GarrisonDB = globals.GarrisonDB }, ns
        end,
        views = true, -- (Swatch.Views.MinimapButton; its place to start from is the token MinimapAngleGarrison)
        savedHidden = function(globals) globals.GarrisonDB = { minimap = { hide = true, angle = 33 } } end,
        angleOf = function(globals) return globals.GarrisonDB.minimap.angle end,
        switch = function(_, api, on) api.setMinimapButtonShown(on) end,
        reset = function(_, api, globals) globals.GarrisonDB.minimap = {}; api.refreshMinimapButton() end,
        shownNow = function(_, api) return api.isMinimapButtonShown() end,
        login = function(_, api) api.createMinimapButton() end, -- (Sources.lua calls it at PLAYER_LOGIN)
    },
    {
        name = "Halo", path = "halo/src/Minimap.lua", icon = "Interface\\AddOns\\Halo\\Media\\Halo",
        make = function(hits, globals)
            local values, listener = { minimap = true }, nil
            local ns = {
                cfg = {
                    get = function(key) return values[key] end,
                    listen = function(fn) listener = fn end,
                },
                Halo = { demo = function() hits.right = (hits.right or 0) + 1 end },
                onLogin = {}, -- (Core.lua runs these at PLAYER_LOGIN)
                openSettings = function() hits.left = (hits.left or 0) + 1 end,
            }
            ns._values = values
            ns._fire = function(key) listener(key) end
            globals.HaloDB = nil
            return ns, {}, ns
        end,
        savedHidden = function(globals, ns) ns._values.minimap = false; globals.HaloDB = { minimap = false, minimapAngle = 33 } end,
        angleOf = function(globals) return globals.HaloDB and globals.HaloDB.minimapAngle end,
        switch = function(ns, _, on) ns._values.minimap = on and true or false; ns._fire("minimap") end,
        reset = function(ns) ns._values.minimap = true; ns._fire(nil) end,
        shownNow = function(ns) return ns._values.minimap end,
        login = function(ns) for _, step in ipairs(ns.onLogin) do step() end end, right = true, -- (Core.lua runs ns.onLogin at PLAYER_LOGIN)
    },
    {
        name = "Swatch", path = "swatch/src/Minimap.lua", icon = "Interface\\AddOns\\Swatch\\Media\\Swatch",
        make = function(hits)
            local ns = {
                toggleGallery = function() hits.left = (hits.left or 0) + 1 end,
                sections = function() return {} end, registered = {},
            }
            return ns, {}, ns
        end,
        savedHidden = function(globals) globals.SwatchDB = { minimap = { hide = true, angle = 33 } } end,
        angleOf = function(globals) return globals.SwatchDB and globals.SwatchDB.minimap and globals.SwatchDB.minimap.angle end,
        switch = function(_, api, on) api.setMinimapButtonShown(on) end,
        shownNow = function(_, api) return api.isMinimapButtonShown() end,
        login = "PLAYER_LOGIN",
    },
    {
        name = "Tally", path = "tally/src/Minimap.lua", icon = "Interface\\AddOns\\Tally\\Media\\Tally",
        make = function(hits, globals)
            globals.TallyDB = { minimap = {} }
            local ns = { openSettings = function() hits.left = (hits.left or 0) + 1 end }
            ns.db = function() return globals.TallyDB end
            return ns, { TallyDB = globals.TallyDB }, ns
        end,
        savedHidden = function(globals) globals.TallyDB = { minimap = { hide = true, angle = 33 } } end,
        angleOf = function(globals) return globals.TallyDB.minimap.angle end,
        switch = function(_, api, on) api.setMinimapButtonShown(on) end,
        reset = function(_, api, globals) globals.TallyDB.minimap = {}; api.refreshMinimapButton() end,
        shownNow = function(_, api) return api.isMinimapButtonShown() end,
        login = function(_, api) api.createMinimapButton() end, -- (Bar.lua calls it at PLAYER_LOGIN)
    },
    {
        name = "Tether", path = "tether/src/Minimap.lua", icon = "Interface\\AddOns\\Tether\\Media\\Tether",
        make = function(hits, globals)
            globals.TetherDB = { minimap = {} }
            local ns = { openSettings = function() hits.left = (hits.left or 0) + 1 end }
            ns.db = function() return globals.TetherDB end
            ns.DEFAULTS = { minimap = { angle = 350 } } -- (Tether.lua's defaults, which Minimap.lua falls back on)
            return ns, { TetherDB = globals.TetherDB }, ns
        end,
        savedHidden = function(globals) globals.TetherDB = { minimap = { hide = true, angle = 33 } } end,
        angleOf = function(globals) return globals.TetherDB.minimap.angle end,
        switch = function(_, api, on) api.setMinimapButtonShown(on) end,
        reset = function(_, api, globals) globals.TetherDB.minimap = {}; api.refreshMinimapButton() end,
        shownNow = function(_, api) return api.isMinimapButtonShown() end,
        login = function(_, api) api.createMinimapButton() end, -- (Follow.lua calls it at PLAYER_LOGIN)
    },
    {
        name = "Toaster", path = "toaster/src/Minimap.lua", icon = "Interface\\AddOns\\Toaster\\Media\\Toaster",
        make = function(hits)
            local ns = { openSettings = function() hits.left = (hits.left or 0) + 1 end }
            return ns, { ToasterDB = {}, ToastMix = { dismiss = function() hits.right = (hits.right or 0) + 1 end } }, ns
        end,
        savedHidden = function(globals) globals.ToasterDB = { minimap = { hide = true, angle = 33 } } end,
        angleOf = function(globals) return globals.ToasterDB.minimap and globals.ToasterDB.minimap.angle end,
        switch = function(_, api, on) api.setMinimapButtonShown(on) end,
        shownNow = function(_, api) return api.isMinimapButtonShown() end,
        login = function(_, api) api.createMinimapButton() end, -- (Core.lua calls it at PLAYER_LOGIN)
        right = true,
    },
}

-- A fake Brassware that records what it is told. accept = false: Register answers nil, as for an entry it cannot use.
local function fakeBrassware(accept)
    local fake = { registered = {}, shown = {}, log = {} }
    function fake.Register(id, def)
        fake.registered[#fake.registered + 1] = { id = id, def = def }
        fake.log[#fake.log + 1] = "Register " .. id
        if accept == false then return nil end
        return true
    end
    function fake.SetShown(id, on)
        fake.shown[#fake.shown + 1] = { id = id, on = on }
        fake.log[#fake.log + 1] = "SetShown " .. id .. " " .. tostring(on)
        return true
    end
    function fake.lastShown(id)
        for i = #fake.shown, 1, -1 do if fake.shown[i].id == id then return fake.shown[i].on end end
    end
    return fake
end

-- Loads the addon's Minimap.lua into a fresh stub game. mode: "grouped", "refused" or "alone".
local function load(spec, mode, hidden)
    W.created = {}
    local hits, frames, printed = {}, {}, {}
    local globals = {}
    local ns, extra, api = spec.make(hits, globals)
    for k, v in pairs(extra) do globals[k] = v end
    if hidden then spec.savedHidden(globals, ns) end
    local env = {
        type = type, pairs = pairs, ipairs = ipairs, pcall = pcall, tostring = tostring, tonumber = tonumber,
        string = string, math = math, table = table, select = select, setmetatable = setmetatable, rawget = rawget,
        error = error, unpack = unpack, next = next, STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF",
        UIParent = W.newObject("uiparent"), UISpecialFrames = {},
        CreateFrame = function(kind, name, parent, template)
            local frame = W.newObject(kind, parent)
            frame.name, frame.template = name, template
            frames[#frames + 1] = frame
            return frame
        end,
        Minimap = W.newObject("minimap"), GameTooltip = W.newObject("tooltip"),
        GetCursorPosition = function() return 0, 0 end,
        SlashCmdList = {}, print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end,
    }
    env.Minimap.width = 140
    env.Minimap.center = { 100, 100 }
    env.Minimap.GetEffectiveScale = function() return 1 end
    env._G = env
    for k, v in pairs(globals) do env[k] = v end
    local fake
    if mode ~= "alone" then
        fake = fakeBrassware(mode ~= "refused")
        env.Brassware = fake
    end
    if spec.views then loadSwatchViews(env) end
    local chunk = assert(loadfile(repo .. "/" .. spec.path))
    setfenv(chunk, env)
    chunk(spec.name, ns)
    local world = { env = env, ns = ns, api = api, frames = frames, hits = hits, fake = fake, printed = printed }
    function world.rim()
        for _, f in ipairs(frames) do if f.name == spec.name .. "MinimapButton" then return f end end
    end
    function world.login()
        if type(spec.login) == "function" then spec.login(ns, api) else
            local f = frames[1]
            f.scripts.OnEvent(f, spec.login)
        end
    end
    return world
end

local function lines(tip)
    local out = {}
    for _, call in ipairs(tip.calls.AddLine or {}) do out[#out + 1] = tostring(call[1]) end
    return out
end
local function hasLine(tip, needle)
    for _, line in ipairs(lines(tip)) do if line:find(needle, 1, true) then return true end end
    return false
end

--------------------------------------------------------------------------------
-- Every addon, in each of the three situations
--------------------------------------------------------------------------------

for _, spec in ipairs(SPECS) do
    local who = spec.name .. ": "

    -- Brassware takes the entry
    local w = load(spec, "grouped")
    check(w.rim() == nil, who .. "nothing is drawn on the rim before login")
    check(#w.fake.registered == 0, who .. "and nothing is registered before login (Brassware is checked at login)")
    w.login()
    check(#w.fake.registered == 1, who .. "grouped: registers exactly once")
    local entry = w.fake.registered[1]
    check(entry and entry.id == spec.name, who .. "grouped: under its own name")
    check(entry and entry.def.title == spec.name, who .. "grouped: with its name as the title")
    check(entry and entry.def.icon == spec.icon, who .. "grouped: with its own icon")
    check(entry and type(entry.def.onClick) == "function" and type(entry.def.tooltip) == "function",
        who .. "grouped: with a click handler and a tooltip function")
    check(w.rim() == nil, who .. "grouped: no button of its own on the rim")
    check(w.fake.lastShown(spec.name) == true, who .. "grouped: shown (it is not hidden)")
    check(w.fake.log[1] == "Register " .. spec.name, who .. "grouped: the entry exists before it is shown or hidden")

    -- The entry's click reaches the addon
    entry.def.onClick("LeftButton")
    check(w.hits.left == 1, who .. "grouped: a left-click reaches the addon's own handler")
    if spec.right then
        entry.def.onClick("RightButton")
        check(w.hits.right == 1, who .. "grouped: a right-click reaches the addon's own right-click handler")
        check(spec.name ~= "Atelier" or w.hits.tab == "media", who .. "grouped: Atelier's right-click opens its Media tab")
    end

    -- The entry's tooltip
    local tip = W.newObject("tip")
    entry.def.tooltip(tip)
    check(tip.text == spec.name, who .. "grouped: the tooltip names the addon")
    check(not hasLine(tip, "Drag"), who .. "grouped: the tooltip has no Drag line (Brassware moves the button, not the addon)")
    check(hasLine(tip, "Left-click"), who .. "grouped: the tooltip still says what a click does")

    -- The addon's own switch, and a reset
    spec.switch(w.ns, w.api, false)
    check(w.fake.lastShown(spec.name) == false, who .. "grouped: turning the switch off hides its entry")
    check(w.rim() == nil, who .. "grouped: turning it off does not make a rim button")
    spec.switch(w.ns, w.api, true)
    check(w.fake.lastShown(spec.name) == true, who .. "grouped: turning it on shows the entry")
    check(w.rim() == nil, who .. "grouped: turning it on does not make a rim button either")
    if spec.reset then
        spec.switch(w.ns, w.api, false)
        spec.reset(w.ns, w.api, w.env)
        check(w.fake.lastShown(spec.name) == true, who .. "grouped: a reset of the settings shows the entry again")
    end
    check(spec.angleOf(w.env) == nil, who .. "grouped: the rim button's saved angle is never written")
    check(#w.fake.registered == 1, who .. "grouped: still registered only once")

    -- Hidden last time: registers, but hidden
    local h = load(spec, "grouped", true)
    h.login()
    check(#h.fake.registered == 1 and h.fake.lastShown(spec.name) == false, who .. "grouped: a button hidden last time is registered hidden")
    check(h.rim() == nil, who .. "grouped: and there is no rim button")
    check(spec.angleOf(h.env) == 33, who .. "grouped: its saved angle is kept for when Brassware goes")

    -- Brassware refuses the entry: the rim button stays
    local r = load(spec, "refused")
    r.login()
    check(#r.fake.registered == 1, who .. "refused: it tried once")
    check(r.rim() ~= nil and r.rim().shown == true, who .. "refused: so it keeps its own rim button, shown")

    -- Without Brassware: as before
    local a = load(spec, "alone")
    a.login()
    local rim = a.rim()
    check(rim ~= nil and rim.shown == true, who .. "alone: the rim button is made at login and shown")
    check(rim and W.last(rim, "RegisterForDrag") ~= nil, who .. "alone: it can be dragged")
    rim.scripts.OnClick(rim, "LeftButton")
    check(a.hits.left == 1, who .. "alone: a left-click reaches the handler")
    if spec.right then
        rim.scripts.OnClick(rim, "RightButton")
        check(a.hits.right == 1, who .. "alone: a right-click reaches the right-click handler")
    end
    rim.scripts.OnEnter(rim)
    local gt = a.env.GameTooltip
    check(W.last(gt, "SetText")[1] == spec.name and hasLine(gt, "Drag"), who .. "alone: the tooltip is there, with its Drag line")
    check(W.count(gt, "Show") == 1, who .. "alone: and is shown")
    spec.switch(a.ns, a.api, false)
    check(rim.shown == false, who .. "alone: the switch hides the rim button")
    spec.switch(a.ns, a.api, true)
    check(rim.shown == true, who .. "alone: and shows it again")
    if spec.reset then
        spec.switch(a.ns, a.api, false)
        spec.reset(a.ns, a.api, a.env)
        check(rim.shown == true, who .. "alone: a reset shows it again")
    end

    local ah = load(spec, "alone", true)
    ah.login()
    check(ah.rim() ~= nil and ah.rim().shown == false, who .. "alone: a button hidden last time starts hidden")
end

--------------------------------------------------------------------------------
-- One more thing: the order of the files does not matter
--------------------------------------------------------------------------------

-- An addon loads its Minimap.lua and only later does Brassware's file run (the client's load order is not ours to rely
-- on): at login both are there. Simulated by defining Brassware after the addon's file but before its login.
for _, spec in ipairs(SPECS) do
    local w = load(spec, "alone")
    local fake = fakeBrassware(true)
    w.env.Brassware = fake
    w.login()
    check(#fake.registered == 1 and w.rim() == nil, spec.name .. ": a Brassware that appears after the addon's files, before login, is used")
end

--------------------------------------------------------------------------------
-- End to end: the real Brassware and all nine real Minimap.lua files in one game
--------------------------------------------------------------------------------

-- Everything above tests one side against a fake of the other. Here nothing is fake but the game: the nine addons
-- load first and Brassware last (the order that would break a decision taken at load), then the game logs in, and the
-- real button opens the real flyout. It also shows them live together: no two frames share a name, and the slash
-- commands do not collide.
do
    W.created = {}
    local frames, printed = {}, {}
    local globals, hits, apis, nss = {}, {}, {}, {}
    local env = {
        type = type, pairs = pairs, ipairs = ipairs, pcall = pcall, tostring = tostring, tonumber = tonumber,
        string = string, math = math, table = table, select = select, setmetatable = setmetatable, rawget = rawget,
        error = error, unpack = unpack, next = next, STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF",
        UIParent = W.newObject("uiparent"), UISpecialFrames = {},
        CreateFrame = function(kind, name, parent, template)
            local frame = W.newObject(kind, parent)
            frame.name, frame.template = name, template
            frames[#frames + 1] = frame
            return frame
        end,
        Minimap = W.newObject("minimap"), GameTooltip = W.newObject("tooltip"),
        GetCursorPosition = function() return 0, 0 end,
        SlashCmdList = {}, print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end,
    }
    env.UIParent.center = { 512, 384 }
    env.Minimap.width = 140
    env.Minimap.center = { 100, 100 }
    env.Minimap.GetEffectiveScale = function() return 1 end
    env._G = env
    loadSwatchViews(env) -- (Swatch loads before the addons that depend on it)

    for _, spec in ipairs(SPECS) do
        local h = {}
        hits[spec.name] = h
        local ns, extra, api = spec.make(h, globals)
        apis[spec.name], nss[spec.name] = api, ns
        for k, v in pairs(extra) do globals[k] = v end
        for k, v in pairs(globals) do env[k] = v end
        local chunk = assert(loadfile(repo .. "/" .. spec.path))
        setfenv(chunk, env)
        chunk(spec.name, ns)
    end
    local brassware = {}
    for line in assert(io.open(repo .. "/brassware/src/Brassware.toc")):lines() do
        local file = line:match("^([%w_]+%.lua)%s*$")
        if file then
            local chunk = assert(loadfile(repo .. "/brassware/src/" .. file))
            setfenv(chunk, env)
            chunk("Brassware", brassware)
        end
    end
    check(env.Brassware == brassware, "end to end: Brassware loaded last is the global the addons look for")

    -- the game logs in: every frame that asked for PLAYER_LOGIN hears it, then the addons that are driven by a call
    for _, frame in ipairs(frames) do
        for _, call in ipairs(frame.calls.RegisterEvent or {}) do
            if call[1] == "PLAYER_LOGIN" and frame.scripts.OnEvent then frame.scripts.OnEvent(frame, "PLAYER_LOGIN") end
        end
    end
    for _, spec in ipairs(SPECS) do
        if type(spec.login) == "function" then spec.login(nss[spec.name], apis[spec.name]) end
    end

    local names, duplicate = {}, nil
    for _, frame in ipairs(frames) do
        if type(frame.name) == "string" then
            if names[frame.name] then duplicate = frame.name end
            names[frame.name] = frame
        end
    end
    check(duplicate == nil, "end to end: no two frames share a name" .. (duplicate and (" (" .. duplicate .. ")") or ""))
    for _, spec in ipairs(SPECS) do
        check(names[spec.name .. "MinimapButton"] == nil, "end to end: " .. spec.name .. " has no rim button of its own")
    end
    local button = names.BrasswareMinimapButton
    check(button ~= nil and button.shown == true, "end to end: the one Brassware button is on the rim")
    local commands = {}
    for key in pairs(env.SlashCmdList) do commands[#commands + 1] = key end
    table.sort(commands)
    check(table.concat(commands, ",") == "ALMANAC,BRASSWARE,SWATCH", "end to end: the slash commands sit side by side: " .. table.concat(commands, ","))

    local function openFlyout()
        local flyout = names.BrasswareFlyout
        if flyout and flyout.shown then button.scripts.OnClick(button, "LeftButton") end -- close it first
        button.scripts.OnClick(button, "LeftButton")
        names.BrasswareFlyout = names.BrasswareFlyout or (function()
            for _, frame in ipairs(frames) do if frame.name == "BrasswareFlyout" then return frame end end
        end)()
        return names.BrasswareFlyout
    end
    local function cellList()
        local out = {}
        for _, frame in ipairs(frames) do
            if type(frame.name) == "string" and frame.name:find("^BrasswareFlyoutButton") and frame.shown then
                out[#out + 1] = frame
            end
        end
        return out
    end

    local flyout = openFlyout()
    check(flyout ~= nil and flyout.shown == true, "end to end: a click on the button opens the flyout")
    local cells = cellList()
    local order = {}
    for _, cell in ipairs(cells) do order[#order + 1] = cell.entry.title end
    check(table.concat(order, ",") == "Almanac,Atelier,Automaton,Garrison,Halo,Swatch,Tally,Tether,Toaster", "end to end: nine entries by title: " .. table.concat(order, ","))
    local size = W.last(flyout, "SetSize")
    check(size[1] == 174 and size[2] == 322, "end to end: in a 174 x 322 list, a row each")
    for i, spec in ipairs(SPECS) do
        check(cells[i].label.text == spec.name, "end to end: row " .. i .. " is named " .. spec.name)
    end
    for i, spec in ipairs(SPECS) do
        check(W.last(cells[i].icon, "SetTexture")[1] == spec.icon, "end to end: " .. spec.name .. "'s entry shows its own icon")
    end

    -- each entry: tooltip, then click
    for i, spec in ipairs(SPECS) do
        local cell = cells[i]
        local gt = env.GameTooltip
        local before = #(gt.calls.AddLine or {})
        cell.scripts.OnEnter(cell)
        check(W.last(gt, "SetText")[1] == spec.name, "end to end: hovering " .. spec.name .. " shows its own tooltip")
        local dragged = false
        for n = before + 1, #(gt.calls.AddLine or {}) do
            if tostring(gt.calls.AddLine[n][1]):find("Drag", 1, true) then dragged = true end
        end
        check(not dragged, "end to end: " .. spec.name .. "'s tooltip has no Drag line in the flyout")
        cell.scripts.OnLeave(cell)
        cell.scripts.OnClick(cell, "LeftButton")
        check(hits[spec.name].left == 1, "end to end: a click on " .. spec.name .. " reaches " .. spec.name)
        check(flyout.shown == false, "end to end: and closes the flyout")
        flyout = openFlyout()
        cells = cellList()
    end

    -- one addon turns its button off in its own settings
    SPECS[5].switch(nss.Halo, apis.Halo, false)
    check(#cellList() == 8 and flyout.shown == true, "end to end: Halo's own switch takes Halo out of the open flyout (8 left)")
    local left = {}
    for _, cell in ipairs(cellList()) do left[#left + 1] = cell.entry.title end
    check(table.concat(left, ",") == "Almanac,Atelier,Automaton,Garrison,Swatch,Tally,Tether,Toaster", "end to end: the others stay in order: " .. table.concat(left, ","))
    SPECS[5].switch(nss.Halo, apis.Halo, true)
    check(#cellList() == 9, "end to end: and turning it back on returns it")

    -- the player hides the Brassware button: the addons have no button on the screen (by design) until it returns
    env.SlashCmdList.BRASSWARE("minimap")
    check(button.shown == false, "end to end: /brassware minimap hides the one button")
    for _, spec in ipairs(SPECS) do
        check(names[spec.name .. "MinimapButton"] == nil, "end to end: and " .. spec.name .. " does not draw one of its own in its place")
    end
    env.SlashCmdList.BRASSWARE("minimap")
    check(button.shown == true, "end to end: /brassware minimap brings it back")
end

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
