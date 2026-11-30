-- Toaster hook "records": personal bests and milestones the game keeps no count of. Saved per character in
-- ToastMixDB.records.
--  * Each level: how long it took in played time, and how that compares ("your fastest since level 15").
--  * Biggest loot: the most money from one loot window, when you beat your best (after 20 loots with money, so a new
--    character's first coins are not each a record).
--  * Longest life: kills without dying, each 100 on the way and a record when you beat your best.
--  * Milestones: the 100th, 250th, 500th... quest completed (the game's own count, each milestone once), and items
--    looted and kills that gave XP, counted since this hook first ran on the character (the toast says since when).
--
-- Played time is counted from this hook's own clock, saved each minute and at logout. A level is timed only if that
-- clock ran through all of it (logged in the whole time, and the hook on): after a gap (first install, a crash, the
-- hook switched off) the level in progress is not timed, rather than timed short.

local _, ns = ...
local toast = _G.ToastMix

local TICK = 60 -- seconds between saves of the clock
local MILESTONES = { 100, 250, 500, 1000, 2500, 5000, 10000 }
local LOOT_WARMUP = 20 -- loots with money before a biggest-loot record is news
local TROPHY, COIN, HEART = ns.Style.ICONS.record, ns.Style.ICONS.gold, ns.Style.ICONS.lifeRecord

local function isMilestone(n)
    for _, m in ipairs(MILESTONES) do if n == m then return true end end
    return n > 10000 and n % 10000 == 0
end

local function ordinal(n)
    local tens, ones = n % 100, n % 10
    local suffix = (tens >= 11 and tens <= 13) and "th" or (ones == 1 and "st" or ones == 2 and "nd" or ones == 3 and "rd" or "th")
    return ns.commas(n) .. suffix
end

local function characterKey()
    local name, realm
    if UnitFullName then name, realm = UnitFullName("player") end
    name = name or UnitName("player") or "?"
    realm = (realm and realm ~= "") and realm or (GetRealmName and GetRealmName()) or "?"
    return realm .. "-" .. name
end

-- The comparison line for a level that took `seconds`: the most recent earlier level that was as fast, or "fastest yet"
-- once there are a few to compare with.
local function compare(times, level, seconds)
    local known = 0
    for l, s in pairs(times) do if l < level then known = known + 1 end end
    for l = level - 1, 1, -1 do
        local s = times[l]
        if s and s <= seconds then
            if l == level - 1 then return nil end -- slower than the last one: nothing to celebrate
            return "your fastest since level " .. l
        end
    end
    return known >= 3 and "your fastest level yet" or nil
end

ToastMix.RegisterHook("records", function()
    ToastMixDB.records = type(ToastMixDB.records) == "table" and ToastMixDB.records or {}
    local key = characterKey()
    local data = ToastMixDB.records[key] or {}
    ToastMixDB.records[key] = data
    data.levelTimes = data.levelTimes or {}
    data.kills, data.items = data.kills or 0, data.items or 0
    data.life, data.bestLife, data.bestLoot = data.life or 0, data.bestLife or 0, data.bestLoot or 0
    data.lootWindows = data.lootWindows or 0
    if not data.quests and C_QuestLog and C_QuestLog.GetAllCompletedQuestIDs then -- the game's count so far
        local ids = C_QuestLog.GetAllCompletedQuestIDs()
        if type(ids) == "table" and #ids > 0 then data.quests = #ids end
    end
    data.since = data.since or (date and date("%d %b %Y")) -- when kills and items started being counted

    -- the level clock: continuous only if it was saved at a logout and we are back at the same level
    local level = UnitLevel("player") or 0
    data.timed = data.loggedOut == true and data.level == level and data.timed == true
    if data.level ~= level then data.levelSeconds = 0 end
    data.level, data.loggedOut = level, false
    data.levelSeconds = data.levelSeconds or 0
    local anchor = GetTime()
    local function save()
        local now = GetTime()
        data.levelSeconds = data.levelSeconds + (now - anchor)
        anchor = now
    end
    local function tick() save(); ns.after(TICK, tick) end
    ns.after(TICK, tick)

    local lootStart -- money when the loot window opened

    local function milestone(count, what, since)
        if isMilestone(count) then
            toast.success(ns.title(ordinal(count) .. " " .. what), { id = "milestone:" .. what, duration = 8, icon = TROPHY,
                description = since and data.since and ns.field("Counted Since", data.since)
                    or ns.hint("A milestone for " .. (UnitName("player") or "you")) })
        end
    end

    ns.listen({
        PLAYER_LEVEL_UP = function(newLevel)
            newLevel = tonumber(newLevel) or ((UnitLevel("player") or 0) + 1)
            save()
            local finished, seconds = newLevel - 1, data.levelSeconds
            if data.timed and seconds > 0 then
                local before = compare(data.levelTimes, finished, seconds)
                data.levelTimes[finished] = math.floor(seconds + 0.5)
                local previous = data.levelTimes[finished - 1]
                toast.success(ns.title("level " .. newLevel .. " in " .. ns.duration(seconds) .. " played"), {
                    id = "record:level", duration = 8, icon = TROPHY,
                    description = ns.line(ns.hint(ns.sentence(before)),
                        ns.field("Previous Level", previous and ns.duration(previous) or nil)),
                })
            end
            data.level, data.levelSeconds, data.timed = newLevel, 0, true -- the new level starts on the clock
        end,
        LOOT_OPENED = function() lootStart = GetMoney() end,
        LOOT_CLOSED = function()
            if not lootStart then return end
            local gained = GetMoney() - lootStart
            lootStart = nil
            if gained <= 0 then return end
            data.lootWindows = data.lootWindows + 1
            if data.lootWindows > LOOT_WARMUP and data.bestLoot > 0 and gained > data.bestLoot then
                toast.success(ns.title("new loot record"), {
                    id = "record:loot", duration = 8, icon = COIN,
                    description = ns.line(ns.field("Money", ns.coins(gained)), ns.field("Previous Best", ns.coins(data.bestLoot))),
                })
            end
            if gained > data.bestLoot then data.bestLoot = gained end
        end,
        CHAT_MSG_COMBAT_XP_GAIN = function(message)
            if not ns.killed(message) then return end
            data.kills = data.kills + 1
            data.life = data.life + 1
            milestone(data.kills, "kill", true)
            -- each 100 on the way, once there is a longest life to measure against (after the first death)
            if data.bestLife > 0 and data.life % 100 == 0 then
                toast.info(ns.commas(data.life) .. " " .. ns.title("kills without dying"), { id = "record:life", duration = 6, icon = HEART,
                    description = data.life > data.bestLife and ns.hint("Your longest life yet")
                        or ns.field("Previous Best", ns.commas(data.bestLife) .. " kills") })
            end
        end,
        PLAYER_DEAD = function()
            if data.bestLife > 0 and data.life > data.bestLife then
                toast.success(ns.commas(data.life) .. " " .. ns.title("kills without dying"), { id = "record:life", duration = 8, icon = HEART,
                    description = ns.line(ns.hint("Your longest life yet"), ns.field("Previous Best", ns.commas(data.bestLife))) })
            end
            if data.life > data.bestLife then data.bestLife = data.life end
            data.life = 0
        end,
        CHAT_MSG_LOOT = function(message)
            local link, _, count, how = ns.ownLoot(message)
            if not link or how ~= "loot" then return end -- looted only: not bought, rewarded or crafted
            local before = data.items
            data.items = data.items + count
            for n = before + 1, data.items do
                if isMilestone(n) then milestone(n, "item looted", true) end
            end
        end,
        QUEST_TURNED_IN = function(questID)
            -- the game's own count of completed quests (the one just turned in may not be in it yet)
            local ids = C_QuestLog and C_QuestLog.GetAllCompletedQuestIDs and C_QuestLog.GetAllCompletedQuestIDs()
            if type(ids) ~= "table" then return end
            local n, listed = #ids, false
            for _, id in ipairs(ids) do if id == questID then listed = true; break end end
            if not listed then n = n + 1 end
            -- each milestone once: only those between the highest count seen and this one (a repeatable quest is not
            -- in the list, so it does not count up; a jump past a milestone still shows it)
            if not data.quests then data.quests = n - 1 end
            for m = data.quests + 1, n do milestone(m, "quest completed") end
            if n > data.quests then data.quests = n end
        end,
        PLAYER_LOGOUT = function()
            save()
            data.loggedOut = true
        end,
    })
end, {
    label = "Records and milestones",
    description = "How long each level took and your fastest, your biggest loot, kills without dying, and the 100th, 500th, 1,000th quest, item and kill.",
    preview = function()
        toast.success(ns.title("level 12 in " .. ns.duration(5400) .. " played"), {
            id = "preview:record", duration = 8, icon = TROPHY,
            description = ns.line(ns.hint("Your fastest level yet"), ns.field("Previous Level", ns.duration(6100))),
        })
        toast.success(ns.title(ordinal(100) .. " quest completed"), {
            id = "preview:milestone", duration = 8, icon = TROPHY,
            description = ns.hint("A milestone for " .. (UnitName("player") or "you")),
        })
    end,
})
