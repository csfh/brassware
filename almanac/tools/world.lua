-- The stub game Almanac's viewer and minimap tests share: every method is recorded; a few keep state the way the game's
-- widgets do. A copy of the idea in swatch/tools/world.lua (no addon's tools load another's), with a stand-in for the
-- part of Almanac's own API the viewer reads, so Core.lua and the sections need not run.
--   local W = dofile(here .. "/world.lua")
--   W.last(object, method), W.count(object, method), W.boot(config, addonDir) -> a world with Viewer and Minimap loaded

local W = {}

-- Every object made since the last boot, in order: the test counts what the viewer drew by looking through it.
W.created = {}

function W.newObject(kind, parent)
    local o = { kind = kind, parent = parent, calls = {}, shown = true, scripts = {}, width = 0, range = 0, scroll = 0 }
    W.created[#W.created + 1] = o
    return setmetatable(o, { __index = function(t, name)
        if name:find("^%l") then return nil end -- a field nobody set is nil, as on a real widget (only methods are capitalised)
        return function(_, ...)
            local list = rawget(t, "calls")
            list[name] = list[name] or {}
            list[name][#list[name] + 1] = { ... }
            local a, b = ...
            if name == "Show" then t.shown = true
            elseif name == "Hide" then t.shown = false
            elseif name == "IsShown" then return t.shown
            elseif name == "SetShown" then t.shown = a and true or false
            elseif name == "SetScript" then t.scripts[a] = b
            elseif name == "GetScript" then return t.scripts[a]
            elseif name == "SetText" then t.text = a
            elseif name == "GetText" then return t.text
            elseif name == "SetTextColor" then t.color = { a, b, (select(3, ...)) }
            elseif name == "GetWidth" then return t.width
            elseif name == "SetHeight" then t.height = a
            elseif name == "SetVerticalScroll" then t.scroll = a
            elseif name == "GetVerticalScroll" then return t.scroll
            elseif name == "GetVerticalScrollRange" then return t.range
            elseif name == "CreateTexture" or name == "CreateFontString" or name == "CreateMaskTexture" then
                return W.newObject(name == "CreateFontString" and "fontstring" or "texture", t)
            end
        end
    end })
end

function W.last(object, name) local list = object.calls[name]; return list and list[#list] end
function W.count(object, name) return object.calls[name] and #object.calls[name] or 0 end

-- config: what the game says. Returns the world: fire(event, ...), boot(), snapshot(), and the stub's pieces.
--   config.snapshot    the newest snapshot (nil = none yet)
--   config.now         the game's clock, epoch seconds (default 2000)
--   config.db          the saved variable AlmanacDB as the game loads it (nil = a first run)
--   config.characters  the character keys Almanac.Characters() answers (default one)
--   config.cursor      { x, y } for GetCursorPosition
function W.boot(config, addon)
    config = config or {}
    W.created = {}
    local newObject = W.newObject
    local frames, printed, callbacks = {}, {}, {}
    local cursor = config.cursor or { 0, 0 }
    local env = {
        type = type, pairs = pairs, ipairs = ipairs, pcall = pcall, tostring = tostring, tonumber = tonumber,
        string = string, math = math, table = table, select = select, setmetatable = setmetatable, rawget = rawget,
        UIParent = newObject("uiparent"), UISpecialFrames = {},
        CreateFrame = function(kind, name, parent, template)
            local frame = newObject(kind, parent)
            frame.name, frame.template = name, template
            frames[#frames + 1] = frame
            return frame
        end,
        time = function() return config.now or 2000 end,
        Minimap = newObject("minimap"),
        GetCursorPosition = function() return cursor[1], cursor[2] end,
        GameTooltip = newObject("tooltip"),
        SlashCmdList = {},
        print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end,
    }
    env.Minimap.width = 140
    env.Minimap.GetCenter = function() return 100, 100 end
    env.Minimap.GetEffectiveScale = function() return 1 end
    env.AlmanacDB = config.db
    env._G = env

    -- The part of Core.lua's API the viewer and the button read.
    local ns = {
        GetLatest = function() return config.snapshot end,
        characterKey = function() return "Tester-Realm" end,
        Characters = function() return config.characters or { "Tester-Realm" } end,
        OnSnapshot = function(fn) callbacks[#callbacks + 1] = fn end,
    }

    -- Viewer.lua and Minimap.lua, in the order the toc lists them.
    local loaded = {}
    local toc = assert(io.open(addon .. "Almanac.toc", "r"))
    for line in toc:lines() do
        local file = line:match("^([%w_]+%.lua)%s*$")
        if file then loaded[#loaded + 1] = file end
    end
    toc:close()
    for _, file in ipairs({ "Viewer.lua", "Minimap.lua" }) do
        local chunk = assert(loadfile(addon .. file))
        setfenv(chunk, env)
        chunk("Almanac", ns)
    end

    local world = { env = env, ns = ns, frames = frames, created = W.created, printed = printed, toc = loaded }
    function world.fire(event, ...) frames[1].scripts.OnEvent(frames[1], event, ...) end
    function world.boot() world.fire("PLAYER_LOGIN") end
    function world.snapshotTaken() for _, fn in ipairs(callbacks) do fn({}, "Tester-Realm") end end
    function world.named(name)
        for _, frame in ipairs(frames) do if frame.name == name then return frame end end
    end
    function world.all(kind, predicate)
        local out = {}
        for _, o in ipairs(world.created) do
            if o.kind == kind and (not predicate or predicate(o)) then out[#out + 1] = o end
        end
        return out
    end
    return world
end

return W
