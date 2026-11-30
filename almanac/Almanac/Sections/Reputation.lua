-- Section "reputation": every faction with its standing. Collapsed faction headers hide their children, so they are
-- expanded for the moment of reading and collapsed again afterwards.

local _, Almanac = ...
local call = Almanac.call

local function factionList()
    local list = {}
    for index = 1, (call("C_Reputation.GetNumFactions") or 0) do
        local data = call("C_Reputation.GetFactionDataByIndex", index)
        if type(data) == "table" then list[#list + 1] = { index = index, data = data } end
    end
    return list
end

Almanac.RegisterSection("reputation", function()
    if not Almanac.api("C_Reputation.GetFactionDataByIndex") then return nil end

    local collapsed = {}
    for _, item in ipairs(factionList()) do
        if item.data.isHeader and item.data.isCollapsed then collapsed[item.data.name] = true end
    end
    local expandAll = Almanac.api("C_Reputation.ExpandAllFactionHeaders")
    if next(collapsed) and expandAll then pcall(expandAll) end

    local ok, result = pcall(function()
        local factions, header = {}, nil
        for _, item in ipairs(factionList()) do
            local d = item.data
            if d.isHeader and not d.isHeaderWithRep then
                header = d.name
            else
                if d.isHeader then header = d.name end
                factions[#factions + 1] = {
                    factionID = d.factionID, name = d.name, header = header, standing = d.reaction,
                    standingLabel = _G["FACTION_STANDING_LABEL" .. tostring(d.reaction)],
                    value = d.currentStanding, floor = d.currentReactionThreshold, ceiling = d.nextReactionThreshold,
                    atWar = d.atWarWith or nil, watched = d.isWatched or nil, accountWide = d.isAccountWide or nil,
                }
            end
        end
        local watched = call("C_Reputation.GetWatchedFactionData")
        return { factions = factions, watched = type(watched) == "table" and watched.name or nil }
    end)

    -- collapse back what was collapsed, bottom up so the indexes above stay put
    if next(collapsed) and expandAll then
        local list = factionList()
        for i = #list, 1, -1 do
            if list[i].data.isHeader and collapsed[list[i].data.name] then
                call("C_Reputation.CollapseFactionHeader", list[i].index)
            end
        end
    end
    if not ok then error(result, 0) end
    return result
end)
