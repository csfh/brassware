-- Sections "achievements" and "titles". Achievement functions are old-style globals; each is probed before use, and
-- the section is simply left out on a client without them.

local _, Almanac = ...
local call = Almanac.call

Almanac.RegisterSection("achievements", function()
    if not (Almanac.api("GetCategoryList") and Almanac.api("GetCategoryNumAchievements") and Almanac.api("GetAchievementInfo")) then return nil end
    local categories = call("GetCategoryList")
    if type(categories) ~= "table" then return nil end
    local done, seen = {}, {}
    for _, category in ipairs(categories) do
        for i = 1, (call("GetCategoryNumAchievements", category, true) or 0) do
            local id, name, points, completed, month, day, year = call("GetAchievementInfo", category, i)
            if id and completed and not seen[id] then
                seen[id] = true
                done[#done + 1] = { id = id, name = name, points = points, month = month, day = day, year = year and (year < 100 and year + 2000 or year) or nil }
            end
        end
    end
    return { points = call("GetTotalAchievementPoints"), completedCount = #done, completed = done }
end)

Almanac.RegisterSection("titles", function()
    local count = call("GetNumTitles")
    if not count then return nil end
    local known = {}
    for id = 1, count do
        if call("IsTitleKnown", id) then known[#known + 1] = { id = id, name = call("GetTitleName", id) } end
    end
    return { known = known, current = call("GetCurrentTitle") }
end)
