-- Offline test for Swatch.UI across the set: the design tokens (swatch/src/UI.lua) and the addons that use them.
--   lua5.1 brassware/scripts/tests/test_tokens.lua        (from anywhere; needs ls; the repositories sit side by side)
--
--   1. every Swatch font, texture and edge a token names is one Swatch.lua registers, as the kind the token says
--      (a misspelt name would quietly fall back to a Blizzard file in the game)
--   2. an addon that uses Swatch.UI declares `## Dependencies: Swatch` (so Swatch, and its media, load first)
--   3. every token or helper such an addon reads from Swatch.UI is there (reading one that is not raises in the game),
--      and every name it gives a helper as a string ("Body", "Panel", "TextMuted") is a token
--   4. no addon writes to Swatch.UI or into a token (both are read-only; a write raises)
-- Every .lua file of the addon is read, in src and its folders, and Swatch.UI is followed through what is set to it
-- (local UI = Swatch.UI, ns.UI = Swatch and Swatch.UI, ...), in any of the addon's files. It reads the source, so a name
-- built at runtime ("Type" .. kind) is not checked.
-- 2 to 4 check nothing until an addon moves onto the tokens (UI.md, "Moving an addon onto the tokens").

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local repo = here .. "/../../.."
local passed, failed = 0, 0

local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end

