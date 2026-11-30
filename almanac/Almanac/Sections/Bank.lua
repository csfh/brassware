-- Section "bank": the bank can only be read while its window is open, so we remember what we last saw (per character,
-- in the persistent cache) and every snapshot carries that, with the time it was seen. Nothing is invented: a
-- character that never opened its bank has no "bank" section.

local _, Almanac = ...

-- The container ids of the bank tabs: from the game's own enum when it has bank tabs, else the classic layout.
local function bankIds()
    local ids, kinds = {}, {}
    local index = Enum and Enum.BagIndex
    if index then
        for name, id in pairs(index) do
            local kind = name:lower():match("^(%a+)banktab_%d+$")
            if kind then ids[#ids + 1] = id; kinds[id] = kind end -- "character" or "account"
        end
        table.sort(ids)
    end
    if #ids == 0 and not (index and index.Keyring) then
        -- an older layout: -1 is the bank itself and 5-11 are the bank bags (here -1 is the keyring, so never then)
        ids = { -1, 5, 6, 7, 8, 9, 10, 11 }
        kinds[-1] = "character"
    end
    return ids, kinds
end

local open, pending = false, false

local function remember()
    pending = false
    if not open then return end
    local ids, kinds = bankIds()
    local result = Almanac.collectBags(ids, kinds)
    if #result.bags > 0 then
        result.at = time()
        Almanac.Caches().bank = Almanac.sanitize(result)
    end
end

local function soon()
    if pending then return end
    pending = true
    C_Timer.After(1, remember) -- let the bank finish loading; many events arrive at once
end

local frame = CreateFrame("Frame")
for _, event in ipairs({ "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED", "BAG_UPDATE_DELAYED" }) do
    pcall(frame.RegisterEvent, frame, event) -- an event this client lacks must not break the rest
end
frame:SetScript("OnEvent", function(_, event)
    if event == "BANKFRAME_OPENED" then open = true; soon()
    elseif event == "BANKFRAME_CLOSED" then open = false
    elseif open then soon() end
end)

Almanac.RegisterSection("bank", function(caches)
    return caches and caches.bank or nil
end)
