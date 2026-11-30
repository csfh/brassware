-- Section "addons": which addons are installed and loaded, with versions, so an agent knows what the player's UI can
-- already do.

local _, Almanac = ...
local call = Almanac.call

Almanac.RegisterSection("addons", function()
    local count = call("C_AddOns.GetNumAddOns")
    if not count then return nil end
    local list = {}
    for index = 1, count do
        local name, title, _, loadable = call("C_AddOns.GetAddOnInfo", index)
        if name then
            list[#list + 1] = {
                name = name, title = title, loaded = call("C_AddOns.IsAddOnLoaded", name) or false,
                enabled = loadable or nil, version = call("C_AddOns.GetAddOnMetadata", name, "Version"),
            }
        end
    end
    return { count = #list, list = list }
end)
