-- Sections "skills" (every skill line: professions, weapons, languages, ranks) and "recipes" (what the professions
-- know). Recipes can only be read while a profession window is open, so we remember them per profession in the
-- persistent cache and every snapshot carries the last seen.

local _, Almanac = ...
local call = Almanac.call

Almanac.RegisterSection("skills", function()
    local count = call("C_SkillInfo.GetNumSkillLines")
    if not count then return nil end
    local lines, header = {}, nil
    for index = 1, count do
        local info = call("C_SkillInfo.GetSkillLineInfo", index)
        if type(info) == "table" then
            if info.isHeader then
                header = info.name
            else
                lines[#lines + 1] = {
                    skillID = info.skillID, name = info.name, header = header, rank = info.rank, maxRank = info.maxRank,
                    modifier = (info.modifier ~= 0) and info.modifier or nil, tempPoints = (info.tempPoints ~= 0) and info.tempPoints or nil,
                }
            end
        end
    end
    local data = { lines = lines }

    -- the professions themselves (primary and secondary), when the client lists them that way
    local first, second, archaeology, fishing, cooking, firstAid = call("GetProfessions")
    if first or second or archaeology or fishing or cooking or firstAid then
        local professions = {}
        for _, index in ipairs({ first or 0, second or 0, archaeology or 0, fishing or 0, cooking or 0, firstAid or 0 }) do
            if index and index > 0 then
                local name, _, rank, maxRank, numSpells, _, skillLine = call("GetProfessionInfo", index)
                if name then professions[#professions + 1] = { name = name, rank = rank, maxRank = maxRank, numSpells = numSpells, skillLine = skillLine } end
            end
        end
        data.professions = professions
    end
    return data
end)

-- Remember the recipes of the profession whose window just opened.
local function rememberRecipes()
    local info = call("C_TradeSkillUI.GetBaseProfessionInfo")
    if type(info) ~= "table" or not info.professionName then return end
    local spells = call("C_TradeSkillUI.GetProfessionSpells", info.profession, info.professionID)
    local recipes = {}
    for _, spellID in ipairs(type(spells) == "table" and spells or {}) do
        local spell = call("C_Spell.GetSpellInfo", spellID)
        recipes[#recipes + 1] = { spellID = spellID, name = type(spell) == "table" and spell.name or nil }
    end
    local caches = Almanac.Caches()
    caches.recipes = caches.recipes or {}
    caches.recipes[info.professionName] = Almanac.sanitize({
        profession = info.profession, skillLineID = info.professionID, skill = info.skillLevel, maxSkill = info.maxSkillLevel,
        recipes = recipes, at = time(),
    })
end

local frame = CreateFrame("Frame")
pcall(frame.RegisterEvent, frame, "TRADE_SKILL_SHOW")
frame:SetScript("OnEvent", function()
    C_Timer.After(1, function() pcall(rememberRecipes) end) -- the window fills in after it opens
end)

Almanac.RegisterSection("recipes", function(caches)
    return caches and caches.recipes or nil
end)
