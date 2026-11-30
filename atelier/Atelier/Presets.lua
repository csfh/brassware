-- Presets: a preset is a whole look, { types, elements } (see Store.lua): choosing one shows exactly that look, and
-- None is the empty look (the stock interface).
--
-- `types` set properties on every element of a type at once (Types.lua): { healthBar = { barTexture = ..., barColor =
-- ... }, text = { fontFile = ..., fontOutline = ... } ... }. A value set on a type reaches every type under it, and the
-- nearest type wins: a font on "text" is every text's, unless "number" or "name" sets its own. Media are kept by name,
-- { media, name }, and a colour that follows a unit as { mode }: each element puts in its own file and unit. An
-- element's own override always wins over its types.
--
-- A new bar texture loses the colour Blizzard bakes into its own bar art, which is why the built-ins also say how the
-- bars are coloured: without that, the bars turn grey. For the same reason no preset touches the cast bar's fill: the
-- game swaps in a coloured atlas for each cast state and sets its colour to white.
--
-- Built-in presets set types, plus a few element overrides (the tooltip's health bar, the chat background). Yours
-- keep whatever you set.

local _, ns = ...
local Presets = {}
ns.Presets = Presets

--------------------------------------------------------------------------------
-- The built-ins
--------------------------------------------------------------------------------

local function rgb(r, g, b, a) return { r = r, g = g, b = b, a = a or 1 } end
local function font(name) return { media = "font", name = name } end
local function mode(m) return { mode = m } end -- a colour that follows each element's unit (Dynamic.lua)

-- a bar type: its texture (a status bar name) and colour
local function bars(texture, color)
    return { barTexture = { media = "statusbar", name = texture }, barColor = color }
end
-- the text type: its font and outline
local function text(name, outline) return { fontFile = font(name), fontOutline = outline } end
-- frame art: its tint and whether it is greyscale first
local function frameArt(color, desaturated) return { color = color, desaturated = desaturated } end

-- a Swatch status bar texture as an element override value ("Flat Bright": "Swatch Flat Bright"). Only the name: the
-- file is Swatch's to say (LibSharedMedia gives it, Store.lua mediaPath), and swatch/tools/test_media.lua checks the
-- name.
local function swatchBar(name)
    return { media = "statusbar", name = "Swatch " .. name }
end

-- The element overrides `list` describes, { { area, label, props } ... }: props go on every path of that catalog item.
local function overrides(list)
    local out = {}
    for _, entry in ipairs(list or {}) do
        local area, label, props = entry[1], entry[2], entry[3]
        local found
        for group, item in ns.Catalog.each() do
            if group.area == area and item.label == label then
                found = true
                for _, path in ipairs(item.paths) do
                    local own = out[path] or {}
                    for key, value in pairs(props) do own[key] = value end
                    out[path] = own
                end
            end
        end
        assert(found, "Atelier preset: no catalog item " .. area .. " / " .. label)
    end
    return out
end

local function builtin(name, types, list)
    return { name = name, builtin = true, types = types, elements = overrides(list) }
end

-- the tooltip's health bar in the preset's health texture
local function tooltipBar(name) return { "Tooltip", "Health Bar", { barTexture = swatchBar(name) } } end
-- the chat windows' background, recoloured (its opacity stays the game's: it fades it in and out)
local function chatBackground(r, g, b) return { "Chat", "Background", { color = rgb(r, g, b) } } end

