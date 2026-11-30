-- Tally: the status bar (experience, reputation, honor, gold per hour) in one bar you click through.
--   Tally.lua      this file: the namespace, the saved settings, the names of the media it asks Swatch for
--   Readings.lua   what each state says and which one shows (pure: no game calls; tools/test_readings.lua)
--   Build.lua      makes the bar's parts and draws a reading on them (Atelier's sample bar builds the same way)
--   Bar.lua        reads the game, lays the bar over the stock one, takes the clicks, keeps it up to date
--   Page.lua, Minimap.lua   the settings page and the minimap button (copies of Toaster's kit: see their headers)
--   Atelier.lua    offers the bar's parts to Atelier, if it is installed
-- Every file of the addon receives the same table as its second argument (`local _, Tally = ...`); it is also the
-- global `Tally`.

local _, Tally = ...
_G.Tally = Tally

-- The media the bar asks Swatch for, { LibSharedMedia type, name }. One table, so tools/ can check each is registered
-- (swatch/tools/test_media.lua) and nothing else spells these names.
Tally.MEDIA = {
    fill = { "statusbar", "Swatch Satin" },    -- greyscale: tinted per state
    face = { "background", "Swatch Inset" },   -- the dark trough behind the fill
    border = { "border", "Swatch Bevel" },     -- a backdrop edge, drawn at edgeSize 8
    gloss = { "swatchsheen", "Swatch Sheen" }, -- light and shade over the fill
    spark = { "swatchglint", "Swatch Glint" }, -- the glow on the fill's leading edge
    font = { "font", "Fira Sans Bold" },
}

-- The stock main container's size, for a bar that cannot read it (and for the samples in Atelier's studio).
Tally.DEFAULT_SIZE = { 571, 17 }

-- Saved in TallyDB. The gold session is not saved: it lives in memory and starts over with every login and /reload.
Tally.DEFAULTS = {
    enabled = { xp = true, reputation = true, honor = true, gold = true }, -- the page's switches
    goldStep = 10,                                                          -- gold per fill of the Gold bar
    last = "xp",                                                            -- the state the bar was left on
    minimap = { hide = false, angle = 290 }, -- (Toaster's button sits at 200, Atelier's at 245)
}

local function fill(into, from)
    for key, value in pairs(from) do
        if type(value) == "table" then
            if type(into[key]) ~= "table" then into[key] = {} end
            fill(into[key], value)
        elseif into[key] == nil then
            into[key] = value
        end
    end
end

-- The saved settings, with whatever is missing put in. Valid once the addon has loaded (ADDON_LOADED for "Tally").
function Tally.db()
    TallyDB = type(TallyDB) == "table" and TallyDB or {}
    fill(TallyDB, Tally.DEFAULTS)
    return TallyDB
end

-- Switch a state on or off. Not off if it is the last one on (the bar always has a state to show): false then.
function Tally.setEnabled(key, on)
    local enabled = Tally.db().enabled
    if not on then
        local others = 0
        for _, other in ipairs(Tally.Readings.KEYS) do
            if other ~= key and enabled[other] ~= false then others = others + 1 end
        end
        if others == 0 then return false end
    end
    enabled[key] = on and true or false
    return true
end

-- Every setting back to a fresh install's, in place (Bar.lua and the Readings hold this very table).
function Tally.resetSettings()
    local db = Tally.db()
    for key in pairs(db) do db[key] = nil end
    return Tally.db()
end

-- A value that may be secret (combat restrictions): nil when it is, so a reading can treat it as no data.
function Tally.readable(value)
    if issecretvalue and issecretvalue(value) then return nil end
    return value
end

-- One of the media above as a path, or nil if Swatch has not registered it (it registers only the files the client
-- knows, and the client learns of new files only at a restart): the bar then uses a plain Blizzard one.
function Tally.media(kind)
    local want = Tally.MEDIA[kind]
    local lsm = LibStub and LibStub("LibSharedMedia-3.0", true)
    return want and lsm and lsm:Fetch(want[1], want[2], true) or nil
end
