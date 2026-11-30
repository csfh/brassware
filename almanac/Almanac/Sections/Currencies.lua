-- Section "currencies": every currency the character has, with amounts and caps. Collapsed headers are expanded for
-- the moment of reading and collapsed again afterwards.

local _, Almanac = ...
local call = Almanac.call

Almanac.RegisterSection("currencies", function()
    local size = call("C_CurrencyInfo.GetCurrencyListSize")
    if not size then return nil end

    local expandedByUs = {}
    for index = size, 1, -1 do
        local info = call("C_CurrencyInfo.GetCurrencyListInfo", index)
        if type(info) == "table" and info.isHeader and not info.isHeaderExpanded then
            expandedByUs[info.name] = true
            call("C_CurrencyInfo.ExpandCurrencyList", index, true)
        end
    end

    local ok, result = pcall(function()
        local list, header = {}, nil
        for index = 1, (call("C_CurrencyInfo.GetCurrencyListSize") or 0) do
            local info = call("C_CurrencyInfo.GetCurrencyListInfo", index)
            if type(info) == "table" then
                if info.isHeader then
                    header = info.name
                else
                    list[#list + 1] = {
                        currencyID = info.currencyID, name = info.name, header = header, quantity = info.quantity, max = info.maxQuantity,
                        weeklyEarned = info.quantityEarnedThisWeek, weeklyMax = info.maxWeeklyQuantity, totalEarned = info.totalEarned,
                        discovered = info.discovered, backpack = info.isShowInBackpack or nil, accountWide = info.isAccountWide or nil,
                    }
                end
            end
        end
        return { list = list }
    end)

    if next(expandedByUs) then
        for index = (call("C_CurrencyInfo.GetCurrencyListSize") or 0), 1, -1 do
            local info = call("C_CurrencyInfo.GetCurrencyListInfo", index)
            if type(info) == "table" and info.isHeader and expandedByUs[info.name] then
                call("C_CurrencyInfo.ExpandCurrencyList", index, false)
            end
        end
    end
    if not ok then error(result, 0) end
    return result
end)
