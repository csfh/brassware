-- Offline test for Swatch's media contract: what Swatch.lua registers, the files on disk, and the names Atelier's
-- built-in presets and Tally's bar ask for. LibSharedMedia's Fetch(..., true) answers nil for a name that is not
-- registered, so a misspelt name or a missing file shows in the game only as a plain fallback; this is where it shows
-- instead.
--   lua5.1 brassware/scripts/tests/test_media.lua        (from anywhere; needs ls; the repositories sit side by side)
--
--   1. every font and texture Swatch.lua registers has its file in Swatch/Media
--   2. every file in Swatch/Media is registered (a texture the generators wrote that Swatch does not offer), or is one
--      Swatch.UI's own helpers draw (the soft shadow's pieces, which no other addon picks from a list)
--   3. every media name Atelier's built-in presets use is registered, as the media type it names (and a path a
--      preset value carries, if one ever does, is the one Swatch registered: the game looks files up by name)
--   4. every media name Tally's bar asks for (Tally.MEDIA) is registered, as the type it names
--   5. the same for Garrison's bars (Garrison.MEDIA)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local repo = here .. "/../../.."
local passed, failed = 0, 0

local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end

local function listing(dir)
    local names = {}
    local pipe = assert(io.popen('ls -1 "' .. dir .. '"'))
    for name in pipe:lines() do names[#names + 1] = name end
    pipe:close()
    return names
end

--------------------------------------------------------------------------------
-- Run Swatch.lua against a recording LibSharedMedia (no IsKnownFile: it registers everything it means to offer)
--------------------------------------------------------------------------------

local registered = {} -- media type -> name -> path
local order = {}      -- { type, name, path } as registered
local LSM = {
    MediaType = { FONT = "font", STATUSBAR = "statusbar", BACKGROUND = "background", BORDER = "border" },
    LOCALE_BIT_western = 1, LOCALE_BIT_ruRU = 2,
}
function LSM.Register(_, kind, name, path)
    registered[kind] = registered[kind] or {}
    registered[kind][name] = path
    order[#order + 1] = { kind, name, path }
end
function LSM.Fetch(_, kind, name) return registered[kind] and registered[kind][name] end
rawset(_G, "LibStub", function() return LSM end) -- what Swatch.lua reaches for
rawset(_G, "unpack", unpack or table.unpack)
assert(loadfile(repo .. "/swatch/src/Swatch.lua"))()
check(#order > 0, "Swatch.lua registers something")

-- "Interface\AddOns\Swatch\Media\Fonts\X.ttf" -> swatch/src/Media/Fonts/X.ttf
local function onDisk(path)
    local rest = path:match("^Interface\\AddOns\\Swatch\\(.+)$")
    return rest and (repo .. "/swatch/src/" .. rest:gsub("\\", "/")) or nil
end

--------------------------------------------------------------------------------
-- 1 and 2. Registered <-> files
--------------------------------------------------------------------------------

local registeredFile = {}
for _, entry in ipairs(order) do
    local kind, name, path = entry[1], entry[2], entry[3]
    local file = onDisk(path)
    check(file ~= nil, ("%s %q is registered under a path outside Swatch: %s"):format(kind, name, path))
    if file then
        registeredFile[file] = true
        local handle = io.open(file, "rb")
        check(handle ~= nil, ("%s %q is registered but its file is missing: %s"):format(kind, name, path))
        if handle then handle:close() end
    end
end

-- the files Swatch.UI's tokens name themselves (UI.lua, loaded on its own: it is pure data)
local uiFile = {}
local uiNs = {}
assert(loadfile(repo .. "/swatch/src/UI.lua"))("Swatch", uiNs)
for _, value in pairs(uiNs.UI) do
    local file = type(value) == "table" and type(value.file) == "string" and onDisk(value.file)
    if file then
        uiFile[file] = true
        local handle = io.open(file, "rb")
        check(handle ~= nil, ("Swatch.UI names a file that is missing: %s"):format(value.file))
        if handle then handle:close() end
    end
end
check(next(uiFile) ~= nil, "Swatch.UI names files of its own (the shadow's)")

for _, sub in ipairs({ { "Fonts", "%.ttf$" }, { "Textures", "%.tga$" } }) do
    local dir = repo .. "/swatch/src/Media/" .. sub[1]
    for _, name in ipairs(listing(dir)) do
        if name:find(sub[2]) then
            check(registeredFile[dir .. "/" .. name] or uiFile[dir .. "/" .. name],
                ("%s/%s is in Swatch but neither Swatch.lua registers it nor Swatch.UI uses it"):format(sub[1], name))
        end
    end
end

--------------------------------------------------------------------------------
-- 3. Atelier's built-in presets
--------------------------------------------------------------------------------

local ns = { lsm = function() return LSM end }
assert(loadfile(repo .. "/atelier/src/Catalog.lua"))("Atelier", ns)
assert(loadfile(repo .. "/atelier/src/Presets.lua"))("Atelier", ns)
check(#ns.Presets.BUILTIN > 0, "Atelier has built-in presets")

local function checkValue(preset, where, value)
    if type(value) ~= "table" or not value.media or not value.name then return end
    local path = LSM:Fetch(value.media, value.name)
    check(path ~= nil,
        ("preset %s, %s: %s %q is not registered by Swatch"):format(preset, where, value.media, value.name))
    if path and value.path then
        check(value.path == path, ("preset %s, %s: %q carries path %s, Swatch registers %s"):format(
            preset, where, value.name, value.path, path))
    end
end

for _, preset in ipairs(ns.Presets.BUILTIN) do
    for type, values in pairs(preset.types or {}) do
        for key, value in pairs(values) do checkValue(preset.name, "type " .. type .. "." .. key, value) end
    end
    for path, values in pairs(preset.elements or {}) do
        for key, value in pairs(values) do checkValue(preset.name, "element " .. path .. "." .. key, value) end
    end
end

--------------------------------------------------------------------------------
-- 4. Tally's bar
--------------------------------------------------------------------------------

local tallyEnv = setmetatable({}, { __index = _G })
tallyEnv._G = tallyEnv -- Tally.lua sets the global Tally; here it sets this one
local tallyChunk = assert(loadfile(repo .. "/tally/src/Tally.lua"))
setfenv(tallyChunk, tallyEnv)
local tally = {}
tallyChunk("Tally", tally)
local asked = 0
for kind, want in pairs(tally.MEDIA or {}) do
    asked = asked + 1
    check(LSM:Fetch(want[1], want[2]) ~= nil,
        ("Tally asks for %s %s %q, which Swatch does not register"):format(kind, want[1], want[2]))
end
check(asked >= 6, "Tally.MEDIA names the bar's six media (fill, face, border, gloss, spark, font)")

--------------------------------------------------------------------------------
-- 5. Garrison's bars
--------------------------------------------------------------------------------

local garrisonEnv = setmetatable({}, { __index = _G })
garrisonEnv._G = garrisonEnv -- Garrison.lua sets the global Garrison; here it sets this one
local garrisonChunk = assert(loadfile(repo .. "/garrison/src/Garrison.lua"))
setfenv(garrisonChunk, garrisonEnv)
local garrison = {}
garrisonChunk("Garrison", garrison)
asked = 0
for kind, want in pairs(garrison.MEDIA or {}) do
    asked = asked + 1
    check(LSM:Fetch(want[1], want[2]) ~= nil,
        ("Garrison asks for %s %s %q, which Swatch does not register"):format(kind, want[1], want[2]))
end
check(asked >= 6, "Garrison.MEDIA names the bars' six media (fill, face, border, gloss, spark, font)")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
