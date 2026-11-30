-- The stub game the Tally tests share: every method is recorded; a few keep state the way the game's widgets do.
--   local W = dofile(here .. "/world.lua")
--   W.newObject, W.last(object, method), W.count(object, method), W.boot(config) -> a world with the addon loaded

local W = {}

local CHILDREN = { Text = true, Slider = true, Low = true, High = true } -- widgets a template brings its own children

function W.newObject(kind, parent)
    local o = { kind = kind, parent = parent, calls = {}, shown = true, scripts = {}, level = 0, width = 0 }
    return setmetatable(o, { __index = function(t, name)
        if CHILDREN[name] then
            local child = W.newObject("child", t)
            rawset(t, name, child)
            return child
        end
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
            elseif name == "HookScript" then
                local hooks = rawget(t, "hooks") or {}
                rawset(t, "hooks", hooks)
                hooks[a] = b
            elseif name == "SetText" then t.text = a
            elseif name == "GetText" then return t.text
            elseif name == "SetValue" then t.value = a
            elseif name == "SetChecked" then t.checked = a and true or false
            elseif name == "GetChecked" then return t.checked
            elseif name == "SetEnabled" then t.enabled = a and true or false
            elseif name == "SetFrameLevel" then t.level = a
            elseif name == "GetFrameLevel" then return t.level
            elseif name == "GetWidth" then return t.width
            elseif name == "GetStatusBarTexture" then
                local edge = rawget(t, "edge") or W.newObject("texture")
                rawset(t, "edge", edge)
                return edge
            elseif name == "CreateTexture" or name == "CreateFontString" or name == "CreateMaskTexture" then
                return W.newObject(name == "CreateFontString" and "fontstring" or "texture", t)
            end
        end
    end })
end

function W.last(object, name) local list = object.calls[name]; return list and list[#list] end
function W.count(object, name) return object.calls[name] and #object.calls[name] or 0 end

W.PATHS = {
    ["statusbar/Swatch Satin"] = "SATIN", ["background/Swatch Inset"] = "INSET", ["border/Swatch Bevel"] = "BEVEL",
    ["swatchsheen/Swatch Sheen"] = "SHEEN", ["swatchglint/Swatch Glint"] = "GLINT", ["font/Fira Sans Bold"] = "FIRA",
}

-- config: what the game says (see `game` below). Returns the world: fire(event, ...), boot(), click(button), and the
-- stub's pieces (env, game, container, registered, frames, events, tally).
function W.boot(config, addon)
    config = config or {}
    local newObject = W.newObject
    local game = {
        time = 1000, money = 500000, level = 12, maxLevel = 70, xp = 1200, xpMax = 5000, rested = 800,
        xpDisabled = false, faction = nil, honor = nil, honorLevel = nil, shift = false,
        secret = -987654.321, -- a secret number still says it is a number: only the glue's filter stops it
    }
    for k, v in pairs(config) do game[k] = v end

    local frames = {}
    local container = newObject("container")
    container.width = game.containerWidth or 571
    container.level = 3
    local opened, printed = {}, {}
    local env = {
        type = type, pairs = pairs, ipairs = ipairs, pcall = pcall, tostring = tostring, tonumber = tonumber,
        string = string, math = math, table = table, select = select, setmetatable = setmetatable, rawget = rawget,
        UIParent = newObject("uiparent"), STANDARD_TEXT_FONT = "STANDARD",
        CreateFrame = function(kind, name, parent)
            local frame = newObject(kind, parent)
            frame.name = name
            frames[#frames + 1] = frame
            return frame
        end,
        GetTime = function() return game.time end,
        GetMoney = function() return game.money end,
        UnitLevel = function() return game.level end,
        GetMaxPlayerLevel = function() return game.maxLevel end,
        UnitXP = function() return game.xp end,
        UnitXPMax = function() return game.xpMax end,
        GetXPExhaustion = function() return game.rested end,
        IsXPUserDisabled = function() return game.xpDisabled end,
        UnitHonor = function() return game.honor end,
        UnitHonorMax = function() return game.honor and 1000 end,
        UnitHonorLevel = function() return game.honorLevel end,
        C_Reputation = { GetWatchedFactionData = function() return game.faction end },
        FACTION_BAR_COLORS = { [4] = { r = 0.1, g = 0.7, b = 0.2 } },
        FACTION_STANDING_LABEL4 = "Friendly",
        IsShiftKeyDown = function() return game.shift end,
        GameTooltip = newObject("tooltip"),
        issecretvalue = function(value) return value == game.secret end,
        MainStatusTrackingBarContainer = (not game.noContainer) and container or nil,
        STATUS_BAR_CONTAINER_WIDTH = 571, STATUS_BAR_CONTAINER_HEIGHT = 17,
        -- the settings panel, the minimap and the slash commands
        Settings = {
            RegisterCanvasLayoutCategory = function(panel, name)
                return { panel = panel, name = name, GetID = function() return 42 end }
            end,
            RegisterAddOnCategory = function(category) game.category = category end,
            OpenToCategory = function(id) opened[#opened + 1] = id end,
        },
        Minimap = newObject("minimap"),
        GetCursorPosition = function() return 0, 0 end,
        SlashCmdList = {},
        print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end,
        StaticPopupDialogs = {}, StaticPopup_Show = function() end, CANCEL = "Cancel",
    }
    env.Minimap.width = 140
    env.Minimap.GetCenter = function() return 100, 100 end
    env.Minimap.GetEffectiveScale = function() return 1 end
    if game.noSettings then env.Settings = nil end
    env.Atelier = game.atelier -- an Atelier api (or a fake one), or none
    if game.mixin then env.MinimalSliderWithSteppersMixin = game.mixin end
    env._G = env
    local registered = {}
    env.EventRegistry = { RegisterCallback = function(_, event, fn) registered[event] = fn end }
    if not game.noMedia then
        env.LibStub = function()
            return { Fetch = function(_, kind, name) return W.PATHS[kind .. "/" .. name] end }
        end
    end

    -- the addon's files, in the order its toc lists them
    local toc = assert(io.open(addon .. "Tally.toc", "r"))
    local tally = {}
    for line in toc:lines() do
        local file = line:match("^([%w_]+%.lua)%s*$")
        if file then
            local chunk = assert(loadfile(addon .. file))
            setfenv(chunk, env)
            chunk("Tally", tally)
        end
    end
    toc:close()

    local events = frames[1]
    local world = { game = game, env = env, tally = tally, container = container, registered = registered,
        frames = frames, events = events, opened = opened, printed = printed }
    function world.fire(event, ...) events.scripts.OnEvent(events, event, ...) end
    function world.boot()
        world.fire("ADDON_LOADED", "Tally")
        world.fire("PLAYER_LOGIN")
        world.fire("PLAYER_ENTERING_WORLD")
    end
    function world.click(button) world.tally.bar.frame.scripts.OnClick(world.tally.bar.frame, button) end
    return world
end

return W
