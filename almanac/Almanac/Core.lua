-- Almanac core: takes a full snapshot of the player and character and stores it in the saved variables (AlmanacDB).
--
--   When:   (1) a few seconds after the world first loads (login or /reload), when quests, bags and spells have
--           finished loading, and (2) at PLAYER_LOGOUT (logout, quit or /reload): the game only writes saved variables
--           then, so that snapshot is what the file shows as latest. A real quit can fire it after the player is
--           gone (max health 0, one level low, empty bags); that one is skipped and the session's snapshot stays.
--           A /reload still has the player. Zoning and instance loads do not take new ones. Almanac.Snapshot() takes
--           one on demand.
--   What:   every registered section (Sections\*.lua). Other addons can add their own with Almanac.RegisterSection.
--   Where:  AlmanacDB.characters["Name-Realm"].snapshots[id], newest id also in .latest, history in .order.
--   Latest: three sentinels say which snapshot is the newest: AlmanacDB.latest (across all characters),
--           characters[key].latest (per character) and `isLatest = true` inside that snapshot, which is removed from the
--           previous one.
-- See README.md for the full layout.

local ADDON, Almanac = ...
_G.Almanac = Almanac

local SCHEMA = 1
local DELAY = 8              -- seconds after the first world load before the snapshot
local DEFAULT_KEEP = 12      -- snapshots kept per character (settings.maxSnapshots): two per session, so six sessions

Almanac.SCHEMA = SCHEMA

local README = "Almanac snapshots of a World of Warcraft character, for agents and addons to read. "
    .. "Newest snapshot overall: characters[latest.character].snapshots[latest.id] (it also carries isLatest = true). "
    .. "Per character: characters[key].latest is the newest id and characters[key].order lists ids oldest to newest. "
    .. "Each snapshot: id, time (epoch seconds), utc, localTime, day, trigger (login, reload, logout, world or manual), game, data{section -> table}, errors. "
    .. "Money is in copper. Item links are raw game links (item ID, enchant and gems are inside them). "
    .. "characters[key].caches hold things only readable at a window (bank, recipes) and the last /played."

--------------------------------------------------------------------------------
-- Saved variables
--------------------------------------------------------------------------------

local function database()
    AlmanacDB = type(AlmanacDB) == "table" and AlmanacDB or {}
    local db = AlmanacDB
    db.schema = SCHEMA
    db._readme = README
    db.characters = type(db.characters) == "table" and db.characters or {}
    db.settings = type(db.settings) == "table" and db.settings or {}
    if type(db.settings.maxSnapshots) ~= "number" or db.settings.maxSnapshots < 1 then db.settings.maxSnapshots = DEFAULT_KEEP end
    return db
end

local function character(db, key)
    local char = db.characters[key]
    if type(char) ~= "table" then char = {}; db.characters[key] = char end
    char.snapshots = type(char.snapshots) == "table" and char.snapshots or {}
    char.order = type(char.order) == "table" and char.order or {}
    char.caches = type(char.caches) == "table" and char.caches or {}
    return char
end

local function lookup(db, key, id)
    local char = db.characters[key]
    return char and char.snapshots and char.snapshots[id]
end

--------------------------------------------------------------------------------
-- Sections
--------------------------------------------------------------------------------

local sections = {}   -- in registration order: { name, collect }
local callbacks = {}

