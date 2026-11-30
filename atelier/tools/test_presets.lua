-- Offline test for Atelier's preset comparison (Presets.equal), which decides whether the look "differs from the
-- chosen preset". Catalog.lua and Presets.lua loaded into a bare ns, with nothing else; Store is
-- stubbed to the two helpers Presets.equal uses.
--   lua5.1 test_presets.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local dir = here .. "/../Atelier/"
local passed, failed = 0, 0

local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end

-- as Store.lua's copy: a table (nil gives an empty one), copied all the way down
local function copy(t)
    local out = {}
    for k, v in pairs(t or {}) do
        if type(v) == "table" then out[k] = copy(v) else out[k] = v end
    end
    return out
end
local function equal(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do if not equal(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

local ns = { Store = { copy = copy, equal = equal } }
assert(loadfile(dir .. "/Catalog.lua"))("Atelier", ns)
assert(loadfile(dir .. "/Presets.lua"))("Atelier", ns)
local Presets = ns.Presets

-- every built-in against itself, and against a copy that carries the files its media values name
local function withFiles(look)
    local out = copy(look)
    local function add(values)
        for _, value in pairs(values) do
            if type(value) == "table" and value.media and value.name then
                value.path = "Interface\\AddOns\\Swatch\\Media\\Textures\\" .. value.name:gsub(" ", "-") .. ".tga"
            end
        end
    end
    for _, values in pairs(out.types or {}) do add(values) end
    for _, values in pairs(out.elements or {}) do add(values) end
    return out
end

local carried = 0
for _, preset in ipairs(Presets.BUILTIN) do
    check(Presets.equal(preset, preset), preset.name .. " equals itself")
    local saved = withFiles(preset)
    check(Presets.equal(saved, preset) and Presets.equal(preset, saved),
        preset.name .. " saved with its media files is still the built-in")
    if not equal(saved, preset) then carried = carried + 1 end
end
check(carried > 0, "the copies really do carry files the built-ins lack")

-- a built-in writes no file of its own for the tooltip's bar: the name is all it says
for _, preset in ipairs(Presets.BUILTIN) do
    for path, values in pairs(preset.elements) do
        for key, value in pairs(values) do
            check(type(value) ~= "table" or not value.path,
                ("%s, %s.%s carries a file path the game looks up from the name"):format(preset.name, path, key))
        end
    end
end

-- what still counts as a difference
local base = Presets.BUILTIN[1]
local function firstMedia(look)
    for _, group in ipairs({ look.types or {}, look.elements or {} }) do
        for _, values in pairs(group) do
            for _, value in pairs(values) do
                if type(value) == "table" and value.media and value.name then return value end
            end
        end
    end
end
local other = withFiles(base)
firstMedia(other).name = "Swatch Somewhere Else"
check(not Presets.equal(other, base), "a different media name is a different look")

local retyped = copy(base)
local media = firstMedia(retyped)
media.media = media.media .. "-other"
check(not Presets.equal(retyped, base), "a different media type is a different look")

local extra = copy(base)
extra.elements["Some.Frame.Texture"] = { alpha = 0.5 }
check(not Presets.equal(extra, base), "an extra override is a different look")

check(Presets.equal({}, { types = {}, elements = {} }), "nothing set equals nothing set")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
