-- Almanac utilities: cleaning values for the saved file, hashing, ids.

local _, Almanac = ...
_G.Almanac = Almanac

local MAX_DEPTH = 10

-- Secret values (combat and other restrictions) must never be read or stored: they are dropped.
local function isSecret(value)
    return issecretvalue and issecretvalue(value) or false
end
Almanac.isSecret = isSecret

-- A copy of `value` that is safe and useful in a saved-variables file: strings, finite numbers, booleans and tables of
-- those with string or number keys. Functions, userdata, secret values, NaN and infinity are dropped (nil). Tables are
-- copied (never shared with the game's own), cycles and absurd depth are cut.
local function clean(value, depth, seen)
    local kind = type(value)
    if kind == "string" then
        if isSecret(value) then return nil end
        return value
    elseif kind == "number" then
        if isSecret(value) or value ~= value or value == math.huge or value == -math.huge then return nil end
        return value
    elseif kind == "boolean" then
        if isSecret(value) then return nil end
        return value
    elseif kind == "table" then
        if depth > MAX_DEPTH or seen[value] or isSecret(value) then return nil end
        seen[value] = true
        local copy = {}
        for key, item in pairs(value) do
            local keyKind = type(key)
            if (keyKind == "string" or keyKind == "number") and not isSecret(key) then
                local cleaned = clean(item, depth + 1, seen)
                if cleaned ~= nil then copy[key] = cleaned end
            end
        end
        seen[value] = nil
        return copy
    end
    return nil
end

function Almanac.sanitize(value)
    return clean(value, 0, {})
end

-- A 32-bit hash of a string (polynomial, no bit library needed), as 8 hex digits.
function Almanac.hash(text)
    local h = 5381
    for i = 1, #text do h = (h * 33 + text:byte(i)) % 4294967296 end
    return string.format("%08x", h)
end

-- Name-Realm, the key of a character in the saved file.
function Almanac.characterKey()
    local name = UnitName and UnitName("player") or "Unknown"
    local realm = (GetNormalizedRealmName and GetNormalizedRealmName())
    if not realm or realm == "" then realm = (GetRealmName and GetRealmName() or "Unknown"):gsub("%s", "") end
    return name .. "-" .. realm
end

-- A value that may be missing, nil-safe call: the result of f(...) or nil if f is missing or raises.
local function unwrap(ok, ...)
    if ok then return ... end
    return nil
end

function Almanac.try(f, ...)
    if type(f) ~= "function" then return nil end
    return unwrap(pcall(f, ...))
end

-- A snapshot id: sortable UTC date and time, then 8 hex digits unique to this snapshot (a hash of the character, the
-- time, a high-resolution clock and a counter), e.g. "20261124-153012-9f3a21bc".
local counter = 0
function Almanac.newId(epoch, characterKey)
    counter = counter + 1
    local clock = GetTime and GetTime() or 0
    local salt = (random and random(0, 2147483647) or 0)
    local stamp = date("!%Y%m%d-%H%M%S", epoch)
    return stamp .. "-" .. Almanac.hash(characterKey .. "|" .. epoch .. "|" .. clock .. "|" .. counter .. "|" .. salt)
end

-- The function at a dotted path ("C_QuestLog.GetInfo", "GetMoney"), or nil if this client does not have it.
-- A snapshot asks for the same paths once per row. The split is remembered; the globals are read again each time,
-- so a function that appears later, or replaces an earlier one, is still found.
local pathParts = {}

function Almanac.api(path)
    local parts = pathParts[path]
    if not parts then
        parts = {}
        for part in path:gmatch("[^.]+") do parts[#parts + 1] = part end
        pathParts[path] = parts
    end
    local object = _G
    for i = 1, #parts do
        if type(object) ~= "table" then return nil end
        object = object[parts[i]]
    end
    return type(object) == "function" and object or nil
end

-- Calls the function at `path` safely: its results, or nothing if it is missing or raises.
function Almanac.call(path, ...)
    local f = Almanac.api(path)
    if not f then return nil end
    return unwrap(pcall(f, ...)) -- every return value, nils included
end

-- A reverse lookup of a game enum table: { [value] = "Name" }, so numbers can be saved with their names.
function Almanac.enumNames(enum)
    local names = {}
    if type(enum) == "table" then for name, value in pairs(enum) do names[value] = name end end
    return names
end

-- The text inside [Brackets] of an item link, and the numbers of its item string.
function Almanac.linkName(link)
    return type(link) == "string" and link:match("%[(.-)%]") or nil
end

-- item:itemID:enchantID:gem1:gem2:gem3:gem4:... -> itemID, enchantID, { gem ids }
function Almanac.itemString(link)
    local body = type(link) == "string" and link:match("|Hitem:([^|]*)|h")
    if not body then return nil end
    local nextField = (body .. ":"):gmatch("([^:]*):")
    local itemID = tonumber(nextField())
    local enchantField = nextField()
    local enchant = tonumber(enchantField)
    local gems = {}
    for i = 1, 4 do
        local field = nextField()
        if not field then break end
        local id = tonumber(field)
        if id and id > 0 then gems[#gems + 1] = id end
    end
    return itemID, (enchant and enchant > 0) and enchant or nil, gems
end
