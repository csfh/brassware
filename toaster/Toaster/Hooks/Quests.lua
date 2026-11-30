-- Toaster hook "quests": quest accepted (level, objectives), objective progress (with a bar and the quest it is for),
-- ready to turn in, turned in (rewards), areas discovered.

local _, ns = ...
local toast = _G.ToastMix

local ICONS = ns.Style.ICONS

local Q = C_QuestLog or {}

local function questTitle(questID)
    return Q.GetTitleForQuestID and questID and Q.GetTitleForQuestID(questID) or nil
end

local function questInfo(questID)
    local index = Q.GetLogIndexForQuestID and Q.GetLogIndexForQuestID(questID)
    return index and Q.GetInfo and Q.GetInfo(index) or nil
end

-- How many quests are in the log, and the most it holds.
local function logCount()
    if not Q.GetNumQuestLogEntries then return nil end
    local _, quests = Q.GetNumQuestLogEntries()
    local maximum = Q.GetMaxNumQuestsCanAccept and Q.GetMaxNumQuestsCanAccept() or MAX_QUESTLOG_QUESTS
    return quests, maximum
end

-- The quest an objective line ("Boar slain: 3/8", or "Boar slain" alone) belongs to: its title, or nil.
local function questForObjective(objective)
    if not (Q.GetNumQuestLogEntries and Q.GetInfo and Q.GetQuestObjectives) then return nil end
    local entries = Q.GetNumQuestLogEntries()
    for i = 1, entries or 0 do
        local info = Q.GetInfo(i)
        if info and not info.isHeader and info.questID then
            for _, o in ipairs(Q.GetQuestObjectives(info.questID) or {}) do
                if type(o.text) == "string" and o.text:sub(1, #objective) == objective then return info.title end
            end
        end
    end
end

local function showAccepted(questID, title, level, objectives, group, count, maximum)
    local lines = {}
    for _, o in ipairs(objectives or {}) do
        if type(o.text) == "string" and o.text ~= "" then lines[#lines + 1] = "- " .. o.text end
    end
    toast.info(title or ns.title("quest accepted"), {
        id = "quest:" .. tostring(questID), duration = 7, icon = ICONS.questAccepted, badge = level,
        description = table.concat({
            ns.line(ns.hint("Quest accepted"), ns.field("Level", level), ns.field("Group", (group or 0) > 1 and group or nil),
                ns.field("In Log", count and maximum and (count .. "/" .. maximum) or nil)),
            #lines > 0 and table.concat(lines, "\n") or nil,
        }, "\n"),
    })
end

local function showObjective(objective, current, required, quest)
    local finished = current and required and current >= required
    toast.toast(objective, {
        id = "objective:" .. objective, duration = 4, type = finished and "success" or "info",
        icon = finished and ICONS.questDone or ICONS.objective, badge = current and required and (current .. "/" .. required),
        progress = current and required and required > 0 and current / required or nil,
        description = ns.line(ns.field("Progress", current and required and (finished and "complete" or ((required - current) .. " to go"))
            or "objective complete"), ns.field("Quest", quest)),
    })
end

local function showReady(title)
    toast.success(ns.title("ready to turn in"), {
        id = "ready:" .. title, duration = 8, icon = ICONS.questReady,
        description = ns.line(ns.field("Quest", title), ns.hint("Return to the quest giver")),
    })
end

local function showTurnedIn(questID, title, xp, money, count, maximum)
    toast.success(title or ns.title("quest complete"), {
        id = "turnin:" .. tostring(questID), duration = 6, icon = ICONS.questDone,
        description = ns.line(title and ns.hint("Quest complete") or nil,
            ns.field("XP", (tonumber(xp) or 0) > 0 and ("+" .. ns.commas(xp)) or nil),
            ns.field("Money", (tonumber(money) or 0) > 0 and ns.coins(money) or nil),
            ns.field("In Log", count and maximum and (count .. "/" .. maximum) or nil)),
    })
end

local function showDiscovered(area, xp)
    toast.info(area, {
        id = "area:" .. area, duration = 6, icon = ICONS.discovered,
        description = ns.line(ns.hint("Discovered"), ns.field("XP", xp and ("+" .. ns.commas(xp)) or nil),
            ns.field("Zone", GetZoneText and GetZoneText() ~= area and GetZoneText() or nil)),
    })
end

ToastMix.RegisterHook("quests", function()
    -- "Boar slain: 3/8", "Linen Cloth: 2/5", ...: one pattern per format the game uses
    -- (the game's own strings; the English text only if this client lacks the name)
    local progress = {}
    -- In a fixed order, the generic "%s: %d/%d" first: it also matches the others, and gives the whole line as the
    -- name ("Wolf slain"), the same every time.
    for _, entry in ipairs({
        { "ERR_QUEST_ADD_ITEM_SII", "%s: %d/%d" }, { "ERR_QUEST_ADD_KILL_SII", "%s slain: %d/%d" },
        { "ERR_QUEST_ADD_FOUND_SII", "%s found: %d/%d" }, { "ERR_QUEST_ADD_PLAYERKILL_SII", "Players slain: %s: %d/%d" },
    }) do
        local pattern = ns.pattern(_G[entry[1]] or entry[2])
        if pattern then progress[#progress + 1] = pattern end
    end
    local objectiveDone = ns.pattern(_G.ERR_QUEST_OBJECTIVE_COMPLETE_S or "%s (Complete)")
    local questDone = ns.pattern(_G.ERR_QUEST_COMPLETE_S or "%s completed.")
    local discoveredXP = ns.pattern(_G.ERR_ZONE_EXPLORED_XP or "Discovered %s: %d experience gained")
    local discovered = ns.pattern(_G.ERR_ZONE_EXPLORED or "Discovered %s")

    ns.listen({
        QUEST_ACCEPTED = function(questID) -- this client sends only the quest ID
            local info = questInfo(questID)
            local count, maximum = logCount()
            showAccepted(questID, questTitle(questID), info and info.level, Q.GetQuestObjectives and Q.GetQuestObjectives(questID),
                info and info.suggestedGroup, count, maximum)
        end,
        UI_INFO_MESSAGE = function(_, message)
            for _, pattern in ipairs(progress) do
                local objective, current, required = ns.match(message, pattern)
                if objective then
                    showObjective(objective, tonumber(current), tonumber(required), questForObjective(objective))
                    return
                end
            end
            local done = ns.match(message, objectiveDone)
            if done then return showObjective(done, nil, nil, questForObjective(done)) end
            local ready = ns.match(message, questDone)
            if ready then return showReady(ready) end
            local area, xp = ns.match(message, discoveredXP)
            if not area then area = ns.match(message, discovered) end
            if area then showDiscovered(area, xp) end
        end,
        QUEST_TURNED_IN = function(questID, xp, money)
            local title = questTitle(questID)
            -- the log still holds the quest at this moment
            local count, maximum = logCount()
            showTurnedIn(questID, title, xp, money, count and math.max(count - 1, 0), maximum)
        end,
    })
end, {
    label = "Quests",
    description = "Quests accepted, objective progress, ready to turn in, turned in, and areas discovered.",
    preview = function()
        showObjective("Boars Slain: 3/8", 3, 8, "A Boar Problem")
        showTurnedIn("preview", "A Boar Problem", 450, 1200, 11, 25)
    end,
})
