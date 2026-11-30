-- Offline test of the "actionbars" section. Run from the almanac folder: lua tools/test_actions.lua
-- Loads Sections/Actions.lua against stubbed game globals and reads the section it registers.

local slotsOnTheBars = {
    [1] = { "spell", 133, "spell" },
    [2] = { "macro", 7, "" },
    -- slot 3 is empty
}

local sections = {}
local function api(path)
    local object = _G
    for part in path:gmatch("[^.]+") do object = object and object[part] end
    return object
end

local Almanac = {
    RegisterSection = function(name, collect) sections[name] = collect end,
    api = api,
    call = function(path, ...) return api(path)(...) end,
}

GetActionInfo = function(slot)
    local info = slotsOnTheBars[slot]
    if info then return info[1], info[2], info[3] end
end
GetActionText = function(slot) return slot == 2 and "Heal Macro" or nil end
C_Spell = { GetSpellInfo = function(id) return { name = "Fireball", spellID = id } end }

assert(loadfile("Almanac/Sections/Actions.lua"))("Almanac", Almanac)
local result = sections.actionbars()

local failures = 0
local function check(name, condition)
    if not condition then failures = failures + 1 end
    print((condition and "ok   " or "FAIL ") .. name)
end

local bySlot = {}
for _, entry in ipairs(result.slots) do bySlot[entry.slot] = entry end

check("empty slots are omitted", #result.slots == 2 and bySlot[3] == nil)
check("a spell slot carries the spell's name", bySlot[1].type == "spell" and bySlot[1].name == "Fireball")
check("a macro slot carries its text and no spell name", bySlot[2].text == "Heal Macro" and bySlot[2].name == nil)

os.exit(failures == 0 and 0 or 1)
