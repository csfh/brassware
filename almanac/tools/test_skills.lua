-- Offline test of the "skills" section's professions list. Run from the almanac folder: lua tools/test_skills.lua
-- Loads Util.lua and Sections/Skills.lua with the few getters the section calls. The game's GetProfessions answers six
-- slots in a fixed order (first and second profession, archaeology, fishing, cooking, first aid), each an index to ask
-- GetProfessionInfo about or nil; a character can have any of them and none of the others.

local sections = {}
local Almanac = {}
assert(loadfile("Almanac/Util.lua"))("Almanac", Almanac)
Almanac.RegisterSection = function(name, collect) sections[name] = collect end
local quiet = setmetatable({}, { __index = function() return function() end end })
CreateFrame = function() return quiet end
assert(loadfile("Almanac/Sections/Skills.lua"))("Almanac", Almanac)

local NAMES = { "Blacksmithing", "Mining", "Archaeology", "Fishing", "Cooking", "First Aid" }
local slots = {}
C_SkillInfo = { GetNumSkillLines = function() return 0 end }
GetProfessions = function() return slots[1], slots[2], slots[3], slots[4], slots[5], slots[6] end
GetProfessionInfo = function(index) return NAMES[index], nil, 100 + index, 300, 0, nil, 200 + index end

local failures = 0
local function check(name, condition)
    if not condition then failures = failures + 1 end
    print((condition and "ok   " or "FAIL ") .. name)
end

local function professions(chosen)
    slots = chosen
    return sections.skills({}).professions
end
local function names(list)
    local out = {}
    for _, p in ipairs(list or {}) do out[#out + 1] = p.name end
    return table.concat(out, ",")
end

check("no professions at all: no list", professions({}) == nil)
check("only cooking: it is listed", names(professions({ nil, nil, nil, nil, 5 })) == "Cooking")
check("only fishing: it is listed", names(professions({ nil, nil, nil, 4 })) == "Fishing")
check("only first aid: it is listed, not dropped", names(professions({ nil, nil, nil, nil, nil, 6 })) == "First Aid")
check("only archaeology: it is listed, not dropped", names(professions({ nil, nil, 3 })) == "Archaeology")
check("all six: each in the game's order", names(professions({ 1, 2, 3, 4, 5, 6 })) ==
    "Blacksmithing,Mining,Archaeology,Fishing,Cooking,First Aid")
check("a slot that names no profession is skipped", names(professions({ 1, nil, nil, nil, nil, 6 })) == "Blacksmithing,First Aid")
local one = professions({ nil, nil, nil, nil, nil, 6 })
check("what is kept: name, rank, max rank, skill line", one and one[1].rank == 106 and one[1].maxRank == 300
    and one[1].skillLine == 206)

os.exit(failures == 0 and 0 or 1)
