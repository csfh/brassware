-- Offline test of the "talents" section. Run from the almanac folder: lua tools/test_talents.lua
-- Loads Util.lua and Sections/Talents.lua against stubbed trait APIs and reads the section as it would be saved.

local sections = {}
local Almanac = {}
assert(loadfile("Almanac/Util.lua"))("Almanac", Almanac)
Almanac.RegisterSection = function(name, collect) sections[name] = collect end
assert(loadfile("Almanac/Sections/Talents.lua"))("Almanac", Almanac)

local nodes = {
    [1] = { ranksPurchased = 1, currentRank = 1, maxRanks = 1, activeEntry = { entryID = 100 } }, -- a spell
    [2] = { ranksPurchased = 1, currentRank = 1, maxRanks = 1, entryIDs = { 200 } },              -- only an override name
    [3] = { ranksPurchased = 1, currentRank = 1, maxRanks = 1, entryIDs = {} },                   -- no entry at all
}
local entries = { [100] = { definitionID = 1000 }, [200] = { definitionID = 2000 } }
local definitions = { [1000] = { spellID = 5 }, [2000] = { overrideName = "Override" } }

C_ClassTalents = { GetActiveConfigID = function() return 1 end }
C_Traits = {
    GetConfigInfo = function() return { name = "Build", type = 1, treeIDs = { 10 } } end,
    GetTreeNodes = function() return { 1, 2, 3 } end,
    GetNodeInfo = function(_, nodeID) return nodes[nodeID] end,
    GetEntryInfo = function(_, entryID) return entries[entryID] end,
    GetDefinitionInfo = function(definitionID) return definitions[definitionID] end,
}
C_Spell = { GetSpellInfo = function(spellID) return spellID == 5 and { name = "Fireball" } or nil end }

local saved = Almanac.sanitize(sections.talents())
local byNode = {}
for _, node in ipairs(saved.trees[1].nodes) do byNode[node.nodeID] = node end

local failures = 0
local function check(name, condition)
    if not condition then failures = failures + 1 end
    print((condition and "ok   " or "FAIL ") .. name)
end

check("a node with a spell is named after the spell", byNode[1].name == "Fireball")
check("a node with only an override name uses it", byNode[2].name == "Override")
check("a node with no entry has no name, not false", byNode[3].name == nil)

os.exit(failures == 0 and 0 or 1)
