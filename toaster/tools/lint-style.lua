-- Toaster style lint: checks the hooks against TOAST-STYLE.md. Offline, no game needed:
--   luajit tools/lint-style.lua            (from the toaster folder; exit status 1 when anything is wrong)
--
--   1. no literal colour ({ 0.9, 0.2, 0.2 } or |cff...) in a hook: colours come from Style
--   2. a toast's title: every literal in it goes through ns.title (the game's names and numbers pass through as they are)
--   3. a title never ends in "!" or ":"; a piece that ends in a minor word with more text after it passes `true`
--      as the second argument of ns.title (3b)
--   4. an ns.field label is in Style.LABELS (or starts with "To ")
--   5. an ns.hint is a sentence: capital first, no final period
--   6. ns.line takes fields and hints, not bare text
--   7. a button's label is in Title Case
--   8. each kind of event has its own first icon (Style.ICONS)
--   9. every hook has a preview (the settings page's Test button) and is in a group on the page (Options.lua GROUPS)

local root = (arg and arg[0] or ""):match("^(.*)/tools/[^/]*$") or "."
local addon = root .. "/Toaster"
local failures = 0

local function fail(file, line, message)
    failures = failures + 1
    io.write(("%s:%d: %s\n"):format(file:gsub("^.*/Toaster/", ""), line, message))
end

local ns = {}
assert(loadfile(addon .. "/Style.lua"))("Toaster", ns)
local Style = ns.Style

local function read(path)
    local f = assert(io.open(path))
    local text = f:read("*a")
    f:close()
    return text
end

local function files()
    local list = {}
    local p = io.popen('ls "' .. addon .. '/Hooks"/*.lua')
    for path in p:lines() do list[#list + 1] = path end
    p:close()
    return list
end

-- the text of a call's first argument: from after "(" to the first comma that is not inside brackets or a string
local function firstArgument(text, from)
    local depth, i, quote = 0, from, nil
    while i <= #text do
        local c = text:sub(i, i)
        if quote then
            if c == "\\" then i = i + 1 elseif c == quote then quote = nil end
        elseif c == '"' or c == "'" then quote = c
        elseif c == "(" or c == "{" or c == "[" then depth = depth + 1
        elseif c == ")" or c == "}" or c == "]" then
            if depth == 0 then return text:sub(from, i - 1) end
            depth = depth - 1
        elseif c == "," and depth == 0 then return text:sub(from, i - 1)
        end
        i = i + 1
    end
    return text:sub(from)
end

local function lineOf(text, position)
    local n = 1
    for _ in text:sub(1, position):gmatch("\n") do n = n + 1 end
    return n
end

for _, path in ipairs(files()) do
    local text = read(path)
    local code = text:gsub("%-%-[^\n]*", function(c) return (c:gsub("[^\n]", " ")) end) -- comments out

    -- 1. literal colours
    for position in code:gmatch("()%{%s*%d?%.?%d+%s*,%s*%d?%.?%d+%s*,%s*%d?%.?%d+%s*%}") do
        fail(path, lineOf(code, position), "literal colour: use ns.Style.COLORS")
    end
    for position in code:gmatch('()"[^"\n]*|cff') do
        local lineStart = (code:sub(1, position):match(".*()\n") or 0) + 1
        local lineText = code:sub(lineStart, code:find("\n", position, true) or #code)
        if not lineText:find("match(", 1, true) then fail(path, lineOf(code, position), "literal |cff colour: use ns.hex / ns.alert / ns.field") end
    end

    -- 2, 3. titles
    for position, call in code:gmatch("()toast%.(%a+)%(") do
        if call == "success" or call == "info" or call == "warning" or call == "error" or call == "toast" or call == "loading" then
            local from = position + #call + 7
            local argument = firstArgument(code, from)
            local rest = argument
            rest = rest:gsub('ns%.title%b()', "")
            rest = rest:gsub('ns%.%a+%b()', "")
            for literal in rest:gmatch('"([^"]*)"') do
                if literal:find("%a") and literal ~= " x" and literal ~= " " and literal ~= "|r" then
                    fail(path, lineOf(code, position), ('title literal "%s" not through ns.title'):format(literal))
                end
            end
        end
    end
    for position, literal in code:gmatch('()ns%.title%("([^"]*)"') do
        if literal:find("[!:]%s*$") then fail(path, lineOf(code, position), ('title "%s" ends in punctuation'):format(literal)) end
    end

    -- 3b. a title piece that ends in a minor word and has more text after it needs `more`: ns.title("resting in", true) .. zone
    for position, literal, after in code:gmatch('()ns%.title%("([^"]*)"%)%s*(%.?%.?)') do
        local lastWord = literal:match("(%a+)%s*$")
        local minor = { a = 1, an = 1, the = 1, ["and"] = 1, but = 1, ["or"] = 1, nor = 1, of = 1, ["in"] = 1, on = 1, at = 1, to = 1, ["for"] = 1, by = 1, with = 1, as = 1, vs = 1 }
        if after == ".." and lastWord and minor[lastWord:lower()] then
            fail(path, lineOf(code, position), ('ns.title("%s") ends in "%s" and more text follows: pass true as the second argument'):format(literal, lastWord))
        end
    end

    -- 4. field labels
    for position, label in code:gmatch('()ns%.field%(%s*"([^"]*)"') do
        if not Style.knownLabel(label) then
            fail(path, lineOf(code, position), ('label "%s" is not in Style.LABELS'):format(label))
        end
    end

    -- 5. hints
    for position, hint in code:gmatch('()ns%.hint%(%s*"([^"]*)"') do
        if not hint:find("^%u") then fail(path, lineOf(code, position), ('hint "%s" starts lowercase'):format(hint)) end
        if hint:find("%.$") then fail(path, lineOf(code, position), ('hint "%s" ends in a period'):format(hint)) end
    end

    -- 6. ns.line with bare text
    for position in code:gmatch('()ns%.line%(%s*"') do
        fail(path, lineOf(code, position), "ns.line starts with bare text: use ns.field or ns.hint")
    end

    -- 7. buttons
    for position, label in code:gmatch('()%f[%w]label%s*=%s*"([^"]+)"%s*,%s*onClick') do
        if ns.title(label) ~= label then fail(path, lineOf(code, position), ('button "%s" is not Title Case (%s)'):format(label, ns.title(label))) end
    end
    for position, label in code:gmatch('()cancel%s*=%s*{%s*label%s*=%s*"([^"]+)"') do
        if ns.title(label) ~= label then fail(path, lineOf(code, position), ('button "%s" is not Title Case'):format(label)) end
    end
end

-- 8. one icon, one kind
local seen = {}
local kinds = {}
-- 9. every hook: a preview, and a place on the settings page
local options = read(addon .. "/Options.lua")
local groups = options:match("local GROUPS = (%b{})") or ""
for _, path in ipairs(files()) do
    local code = read(path)
    for position, name in code:gmatch('()RegisterHook%("([%w_]+)"') do
        local line = lineOf(code, position)
        if not code:find("\n    preview = function", 1, true) then fail(path, line, ('hook "%s" has no preview (the Test button)'):format(name)) end
        if not groups:find('"' .. name .. '"', 1, true) then fail(path, line, ('hook "%s" is in no group of the settings page (Options.lua GROUPS)'):format(name)) end
    end
end

for kind in pairs(Style.ICONS) do kinds[#kinds + 1] = kind end
table.sort(kinds)
for _, kind in ipairs(kinds) do
    local first = Style.ICONS[kind][1]
    if seen[first] then
        fail(addon .. "/Style.lua", 1, ("icon %s is the first icon of both %s and %s"):format(first, seen[first], kind))
    else
        seen[first] = kind
    end
end

io.write(failures == 0 and "style lint ok\n" or ("style lint: %d problem(s)\n"):format(failures))
os.exit(failures == 0 and 0 or 1)
