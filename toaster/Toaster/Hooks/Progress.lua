-- Toaster hook "progress": level up, reputation (gains, with progress to the next standing, and standing changes),
-- skill ranks (with the cap), achievements, and talent points to spend (whenever the game's count of unspent points
-- goes up, and once at login if any are waiting), with a Talents button.

local _, ns = ...
local toast = _G.ToastMix

local ICONS = ns.Style.ICONS

local function standingLabel(id)
    return _G["FACTION_STANDING_LABEL" .. tostring(id)] or tostring(id)
end

local function standingColor(id)
    local c = FACTION_BAR_COLORS and FACTION_BAR_COLORS[id]
    return c and { c.r, c.g, c.b } or nil
end

-- Every faction the client lists: name -> data { reaction, into, span }.
local function factions()
    local result = {}
    if C_Reputation and C_Reputation.GetNumFactions and C_Reputation.GetFactionDataByIndex then
        for i = 1, C_Reputation.GetNumFactions() do
            local data = C_Reputation.GetFactionDataByIndex(i)
            if data and data.name and data.reaction and not (data.isHeader and not data.isHeaderWithRep) then
                local floor, ceiling = data.currentReactionThreshold or 0, data.nextReactionThreshold or 0
                result[data.name] = { reaction = data.reaction, into = (data.currentStanding or 0) - floor, span = ceiling - floor }
            end
        end
    elseif GetNumFactions and GetFactionInfo then
        for i = 1, GetNumFactions() do
            local name, _, standingID, floor, ceiling, value = GetFactionInfo(i)
            if name and standingID then
                result[name] = { reaction = standingID, into = (value or 0) - (floor or 0), span = (ceiling or 0) - (floor or 0) }
            end
        end
    end
    return result
end

-- A skill's rank and cap by name ("Mining" -> 120, 150), from the skill list.
local function skillCap(name)
    if not (GetNumSkillLines and GetSkillLineInfo) then return nil end
    for i = 1, GetNumSkillLines() do
        local skillName, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(i)
        if skillName == name and not isHeader then return rank, maxRank end
    end
end

local function skillIcon(name)
    local texture = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(name)
    if not texture and GetSpellTexture then texture = GetSpellTexture(name) end
    return texture or ICONS.skill
end

-- Unspent talent points, from whichever call this client has; nil if neither.
local function unspentTalents()
    local n
    if GetUnspentTalentPoints then n = GetUnspentTalentPoints()
    elseif UnitCharacterPoints then n = UnitCharacterPoints("player") end
    return tonumber(ns.readable(n))
end

-- `talents`: the points this level brought (the event says). Said here only when the client cannot count unspent
-- points: otherwise the talent toast says it, with the total waiting and a button.
local function showLevelUp(level, health, power, powerName, talents)
    talents = unspentTalents() == nil and tonumber(talents) or nil
    toast.success(ns.title("reached level") .. " " .. tostring(level), {
        id = "levelup", duration = 10, icon = ICONS.levelUp, badge = level,
        description = ns.line(
            ns.field("Health", (tonumber(health) or 0) > 0 and ("+" .. health) or nil),
            ns.field("Power", (tonumber(power) or 0) > 0 and ("+" .. power .. " " .. (powerName or "")) or nil),
            ns.field("Talents", (talents or 0) > 0 and (talents .. " new point" .. (talents > 1 and "s" or "") .. " to spend") or nil)),
    })
end

local function showTalents(n)
    local canOpen = ToggleTalentFrame and not (InCombatLockdown and InCombatLockdown())
    toast.info(n .. " " .. ns.title("talent point" .. (n > 1 and "s" or "") .. " to spend"), {
        id = "talents", duration = 8, icon = ICONS.talents,
        badge = tostring(n),
        action = canOpen and { label = TALENTS or "Talents", onClick = function()
            if not (InCombatLockdown and InCombatLockdown()) then ToggleTalentFrame() end
        end } or nil,
    })
end

local function showReputation(faction, total, info, onGone)
    local nextLabel = info and _G["FACTION_STANDING_LABEL" .. (info.reaction + 1)]
    local progress = info and info.span > 0 and info.into / info.span or nil
    local show = total >= 0 and toast.info or toast.warning
    show(faction, {
        id = "rep:" .. faction, duration = 5, icon = ICONS.reputation, progress = progress,
        progressColor = info and standingColor(info.reaction), onDismiss = onGone, onAutoClose = onGone,
        description = ns.line(ns.field("Reputation", (total >= 0 and "+" or "") .. ns.commas(total)),
            ns.field("Standing", info and (standingLabel(info.reaction) .. (info.span > 0 and (" " .. ns.commas(info.into) .. " / " .. ns.commas(info.span)) or "")) or nil),
            ns.field("To " .. (nextLabel or "next"), info and info.span > 0 and nextLabel and ns.commas(info.span - info.into) or nil)),
    })