Presets.BUILTIN = {
    -- the quiet default: smooth satin bars, class-coloured names
    builtin("Satin", { healthBar = bars("Swatch Satin", mode("class")), powerBar = bars("Swatch Satin", mode("power")),
        text = text("Fira Sans SemiBold", "OUTLINE"), number = { fontFile = font("Fira Sans Bold") },
        name = { textColor = mode("class") } }, { tooltipBar("Satin") }),
    -- brushed metal bars, frames turned to steel
    builtin("Brushed", { healthBar = bars("Swatch Brushed Bright", mode("class")),
        powerBar = bars("Swatch Brushed Bright", mode("power")), text = text("Fira Sans SemiBold", "OUTLINE"),
        number = { fontFile = font("Fira Sans Bold") }, name = { textColor = mode("class") },
        frameArt = frameArt(rgb(0.78, 0.78, 0.84), true) }, { tooltipBar("Brushed Bright") }),
    -- plain colour, health from green to red, no outlines, graphite frames
    builtin("Flat", { healthBar = bars("Swatch Flat Bright", mode("health")),
        powerBar = bars("Swatch Flat Bright", mode("power")), text = text("Inter Medium"),
        number = { fontFile = font("Inter Bold") }, frameArt = frameArt(rgb(0.42, 0.42, 0.45), true) },
        { tooltipBar("Flat Bright") }),
    -- dark mode: near-black frames, matte bars
    builtin("Obsidian", { healthBar = bars("Swatch Matte", mode("class")),
        powerBar = bars("Swatch Matte", mode("power")),
        text = text("Inter SemiBold", "OUTLINE"), number = { fontFile = font("Inter Bold") },
        name = { textColor = mode("class") }, frameArt = frameArt(rgb(0.16, 0.16, 0.19), true) },
        { tooltipBar("Matte") }),
    -- an old book: vellum bars, engraved gold names, parchment-tinted frames
    builtin("Lorekeeper", { healthBar = bars("Swatch Aged", rgb(0.33, 0.62, 0.25)),
        powerBar = bars("Swatch Aged", mode("power")), text = text("Alegreya Sans Medium", "OUTLINE"),
        number = { fontFile = font("Alegreya Sans Bold") },
        name = { fontFile = font("Cinzel Bold"), textColor = rgb(1.00, 0.82, 0.30) },
        frameArt = frameArt(rgb(1.00, 0.88, 0.68)) }, { tooltipBar("Aged") }),
    -- regal: velvet bars, gold frames and engraved names
    builtin("Gilded", { healthBar = bars("Swatch Velvet", mode("class")),
        powerBar = bars("Swatch Velvet", mode("power")),
        text = text("Fira Sans SemiBold", "OUTLINE"), number = { fontFile = font("Fira Sans Bold") },
        name = { fontFile = font("Cinzel Bold"), textColor = rgb(1.00, 0.86, 0.55) },
        frameArt = frameArt(rgb(1.00, 0.80, 0.42), true) }, { tooltipBar("Velvet") }),
    -- lit tubes in cyan and magenta, violet frames
    builtin("Neon", { healthBar = bars("Swatch Neon", rgb(0.10, 0.90, 1.00)),
        powerBar = bars("Swatch Neon", rgb(1.00, 0.20, 0.80)), text = text("Rajdhani SemiBold", "OUTLINE"),
        number = { fontFile = font("JetBrains Mono Bold") },
        name = { fontFile = font("Rajdhani Bold"), textColor = rgb(0.10, 0.90, 1.00) },
        frameArt = frameArt(rgb(0.45, 0.30, 0.75), true) }, { tooltipBar("Neon") }),
    -- a field display: machined bars, condensed type, olive frames, names by reaction
    builtin("Tactical", { healthBar = bars("Swatch Machined", mode("health")),
        powerBar = bars("Swatch Machined", mode("power")), text = text("Barlow Condensed SemiBold", "OUTLINE"),
        number = { fontFile = font("Barlow Condensed Bold") }, name = { textColor = mode("reaction") },
        frameArt = frameArt(rgb(0.55, 0.60, 0.45), true) }, { tooltipBar("Machined") }),
    -- a phosphor screen: scanlined green and amber bars, monospaced type, green-black chat
    builtin("Terminal", { healthBar = bars("Swatch Scanline", rgb(0.20, 1.00, 0.40)),
        powerBar = bars("Swatch Scanline", rgb(1.00, 0.70, 0.10)), text = text("Fira Mono Medium", "OUTLINE"),
        number = { fontFile = font("JetBrains Mono Bold") }, name = { textColor = rgb(0.20, 1.00, 0.40) },
        frameArt = frameArt(rgb(0.25, 0.45, 0.30), true) },
        { tooltipBar("Scanline"), chatBackground(0.00, 0.12, 0.04) }),
    -- glossy bars, cool silver frames
    builtin("Glass", { healthBar = bars("Swatch Glass", mode("class")), powerBar = bars("Swatch Glass", mode("power")),
        text = text("Inter SemiBold", "OUTLINE"), number = { fontFile = font("Inter Bold") },
        name = { textColor = mode("class") }, frameArt = frameArt(rgb(0.88, 0.90, 1.00), true) },
        { tooltipBar("Glass") }),
}

local function db() return AtelierDB end

