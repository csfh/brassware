-- Toaster hook "pvp": enemy players near you, and your own PvP flag.
--  * Enemy players nearby (option "enemies"): one card that lists the players of the other faction whose nameplates
--    are on screen (name, level, class, guild, and whether they are PvP flagged). It stays while any of them is there
--    and closes when the last one has gone. A new arrival brings it back to the front; a departure updates it quietly.
--    So does a player who comes back into range within the "Enemy player again" wait (60 s unless changed) of leaving it:
--    they join the card quietly, and one who keeps coming and going stays quiet until they have been away that long.
--    Nameplates are the only source the game gives (the combat log is closed to addons on this client), so this sees
--    exactly what your enemy nameplates show: nothing while they are switched off, nobody stealthed, nobody beyond
--    nameplate range. Battlegrounds and arenas, where everyone is an enemy, are left out.
--  * PvP flag (option "pvpFlag"): becoming flagged, the countdown once the flag starts to wear off, and when it has.
--    The state you log in or reload in is not news, nor is the flag a battleground or arena puts on you.

local _, ns = ...
local toast = _G.ToastMix

local MAX_ENEMIES = 3 -- listed in full (a block each); the rest are counted
local ICONS = ns.Style.ICONS
local ENEMY_ICON = ICONS.enemy
local SKULL = ns.alert("??")

local function inPvPInstance()
    if not IsInInstance then return false end
    local _, kind = IsInInstance()
    return kind == "pvp" or kind == "arena"
end

