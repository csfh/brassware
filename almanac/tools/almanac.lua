-- Read Almanac's saved variables and print snapshots as JSON, for agents and scripts.
--
--   lua5.1 almanac.lua <path to Almanac.lua> list                        every character and its snapshots
--   lua5.1 almanac.lua <path> latest                                      the newest snapshot of any character
--   lua5.1 almanac.lua <path> latest <Name-Realm>                         the newest snapshot of one character
--   lua5.1 almanac.lua <path> get <Name-Realm> <snapshot id>              one snapshot
--   lua5.1 almanac.lua <path> section <Name-Realm> <section> [id]         one section of a snapshot (default: newest)
--
-- The file is WTF/Account/<account>/SavedVariables/Almanac.lua; WoW writes it when you log out or /reload.

local path, command, a, b, c = arg[1], arg[2], arg[3], arg[4], arg[5]
if not path or not command then
    io.stderr:write("usage: lua almanac.lua <Almanac.lua> list | latest [Name-Realm] | get <Name-Realm> <id> | section <Name-Realm> <section> [id]\n")
    os.exit(2)
end

local env = {}
local chunk, err
if setfenv then -- Lua 5.1 and LuaJIT: run the file in our own environment
    chunk, err = loadfile(path)
    if chunk then setfenv(chunk, env) end
else            -- Lua 5.2 and newer
    chunk, err = loadfile(path, "t", env)
end
if not chunk then io.stderr:write("cannot read " .. path .. ": " .. tostring(err) .. "\n"); os.exit(1) end
chunk()
local db = env.AlmanacDB
if type(db) ~= "table" then io.stderr:write("no AlmanacDB in " .. path .. "\n"); os.exit(1) end

-- JSON ---------------------------------------------------------------------------------------------------------------

local escapes = { ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
local function str(s)
    return '"' .. s:gsub('[%c"\\]', function(ch) return escapes[ch] or string.format("\\u%04x", ch:byte()) end) .. '"'
end

local function isArray(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    if n == 0 then return false end
    for i = 1, n do if t[i] == nil then return false end end
    return true
end

local function encode(v, indent)
    local kind = type(v)
    if kind == "string" then return str(v)
    elseif kind == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return "null" end
        if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%d", v) end
        return tostring(v)
    elseif kind == "boolean" then return tostring(v)
    elseif kind == "table" then
        local pad, inner = string.rep("  ", indent), string.rep("  ", indent + 1)
        if isArray(v) then
            local parts = {}
            for i = 1, #v do parts[i] = inner .. encode(v[i], indent + 1) end
            return "[\n" .. table.concat(parts, ",\n") .. "\n" .. pad .. "]"
        end
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = k end
        if #keys == 0 then return "{}" end
        table.sort(keys, function(x, y) return tostring(x) < tostring(y) end)
        local parts = {}
        for i, k in ipairs(keys) do parts[i] = inner .. str(tostring(k)) .. ": " .. encode(v[k], indent + 1) end
        return "{\n" .. table.concat(parts, ",\n") .. "\n" .. pad .. "}"
    end
    return "null"
end

local function out(v) print(encode(v, 0)) end
local function fail(message) io.stderr:write(message .. "\n"); os.exit(1) end

-- Commands -----------------------------------------------------------------------------------------------------------

local characters = db.characters or {}

local function snapshotOf(key, id)
    local char = characters[key] or fail("no character " .. tostring(key))
    id = id or char.latest or fail(key .. " has no snapshots")
    return char.snapshots[id] or fail("no snapshot " .. tostring(id) .. " for " .. key)
end

if command == "list" then
    local listing = { latest = db.latest, characters = {} }
    for key, char in pairs(characters) do
        local entries = {}
        for i, id in ipairs(char.order or {}) do
            local snap = char.snapshots and char.snapshots[id]
            entries[i] = { id = id, utc = snap and snap.utc, trigger = snap and snap.trigger, latest = snap and snap.isLatest or nil }
        end
        listing.characters[key] = { latest = char.latest, count = #entries, snapshots = entries }
    end
    out(listing)
elseif command == "latest" then
    if a then out(snapshotOf(a))
    else
        local latest = db.latest or fail("no snapshots yet")
        out(snapshotOf(latest.character, latest.id))
    end
elseif command == "get" then
    out(snapshotOf(a or fail("character needed"), b or fail("snapshot id needed")))
elseif command == "section" then
    local snap = snapshotOf(a or fail("character needed"), c)
    out((snap.data or {})[b or fail("section needed")] or fail("no section " .. tostring(b)))
else
    fail("unknown command " .. command)
end
