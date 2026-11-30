-- Sections "world" (where the character is, instance state and saved instances) and "group" (who is in the party
-- or raid, and how many friends there are). Friends are a count, not a list: that roster is other people's data.

local _, Almanac = ...
local call = Almanac.call

Almanac.RegisterSection("world", function()
    local w = {
        zone = call("GetRealZoneText"), displayZone = call("GetZoneText"), subZone = call("GetSubZoneText"),
        resting = call("IsResting"),
    }
    local mapID = call("C_Map.GetBestMapForUnit", "player")
    if mapID then
        local info = call("C_Map.GetMapInfo", mapID)
        w.map = { id = mapID, name = type(info) == "table" and info.name or nil, parentMapID = type(info) == "table" and info.parentMapID or nil }
        local position = call("C_Map.GetPlayerMapPosition", mapID, "player")
        if type(position) == "table" and position.GetXY then
            local x, y = position:GetXY()
            if x and not Almanac.isSecret(x) then w.map.x, w.map.y = x, y end
        end
    end

    local name, instanceType, difficultyID, difficultyName, maxPlayers, _, _, instanceID = call("GetInstanceInfo")
    if name then
        w.instance = { name = name, type = instanceType, difficultyID = difficultyID, difficultyName = difficultyName, maxPlayers = maxPlayers, id = instanceID }
    end

    local saved = {}
    for index = 1, (call("GetNumSavedInstances") or 0) do
        local savedName, id, reset, difficulty, locked, extended, _, isRaid, size, difficultyLabel, numEncounters, progress = call("GetSavedInstanceInfo", index)
        if savedName then
            saved[#saved + 1] = {
                name = savedName, id = id, resetsIn = reset, difficulty = difficulty, difficultyName = difficultyLabel, locked = locked,
                extended = extended or nil, isRaid = isRaid, size = size, encounters = numEncounters, progress = progress,
            }
        end
    end
    if #saved > 0 then w.savedInstances = saved end
    return w
end)

local function member(unit)
    if not call("UnitExists", unit) then return nil end
    local className, classToken = call("UnitClass", unit)
    return {
        name = call("UnitName", unit), class = classToken or className, level = call("UnitLevel", unit),
        role = call("UnitGroupRolesAssigned", unit), leader = call("UnitIsGroupLeader", unit) or nil,
    }
end

Almanac.RegisterSection("group", function()
    local g = {
        inGroup = call("IsInGroup"), inRaid = call("IsInRaid"), size = call("GetNumGroupMembers"),
        friends = call("C_FriendList.GetNumFriends"), friendsOnline = call("C_FriendList.GetNumOnlineFriends"),
    }
    if g.inGroup then
        local members = {}
        local raid = g.inRaid
        -- party1-4 are everyone but you; raid1-40 already include you
        if not raid then
            local you = member("player")
            if you then members[#members + 1] = you end
        end
        for i = 1, raid and 40 or 4 do
            local m = member((raid and "raid" or "party") .. i)
            if m then members[#members + 1] = m end
        end
        g.members = members
    end
    return g
end)