-- The level, coloured by how it compares to yours (the game's own colours), "??" for a skull.
local function levelText(level)
    if level < 0 then return SKULL end
    local color = (GetQuestDifficultyColor and GetQuestDifficultyColor(level))
        or (GetCreatureDifficultyColor and GetCreatureDifficultyColor(level))
    if type(color) == "table" and color.r then
        return ns.hex({ color.r, color.g, color.b }) .. level .. "|r"
    end
    return tostring(level)
end

-- What the game says about a nameplate unit, or nil when it is not an enemy player or any of it is secret.
local function readEnemy(unit)
    if not (UnitExists and ns.readable(UnitExists(unit))) then return nil end
    if ns.readable(UnitIsPlayer(unit)) ~= true then return nil end
    if ns.readable(UnitIsEnemy("player", unit)) ~= true then return nil end
    local name = ns.readable(UnitName(unit))
    local level = ns.readable(UnitLevel(unit))
    local _, classFile = UnitClass(unit)
    classFile = ns.readable(classFile)
    if type(name) ~= "string" or name == "" or type(level) ~= "number" or type(classFile) ~= "string" then return nil end
    local guild = GetGuildInfo and ns.readable(GetGuildInfo(unit)) or nil
    return {
        name = name, level = level, class = classFile,
        guild = type(guild) == "string" and guild ~= "" and guild or nil,
        flagged = UnitIsPVP and ns.readable(UnitIsPVP(unit)) == true or false,
    }
end

local function describe(e)
    local _, hex = ns.classColor(e.class)
    local className = LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[e.class]
    local function inClass(text) return text and hex and (hex .. text .. "|r") or text end
    return ns.line(ns.field("Player", inClass(e.name)), ns.field("Level", levelText(e.level)),
        ns.field("Class", inClass(className)), ns.field("Guild", e.guild and ("<" .. e.guild .. ">") or nil),
        ns.field("Flagged", e.flagged and ns.alert("PvP") or nil))
end

-- The nameplate tokens on screen now.
local function plateTokens()
    local tokens = {}
    local plates = C_NamePlate and C_NamePlate.GetNamePlates and C_NamePlate.GetNamePlates()
    if type(plates) ~= "table" then return tokens end
    for _, plate in ipairs(plates) do
        local token = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
        if type(token) == "string" then tokens[#tokens + 1] = token end
    end
    return tokens
end

ToastMix.RegisterHook("pvp", function()
    ----------------------------------------------------------------------------
    -- Enemy players nearby
    ----------------------------------------------------------------------------
    local enemies = {} -- nameplate token -> what readEnemy said, plus the order it came in
    local arrivals = 0
    local suppressed = inPvPInstance()

    local function render(arrived)
        local list = {}
        for _, e in pairs(enemies) do list[#list + 1] = e end
        if #list == 0 then toast.dismiss("enemies"); return end
        if not ns.option("enemies") then return end
        table.sort(list, function(a, b) return a.order > b.order end) -- newest first
        local lines = {}
        for i = 1, math.min(#list, MAX_ENEMIES) do lines[i] = describe(list[i]) end
        if #list > MAX_ENEMIES then lines[#lines + 1] = "and " .. (#list - MAX_ENEMIES) .. " more" end
        local newest = list[1]
        local icon, coords = ns.classIcon(newest.class)
        local opts = {
            id = "enemies", duration = 0, option = "enemies",
            icon = icon or ENEMY_ICON, iconCoords = coords, iconColor = (ns.classColor(newest.class)),
            badge = #list > 1 and tostring(#list) or nil, description = table.concat(lines, "\n\n"), -- (a blank line between players)
        }
        local title = #list == 1 and ns.title("enemy player nearby") or (#list .. " " .. ns.title("enemy players nearby"))
        if arrived then
            opts.raise = true
            toast.warning(title, opts)
        else
            -- a departure only updates: a card dismissed by hand is not brought back by someone leaving
            opts.message = title
            toast.update("enemies", opts)
        end
    end

    -- TEMPORARY: what the nameplate events say, kept in ToastMixDB.enemyLog (last 120) to find why the wait fails in game
    local function note(text)
        if not ToastMixDB then return end
        local log = type(ToastMixDB.enemyLog) == "table" and ToastMixDB.enemyLog or {}
        ToastMixDB.enemyLog = log
        log[#log + 1] = ("%.1f %s"):format(GetTime and GetTime() or 0, text)
        if #log > 120 then table.remove(log, 1) end
    end

    local function add(unit)
        if suppressed or enemies[unit] then
            note(("add %s ignored (%s)"):format(tostring(unit), suppressed and "suppressed" or "known"))
            return
        end
        local e = readEnemy(unit)
        if not e then note(("add %s unreadable"):format(tostring(unit))); return end
        arrivals = arrivals + 1
        e.order = arrivals
        enemies[unit] = e
        -- someone who was just announced and comes back (out of nameplate range and in again) joins the card quietly:
        -- it is updated, not brought to the front or made anew (the "Same player again" wait)
        local held = ns.quiet("enemy:" .. e.name, "enemyAgain")
        note(("add %s %s held=%s wait=%s option=%s"):format(tostring(unit), e.name, tostring(held),
            tostring(ns.display("enemyAgain")), tostring(ns.option("enemies"))))
        render(ns.option("enemies") and not held)
    end

    local function remove(unit)
        if not enemies[unit] then note(("remove %s unknown"):format(tostring(unit))); return end
        note(("remove %s %s"):format(tostring(unit), enemies[unit].name))
        ns.touch("enemy:" .. enemies[unit].name) -- (the wait runs from when they were last here)
        enemies[unit] = nil
        render(false)
    end

    local function rescan()
        note("rescan")
        enemies = {}
        toast.dismiss("enemies")
        suppressed = inPvPInstance()
        for _, token in ipairs(plateTokens()) do add(token) end
    end

    ----------------------------------------------------------------------------
    -- PvP flag
    ----------------------------------------------------------------------------
    local function flagState()
        local flagged = UnitIsPVP and ns.readable(UnitIsPVP("player")) == true or false
        local running = flagged and IsPVPTimerRunning and ns.readable(IsPVPTimerRunning()) == true or false
        return flagged, running
    end
    local wasFlagged, wasRunning = flagState() -- the state now is not news

    local function flagIcon()
        local faction = UnitFactionGroup and ns.readable(UnitFactionGroup("player"))
        return faction == "Horde" and ICONS.flagHorde or faction == "Alliance" and ICONS.flagAlliance or ENEMY_ICON
    end

    local function checkFlag()
        local flagged, running = flagState()
        local quiet = inPvPInstance() or not ns.option("pvpFlag")
        if not quiet then
            if flagged and running and not wasRunning then
                local ms = GetPVPTimer and ns.readable(GetPVPTimer())
                if type(ms) == "number" and ms > 0 then
                    local function timeLeft(seconds)
                        return ns.line(ns.field("Wears Off In", ns.duration(seconds)), ns.hint("Unless you take part in PvP again"))
                    end
                    toast.info(ns.title("pvp flag wears off"), {
                        id = "pvpflag", option = "pvpFlag", icon = flagIcon(), countdown = true, duration = ms / 1000,
                        description = timeLeft(ms / 1000), describe = timeLeft,
                    })
                end
            elseif flagged and (not wasFlagged or (wasRunning and not running)) then
                toast.warning(ns.title("pvp flagged"), {
                    id = "pvpflag", option = "pvpFlag", icon = flagIcon(), duration = 5,
                    description = ns.hint("Enemy players can attack you"),
                })
            elseif not flagged and wasFlagged then
                toast.success(ns.title("no longer pvp flagged"), {
                    id = "pvpflag", option = "pvpFlag", icon = flagIcon(), duration = 4,
                })
            end
        end
        wasFlagged, wasRunning = flagged, running
    end

    ns.listen({
        NAME_PLATE_UNIT_ADDED = function(unit) add(unit) end,
        NAME_PLATE_UNIT_REMOVED = function(unit) remove(unit) end,
        UNIT_FACTION = function(unit)
            if unit == "player" then checkFlag(); return end
            local e = enemies[unit]
            if not e then return end
            local flagged = UnitIsPVP and ns.readable(UnitIsPVP(unit)) == true or false
            if flagged ~= e.flagged then e.flagged = flagged; render(false) end
        end,
        PLAYER_FLAGS_CHANGED = function(unit) if unit == "player" then checkFlag() end end,
        PLAYER_ENTERING_WORLD = function()
            rescan()
            wasFlagged, wasRunning = flagState() -- a zone change is not news either
        end,
    })
    -- switched on in the settings mid-session there is no PLAYER_ENTERING_WORLD to come: count who is on screen now
    if IsLoggedIn and IsLoggedIn() then rescan() end
end, {
    label = "PvP",
    description = "Enemy players near you, and your PvP flag. Enemies show only while enemy nameplates are on; "
        .. "stealthed players and players beyond nameplate range never show.",
    preview = function()
        local enemy = { name = "Gruntfoot", level = 12, class = "WARRIOR", guild = "Blood Oath", flagged = true }
        local icon, coords = ns.classIcon(enemy.class)
        toast.warning(ns.title("enemy player nearby"), {
            id = "preview:enemies", duration = 8, icon = icon or ENEMY_ICON, iconCoords = coords,
            iconColor = (ns.classColor(enemy.class)), description = describe(enemy),
        })
        toast.info(ns.title("pvp flag wears off"), {
            id = "preview:pvpflag", duration = 8, icon = ICONS.flagAlliance,
            description = ns.line(ns.field("Wears Off In", ns.duration(180)), ns.hint("Unless you take part in PvP again")),
        })
    end,
})