local function listing(dir)
    local names = {}
    local pipe = io.popen('ls -1 "' .. dir .. '" 2>/dev/null')
    if pipe then
        for name in pipe:lines() do names[#names + 1] = name end
        pipe:close()
    end
    return names
end

local function read(path)
    local handle = io.open(path, "r")
    if not handle then return nil end
    local text = handle:read("*a")
    handle:close()
    return text
end

--------------------------------------------------------------------------------
-- Swatch: what it registers, and its tokens
--------------------------------------------------------------------------------

local registered = {} -- media type -> name -> true
local LSM = {
    MediaType = { FONT = "font", STATUSBAR = "statusbar", BACKGROUND = "background", BORDER = "border" },
    LOCALE_BIT_western = 1, LOCALE_BIT_ruRU = 2,
}
function LSM.Register(_, kind, name)
    registered[kind] = registered[kind] or {}
    registered[kind][name] = true
    return true
end
local env = { type = type, pairs = pairs, ipairs = ipairs, tostring = tostring, tonumber = tonumber, string = string,
    math = math, table = table, setmetatable = setmetatable, rawget = rawget, error = error, pcall = pcall,
    unpack = unpack, LibStub = function() return LSM end }
env._G = env
local ns = {}
-- Swatch.lua (what it registers), then the tokens, their helpers and the Views, in the toc's order
local swatchFiles = { "Swatch.lua" }
for line in io.lines(repo .. "/swatch/src/Swatch.toc") do
    local file = line:match("^([%w_]+%.lua)%s*$")
    if file and (file == "UI.lua" or file == "UIKit.lua" or file:find("^View")) then swatchFiles[#swatchFiles + 1] = file end
end
check(#swatchFiles >= 7, "Swatch's toc lists the tokens, the helpers and the Views (" .. #swatchFiles .. " files)")
for _, file in ipairs(swatchFiles) do
    local chunk = assert(loadfile(repo .. "/swatch/src/" .. file))
    setfenv(chunk, env)
    chunk("Swatch", ns)
end
local store = ns.uiStore
check(type(store) == "table", "Swatch.UI loads")

-- 1. every Swatch name a token uses is registered, as its kind
local named = 0
for key, value in pairs(store) do
    if type(value) == "table" and value.name then
        local kind = value.kind == "border" and "border" or value.kind
        named = named + 1
        check(registered[kind] and registered[kind][value.name],
            ("%s names %s %q, which Swatch.lua does not register"):format(key, tostring(kind), value.name))
    end
end
check(named > 20, "tokens name Swatch's media (" .. named .. ")")

--------------------------------------------------------------------------------
-- 2 to 4. The addons that use Swatch.UI
--------------------------------------------------------------------------------

-- Every .lua file of an addon, in src and its folders (Libs, the vendored libraries, left out).
local function luaFiles(srcDir)
    local files = {}
    local pipe = io.popen('find "' .. srcDir .. '" -name "*.lua" -not -path "*/Libs/*" 2>/dev/null | sort')
    if pipe then
        for path in pipe:lines() do files[#files + 1] = path end
        pipe:close()
    end
    return files
end

local function escape(text) return (text:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")) end

-- A string a helper is given: is it a token, by its full name or by a short one under any prefix the helpers try?
local PREFIXES = { "", "Type", "Font", "FontSize", "Outline", "Leading", "ShadowText", "Text", "Backdrop", "Edge",
    "Texture", "Shadow", "Slider" }
local function isTokenName(name)
    for _, prefix in ipairs(PREFIXES) do
        if rawget(store, prefix .. name) ~= nil then return true end
    end
    return false
end
local TAKES_NAMES = { Font = true, FontObject = true, Backdrop = true, Shadow = true, Media = true, FontFile = true,
    RGBA = true, RGB = true, Hex = true, Wrap = true, Alpha = true, Mix = true, Color = true, Ground = true, Edge = true,
    Format = true, Has = false }
-- raw values the helpers take as they are, besides token names (UI.Font's outline flags and alignments)
local RAW = { OUTLINE = true, THICKOUTLINE = true, MONOCHROME = true, LEFT = true, RIGHT = true, CENTER = true }

-- 3 and 4 for one file: what it reads through any of `names` (the names Swatch.UI goes by there) is there, the names it
-- gives the helpers are tokens, and it writes nothing
local function uses(text, names, where)
    for name in pairs(names) do
        local p = "%f[%w_.]" .. escape(name)
        -- 3. what it reads is there
        for key in text:gmatch(p .. "%.(%u[%w]*)") do
            check(rawget(store, key) ~= nil, ("%s reads Swatch.UI.%s, which is not there"):format(where, key))
        end
        -- and the names it gives the helpers as strings
        for helperName, args in text:gmatch(p .. "%.(%u[%w]*)(%b())") do
            if TAKES_NAMES[helperName] then
                local words = {}
                for word in args:gmatch('"([%w]+)"') do words[#words + 1] = word end
                -- (UI.Wrap's first argument is the text: only its colour is a name)
                if helperName == "Wrap" then words = { words[#words] } end
                for _, word in ipairs(words) do
                    check(RAW[word] or isTokenName(word),
                        ("%s gives Swatch.UI.%s the name %q, which is no token"):format(where, helperName, word))
                end
            end
        end
        -- a token is a read-only face: unpack, # and pairs see nothing in it (UI.RGBA reads a colour)
        for key in text:gmatch("unpack%s*%(%s*" .. escape(name) .. "%.(%u[%w]*)") do
            check(false, ("%s unpacks Swatch.UI.%s, which reads as empty: use Swatch.UI.RGBA"):format(where, key))
        end
        -- 4. it writes nothing: not a token, not into one, not by [ ]
        for key in text:gmatch(p .. "%.(%u[%w]*)%s*=[^=]") do
            check(false, ("%s writes Swatch.UI.%s (it is read-only)"):format(where, key))
        end
        -- (only a chain of fields between the token and the =: a comparison or a call is no write)
        for key in text:gmatch(p .. "%.(%u[%w]*)[%.%[][%w_%.%[%]\"']-%s*=[^=]") do
            check(false, ("%s writes into Swatch.UI.%s (it is read-only)"):format(where, key))
        end
        if text:find(p .. "%s*%[[^\n%]]*%]%s*=[^=]") then
            check(false, ("%s writes to Swatch.UI by [ ] (it is read-only)"):format(where))
        end
    end
end

local users = 0
for _, addon in ipairs(listing(repo)) do
    local srcDir = repo .. "/" .. addon .. "/src"
    if addon ~= "swatch" then
        local files, texts = luaFiles(srcDir), {}
        for _, path in ipairs(files) do texts[path] = read(path) or "" end
        -- the names Swatch.UI goes by in this addon: Swatch.UI itself, and whatever is set to it (local UI = Swatch.UI,
        -- ns.UI = Swatch and Swatch.UI, local a, UI = x, Swatch.UI, _G.Swatch.UI ...), in any of its files
        local names, using = { ["Swatch.UI"] = true }, false
        for _, text in pairs(texts) do
            if text:find("Swatch%.UI") then using = true end
            for line in text:gmatch("[^\n]+") do
                if line:find("Swatch%.UI") and line:find("=") then
                    local left = line:match("^%s*local%s+(.-)%s*=") or line:match("^%s*([%w_%.]+)%s*=")
                    for name in (left or ""):gmatch("[%a_][%w_%.]*") do
                        if name ~= "local" then names[name] = true end
                    end
                end
            end
        end
        if using then
            users = users + 1
            -- 2. the toc declares the dependency
            local tocText = ""
            for _, name in ipairs(listing(srcDir)) do
                if name:find("%.toc$") then tocText = tocText .. (read(srcDir .. "/" .. name) or "") end
            end
            local deps = tocText:match("\n## Dependencies:([^\n]*)") or tocText:match("\n## RequiredDeps:([^\n]*)") or ""
            check(deps:find("%f[%w]Swatch%f[%W]") ~= nil, addon .. " uses Swatch.UI, so its toc declares ## Dependencies: Swatch")
            for path, text in pairs(texts) do uses(text, names, path:sub(#repo + 2)) end
        end
    end
end

-- Swatch's own Views (View*.lua) draw with the tokens too, as UI
for _, file in ipairs(swatchFiles) do
    if file:find("^View") then
        local text = read(repo .. "/swatch/src/" .. file) or ""
        check(text:find("local UI = ns.UI", 1, true) ~= nil, file .. " reads the tokens through the sealed front")
        uses(text, { UI = true }, "swatch/src/" .. file)
    end
end
print(("(%d addon%s other than Swatch use Swatch.UI)"):format(users, users == 1 and "" or "s"))

print(passed .. " passed, " .. failed .. " failed")
os.exit(failed == 0 and 0 or 1)