-- Register a section: `collect(caches)` returns a table (or nil to leave the section out). It runs inside a pcall, so
-- an error in one section is recorded in the snapshot's `errors` and never loses the rest. `caches` is the character's
-- persistent cache table (bank and recipes live there). Registering a name twice replaces the first.
function Almanac.RegisterSection(name, collect)
    if type(name) ~= "string" or type(collect) ~= "function" then return false end
    for _, section in ipairs(sections) do
        if section.name == name then section.collect = collect; return true end
    end
    sections[#sections + 1] = { name = name, collect = collect }
    return true
end

-- fn(snapshot, characterKey) is called after every snapshot is stored.
function Almanac.OnSnapshot(fn)
    if type(fn) == "function" then callbacks[#callbacks + 1] = fn end
end

--------------------------------------------------------------------------------
-- Snapshots
--------------------------------------------------------------------------------

local sessionId

local function gameInfo()
    local version, build, buildDate, interface = GetBuildInfo()
    return {
        version = version, build = build, buildDate = buildDate, interface = interface,
        locale = GetLocale and GetLocale() or nil,
        realm = GetRealmName and GetRealmName() or nil,
        region = Almanac.try(GetCurrentRegion),
        addon = (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON, "Version")) or nil,
    }
end

local function prune(db, char)
    local keep = math.floor(db.settings.maxSnapshots)
    while #char.order > keep do
        local old = table.remove(char.order, 1)
        if old ~= char.latest then char.snapshots[old] = nil end
    end
end

-- Takes a snapshot now. Returns its id. `trigger` is recorded in it ("login", "reload", "world" or "manual").
function Almanac.Snapshot(trigger)
    local db = database()
    local key = Almanac.characterKey()
    local char = character(db, key)
    local epoch = time()

    local id = Almanac.newId(epoch, key)
    while char.snapshots[id] do id = Almanac.newId(epoch, key) end -- never reuse an id

    local snapshot = {
        id = id,
        schema = SCHEMA,
        isLatest = true,
        character = key,
        trigger = trigger or "manual",
        session = sessionId,
        time = epoch,
        utc = date("!%Y-%m-%dT%H:%M:%SZ", epoch),
        localTime = date("%Y-%m-%d %H:%M:%S", epoch),
        day = date("%Y-%m-%d", epoch),
        game = Almanac.sanitize(gameInfo()),
        data = {},
        errors = {},
    }

    local started = debugprofilestop and debugprofilestop() or 0
    for _, section in ipairs(sections) do
        local ok, result = pcall(section.collect, char.caches)
        if ok then
            if result ~= nil then
                local cleaned = Almanac.sanitize(result)
                if cleaned ~= nil then snapshot.data[section.name] = cleaned end
            end
        else
            snapshot.errors[section.name] = tostring(result)
        end
    end
    snapshot.elapsedMs = debugprofilestop and math.floor((debugprofilestop() - started) + 0.5) or nil
    if next(snapshot.errors) == nil then snapshot.errors = nil end

    -- The sentinels: this one is the latest everywhere, and the previous latest stops saying so.
    local previous = lookup(db, key, char.latest)
    if previous then previous.isLatest = nil end
    if type(db.latest) == "table" then
        local overall = lookup(db, db.latest.character, db.latest.id)
        if overall then overall.isLatest = nil end
    end
    char.snapshots[id] = snapshot
    char.order[#char.order + 1] = id
    char.latest = id
    char.lastSeen = epoch
    db.latest = { id = id, character = key, time = epoch, utc = snapshot.utc, localTime = snapshot.localTime }
    prune(db, char)

    for _, fn in ipairs(callbacks) do pcall(fn, snapshot, key) end
    return id
end

--------------------------------------------------------------------------------
-- Reading (for other addons)
--------------------------------------------------------------------------------

-- The newest snapshot of a character ("Name-Realm", default: this one), or of everyone when key is "*".
function Almanac.GetLatest(key)
    local db = database()
    if key == "*" then return db.latest and lookup(db, db.latest.character, db.latest.id) end
    key = key or Almanac.characterKey()
    local char = db.characters[key]
    return char and char.latest and char.snapshots[char.latest] or nil
end

function Almanac.GetSnapshot(key, id)
    return lookup(database(), key or Almanac.characterKey(), id)
end

-- The persistent cache table of this character (things only readable at a window: bank, recipes; the last /played).
function Almanac.Caches()
    return character(database(), Almanac.characterKey()).caches
end

-- The character keys that have snapshots.
function Almanac.Characters()
    local keys = {}
    for key, char in pairs(database().characters) do
        if type(char) == "table" and type(char.snapshots) == "table" and next(char.snapshots) then
            keys[#keys + 1] = key
        end
    end
    table.sort(keys)
    return keys
end

--------------------------------------------------------------------------------
-- Triggers
--------------------------------------------------------------------------------

-- Max health 0 means the player is already gone (a real quit). A secret or a missing function is not that:
-- a /reload still has a health total, and a client without the call is left to record as before.
local function playerTornDown()
    if type(UnitHealthMax) ~= "function" then return false end
    local health = UnitHealthMax("player")
    if type(health) ~= "number" or Almanac.isSecret(health) then return false end
    return health <= 0
end

local started = false
local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("PLAYER_LOGOUT")
frame:RegisterEvent("TIME_PLAYED_MSG")
frame:SetScript("OnEvent", function(_, event, a, b)
    if event == "PLAYER_ENTERING_WORLD" then
        if started then return end -- only the first world load of the session: zoning is not news
        started = true
        sessionId = Almanac.hash(Almanac.characterKey() .. "|" .. time() .. "|" .. (GetTime and GetTime() or 0))
        local trigger = a and "login" or (b and "reload" or "world")
        C_Timer.After(DELAY, function() Almanac.Snapshot(trigger) end)
    elseif event == "PLAYER_LOGOUT" then
        -- Saved variables are written right after this event. Skipped if the world never loaded, and if the client
        -- has already torn the player down: max health 0 is that shell, and recording it would replace the session.
        if started and not playerTornDown() then pcall(Almanac.Snapshot, "logout") end
    elseif event == "TIME_PLAYED_MSG" then
        -- Whenever the player types /played: remember it (asking for it ourselves would print to chat).
        local db = database()
        local char = character(db, Almanac.characterKey())
        char.caches.played = { total = a, level = b, at = time() }
        -- It also goes into this session's snapshot once there is one; before that, the first snapshot reads the cache.
        local latest = char.latest and char.snapshots[char.latest]
        if sessionId and latest and latest.session == sessionId and latest.data and latest.data.character then
            latest.data.character.played = Almanac.sanitize(char.caches.played)
        end
    end
end)
