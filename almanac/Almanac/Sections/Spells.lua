-- Section "spells": the spellbook (every line, every spell with its rank), pet spells, and what is bound to the action
-- bars.

local _, Almanac = ...
local call = Almanac.call

local function readBook(skillLine, bank, typeNames)
    local spells = {}
    local first = (skillLine.itemIndexOffset or 0) + 1
    local last = (skillLine.itemIndexOffset or 0) + (skillLine.numSpellBookItems or 0)
    for slot = first, last do
        local item = call("C_SpellBook.GetSpellBookItemInfo", slot, bank)
        if type(item) == "table" then
            spells[#spells + 1] = {
                spellID = item.spellID or item.actionID, actionID = item.actionID, name = item.name, rank = (item.subName ~= "") and item.subName or nil,
                type = typeNames[item.itemType] or item.itemType, passive = item.isPassive or nil, offSpec = item.isOffSpec or nil,
            }
        end
    end
    return spells
end

Almanac.RegisterSection("spells", function()
    if not Almanac.api("C_SpellBook.GetNumSpellBookSkillLines") then return nil end
    local typeNames = Almanac.enumNames(Enum and Enum.SpellBookItemType)
    local player = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
    local pet = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Pet or 1

    local lines = {}
    for index = 1, (call("C_SpellBook.GetNumSpellBookSkillLines") or 0) do
        local line = call("C_SpellBook.GetSpellBookSkillLineInfo", index)
        if type(line) == "table" then
            lines[#lines + 1] = {
                name = line.name, specID = line.specID, offSpecID = line.offSpecID, isGuild = line.isGuild or nil,
                spells = readBook(line, player, typeNames),
            }
        end
    end

    local data = { lines = lines }
    local petSlots = call("C_SpellBook.HasPetSpells")
    if type(petSlots) == "number" and petSlots > 0 then
        data.pet = readBook({ itemIndexOffset = 0, numSpellBookItems = petSlots }, pet, typeNames)
    end
    return data
end)
