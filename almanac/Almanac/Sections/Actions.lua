-- Sections "actionbars" (what is on every slot), "macros" (their names and text) and "bindings" (every key bound).

local _, Almanac = ...
local call = Almanac.call

Almanac.RegisterSection("actionbars", function()
    if not Almanac.api("GetActionInfo") then return nil end
    local slots = {}
    for slot = 1, 180 do
        local kind, id, subType = call("GetActionInfo", slot)
        if kind then
            local entry = { slot = slot, type = kind, id = id, subType = subType }
            if kind == "macro" then entry.text = call("GetActionText", slot) end
            if kind == "spell" then
                local info = call("C_Spell.GetSpellInfo", id)
                if type(info) == "table" then entry.name = info.name end
            end
            slots[#slots + 1] = entry
        end
    end
    return { slots = slots }
end)

Almanac.RegisterSection("macros", function()
    local account, perCharacter = call("GetNumMacros")
    if not account then return nil end
    local macros = {}
    local function read(index, scope)
        local name, icon, body = call("GetMacroInfo", index)
        if name then macros[#macros + 1] = { index = index, scope = scope, name = name, icon = icon, body = body } end
    end
    for index = 1, account do read(index, "account") end
    for index = 121, 120 + (perCharacter or 0) do read(index, "character") end
    return { account = account, character = perCharacter, macros = macros }
end)

Almanac.RegisterSection("bindings", function()
    local count = call("GetNumBindings")
    if not count then return nil end
    local bound = {}
    for index = 1, count do
        local command, category, key1, key2 = call("GetBinding", index)
        if command and (key1 or key2) then bound[#bound + 1] = { command = command, category = category, keys = { key1, key2 } } end
    end
    return { bound = bound }
end)
