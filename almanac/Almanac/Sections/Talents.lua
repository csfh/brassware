-- Section "talents": this client uses trait trees. For the active configuration we save every purchased node (with its
-- spell and rank), the unspent points, the specialization, and the selected PvP talents.

local _, Almanac = ...
local call = Almanac.call

local function spellName(spellID)
    local info = spellID and call("C_Spell.GetSpellInfo", spellID)
    return type(info) == "table" and info.name or nil
end

Almanac.RegisterSection("talents", function()
    local data = {}

    local group = call("C_SpecializationInfo.GetActiveSpecGroup")
    data.activeSpecGroup = group
    local specIndex = call("C_SpecializationInfo.GetSpecialization")
    if specIndex then
        local id, name, _, _, role, primaryStat = call("C_SpecializationInfo.GetSpecializationInfo", specIndex)
        data.specialization = { index = specIndex, id = id, name = name, role = role, primaryStat = primaryStat }
    end

    local configID = call("C_ClassTalents.GetActiveConfigID")
    if configID then
        local config = call("C_Traits.GetConfigInfo", configID)
        local trees = {}
        if type(config) == "table" then
            data.config = { id = configID, name = config.name, type = config.type }
            for _, treeID in ipairs(config.treeIDs or {}) do
                local tree = { treeID = treeID, nodes = {}, points = {} }
                local currencies = call("C_Traits.GetTreeCurrencyInfo", configID, treeID, false)
                if type(currencies) == "table" then
                    for _, currency in ipairs(currencies) do
                        tree.points[#tree.points + 1] = { id = currency.traitCurrencyID, quantity = currency.quantity, max = currency.maxQuantity, spent = currency.spent }
                    end
                end
                for _, nodeID in ipairs(call("C_Traits.GetTreeNodes", treeID) or {}) do
                    local node = call("C_Traits.GetNodeInfo", configID, nodeID)
                    if type(node) == "table" and ((node.ranksPurchased or 0) > 0 or (node.currentRank or 0) > 0) then
                        local entry = node.activeEntry
                        local entryID = type(entry) == "table" and entry.entryID or (node.entryIDs and node.entryIDs[1])
                        local entryInfo = entryID and call("C_Traits.GetEntryInfo", configID, entryID)
                        local definition = type(entryInfo) == "table" and entryInfo.definitionID and call("C_Traits.GetDefinitionInfo", entryInfo.definitionID)
                        local spellID = type(definition) == "table" and definition.spellID or nil
                        local overrideName = type(definition) == "table" and definition.overrideName or nil
                        tree.nodes[#tree.nodes + 1] = {
                            nodeID = nodeID, entryID = entryID, spellID = spellID, name = spellName(spellID) or overrideName,
                            rank = node.currentRank, purchased = node.ranksPurchased, max = node.maxRanks,
                        }
                    end
                end
                trees[#trees + 1] = tree
            end
        end
        data.trees = trees
        if specIndex and data.specialization and data.specialization.id then
            data.savedConfigs = call("C_ClassTalents.GetConfigIDsBySpecID", data.specialization.id)
        end
    end

    local pvp = call("C_SpecializationInfo.GetAllSelectedPvpTalentIDs")
    if type(pvp) == "table" and #pvp > 0 then data.pvpTalentIDs = pvp end
    if next(data) == nil then return nil end
    return data
end)
