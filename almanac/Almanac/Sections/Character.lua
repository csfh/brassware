-- Section "character": who the player is, their numbers, and their standing.

local _, Almanac = ...
local call = Almanac.call

local STATS = { "Strength", "Agility", "Stamina", "Intellect", "Spirit" } -- UnitStat indexes 1..5

local function statValues(...)
    local values = { ... }
    if values[1] == nil then return nil end
    return values
end

Almanac.RegisterSection("character", function(caches)
    local c = {}
    c.name = UnitName("player")
    c.guid = UnitGUID("player")
    local className, classToken, classID = UnitClass("player")
    c.class = { name = className, token = classToken, id = classID }
    local raceName, raceToken, raceID = UnitRace("player")
    c.race = { name = raceName, token = raceToken, id = raceID }
    c.sex = UnitSex("player") -- 2 male, 3 female
    local factionToken, factionName = call("UnitFactionGroup", "player")
    c.faction = { token = factionToken, name = factionName }
    c.level = UnitLevel("player")
    c.money = call("GetMoney") -- copper
    c.xp = { current = call("UnitXP", "player"), max = call("UnitXPMax", "player"), rested = call("GetXPExhaustion") }
    c.isResting = call("IsResting")
    c.bindLocation = call("GetBindLocation")

    local guildName, guildRank, guildRankIndex = call("GetGuildInfo", "player")
    if guildName then c.guild = { name = guildName, rank = guildRank, rankIndex = guildRankIndex } end

    local powerType, powerToken = call("UnitPowerType", "player")
    c.power = { type = powerType, token = powerToken, max = call("UnitPowerMax", "player") }
    c.health = { max = call("UnitHealthMax", "player") }

    if call("UnitHonor", "player") then
        c.honor = { current = call("UnitHonor", "player"), max = call("UnitHonorMax", "player"), level = call("UnitHonorLevel", "player") }
    end

    local titleId = call("GetCurrentTitle")
    if titleId and titleId > 0 then c.title = { id = titleId, name = call("GetTitleName", titleId) } end

    c.played = caches and caches.played -- from the last time the player typed /played

    -- Attributes, with what buffs add and take: { stat, effective, buff, debuff }
    local stats = {}
    for index, name in ipairs(STATS) do stats[name] = statValues(call("UnitStat", "player", index)) end
    c.stats = stats
    c.armor = statValues(call("UnitArmor", "player")) -- base, effective, armor, bonus
    c.attackPower = statValues(call("UnitAttackPower", "player")) -- base, buff, debuff
    c.rangedAttackPower = statValues(call("UnitRangedAttackPower", "player"))
    c.attackSpeed = statValues(call("UnitAttackSpeed", "player"))
    c.chance = {
        crit = call("GetCritChance"), rangedCrit = call("GetRangedCritChance"), spellCrit = call("GetSpellCritChance", 2),
        dodge = call("GetDodgeChance"), parry = call("GetParryChance"), block = call("GetBlockChance"),
        haste = call("GetHaste"), meleeHaste = call("GetMeleeHaste"),
    }
    local resist = {}
    for school = 1, 6 do -- holy, fire, nature, frost, shadow, arcane
        local base, total = call("UnitResistance", "player", school)
        if base then resist[school] = { base = base, total = total } end
    end
    c.resistance = resist
    c.spellPower = { healing = call("GetSpellBonusHealing") }
    for school = 2, 7 do c.spellPower[school] = call("GetSpellBonusDamage", school) end
    local manaBase, manaCasting = call("GetManaRegen")
    c.manaRegen = { base = manaBase, casting = manaCasting }

    -- Combat ratings (retail-style clients): only the ones that are not zero
    local ratings = {}
    for index = 1, 32 do
        local rating = call("GetCombatRating", index)
        if rating and rating ~= 0 then ratings[index] = rating end
    end
    if next(ratings) then c.combatRatings = ratings end

    -- PvP. Returns honorable kills, dishonorable kills, highest rank. The rank moved to the
    -- second return on clients that dropped the dishonorable count; 0 is a real rank (unranked).
    local honorableKills, second, third = call("GetPVPLifetimeStats")
    if honorableKills then
        c.pvp = { honorableKills = honorableKills, highestRank = third ~= nil and third or second }
    end
    return c
end)
