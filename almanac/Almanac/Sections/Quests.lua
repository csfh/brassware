-- Section "quests": the whole quest log with objectives, the quests ever completed, and what is tracked.
--
-- Zones whose header is collapsed hide their quests from the API. When the game offers a way to expand headers we
-- expand them for the moment of reading and collapse them again afterwards; when it does not, `hiddenByCollapse` says
-- how many quests could not be read.

local _, Almanac = ...
local call = Almanac.call

local function headerFunctions()
    local expand = Almanac.api("C_QuestLog.ExpandQuestHeader") or Almanac.api("ExpandQuestHeader")
    local collapse = Almanac.api("C_QuestLog.CollapseQuestHeader") or Almanac.api("CollapseQuestHeader")
    return expand, collapse
end

local function entries()
    local count = call("C_QuestLog.GetNumQuestLogEntries") or 0
    local list = {}
    for index = 1, count do
        local info = call("C_QuestLog.GetInfo", index)
        if type(info) == "table" then list[#list + 1] = info end
    end
    return list, count
end

Almanac.RegisterSection("quests", function()
    if not Almanac.api("C_QuestLog.GetInfo") then return nil end

    -- expand collapsed zone headers (bottom up, so the indexes above stay put), remembering which they were
    local expand, collapse = headerFunctions()
    local collapsed = {}
    if expand and collapse then
        local _, count = entries()
        for index = count, 1, -1 do
            local info = call("C_QuestLog.GetInfo", index)
            if type(info) == "table" and info.isHeader and info.isCollapsed then
                collapsed[info.title or ("#" .. index)] = true
                pcall(expand, index)
            end
        end
    end

    local ok, result = pcall(function()
        local log, header = {}, nil
        local list = entries()
        local total = select(2, call("C_QuestLog.GetNumQuestLogEntries"))
        for _, info in ipairs(list) do
            if info.isHeader then
                header = info.title
            else
                local id = info.questID
                local entry = {
                    questID = id, title = info.title, header = header, level = info.level, difficultyLevel = info.difficultyLevel,
                    suggestedGroup = info.suggestedGroup, frequency = info.frequency, campaignID = info.campaignID,
                    isTask = info.isTask or nil, isBounty = info.isBounty or nil, isStory = info.isStory or nil,
                    isScaling = info.isScaling or nil, isHidden = info.isHidden or nil, isAutoComplete = info.isAutoComplete or nil,
                    isOnMap = info.isOnMap or nil, questClassification = info.questClassification,
                }
                if id then
                    entry.complete = call("C_QuestLog.IsComplete", id)
                    entry.readyForTurnIn = call("C_QuestLog.ReadyForTurnIn", id)
                    entry.failed = call("C_QuestLog.IsFailed", id) or nil
                    entry.repeatable = call("C_QuestLog.IsRepeatableQuest", id) or nil
                    entry.watchType = call("C_QuestLog.GetQuestWatchType", id)
                    local tag = call("C_QuestLog.GetQuestTagInfo", id)
                    if type(tag) == "table" then entry.tag = { name = tag.tagName, id = tag.tagID, elite = tag.isElite or nil } end
                    local objectives = call("C_QuestLog.GetQuestObjectives", id)
                    if type(objectives) == "table" then
                        entry.objectives = {}
                        for i, objective in ipairs(objectives) do
                            entry.objectives[i] = {
                                text = objective.text, type = objective.type, done = objective.finished,
                                have = objective.numFulfilled, need = objective.numRequired,
                            }
                        end
                    end
                    local mapID, x, y = call("C_QuestLog.GetNextWaypoint", id)
                    if mapID then entry.waypoint = { mapID = mapID, x = x, y = y } end
                    local allowed, elapsed = call("C_QuestLog.GetTimeAllowed", id)
                    if allowed then entry.timer = { allowed = allowed, elapsed = elapsed } end
                end
                log[#log + 1] = entry
            end
        end

        local watched = {}
        for i = 1, (call("C_QuestLog.GetNumQuestWatches") or 0) do
            local id = call("C_QuestLog.GetQuestIDForQuestWatchIndex", i)
            if id then watched[#watched + 1] = id end
        end
        local completed = call("C_QuestLog.GetAllCompletedQuestIDs")
        if type(completed) == "table" then table.sort(completed) end

        local numQuests = total
        local data = {
            log = log, count = #log, max = call("C_QuestLog.GetMaxNumQuestsCanAccept"), watched = watched,
            superTracked = call("C_SuperTrack.GetSuperTrackedQuestID"),
            completedCount = completed and #completed or nil, completed = completed,
        }
        if numQuests and numQuests > #log then data.hiddenByCollapse = numQuests - #log end
        return data
    end)

    -- put the headers back the way they were
    if next(collapsed) then
        local _, count = entries()
        for index = count, 1, -1 do
            local info = call("C_QuestLog.GetInfo", index)
            if type(info) == "table" and info.isHeader and collapsed[info.title or ("#" .. index)] then pcall(collapse, index) end
        end
    end

    if not ok then error(result, 0) end
    return result
end)
