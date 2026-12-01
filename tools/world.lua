-- The stub game Brassware's tests share: every method is recorded; a few keep state the way the game's widgets do.
-- A copy of the idea in swatch/tools/world.lua (no addon's tools load another's).
--   local W = dofile(here .. "/world.lua")
--   W.last(object, method), W.count(object, method), W.boot(config, addonDir) -> a world with Brassware loaded

local W = {}

W.created = {}

function W.newObject(kind, parent)
    local o = { kind = kind, parent = parent, calls = {}, shown = true, scripts = {}, width = 0 }
    W.created[#W.created + 1] = o
    return setmetatable(o, { __index = function(t, name)
        if name:find("^%l") then return nil end -- a field nobody set is nil, as on a real widget (only methods are capitalised)
        return function(_, ...)
            local list = rawget(t, "calls")
            list[name] = list[name] or {}
            list[name][#list[name] + 1] = { ... }
            local a, b = ...
            if name == "Show" then t.shown = true
            elseif name == "Hide" then
                t.shown = false
                if t.scripts.OnHide then t.scripts.OnHide(t) end
            elseif name == "IsShown" then return t.shown
            elseif name == "SetShown" then t.shown = a and true or false
            elseif name == "SetScript" then t.scripts[a] = b
            elseif name == "GetScript" then return t.scripts[a]
            elseif name == "EnableMouse" then t.mouseOn = a
            elseif name == "IsMouseEnabled" then return t.mouseOn ~= false
            elseif name == "HasScript" then return t.scripts[a] ~= nil
            elseif name == "SetText" then t.text = a
            elseif name == "GetText" then return t.text
            elseif name == "GetWidth" then return t.width
            elseif name == "GetStringWidth" or name == "GetUnboundedStringWidth" then
                return t.text and #t.text * 7 or 0 -- seven pixels a letter
            elseif name == "SetParent" then t.parent = a
            elseif name == "GetParent" then return t.parent
            elseif name == "SetFrameLevel" then t.level = a
            elseif name == "GetFrameLevel" then return t.level or 1
            elseif name == "SetFrameStrata" then t.strata = a
            elseif name == "GetFrameStrata" then return t.strata or "MEDIUM"
            elseif name == "IsMouseOver" then return rawget(t, "mouseOver") and true or false
            elseif name == "GetCenter" then
                local center = rawget(t, "center")
                if center then return center[1], center[2] end
            elseif name == "CreateTexture" or name == "CreateFontString" or name == "CreateMaskTexture" then
                return W.newObject(name == "CreateFontString" and "fontstring" or "texture", t)
            end
        end
    end })
end

function W.last(object, name) local list = object.calls[name]; return list and list[#list] end
function W.count(object, name) return object.calls[name] and #object.calls[name] or 0 end

-- config:
--   config.db      the saved variable BrasswareDB as the game loads it (nil = a first run)
--   config.cursor  { x, y } for GetCursorPosition
--   config.children  the list Minimap:GetChildren() returns (the test may add to it later)
--   config.libs      { ["LibDBIcon-1.0"] = lib, ... } what LibStub(name, true) finds
--   config.secure    { [name] = true } the globals issecurevariable(_G, name) calls Blizzard's
--   config.clock     { now = seconds } what GetTime() answers (world.clock; the test moves it)
--   config.addons    { [addonName] = Title } what GetAddOnMetadata(addonName, "Title") answers (nil for any other)
--   config.newApi    true: the metadata call is C_AddOns.GetAddOnMetadata and the old global is not there
--   config.nometa    true: the client has neither
--   config.raises    true: the metadata call raises an error for an addon it does not know, instead of answering nil
--   world.metadataCalls  how many times the metadata call was made
--   config.nohook    true: there is no hooksecurefunc, as in a client that lacks it
--   world.timers     { { seconds, fn }, ... } what C_Timer.After was asked for; the test runs them
function W.boot(config, addon)
    config = config or {}
    W.created = {}
    local newObject = W.newObject
    local frames, printed, timers = {}, {}, {}
    local clock = config.clock or { now = 0 }
    local metadataCalls = 0
    local function metadata(addonName, field)
        metadataCalls = metadataCalls + 1
        if field ~= "Title" then return nil end
        local title = config.addons and config.addons[addonName]
        if title == nil and config.raises then error("Couldn't find AddOn '" .. tostring(addonName) .. "'") end
        return title
    end
    local env = {
        type = type, pairs = pairs, ipairs = ipairs, pcall = pcall, tostring = tostring, tonumber = tonumber,
        string = string, math = math, table = table, select = select, setmetatable = setmetatable, rawget = rawget,
        unpack = unpack or table.unpack,
        UIParent = newObject("uiparent"), UISpecialFrames = {},
        CreateFrame = function(kind, name, parent, template)
            local frame = newObject(kind, parent)
            frame.name, frame.template = name, template
            frames[#frames + 1] = frame
            return frame
        end,
        Minimap = newObject("minimap"),
        GetCursorPosition = function() return (config.cursor or { 0, 0 })[1], (config.cursor or { 0, 0 })[2] end,
        GameTooltip = newObject("tooltip"),
        SlashCmdList = {},
        LibStub = config.libs and function(name) return config.libs[name] end or nil,
        GetTime = function() return clock.now end,
        GetAddOnMetadata = (not config.newApi and not config.nometa) and metadata or nil,
        C_AddOns = config.newApi and { GetAddOnMetadata = metadata } or nil,
        C_Timer = { After = function(seconds, fn) timers[#timers + 1] = { seconds, fn } end },
        hooksecurefunc = not config.nohook and function(object, name, fn)
            local original = object[name]
            object[name] = function(self, ...)
                local result = original(self, ...)
                fn(self, ...)
                return result
            end
        end or nil,
        issecurevariable = function(_, name) return config.secure ~= nil and config.secure[name] == true end,
        print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end,
    }
    env.UIParent.center = { 512, 384 }
    env.Minimap.width = 140
    env.Minimap.center = { 100, 100 }
    env.Minimap.GetEffectiveScale = function() return 1 end
    -- the children of the minimap: a button moved to another parent is no longer one
    env.Minimap.GetChildren = function()
        local out = {}
        for _, child in ipairs(config.children or {}) do
            local parent = rawget(child, "parent")
            if parent == nil or parent == env.Minimap then out[#out + 1] = child end
        end
        return (unpack or table.unpack)(out)
    end
    env.BrasswareDB = config.db
    env._G = env

    local ns = {}
    local toc = assert(io.open(addon .. "Brassware.toc", "r"))
    for line in toc:lines() do
        local file = line:match("^([%w_]+%.lua)%s*$")
        if file then
            local chunk = assert(loadfile(addon .. file))
            setfenv(chunk, env)
            chunk("Brassware", ns)
        end
    end
    toc:close()

    local world = { env = env, ns = ns, frames = frames, created = W.created, printed = printed, timers = timers, clock = clock }
    setmetatable(world, { __index = function(_, key) if key == "metadataCalls" then return metadataCalls end end })
    function world.login() frames[1].scripts.OnEvent(frames[1], "PLAYER_LOGIN") end
    function world.named(name)
        for _, frame in ipairs(frames) do if frame.name == name then return frame end end
    end
    function world.cells()
        local out = {}
        for _, frame in ipairs(frames) do
            if type(frame.name) == "string" and frame.name:find("^BrasswareFlyoutButton") then out[#out + 1] = frame end
        end
        return out
    end
    return world
end

return W
