-- Contract test: an addon on Swatch's Views keeps only models and controllers. "Swatch has Views; the addon has
-- Controllers and Models": every bar, page, button and chat line it shows is a Swatch.Views component, and the Views draw
-- with Swatch.UI's tokens only (swatch/tools/test_views_lint.lua). This reads the addon's source (swatch/tools/lex.lua:
-- comments left out, strings read as strings) and fails on:
--   1. a capitalised method called with a colon that is neither a View's (documented in Swatch's ViewKit docs) nor one
--      of RegisterEvent, UnregisterEvent, SetScript, Show, Hide on the addon's own plain frames, in the files allowed
--      them. That is every drawing call (SetPoint, CreateTexture, SetTextColor, SetBackdrop, AddLine ...) without a list
--      of them to keep. And a capitalised method called on a global (PlayerFrame:Hide(), GarrisonFrame:SetScale(2)):
--      the receiver must be something the file declares (a local, a parameter, self) or a field of one (Garrison.stack).
--      Lower-case methods (a string's :format, the addon's own tracker:update) and dot reads of the game's data
--      (C_PvP.GetActiveMatchState, Enum.PvPMatchState) are its models' and controllers' business.
--   2. CreateFrame other than exactly CreateFrame("Frame") (an invisible frame for events or a poll), or outside the
--      files allowed it
--   3. a global the game draws with or prints to: GameTooltip, print, UIParent, Minimap, Settings, LibStub,
--      STANDARD_TEXT_FONT, and the ways round the rest: getglobal, getfenv, setfenv, loadstring, rawset (which would get
--      past Swatch's seals), and _G but for the addon's own namespace (_G.Garrison = ...)
--   4. Swatch.UI (a token is a View's to use), and Swatch.Views.<name> for a View that is not there
--   5. a style value in a string: markup (|c, |r, |T, |A), a path (Interface\...), a font object (GameFont...), a sign a
--      View writes (Glyph*: "≤"), or any value a token holds (a strata, a blend, a template, an art file ...), but anchor
--      points, token names and one character ("<" is GlyphAtMostPlain's, and a dump's "<table>" too)
--   6. an option a View or a View's method does not take, in a table written at the call (Views.BarStack{ ... },
--      page:Check{ ... }): the static side of the Views' own check, which raises in the game
--   7. a toc without `## Dependencies: Swatch`, or with a file this cannot read (an .xml, a file in a folder)
--   8. where a View sits or how big it is, written by the addon: a literal for point, rel, x, y, scale, width or angle in
--      the layout and minimap tables (DEFAULTS' or written into the saved ones), or a number handed to :SetScale or
--      :SetWidth. The Views start from their tokens and the user moves them; the models keep their own numbers.
-- The rules are per addon (RULES), so an addon joins by adding its entry once it is on the Views.
--   lua5.1 brassware/scripts/tests/test_mvc.lua        (from anywhere; the repositories sit side by side)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local repo = here .. "/../../.."
local lex = dofile(repo .. "/swatch/tools/lex.lua")

local passed, failed = 0, 0
local function check(ok, what) if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end end

-- the addons on the Views, and the files of theirs that may make their own (plain) frames
local RULES = {
    garrison = { addon = "Garrison", frameFiles = { ["Sources.lua"] = true } },
}

--------------------------------------------------------------------------------
-- Swatch: its tokens and its Views, as the game would load them
--------------------------------------------------------------------------------

local env = { string = string, math = math, setmetatable = setmetatable, rawget = rawget, type = type, pairs = pairs,
    ipairs = ipairs, tostring = tostring, tonumber = tonumber, error = error, pcall = pcall, unpack = unpack }
env._G = env
local ns = { registered = {} }
for line in io.lines(repo .. "/swatch/src/Swatch.toc") do
    local file = line:match("^([%w_]+%.lua)%s*$")
    if file and (file == "UI.lua" or file == "UIKit.lua" or file:find("^View")) then
        local chunk = assert(loadfile(repo .. "/swatch/src/" .. file))
        setfenv(chunk, env)
        chunk("Swatch", ns)
    end
end
local store = ns.uiStore

-- the Views: their names, their options, their methods and the options those take
local VIEWS, METHODS, METHOD_OPTIONS = {}, {}, {}
for _, doc in ipairs(ns.viewDocs) do
    local options = {}
    for _, o in ipairs(doc.options) do options[o[1]] = true end
    VIEWS[doc.name] = options
    for _, m in ipairs(doc.methods) do
        METHODS[m.name] = true
        if m.options then
            local takes = {}
            for _, o in ipairs(m.options) do takes[o[1]] = true end
            METHOD_OPTIONS[m.name] = takes
        end
    end
end
check(VIEWS.BarStack and VIEWS.SettingsPage and VIEWS.MinimapButton and VIEWS.Chat, "Swatch's Views are documented")

local FRAME_METHODS = { RegisterEvent = true, UnregisterEvent = true, SetScript = true, Show = true, Hide = true }
local BANNED = { GameTooltip = true, print = true, UIParent = true, Minimap = true, Settings = true, LibStub = true,
    STANDARD_TEXT_FONT = true, getglobal = true, getfenv = true, setfenv = true, loadstring = true, rawset = true }
local LAYOUT_KEYS = { point = true, rel = true, x = true, y = true, scale = true, width = true, angle = true }
local LAYOUT_TABLES = { layout = true, minimap = true } -- (the tables of the addon's the Views keep their place in)
local ANCHORS = { TOPLEFT = true, TOP = true, TOPRIGHT = true, LEFT = true, CENTER = true, RIGHT = true,
    BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true }

-- the style values the tokens hold (as swatch/tools/test_views_lint.lua derives them), but for one-character ones: "<"
-- is GlyphAtMostPlain's, and a dump's "<table>" too, so a single character tells nothing (the Views' lint keeps them)
local styleValues, glyphs = {}, {} -- (a glyph a View writes, such as "at most", anywhere in a string)
for key, v in pairs(store) do
    if type(v) == "string" then
        if #v > 1 and not ANCHORS[v] and rawget(store, v) == nil then styleValues[v] = key end
        if key:find("^Glyph") and #v > 1 then glyphs[v] = key end
    elseif type(v) == "table" then
        -- (an art file; not a slider's format: "%d%%" is any addon's text)
        if type(v.file) == "string" then styleValues[v.file] = key end
    end
end

--------------------------------------------------------------------------------
-- The lint
--------------------------------------------------------------------------------

-- the top-level keys of the table that opens at tokens[i] ("{"), with their tokens
local function keysOf(tokens, i)
    local keys, depth = {}, 0
    for j = i, #tokens do
        local t = tokens[j]
        if t.type == "op" and (t.value == "{" or t.value == "(" or t.value == "[") then
            depth = depth + 1
        elseif t.type == "op" and (t.value == "}" or t.value == ")" or t.value == "]") then
            depth = depth - 1
            if depth == 0 then break end
        elseif depth == 1 and t.type == "name" and tokens[j + 1] and tokens[j + 1].value == "="
            and tokens[j - 1] and (tokens[j - 1].value == "{" or tokens[j - 1].value == ",") then
            keys[#keys + 1] = t
        end
    end
    return keys
end

-- The problems in one file of an addon, as a list of words. rule: RULES' entry; file: its name.
local function lint(text, where, rule, file)
    local problems = {}
    local function bad(t, what) problems[#problems + 1] = ("%s:%d: %s"):format(where, t.line, what) end
    local tokens = lex(text)
    local aliases = {} -- locals set to Swatch.Views
    -- every name the file declares: locals, parameters, loop variables, and self (a method's receiver must be one, or a
    -- field of one; anything else is a global, and a global's frame is not the addon's)
    local declared = { self = true }
    for j, d in ipairs(tokens) do
        if d.value == "local" or d.value == "for" then
            local k = j + 1
            if tokens[k] and tokens[k].value == "function" then k = k + 1 end
            while tokens[k] and (tokens[k].type == "name" or tokens[k].value == ",") do
                if tokens[k].type == "name" then declared[tokens[k].value] = true end
                k = k + 1
            end
        elseif d.value == "function" then
            local k = j + 1
            while tokens[k] and tokens[k].value ~= "(" do k = k + 1 end
            k = k + 1
            while tokens[k] and tokens[k].value ~= ")" do
                if tokens[k].type == "name" then declared[tokens[k].value] = true end
                k = k + 1
            end
        end
    end
    -- the open brackets, each with the key a table is the value of ({ layout = { ... } })
    local open = {}
    -- the layout key a literal at tokens[i] is the value of, in a layout or minimap table, or nil
    local function layoutLiteral(i)
        local k = (tokens[i - 1] and tokens[i - 1].value == "-") and i - 2 or i - 1
        local eq, key = tokens[k], tokens[k - 1]
        if not (eq and eq.value == "=" and key and key.type == "name" and LAYOUT_KEYS[key.value]) then return nil end
        local top = open[#open]
        if top and top.key and LAYOUT_TABLES[top.key] and tokens[k - 2]
            and (tokens[k - 2].value == "{" or tokens[k - 2].value == ",") then
            return key.value
        end
        if tokens[k - 2] and tokens[k - 2].value == "." and tokens[k - 3] and LAYOUT_TABLES[tokens[k - 3].value] then
            return key.value
        end
    end
    for i, t in ipairs(tokens) do
        local before, after = tokens[i - 1], tokens[i + 1]
        local dotted = before and (before.value == "." or before.value == ":")
        if t.type == "op" and (t.value == "{" or t.value == "(" or t.value == "[") then
            open[#open + 1] = { key = t.value == "{" and before and before.value == "=" and tokens[i - 2]
                and tokens[i - 2].type == "name" and tokens[i - 2].value or nil }
        elseif t.type == "op" and (t.value == "}" or t.value == ")" or t.value == "]") then
            open[#open] = nil
        end
        -- 8. where a View sits, written by the addon
        if (t.type == "number" or t.type == "string") and layoutLiteral(i) then
            bad(t, ("%s = %s: where a View sits starts from its tokens"):format(layoutLiteral(i), tostring(t.value)))
        end
        if t.type == "number" and before and before.value == "(" and tokens[i - 2]
            and (tokens[i - 2].value == "SetScale" or tokens[i - 2].value == "SetWidth")
            and tokens[i - 3] and tokens[i - 3].value == ":" then
            bad(t, (":%s(%s): a size is the user's or a token's"):format(tokens[i - 2].value, tostring(t.value)))
        end
        if t.type == "name" and before and before.value == ":" and t.value:find("^%u") then
            -- 1. a capitalised method
            local frameMethod = FRAME_METHODS[t.value] and rule.frameFiles[file]
            local receiver, beyond = tokens[i - 2], tokens[i - 3]
            if receiver and receiver.type == "name" and not declared[receiver.value]
                and not (beyond and (beyond.value == "." or beyond.value == ":")) then
                bad(t, ("%s:%s: %s is a global, and a global's frame is not the addon's"):format(receiver.value, t.value,
                    receiver.value))
            elseif not (METHODS[t.value] or frameMethod) then
                bad(t, (":%s, which is no View's method%s"):format(t.value,
                    FRAME_METHODS[t.value] and " (and this file may make no frames of its own)" or ": the Views draw"))
            end
            -- 6. a method's options, written at the call
            if METHOD_OPTIONS[t.value] and after and after.value == "{" then
                for _, key in ipairs(keysOf(tokens, i + 1)) do
                    if not METHOD_OPTIONS[t.value][key.value] then bad(key, (":%s takes no option %s"):format(t.value, key.value)) end
                end
            end
        elseif t.type == "name" and not dotted then
            if t.value == "CreateFrame" then
                -- 2. only a plain frame, only where allowed
                local a, b, c = tokens[i + 1], tokens[i + 2], tokens[i + 3]
                local plain = a and a.value == "(" and b and b.type == "string" and b.value == "Frame" and c and c.value == ")"
                if not plain then bad(t, "CreateFrame other than CreateFrame(\"Frame\"): a frame that shows is a View's") end
                if not rule.frameFiles[file] then bad(t, "CreateFrame in a file that may make no frames") end
            elseif BANNED[t.value] then
                bad(t, t.value .. ": the game's drawing or printing is the Views'")
            elseif t.value == "_G" then
                local ok = after and after.value == "." and tokens[i + 2] and tokens[i + 2].value == rule.addon
                if not ok then bad(t, "_G, but for the addon's own namespace") end
            elseif t.value == "Swatch" then
                -- 4. Swatch.Views.<a View>, or Swatch.Views kept in a local
                local v1, v2, v3, v4 = tokens[i + 1], tokens[i + 2], tokens[i + 3], tokens[i + 4]
                if not (v1 and v1.value == "." and v2 and v2.value == "Views") then
                    bad(t, "Swatch." .. tostring(v2 and v2.value) .. ": only Swatch.Views is the addon's")
                elseif v3 and v3.value == "." then
                    if not (v4 and VIEWS[v4.value]) then bad(t, "Swatch.Views." .. tostring(v4 and v4.value) .. ", which is no View") end
                elseif before and before.value == "=" and tokens[i - 2] and tokens[i - 2].type == "name"
                    and tokens[i - 3] and tokens[i - 3].value == "local" then
                    aliases[tokens[i - 2].value] = true
                else
                    bad(t, "Swatch.Views kept other than in a local")
                end
            elseif aliases[t.value] and after and after.value == "." then
                local v = tokens[i + 2]
                if not (v and VIEWS[v.value]) then bad(t, t.value .. "." .. tostring(v and v.value) .. ", which is no View") end
            end
            -- 6. a View's options, written at the call (Swatch.Views.X{ or Views.X{)
        elseif t.type == "name" and dotted and VIEWS[t.value] and after and after.value == "{" then
            for _, key in ipairs(keysOf(tokens, i + 1)) do
                if not VIEWS[t.value][key.value] then bad(key, ("Views.%s takes no option %s"):format(t.value, key.value)) end
            end
        elseif t.type == "string" then
            -- 5. a style value
            local s = t.value
            if styleValues[s] then bad(t, ("the string %q, which is %s's value: a look is a View's"):format(s, styleValues[s])) end
            if s:find("|[cCrRtTaA]") then bad(t, ("the markup in %q: colours, textures and atlases are a View's"):format(s)) end
            if s:find("Interface[\\/]") then bad(t, ("the path %q: art is a View's"):format(s)) end
            if s:find("^GameFont") then bad(t, ("the font object %q: fonts are a View's"):format(s)) end
            for glyph, key in pairs(glyphs) do
                if s:find(glyph, 1, true) then bad(t, ("%s's sign in %q: the View writes it"):format(key, s)) end
            end
        end
    end
    return problems
end

local function read(path)
    local handle = io.open(path, "r")
    if not handle then return nil end
    local text = handle:read("*a")
    handle:close()
    return text
end

--------------------------------------------------------------------------------
-- The addons on the Views
--------------------------------------------------------------------------------

for dir, rule in pairs(RULES) do
    local srcDir = repo .. "/" .. dir .. "/src/"
    local toc = read(srcDir .. rule.addon .. ".toc") or ""
    local deps = toc:match("\n## Dependencies:([^\n]*)") or toc:match("\n## RequiredDeps:([^\n]*)") or ""
    check(deps:find("%f[%w]Swatch%f[%W]") ~= nil, rule.addon .. "'s toc declares ## Dependencies: Swatch")
    local files = 0
    for line in toc:gmatch("[^\r\n]+") do
        local file = line:match("^([%w_]+%.lua)%s*$")
        if not file and not line:find("^%s*$") and not line:find("^%s*#") then
            check(false, ("%s's toc lists %q, which this cannot read (only flat .lua files: no .xml, no folders)"):format(
                rule.addon, line))
        end
        if file then
            files = files + 1
            local problems = lint(read(srcDir .. file) or "", dir .. "/src/" .. file, rule, file)
            for _, problem in ipairs(problems) do print("  " .. problem) end
            check(#problems == 0, ("%s/%s: models and controllers only (%d problems)"):format(dir, file, #problems))
        end
    end
    check(files > 0, rule.addon .. "'s toc lists its files")
end

--------------------------------------------------------------------------------
-- The lint itself: what it must catch, and what it must let be
--------------------------------------------------------------------------------

local rule = RULES.garrison
local CATCHES = {
    { "a drawing call", "local frame; frame:SetPoint(\"TOP\", 0, 0)" },
    { "a texture made", "local f; local t = f:CreateTexture(nil, \"ARTWORK\")" },
    { "a frame that shows", "local b = CreateFrame(\"Button\", nil, parent)" },
    { "a named frame", "local f = CreateFrame(\"Frame\", \"GarrisonThing\")" },
    { "a token read", "local c = Swatch.UI.TextMuted" },
    { "a View that is not there", "local x = Swatch.Views.Gauge{ owner = \"Garrison\" }" },
    { "a View's option that is not there", "Swatch.Views.Chat{ owner = \"Garrison\", color = \"red\" }" },
    { "a method's option that is not there", "local page; page:Check{ text = \"x\", get = g, set = s, width = 2 }" },
    { "a tooltip", "GameTooltip:AddLine(\"x\")" },
    { "a print", "print(\"hello\")" },
    { "a colour code", "local chat; chat:Say(\"|cff00ff00green|r\")" },
    { "an art path", "local icon = \"Interface\\\\AddOns\\\\Garrison\\\\Media\\\\Garrison\"" },
    { "a strata", "local strata = \"MEDIUM\"" },
    { "a font object", "local f = \"GameFontHighlight\"" },
    { "the at-most sign (the View puts it before an upper limit)", "bar.text = \"\\226\\137\\164 \" .. mmss(left)" },
    { "the global table", "local p = _G[\"UIParent\"]" },
    { "a frame method in a file that may make no frames", "local driver; driver:SetScript(\"OnUpdate\", f)", "Display.lua" },
    { "a game frame hidden", "PlayerFrame:Hide()" },
    { "a game frame's size, under a View method's name", "ObjectiveTrackerFrame:SetScale(0.8)" },
    { "the View's own frame, by its global name", "GarrisonFrame:SetScale(1.5)" },
    { "a place written into DEFAULTS", "Garrison.DEFAULTS = { layout = { width = 240, y = -190 }, minimap = { angle = 20 } }" },
    { "a point written into the saved layout", "Garrison.db().layout.point = \"CENTER\"" },
    { "an angle written into the saved minimap table", "db.minimap.angle = 20" },
    { "a size handed to a View", "local stack; stack:SetWidth(240)" },
    { "a texture in the words", "local chat; chat:Say(\"|T136243:0|t ready\")" },
    { "an atlas in the words", "local page; page:Check{ text = \"|A:poi-horde:16:16|a Lock\", get = g, set = s }" },
    { "the environment", "local p = getfenv(0).UIParent" },
    { "a write past the seal", "local V = Swatch.Views; rawset(V, \"Chat\", fake)" },
}
for _, case in ipairs(CATCHES) do
    check(#lint(case[2], "planted", rule, case[3] or "Sources.lua") > 0, "the lint catches " .. case[1] .. ": " .. case[2])
end

local LETS_BE = {
    { "reading the game's data", "local s = C_PvP.GetActiveMatchState(); local e = Enum.PvPMatchState.Engaged" },
    { "the addon's own modules", "local bars = Garrison.Tracker.sample(); local d = Zones.DEFS.av" },
    { "a string's methods", "local t = (\"%d  %d\"):format(a, b); msg = msg:lower():match(\"^%s*(.-)%s*$\")" },
    { "its own lower-case methods", "tracker:update(reading); tracker:reset()" },
    { "an anchor name and the empty string", "local p = layout.point or \"TOP\"; local t = bar.text or \"\"" },
    { "a View and its methods", "local stack = Swatch.Views.BarStack{ owner = \"Garrison\", layout = f }; stack:Show(bars)" },
    { "Swatch.Views in a local", "local Views = Swatch.Views\nlocal chat = Views.Chat{ owner = \"Garrison\" }; chat:Say(\"hi\")" },
    { "a method's options", "local page; page:Slider{ label = \"Size\", preset = \"Scale\", get = g, set = s }" },
    { "a parameter's methods", "local function f(button) button:SetShown(true) end" },
    { "a field's methods", "Garrison.stack:SetLocked(true); Garrison.stack:SetScale(value)" },
    { "the model's numbers", "local GRACE, SETTLE = 2, 3; local bar = { fraction = 0.6, icon = 14 }; local m = { x = 0.42 }" },
    { "a layout of booleans", "Garrison.DEFAULTS = { layout = { locked = true, up = false }, minimap = { hide = false } }" },
    { "a percentage in the words", "local s = (\"%d%%\"):format(n)" },
    { "its own plain frames, where allowed", "local driver = CreateFrame(\"Frame\"); driver:Hide(); driver:SetScript(\"OnUpdate\", f)" },
    { "its own namespace on _G", "_G.Garrison = Garrison" },
    { "words in comments and strings", "-- SetPoint, print, |cff, Interface\\x\nlocal s = \"print the GameTooltip\"" },
    { "a dot read of a frame method", "pcall(events.RegisterEvent, events, event)" },
    { "a single character in text", "return \"<\" .. t .. \">\"" },
}
for _, case in ipairs(LETS_BE) do
    local problems = lint(case[2], "fine", rule, "Sources.lua")
    check(#problems == 0, "the lint lets be " .. case[1] .. (problems[1] and (": " .. problems[1]) or ""))
end

print(passed .. " passed, " .. failed .. " failed")
os.exit(failed == 0 and 0 or 1)
