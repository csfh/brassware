-- Section "auras": the buffs and debuffs on the player at snapshot time. During combat restrictions the game may hide
-- aura data (secret values); whatever it hides is skipped and `restricted` says so.

local _, Almanac = ...
local call = Almanac.call

local function readAuras(filter)
    local list, hidden = {}, false
    local now = GetTime and GetTime() or 0
    for index = 1, 80 do
        local aura = call("C_UnitAuras.GetAuraDataByIndex", "player", index, filter)
        if aura == nil then break end
        if type(aura) == "table" and not Almanac.isSecret(aura) then
            local copy = Almanac.sanitize(aura)
            if copy and copy.name then
                if type(copy.expirationTime) == "number" and copy.expirationTime > 0 then
                    copy.remaining = math.max(0, copy.expirationTime - now)
                end
                copy.expirationTime = nil -- game-clock time, meaningless once saved; `remaining` replaces it
                list[#list + 1] = copy
            else
                hidden = true
            end
        else
            hidden = true
        end
    end
    return list, hidden
end

Almanac.RegisterSection("auras", function()
    if not Almanac.api("C_UnitAuras.GetAuraDataByIndex") then return nil end
    local buffs, hiddenBuffs = readAuras("HELPFUL")
    local debuffs, hiddenDebuffs = readAuras("HARMFUL")
    return { buffs = buffs, debuffs = debuffs, restricted = (hiddenBuffs or hiddenDebuffs) or nil }
end)