end

local function showStanding(faction, before, after)
    local up = after > before
    local color = standingColor(after)
    local show = up and toast.success or (after <= 2 and toast.error or toast.warning) -- (Hated, Hostile)
    show(faction, {
        id = "standing:" .. faction, duration = 8, icon = ICONS.reputation, iconColor = color,
        description = ns.line(ns.field(up and "Now" or "Down To", (color and ns.hex(color) or "") .. standingLabel(after) .. "|r"),
            ns.field("Was", standingLabel(before))),
    })
end

local function showSkill(name, rank)
    local _, cap = skillCap(name)
    rank = tonumber(rank) or 0
    toast.success(name, {
        id = "skill:" .. name, duration = 4, icon = skillIcon(name), badge = rank,
        progress = cap and cap > 0 and rank / cap or nil,
        description = ns.line(ns.field("Skill", rank .. (cap and (" / " .. cap) or "")),
            cap and rank >= cap and ns.hint("At the cap: train the next rank") or ns.field("To Cap", cap and (cap - rank) or nil)),
    })
end

local function showAchievement(achievementID, name, points, description, icon)
    toast.success(name, {
        id = "achievement:" .. tostring(achievementID), icon = icon, duration = 8,
        badge = (points or 0) > 0 and points or nil,
        description = ns.line(description ~= "" and description or "Achievement earned", ns.field("Points", (points or 0) > 0 and points or nil)),
    })
end

ToastMix.RegisterHook("progress", function()
    -- (the game's own strings; the English text only if this client lacks the name)
    local gain = ns.pattern(_G.FACTION_STANDING_INCREASED or "Reputation with %s increased by %d.")
    local loss = ns.pattern(_G.FACTION_STANDING_DECREASED or "Reputation with %s decreased by %d.")
    local skill = ns.pattern(_G.SKILL_RANK_UP or "Your skill in %s has increased to %d.")
    local totals = {}   -- faction -> reputation gained in the current burst
    local standings     -- faction -> standing last seen; nil until the first look
    local talents = unspentTalents() -- unspent points last seen

    local function forget(faction) return function() totals[faction] = nil end end

    ns.listen({
        PLAYER_LEVEL_UP = function(level, healthDelta, powerDelta, talentDelta)
            local _, powerToken = UnitPowerType("player")
            showLevelUp(level, tonumber(healthDelta), tonumber(powerDelta), _G[powerToken or ""], talentDelta)
        end,
        CHARACTER_POINTS_CHANGED = function()
            local n = unspentTalents()
            if n and talents and n > talents then showTalents(n) end
            talents = n
        end,
        CHAT_MSG_COMBAT_FACTION_CHANGE = function(message)
            local faction, amount = ns.match(message, gain)
            local sign = 1
            if not faction then faction, amount = ns.match(message, loss); sign = -1 end
            if not faction then return end
            totals[faction] = (totals[faction] or 0) + sign * (tonumber(amount) or 0)
            -- the standing data updates a moment after the message
            local total = totals[faction]
            ns.after(0.2, function() showReputation(faction, totals[faction] or total, factions()[faction], forget(faction)) end)
        end,
        UPDATE_FACTION = function()
            local now = factions()
            if standings then
                for faction, info in pairs(now) do
                    local before = standings[faction]
                    if before and before ~= info.reaction then showStanding(faction, before, info.reaction) end
                end
            end
            standings = {}
            for faction, info in pairs(now) do standings[faction] = info.reaction end
        end,
        CHAT_MSG_SKILL = function(message)
            local name, rank = ns.match(message, skill)
            if name then showSkill(name, rank) end
        end,
        ACHIEVEMENT_EARNED = function(achievementID)
            if not GetAchievementInfo then return end
            local _, name, points, _, _, _, _, description, _, icon = GetAchievementInfo(achievementID)
            if name then showAchievement(achievementID, name, points, description or "", icon) end
        end,
    })
    standings = {}
    for faction, info in pairs(factions()) do standings[faction] = info.reaction end
    -- points waiting at login (or reload) are worth a reminder, once, at the first loading screen's end (the talent
    -- data is there by then); not when switched on mid-session: you know then
    if ns.atLogin then
        local reminded = false
        ns.listen({ PLAYER_ENTERING_WORLD = function()
            if reminded then return end
            reminded = true
            local n = unspentTalents()
            talents = n
            if n and n > 0 then showTalents(n) end
        end })
    end
end, {
    label = "Progress",
    description = "Level ups, reputation gains and standings, skill ranks, achievements and talent points to spend.",
    preview = function()
        showLevelUp(12, 85, 40, "Mana")
        showReputation("Stormwind", 250, { reaction = 5, into = 1200, span = 3000 })
    end,
})
