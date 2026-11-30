-- Section "collections": mounts and companion pets the character (or account) owns.

local _, Almanac = ...
local call = Almanac.call

local MAX_PETS = 400

Almanac.RegisterSection("collections", function()
    local data = {}

    local mountIDs = call("C_MountJournal.GetMountIDs")
    if type(mountIDs) == "table" then
        local owned = {}
        for _, mountID in ipairs(mountIDs) do
            local name, spellID, _, _, _, _, isFavorite, _, _, _, isCollected = call("C_MountJournal.GetMountInfoByID", mountID)
            if name and isCollected then owned[#owned + 1] = { mountID = mountID, spellID = spellID, name = name, favorite = isFavorite or nil } end
        end
        data.mounts = { owned = #owned, total = #mountIDs, list = owned }
    end

    local petIDs = call("C_PetJournal.GetOwnedPetIDs")
    if type(petIDs) == "table" then
        local pets = {}
        for i, petID in ipairs(petIDs) do
            if i > MAX_PETS then break end
            local info = call("C_PetJournal.GetPetInfoTableByPetID", petID)
            if type(info) == "table" then pets[#pets + 1] = info end
        end
        data.pets = { owned = #petIDs, list = pets }
    end

    if next(data) == nil then return nil end
    return data
end)
