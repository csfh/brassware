-- Offline test for Swatch's gallery window and minimap button (Gallery.lua, Minimap.lua) against a stub game, since the
-- game itself is not at hand. What it can show: the sections are right, nothing is built until the window is first
-- opened, the window draws every registered file once (a bar, a border, a glow, a font each as they should be), it
-- scrolls and clamps, the button remembers where it was dragged and whether it is hidden, and /swatch does what the
-- tooltip says. What it cannot: how it looks, or that the client accepts a call.
--   lua5.1 swatch/tools/test_gallery.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local addon = here .. "/../Swatch/"
local W = dofile(here .. "/world.lua")

local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end

local function countKind(registered, kind)
    local n = 0
    for _, entry in ipairs(registered) do if entry[1] == kind then n = n + 1 end end
    return n
end

--------------------------------------------------------------------------------
-- The sections (pure)
--------------------------------------------------------------------------------

local world = W.boot({}, addon)
local ns = world.ns
check(#ns.registered > 0, "Swatch.lua records what it registers in the namespace")
check(#ns.registered == #world.lsm, "it records exactly what it registered with LibSharedMedia")

local sections = ns.sections(ns.registered)
local keys = {}
for _, s in ipairs(sections) do keys[#keys + 1] = s.key end
check(table.concat(keys, ",") == "bars,backgrounds,borders,overlays,fonts", "sections in order: " .. table.concat(keys, ","))

local seen, total = {}, 0
for _, s in ipairs(sections) do
    for _, item in ipairs(s.items) do
        total = total + 1
        seen[item.name] = (seen[item.name] or 0) + 1
    end
end
check(total == #ns.registered, "every registered file lands in a section (" .. total .. " of " .. #ns.registered .. ")")
for name, n in pairs(seen) do check(n == 1, name .. " is listed once") end
check(#sections[1].items == countKind(ns.registered, "statusbar"), "the bars section holds every status bar")
check(#sections[3].items == countKind(ns.registered, "border"), "the borders section holds every border")
check(#sections[4].items == countKind(ns.registered, "swatchsheen") + countKind(ns.registered, "swatchglint"),
    "the overlays section holds the sheen and every glint")
check(#sections[5].items == countKind(ns.registered, "font"), "the fonts section holds every font")

check(#ns.sections({}) == 0 and #ns.sections(nil) == 0, "nothing registered, no sections")
local odd = ns.sections({ { "sound", "A sound", "x.ogg" }, { "font", "A font", "f.ttf" } })
check(#odd == 1 and odd[1].key == "fonts" and #odd[1].items == 1, "a media type the gallery does not draw is left out")
check(odd[1].items[1].name == "A font" and odd[1].items[1].path == "f.ttf", "an item carries its name and path")

check(ns.edgeSize("Swatch Thick") == 14 and ns.edgeSize("Swatch Frames") == 16 and ns.edgeSize("Swatch Bevel") == 8
    and ns.edgeSize("Swatch Thin") == 8, "border edge sizes are the ones Swatch.lua notes")
check(ns.edgeSize("Some Other Border") == 8, "a border that is not listed gets 8")

--------------------------------------------------------------------------------
-- Load and login: only the button, nothing else
--------------------------------------------------------------------------------

world = W.boot({}, addon)
ns = world.ns
check(#world.frames == 1, "loading the files builds only the event frame (the window is built on first open)")
check(world.named("SwatchGallery") == nil, "no window before it is opened")
world.boot()
local button = world.named("SwatchMinimapButton")
check(button ~= nil and button.shown, "the minimap button is made and shown when Swatch has loaded")
check(world.named("SwatchGallery") == nil, "loading Swatch still builds no window")
check(type(world.env.SwatchDB) == "table" and type(world.env.SwatchDB.minimap) == "table",
    "SwatchDB.minimap exists once the button does")
local texturePaths = {}
for _, o in ipairs(world.all("texture")) do
    local call = W.last(o, "SetTexture")
    if call then texturePaths[call[1]] = true end
end
check(texturePaths["Interface\\AddOns\\Swatch\\Media\\Swatch"], "the button shows Swatch's own icon")
check(W.last(button, "SetPoint") and W.last(button, "SetPoint")[1] == "CENTER", "the button is placed on the rim")

--------------------------------------------------------------------------------
-- Click: opens, closes, reopens the same window
--------------------------------------------------------------------------------

local onClick = button.scripts.OnClick
onClick(button, "LeftButton")
local gallery = world.named("SwatchGallery")
check(gallery ~= nil and gallery.shown, "a click opens the gallery")
local specials = 0
for _, name in ipairs(world.env.UISpecialFrames) do if name == "SwatchGallery" then specials = specials + 1 end end
check(specials == 1, "the window is a special frame once, so Escape closes it")
check(gallery.template == "BackdropTemplate", "the window is made with a backdrop template")
check(W.last(gallery, "SetFrameStrata")[1] == "DIALOG", "the window sits in the dialog strata")
onClick(button, "LeftButton")
check(gallery.shown == false, "a second click closes it")
onClick(button, "LeftButton")
check(gallery.shown == true, "a third click opens it again")
local windows = 0
for _, f in ipairs(world.frames) do if f.name == "SwatchGallery" then windows = windows + 1 end end
check(windows == 1, "the window is built once, not on every click")

--------------------------------------------------------------------------------
-- What the window draws
--------------------------------------------------------------------------------

local registered = ns.registered
local bars = world.all("StatusBar")
check(#bars == countKind(registered, "statusbar"), "one status bar sample per registered bar (" .. #bars .. ")")
local barPaths = {}
for _, bar in ipairs(bars) do
    local call = W.last(bar, "SetStatusBarTexture")
    barPaths[call and call[1] or "?"] = true
    check(W.count(bar, "SetStatusBarColor") == 1, "a bar sample is tinted, the textures are greyscale")
    check(W.last(bar, "SetValue")[1] > 0 and W.last(bar, "SetValue")[1] < 1, "a bar sample is part filled")
end
for _, entry in ipairs(registered) do
    if entry[1] == "statusbar" then check(barPaths[entry[3]], "the bar " .. entry[2] .. " is drawn with its own file") end
end

local borderFrames = world.all("Frame", function(o) return o.template == "BackdropTemplate" and rawget(o, "name") == nil end)
check(#borderFrames == countKind(registered, "border"), "one border sample per registered border (" .. #borderFrames .. ")")
for _, entry in ipairs(registered) do
    if entry[1] == "border" then
        local found
        for _, f in ipairs(borderFrames) do
            local call = W.last(f, "SetBackdrop")
            if call and call[1].edgeFile == entry[3] then
                found = call[1]
            end
        end
        check(found ~= nil, "the border " .. entry[2] .. " is drawn with its own file")
        check(found and found.edgeSize == ns.edgeSize(entry[2]), "the border " .. entry[2] .. " is drawn at its edge size")
    end
end

local glows = 0
for _, o in ipairs(world.all("texture")) do
    local blend = W.last(o, "SetBlendMode")
    if blend and blend[1] == "ADD" then
        glows = glows + 1
        check(W.last(o, "SetVertexColor") ~= nil, "a glow is tinted")
    end
end
check(glows == countKind(registered, "swatchglint"), "every glint is drawn additively (" .. glows .. ")")
local sheenPaths = 0
for _, o in ipairs(world.all("texture")) do
    local call = W.last(o, "SetTexture")
    if call then
        for _, entry in ipairs(registered) do
            if entry[1] == "swatchsheen" and call[1] == entry[3] then sheenPaths = sheenPaths + 1 end
        end
    end
end
check(sheenPaths == countKind(registered, "swatchsheen"), "the sheen is drawn from its own file")

local fontPaths, fontStrings = {}, 0
for _, o in ipairs(world.all("fontstring")) do
    local call = W.last(o, "SetFont")
    if call then fontStrings = fontStrings + 1; fontPaths[call[1]] = call end
end
check(fontStrings == countKind(registered, "font"), "one font sample per registered font (" .. fontStrings .. ")")
for _, entry in ipairs(registered) do
    if entry[1] == "font" then
        check(fontPaths[entry[3]] ~= nil, "the font " .. entry[2] .. " is drawn in itself")
        check(fontPaths[entry[3]] and fontPaths[entry[3]][2] == 14, "the font " .. entry[2] .. " is drawn at 14")
    end
end
local headings = {}
for _, o in ipairs(world.all("fontstring")) do
    for _, s in ipairs(sections) do if rawget(o, "text") == s.title then headings[s.key] = true end end
end
for _, s in ipairs(sections) do check(headings[s.key], "the heading " .. s.title .. " is drawn") end

--------------------------------------------------------------------------------
-- Scrolling
--------------------------------------------------------------------------------

local scrolls = world.all("ScrollFrame")
check(#scrolls == 1, "one scroll frame")
local scroll = scrolls[1]
local child = W.last(scroll, "SetScrollChild")[1]
check(child ~= nil and W.last(child, "SetWidth")[1] > 0, "the scroll child has a width of its own")
check(W.last(child, "SetHeight")[1] > 100, "the scroll child is as tall as its rows (" .. W.last(child, "SetHeight")[1] .. ")")
scroll.range = 100
scroll.scripts.OnMouseWheel(scroll, -1)
check(scroll.scroll == 48, "the wheel scrolls down a step")
for _ = 1, 10 do scroll.scripts.OnMouseWheel(scroll, -1) end
check(scroll.scroll == 100, "scrolling down stops at the end of the range")
for _ = 1, 10 do scroll.scripts.OnMouseWheel(scroll, 1) end
check(scroll.scroll == 0, "scrolling up stops at the top")
scroll.range = 0
scroll.scripts.OnMouseWheel(scroll, -1)
check(scroll.scroll == 0, "a window that fits does not scroll")

local close
for _, o in ipairs(world.all("Button")) do if o.parent == gallery and o.scripts.OnClick then close = o end end
check(close ~= nil, "the window has a close button")
close.scripts.OnClick(close)
check(gallery.shown == false, "the close button hides the window")

gallery.scripts.OnDragStart(gallery)
check(W.count(gallery, "StartMoving") == 1, "dragging the window moves it")
gallery.scripts.OnDragStop(gallery)
check(W.count(gallery, "StopMovingOrSizing") == 1, "letting go stops it")

--------------------------------------------------------------------------------
-- The button: drag, tooltip, hiding
--------------------------------------------------------------------------------

world = W.boot({ cursor = { 100, 200 } }, addon) -- straight above the minimap's centre (100, 100)
ns = world.ns
world.boot()
button = world.named("SwatchMinimapButton")
button.scripts.OnDragStart(button)
check(button.scripts.OnUpdate ~= nil, "dragging follows the cursor")
button.scripts.OnUpdate(button)
check(math.abs(world.env.SwatchDB.minimap.angle - 90) < 0.001, "the button's angle is where the cursor is (90)")
button.scripts.OnDragStop(button)
check(button.scripts.OnUpdate == nil, "letting go stops following")
local point = W.last(button, "SetPoint")
-- SetPoint("CENTER", Minimap, "CENTER", x, y): half the minimap's 140 plus the 5 of rim, straight up
check(point[1] == "CENTER" and math.abs(point[4]) < 0.001 and math.abs(point[5] - 75) < 0.001,
    "the button sits on the rim straight above the centre")

button.scripts.OnEnter(button)
local tip = world.env.GameTooltip
check(W.last(tip, "SetText")[1] == "Swatch", "the tooltip names Swatch")
check(W.count(tip, "AddDoubleLine") == #ns.sections(ns.registered), "the tooltip counts each section")
check(W.last(tip, "AddDoubleLine")[1] == "Fonts" and W.last(tip, "AddDoubleLine")[2] == countKind(ns.registered, "font"),
    "the tooltip's last count is the fonts")
check(W.count(tip, "Show") == 1, "the tooltip is shown")
button.scripts.OnLeave(button)
check(W.count(tip, "Hide") >= 1, "leaving hides the tooltip")

local slash = world.env.SlashCmdList.SWATCH
check(world.env.SLASH_SWATCH1 == "/swatch" and type(slash) == "function", "/swatch is registered")
slash("")
check(world.named("SwatchGallery") ~= nil and world.named("SwatchGallery").shown, "/swatch opens the gallery")
slash("   ")
check(world.named("SwatchGallery").shown == false, "/swatch again closes it")
slash("minimap")
check(button.shown == false and world.env.SwatchDB.minimap.hide == true, "/swatch minimap hides the button")
check(world.printed[#world.printed]:find("hidden"), "and says so")
slash("MiniMap")
check(button.shown == true and not world.env.SwatchDB.minimap.hide, "/swatch minimap again brings it back")
check(world.printed[#world.printed]:find("shown"), "and says so")
check(world.named("SwatchGallery").shown == false, "toggling the button leaves the gallery alone")

-- Saved: hidden stays hidden, the angle stays where it was left
local saved = W.boot({ db = { minimap = { hide = true, angle = 33 } } }, addon)
saved.boot()
local savedButton = saved.named("SwatchMinimapButton")
check(savedButton ~= nil and savedButton.shown == false, "a button hidden last time starts hidden")
check(saved.env.SwatchDB.minimap.angle == 33, "and keeps its angle")
saved.env.SlashCmdList.SWATCH("minimap")
check(savedButton.shown == true and not saved.env.SwatchDB.minimap.hide, "/swatch minimap brings a hidden button back")

local junk = W.boot({ db = { minimap = "oops" } }, addon)
junk.boot()
check(junk.named("SwatchMinimapButton") ~= nil and type(junk.env.SwatchDB.minimap) == "table",
    "a damaged saved table is replaced, not an error")

--------------------------------------------------------------------------------
-- The client knows none of Swatch's files: the window says so
--------------------------------------------------------------------------------

local empty = W.boot({ knownFiles = false }, addon)
check(#empty.ns.registered == 0, "files the client does not know are not listed")
empty.boot()
empty.named("SwatchMinimapButton").scripts.OnClick(empty.named("SwatchMinimapButton"), "LeftButton")
check(empty.named("SwatchGallery") ~= nil and empty.named("SwatchGallery").shown, "the window still opens")
local said
for _, o in ipairs(empty.all("fontstring")) do local text = rawget(o, "text"); if text and text:find("registered nothing") then said = true end end
check(said, "and says Swatch registered nothing yet")
check(#empty.all("StatusBar") == 0, "and draws no samples")
empty.named("SwatchMinimapButton").scripts.OnEnter(empty.named("SwatchMinimapButton"))
check(W.count(empty.env.GameTooltip, "AddDoubleLine") == 0, "the tooltip has no counts to give")

--------------------------------------------------------------------------------
-- Another addon loading
--------------------------------------------------------------------------------

local other = W.boot({}, addon)
check(W.count(other.frames[1], "RegisterEvent") == 1 and W.last(other.frames[1], "RegisterEvent")[1] == "PLAYER_LOGIN",
    "the button waits for the login and nothing else (every addon is loaded by then, Brassware included)")
check(other.named("SwatchMinimapButton") == nil, "and is not made before it")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