-- Built-ins first, then yours by name.
function Presets.list()
    local list = {}
    for _, p in ipairs(Presets.BUILTIN) do list[#list + 1] = p end
    local own = {}
    for name, p in pairs(db() and db().presets or {}) do
        p.name = name
        own[#own + 1] = p
    end
    table.sort(own, function(a, b) return a.name:lower() < b.name:lower() end)
    for _, p in ipairs(own) do list[#list + 1] = p end
    return list
end

function Presets.get(name)
    if name == nil then return nil end
    for _, p in ipairs(Presets.list()) do if p.name == name then return p end end
end

local function fetch(media, name)
    local lsm = ns.lsm and ns.lsm()
    local path = lsm and name and lsm:Fetch(media, name, true)
    if type(path) == "string" and path ~= "" then return path end
end

-- The media a type value or element override value names, as (media type, name), or nil.
local function mediaOf(value)
    if type(value) == "table" and value.media and value.name then return value.media, value.name end
end

-- Whether every media file the preset names (in its types and its element overrides) is registered; the second value
-- lists the ones that are not.
function Presets.available(preset)
    local missing, seen = {}, {}
    local function check(media, name)
        if media and not seen[name] and not fetch(media, name) then
            seen[name] = true
            missing[#missing + 1] = name
        end
    end
    for _, values in pairs(preset.types or {}) do
        for _, value in pairs(values) do check(mediaOf(value)) end
    end
    for _, own in pairs(preset.elements or {}) do
        for _, value in pairs(own) do check(mediaOf(value)) end
    end
    return #missing == 0, missing
end

-- Whether an element override value can be shown now: a media file must be registered (a file the client does not
-- know yet would draw as a missing texture).
function Presets.usable(value)
    local media, name = mediaOf(value)
    return not media or fetch(media, name) ~= nil
end

-- A look with only what a preset keeps: the type values and the element overrides (a type with nothing set is left
-- out, so it compares equal to one never set).
local function clean(l)
    local types = {}
    for t, values in pairs(l and l.types or {}) do
        if next(values) then types[t] = ns.Store.copy(values) end
    end
    return { types = types, elements = ns.Store.copy(l and l.elements) }
end
Presets.clean = clean

-- A media value by what it names: the file it carries (Editor saves one, as a fallback) is looked up again from the
-- name on every apply, so a look saved with the file and a built-in written without it are the same look.
local function byName(value)
    if type(value) == "table" and value.media and value.name then
        return { media = value.media, name = value.name }
    end
    return value
end

local function allByName(groups)
    local out = {}
    for key, values in pairs(groups) do
        out[key] = {}
        for k, value in pairs(values) do out[key][k] = byName(value) end
    end
    return out
end

-- Whether two looks are the same.
function Presets.equal(a, b)
    a, b = clean(a), clean(b)
    return ns.Store.equal(allByName(a.types), allByName(b.types))
        and ns.Store.equal(allByName(a.elements), allByName(b.elements))
end

--------------------------------------------------------------------------------
-- Choosing
--------------------------------------------------------------------------------

-- The preset chosen (nil: None).
function Presets.selected() return Presets.get(db() and db().preset) end

-- Whether the look differs from the chosen preset (with None: whether anything is set at all).
function Presets.edited()
    local l = ns.Store.look()
    if not l then return false end
    return not Presets.equal(l, Presets.selected() or {})
end

-- Show a preset (nil: None). Whatever was set and not saved is gone.
function Presets.select(name)
    local p = Presets.get(name)
    db().preset = p and p.name or nil
    ns.Store.setLook(clean(p))
end

--------------------------------------------------------------------------------
-- Your own presets, in AtelierDB.presets[name] = { types, elements }
--------------------------------------------------------------------------------

local function trim(name)
    if type(name) ~= "string" then return nil end
    name = name:gsub("^%s+", ""):gsub("%s+$", "")
    if name ~= "" then return name end
end

-- Save a look as a new preset of yours, and choose it. A name already taken (built-in or yours) is refused.
function Presets.save(name, l)
    name = trim(name)
    if not name then return false, "a preset needs a name" end
    if Presets.get(name) then return false, "a preset named " .. name .. " exists; choose another name" end
    db().presets = db().presets or {}
    db().presets[name] = clean(l)
    db().preset = name
    return true, name
end

-- Replace one of yours with a look. Built-ins cannot be changed.
function Presets.overwrite(name, l)
    local presets = db().presets or {}
    if not presets[name] then return false, "only your own presets can be saved over" end
    presets[name] = clean(l)
    return true, name
end

-- Rename one of yours (what it sets stays as it is).
function Presets.rename(old, new)
    local presets = db().presets or {}
    if not presets[old] then return false, "only your own presets can be renamed" end
    new = trim(new)
    if not new then return false, "a preset needs a name" end
    if Presets.get(new) then return false, "a preset named " .. new .. " exists; choose another name" end
    presets[new], presets[old] = presets[old], nil
    if db().preset == old then db().preset = new end
    return true, new
end

-- A copy of any preset (built-in or yours) as a new one of yours, under a free name. It is not chosen, and the look on
-- screen is not touched.
function Presets.duplicate(name)
    local p = Presets.get(name)
    if not p then return false, "no such preset" end
    local copy = Presets.freeName(p.name .. " copy")
    db().presets = db().presets or {}
    db().presets[copy] = clean(p)
    return true, copy
end

-- Delete one of yours. If it was chosen, the look stays as it is, under None.
function Presets.delete(name)
    local presets = db().presets or {}
    if not presets[name] then return false end
    presets[name] = nil
    if db().preset == name then db().preset = nil end
    return true
end

-- A name not taken yet: "Brushed copy", "Brushed copy 2" ...
function Presets.freeName(base)
    local name, n = base, 1
    while Presets.get(name) do
        n = n + 1
        name = base .. " " .. n
    end
    return name
end
