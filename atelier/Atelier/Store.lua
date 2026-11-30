-- Store: the edits made with the editor, saved in AtelierDB and put back on every load, and again whenever the
-- element's own code resets what we changed.
--
-- Elements are named by path (see Paths.lua and Catalog.lua). A saved edit is { kind, label, props = { key = value },
-- original = { key = value } } under its path; `original` is what the element looked like before the first change to
-- each property, so Reset can put it back (a /reload restores the true default).
--
-- What is overridden is the look, AtelierDB.look = { types = { type = { key = value } }, elements = { path = { key =
-- value } } }, in layers: a type's values go on every element of that type and of every type under it (Types.lua; the
-- nearest type wins), and an
-- element's own overrides win over them. A preset is a copy of a look. Every change shows at once and is kept.
-- AtelierDB.edits is what that look puts on each element now (reconcile keeps it in step): the values, the originals
-- they replaced, and whether another addon is fighting them.
--
-- Keeping an edit: each element gets post-hooks on the setters that touch the properties we changed, once. A hook
-- looks the edit up again every time it fires and does nothing when it is gone, because hooks cannot be removed: Reset
-- just deletes the edit. Our own calls run under a per-element guard so they do not re-enter, and nothing is compared
-- with what a getter returns (the client reports some values its own way, so "already right" would never settle):
-- every hook simply sets our values again. If another addon fights back (it resets the value after each of ours),
-- the edit is marked contested and no longer re-applied (see reapply).
--
-- Size, position, scale and visibility are only touched on textures, font strings and frames that are not protected:
-- moving protected or Edit Mode frames from an addon taints them and fights the game's own layout.

local _, ns = ...
local Store = {}
ns.Store = Store

local MAX_LOG = 60

local bound = setmetatable({}, { __mode = "k" })   -- element -> its path
local hooked = setmetatable({}, { __mode = "k" })  -- element -> { setter name = true }
local applying = setmetatable({}, { __mode = "k" })
local depth = setmetatable({}, { __mode = "k" })   -- element -> re-applies running inside one another
local ready = false -- set at login, once the look is in place: from then on an object bound by another addon (Api.lua)
                    -- gets its edit at once

local secret = ns.secret -- (Secret.lua)

local function db() return AtelierDB end

function Store.log(what, detail)
    local d = db()
    if not d then return end
    d.debug = d.debug or {}
    local log = d.debug.log or {}
    d.debug.log = log
    log[#log + 1] = { time = time and time() or 0, what = what, detail = tostring(detail) }
    while #log > MAX_LOG do table.remove(log, 1) end
end

local function call(object, method, ...)
    local fn = object[method]
    if type(fn) ~= "function" then return false end
    local ok, err = pcall(fn, object, ...)
    if not ok then Store.log("error", method .. ": " .. tostring(err)) end
    return ok
end

--------------------------------------------------------------------------------
-- What an element is
--------------------------------------------------------------------------------

function Store.kind(object)
    local ok, objectType = pcall(object.GetObjectType, object)
    if not ok then return nil end
    if objectType == "Texture" or objectType == "FontString" or objectType == "StatusBar" then return objectType end
    if objectType == "Line" or objectType == "MaskTexture" or objectType == "ModelScene" then return nil end
    return "Frame"
end

local function hasBackdrop(object)
    return type(object.GetBackdrop) == "function" and type(object.SetBackdrop) == "function"
end

-- A status bar's fill is edited through the bar (its texture and colour belong to the bar).
function Store.target(object)
    if Store.kind(object) == "Texture" then
        local parent = object.GetParent and object:GetParent()
        if parent and Store.kind(parent) == "StatusBar" and parent:GetStatusBarTexture() == object then return parent end
    end
    return object
end

function Store.usable(object)
    if type(object) ~= "table" or type(object.GetObjectType) ~= "function" then return false, "not a UI element" end
    if object.IsForbidden and object:IsForbidden() then return false, "the game does not allow addons to touch this" end
    if not Store.kind(object) then return false, "this kind of element is not supported" end
    return true
end

-- Whether size, position, scale and visibility may be changed (see the note at the top).
function Store.layoutAllowed(object)
    if object.IsProtected and object:IsProtected() then return false, "protected: only its look can change" end
    if object.IsAnchoringRestricted and object:IsAnchoringRestricted() then return false, "its position is restricted" end
    return true
end

--------------------------------------------------------------------------------
-- Properties
--------------------------------------------------------------------------------

local function color(r, g, b, a)
    if r == nil or secret(r, g, b, a) then return nil end
    return { r = r, g = g, b = b, a = a or 1 }
end

-- key -> { kinds, layout?, hooks = { setter names }, get(object) -> value, set(object, value) }.
-- Media values are { name = LibSharedMedia name, path = file } (the name, when there is one, is looked up again on
-- every apply, so a re-generated texture is picked up).
local function mediaPath(value)
    if type(value) ~= "table" then return value end
    if value.name and value.media and ns.lsm and ns.lsm() then
        local path = ns.lsm():Fetch(value.media, value.name, true)
        if path then return path end
    end
    return value.path
end

-- What a texture looks like apart from its file: kept across a file change, so swapping a texture never changes its
-- tint, greyscale or blending (SetTexture and SetStatusBarTexture may reset these on some textures).
local function looks(texture)
    if not texture then return nil end
    local ok, r, g, b, a = pcall(texture.GetVertexColor, texture)
    local look = {}
    if ok and r and not secret(r, g, b, a) then look.color = { r, g, b, a } end
    local okD, d = pcall(texture.IsDesaturated, texture)
    if okD and not secret(d) then look.desaturated = d end
    local okB, m = pcall(texture.GetBlendMode, texture)
    if okB and m and not secret(m) then look.blend = m end
    return look
end

local function restoreLooks(texture, look)
    if not texture or not look then return end
    if look.color then call(texture, "SetVertexColor", unpack(look.color)) end
    if look.desaturated ~= nil then call(texture, "SetDesaturated", look.desaturated) end
    if look.blend then call(texture, "SetBlendMode", look.blend) end
end

local function getFont(o)
    local path, size, flags = o:GetFont()
    if path and not secret(path, size, flags) then return path, size, flags end
end

local function point(o)
    if (o:GetNumPoints() or 0) < 1 then return nil end
    local p, relativeTo, relativePoint, x, y = o:GetPoint(1)
    if x == nil or secret(x, y) then return nil end
    return p, relativeTo, relativePoint, x, y
end

-- Text alignment. A font string with a box of its own (two anchor points, or a set width, like a unit frame's name)
-- only needs its justification. Most bar texts have neither: one anchor point and a width that follows the text, so
-- justification changes nothing on screen. Those are stretched across their parent (an inset from each side) and
-- justified inside that. The anchor they had before is kept, and choosing their own justification puts it back. If
-- the element's own code anchors the text again, that new anchor is the one worked from.
local ALIGN_INSET = 2
local aligned = setmetatable({}, { __mode = "k" }) -- font string -> { justify, point = { anchor before }, ours }

local function anchorAt(o, i)
    local p, relativeTo, relativePoint, x, y = o:GetPoint(i)
    if p == nil or secret(x, y) then return nil end
    return { p, relativeTo, relativePoint, x, y }
end

local function sameAnchor(a, b)
    if not a or not b then return false end
    for i = 1, 5 do if a[i] ~= b[i] then return false end end
    return true
end

-- whether the width follows the text (no box of its own); unreadable widths count as following it
local function sizedToText(o)
    local ok, w, sw = pcall(function() return o:GetWidth(), o:GetStringWidth() end)
    if not ok or w == nil or sw == nil or secret(w, sw) then return true end
    return math.abs(w - sw) < 1
end

local function align(o, justify)
    local a = aligned[o]
    if a then
        -- still ours? else the element's own code anchored it again: work from the anchor it set
        local stillOurs = (o:GetNumPoints() or 0) == #a.ours
        for i = 1, #a.ours do stillOurs = stillOurs and sameAnchor(anchorAt(o, i), a.ours[i]) end
        if not stillOurs then
            local fresh
            for i = 1, o:GetNumPoints() or 0 do
                local at = anchorAt(o, i)
                if at and not sameAnchor(at, a.ours[1]) and not sameAnchor(at, a.ours[2]) then fresh = at; break end
            end
            if fresh then a.point = fresh else aligned[o] = nil; a = nil end
        end
    end
    if not a then
        local before = o:GetJustifyH()
        if (o:GetNumPoints() or 0) ~= 1 or secret(before) or not sizedToText(o) then
            call(o, "SetJustifyH", justify) -- a box of its own
            return
        end
        local at = anchorAt(o, 1)
        if not at then call(o, "SetJustifyH", justify); return end
        a = { justify = before, point = at }
    end
    call(o, "SetJustifyH", justify)
    if not Store.layoutAllowed(o) then return end
    local p, relativeTo, relativePoint, x, y = unpack(a.point)
    call(o, "ClearAllPoints")
    if justify == a.justify then -- back to how it was
        call(o, "SetPoint", p, relativeTo, relativePoint, x, y)
        aligned[o] = nil
        return
    end
    relativeTo = relativeTo or o:GetParent()
    local v = p:match("TOP") or p:match("BOTTOM") or ""
    local rv = (relativePoint or p):match("TOP") or (relativePoint or p):match("BOTTOM") or ""
    call(o, "SetPoint", v .. "LEFT", relativeTo, rv .. "LEFT", ALIGN_INSET, y)
    call(o, "SetPoint", v .. "RIGHT", relativeTo, rv .. "RIGHT", -ALIGN_INSET, y)
    a.ours = { anchorAt(o, 1), anchorAt(o, 2) }
    aligned[o] = a -- only now, whole: a font string whose position we may not change is never recorded as aligned
end

-- A copy of the backdrop with one field changed, its colours kept (SetBackdrop resets them).
local function setBackdropField(o, field, value)
    local copy = {}
    for k, v in pairs(o:GetBackdrop() or {}) do copy[k] = v end
    copy[field] = value
    local border = { o:GetBackdropBorderColor() }
    local background = { o:GetBackdropColor() }
    call(o, "SetBackdrop", copy)
    if border[1] and not secret(unpack(border)) then call(o, "SetBackdropBorderColor", unpack(border)) end
    if background[1] and not secret(unpack(background)) then call(o, "SetBackdropColor", unpack(background)) end
end

local ALL = { Texture = true, FontString = true, StatusBar = true, Frame = true }

-- One key per thing that can be overridden, each setting only its own value: the rest of the element (and of the
-- same setter's other arguments) is read from what it shows at that moment.
local PROPS = {
    alpha = { kinds = ALL, hooks = { "SetAlpha" },
        get = function(o) local a = o:GetAlpha(); if not secret(a) then return a end end,
        set = function(o, v) call(o, "SetAlpha", v) end },
    shown = { kinds = ALL, layout = true, boolean = true, hooks = { "Show", "Hide", "SetShown" },
        get = function(o) local s = o:IsShown(); if not secret(s) then return s and true or false end end,
        set = function(o, v) call(o, "SetShown", v and true or false) end },
    width = { kinds = ALL, layout = true, hooks = { "SetWidth", "SetSize" },
        get = function(o) local w = o:GetWidth(); if not secret(w) then return w end end,
        set = function(o, v) call(o, "SetWidth", v) end },
    height = { kinds = ALL, layout = true, hooks = { "SetHeight", "SetSize" },
        get = function(o) local h = o:GetHeight(); if not secret(h) then return h end end,
        set = function(o, v) call(o, "SetHeight", v) end },
    offsetX = { kinds = ALL, layout = true, hooks = { "SetPoint" }, -- the first anchor point's x, the rest kept
        get = function(o) return select(4, point(o)) end,
        set = function(o, v)
            local p, relativeTo, relativePoint, _, y = point(o)
            if p then call(o, "SetPoint", p, relativeTo, relativePoint, v, y) end
        end },
    offsetY = { kinds = ALL, layout = true, hooks = { "SetPoint" },
        get = function(o) return select(5, point(o)) end,
        set = function(o, v)
            local p, relativeTo, relativePoint, x = point(o)
            if p then call(o, "SetPoint", p, relativeTo, relativePoint, x, v) end
        end },
    scale = { kinds = { StatusBar = true, Frame = true }, layout = true, hooks = { "SetScale" },
        get = function(o) local s = o:GetScale(); if not secret(s) then return s end end,
        set = function(o, v) call(o, "SetScale", v) end },

    -- textures. A file value is { media, name, path } (or, as an original, { atlas } or { path }).
    file = { kinds = { Texture = true }, hooks = { "SetTexture", "SetAtlas", "SetColorTexture" },
        get = function(o)
            local atlas = o.GetAtlas and o:GetAtlas()
            if atlas and not secret(atlas) then return { atlas = atlas } end
            local file = o:GetTexture()
            if file and not secret(file) then return { path = file } end
        end,
        set = function(o, v)
            local look = looks(o)
            local wasAtlas = o.GetAtlas and o:GetAtlas()
            if v.atlas then
                call(o, "SetAtlas", v.atlas)
            else
                call(o, "SetTexture", mediaPath(v))
                -- an atlas leaves its crop on the texture: show the whole new file
                if wasAtlas then call(o, "SetTexCoord", 0, 1, 0, 1) end
            end
            restoreLooks(o, look)
        end },
    color = { kinds = { Texture = true }, hooks = { "SetVertexColor" },
        get = function(o) return color(o:GetVertexColor()) end,
        set = function(o, v) call(o, "SetVertexColor", v.r, v.g, v.b, v.a) end },
    desaturated = { kinds = { Texture = true }, boolean = true, hooks = { "SetDesaturated" },
        get = function(o) local d = o:IsDesaturated(); if not secret(d) then return d and true or false end end,
        set = function(o, v) call(o, "SetDesaturated", v) end },
    blend = { kinds = { Texture = true }, hooks = { "SetBlendMode" },
        get = function(o) local m = o:GetBlendMode(); if not secret(m) then return m end end,
        set = function(o, v) call(o, "SetBlendMode", v) end },

    -- text
    fontFile = { kinds = { FontString = true }, hooks = { "SetFont", "SetFontObject" }, -- { media, name, path }
        get = function(o) local path = getFont(o); if path then return { path = path } end end,
        set = function(o, v)
            local _, size, flags = getFont(o)
            if size then call(o, "SetFont", mediaPath(v), size, flags or "") end
        end },
    fontSize = { kinds = { FontString = true }, hooks = { "SetFont", "SetFontObject" },
        get = function(o) return select(2, getFont(o)) end,
        set = function(o, v)
            local path, _, flags = getFont(o)
            if path then call(o, "SetFont", path, v, flags or "") end
        end },
    fontOutline = { kinds = { FontString = true }, hooks = { "SetFont", "SetFontObject" },
        get = function(o) local path, _, flags = getFont(o); if path then return flags or "" end end,
        set = function(o, v)
            local path, size = getFont(o)
            if path then call(o, "SetFont", path, size, v) end
        end },
    -- LEFT, CENTER or RIGHT (see align above)
    justifyH = { kinds = { FontString = true }, hooks = { "SetJustifyH", "SetPoint", "SetFontObject" },
        get = function(o) local j = o:GetJustifyH(); if j and not secret(j) then return j end end,
        set = function(o, v) align(o, v) end },
    textColor = { kinds = { FontString = true }, hooks = { "SetTextColor", "SetFontObject" }, dynamic = true,
        get = function(o) return color(o:GetTextColor()) end,
        set = function(o, v)
            local r, g, b, a = ns.Dynamic.resolve(v)
            if r ~= nil then call(o, "SetTextColor", r, g, b, a) end
        end },
    shadowColor = { kinds = { FontString = true }, hooks = { "SetShadowColor", "SetFontObject" },
        get = function(o) return color(o:GetShadowColor()) end,
        set = function(o, v) call(o, "SetShadowColor", v.r, v.g, v.b, v.a) end },
    shadowOffset = { kinds = { FontString = true }, hooks = { "SetShadowOffset", "SetFontObject" },
        get = function(o)
            local x, y = o:GetShadowOffset()
            if x and not secret(x, y) then return { x = x, y = y } end
        end,
        set = function(o, v) call(o, "SetShadowOffset", v.x or 0, v.y or 0) end },

    -- status bars: the fill keeps its colour, greyscale and blend when its texture changes
    barTexture = { kinds = { StatusBar = true }, hooks = { "SetStatusBarTexture" }, fillHooks = { "SetTexture", "SetAtlas" },
        get = function(o)
            local fill = o:GetStatusBarTexture()
            if not fill then return nil end
            local atlas = fill.GetAtlas and fill:GetAtlas()
            if atlas and not secret(atlas) then return { atlas = atlas } end
            local file = fill:GetTexture()
            if file and not secret(file) then return { path = file } end
        end,
        set = function(o, v)
            local look = looks(o:GetStatusBarTexture())
            if v.atlas then
                local fill = o:GetStatusBarTexture()
                if fill then call(fill, "SetAtlas", v.atlas) end
            else
                call(o, "SetStatusBarTexture", mediaPath(v))
            end
            restoreLooks(o:GetStatusBarTexture(), look)
        end },
    -- a fixed colour, or one that follows a unit (Dynamic.lua); a new value can change a health colour
    barColor = { kinds = { StatusBar = true }, dynamic = true, fillHooks = { "SetVertexColor" },
        hooks = { "SetStatusBarColor", "SetValue", "SetMinMaxValues" },
        get = function(o) return color(o:GetStatusBarColor()) end,
        set = function(o, v)
            local r, g, b, a = ns.Dynamic.resolve(v)
            if r ~= nil then call(o, "SetStatusBarColor", r, g, b, a) end
        end },

    -- framed boxes (BackdropTemplate)
    edgeFile = { kinds = { Frame = true, StatusBar = true }, backdrop = true, hooks = { "SetBackdrop" },
        get = function(o) local b = o:GetBackdrop(); if b and b.edgeFile then return { path = b.edgeFile } end end,
        set = function(o, v) setBackdropField(o, "edgeFile", mediaPath(v)) end },
    edgeSize = { kinds = { Frame = true, StatusBar = true }, backdrop = true, hooks = { "SetBackdrop" },
        get = function(o) local b = o:GetBackdrop(); return b and b.edgeSize end,
        set = function(o, v) setBackdropField(o, "edgeSize", v) end },
    borderColor = { kinds = { Frame = true, StatusBar = true }, backdrop = true,
        hooks = { "SetBackdropBorderColor", "SetBackdrop" },
        get = function(o) return color(o:GetBackdropBorderColor()) end,
        set = function(o, v) call(o, "SetBackdropBorderColor", v.r, v.g, v.b, v.a) end },
    bgColor = { kinds = { Frame = true, StatusBar = true }, backdrop = true, hooks = { "SetBackdropColor", "SetBackdrop" },
        get = function(o) return color(o:GetBackdropColor()) end,
        set = function(o, v) call(o, "SetBackdropColor", v.r, v.g, v.b, v.a) end },
}
Store.PROPS = PROPS

-- The order overrides are applied in: what replaces a file or font first, colours after, layout last.
local ORDER = { "file", "barTexture", "edgeFile", "edgeSize", "fontFile", "fontSize", "fontOutline", "color", "barColor",
    "borderColor", "bgColor", "textColor", "shadowColor", "shadowOffset", "desaturated", "blend", "alpha", "scale",
    "justifyH", "width", "height", "offsetX", "offsetY", "shown" }

-- For each setter, every key it can reset, in ORDER: one hook per setter puts all of them back (font, text colour and
-- shadow all go when a font object is swapped; a new backdrop resets the edge and both colours).
local SETTER_KEYS, FILL_KEYS = {}, {}
for _, key in ipairs(ORDER) do
    for _, setter in ipairs(PROPS[key].hooks) do
        SETTER_KEYS[setter] = SETTER_KEYS[setter] or {}
        table.insert(SETTER_KEYS[setter], key)
    end
    for _, setter in ipairs(PROPS[key].fillHooks or {}) do
        FILL_KEYS[setter] = FILL_KEYS[setter] or {}
        table.insert(FILL_KEYS[setter], key)
    end
end

-- The keys that apply to an element, in ORDER.
function Store.keys(object)
    local kind = Store.kind(object)
    local keys = {}
    for _, key in ipairs(ORDER) do
        local p = PROPS[key]
        if p.kinds[kind] and (not p.backdrop or hasBackdrop(object)) then keys[#keys + 1] = key end
    end
    return keys
end

function Store.get(object, key)
    local ok, value = pcall(PROPS[key].get, object)
    if ok then return value end
end

--------------------------------------------------------------------------------
-- Edits
--------------------------------------------------------------------------------

local function saved(path)
    local d = db()
    return d and d.edits[path]
end

-- The edit in force for an element.
function Store.edit(object)
    local path = bound[object]
    if not path then return nil end
    return saved(path)
end

local function applyKeys(object, edit, keys)
    if applying[object] then return end
    local layoutOK = Store.layoutAllowed(object)
    applying[object] = true
    for _, key in ipairs(keys) do
        local value = edit.props[key]
        local p = PROPS[key]
        if value ~= nil and p and (not p.layout or layoutOK) then
            local ok, err = pcall(p.set, object, value)
            if not ok then Store.log("apply", key .. ": " .. tostring(err)) end
        end
    end
    applying[object] = nil
end

local function contest(edit)
    if edit.contested then return end
    edit.contested = true
    Store.log("contested", edit.label)
end

-- A hook fired: put our values for these keys back, unless this is our own call or another addon is fighting us.
-- The game itself may reset a value many times a second (a health bar's colour in combat), so how often is no sign
-- of a fight. A fight is our re-apply setting off another addon's hook that resets the value, which sets off ours
-- again, inside one another: past two levels the edit is marked contested and left alone until it is changed again
-- in the editor (it is still applied once on every load).
local function reapply(object, keys)
    if applying[object] then return end
    local edit = Store.edit(object)
    if not edit or edit.contested then return end
    if (depth[object] or 0) >= 2 then contest(edit); return end
    depth[object] = (depth[object] or 0) + 1
    applyKeys(object, edit, keys)
    depth[object] = depth[object] - 1
end

local function hookSetter(target, owner, setter, keys)
    hooked[target] = hooked[target] or {}
    local id = setter .. (target == owner and "" or "@fill")
    if hooked[target][id] or type(target[setter]) ~= "function" then return end
    hooked[target][id] = true
    hooksecurefunc(target, setter, function() reapply(owner, keys) end)
end

-- Hook the setters behind every property this element's edit changes (each one once).
local function keep(object, edit)
    for key in pairs(edit.props) do
        local p = PROPS[key]
        if p then
            for _, setter in ipairs(p.hooks) do hookSetter(object, object, setter, SETTER_KEYS[setter]) end
            if p.fillHooks and object.GetStatusBarTexture then
                local fill = object:GetStatusBarTexture()
                if fill then
                    for _, setter in ipairs(p.fillHooks) do hookSetter(fill, object, setter, FILL_KEYS[setter]) end
                end
            end
        end
    end
end

local function copy(t)
    local c = {}
    for k, v in pairs(t or {}) do
        if type(v) == "table" then c[k] = copy(v) else c[k] = v end
    end
    return c
end

-- The elements at a path that exist now and may be touched: the one a path from _G leads to, or every object another
-- addon bound to a registered path (Api.lua). Possibly none.
function Store.objects(path)
    local candidates = ns.Registry and ns.Registry.objects(path) or { ns.Paths.resolve(path) }
    local list = {}
    for _, object in ipairs(candidates) do
        if Store.usable(object) then
            object = Store.target(object)
            bound[object] = path
            list[#list + 1] = object
        end
    end
    return list
end

-- The first of them (the one the editor shows), or nil.
function Store.element(path)
    return Store.objects(path)[1]
end

-- What a path shows now, from either layer (a table, possibly empty).
function Store.props(path)
    local edit = saved(path)
    return edit and edit.props or {}
end

function Store.contested(path)
    local edit = saved(path)
    return edit and edit.contested
end

-- Set one value on an element as our own call (no hook answers it). Nothing for an unknown original (false).
-- An original of false means "not known" (the game did not report it), except for a yes/no property, where it is the
-- value: a texture that was not greyscale goes back to not greyscale.
local function put(object, key, value, why)
    if not object or value == nil or (value == false and not PROPS[key].boolean) then return end
    applying[object] = true
    local ok, err = pcall(PROPS[key].set, object, value)
    if not ok then Store.log(why or "put", key .. ": " .. tostring(err)) end
    applying[object] = nil
end

-- Show one value on a path at once, replacing what that key had. The element shows it now if it exists; if not, it
-- gets it (and its original is noted) when it appears. Returns "written", "waiting" (not on screen yet) or "skipped"
-- (the key does not apply to this element).
function Store.write(path, key, value, label, kind)
    local d = db()
    if not d or not PROPS[key] then return "skipped" end
    local objects = Store.objects(path)
    local object = objects[1]
    if object then
        local p = PROPS[key]
        if not p.kinds[Store.kind(object)] or (p.backdrop and not hasBackdrop(object)) then return "skipped" end
        if p.layout and not Store.layoutAllowed(object) then return "skipped" end
    end
    local edit = d.edits[path]
    if not edit then
        edit = { kind = kind or (object and Store.kind(object)) or "?", label = label or path, props = {}, original = {} }
        d.edits[path] = edit
    end
    edit.props[key] = value
    edit.contested = nil
    if not object then return "waiting" end
    if edit.original[key] == nil then edit.original[key] = Store.get(object, key) or false end
    for _, each in ipairs(objects) do
        keep(each, edit)
        applyKeys(each, edit, { key })
    end
    edit.status = "applied"
    return "written"
end

--------------------------------------------------------------------------------
-- The look
--------------------------------------------------------------------------------

Store.copy = copy

-- Whether two values are the same (tables field by field).
function Store.equal(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do if not Store.equal(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

local function look()
    local d = db()
    return d and d.look
end
function Store.look() return look() end

-- An element's own overrides (a table, possibly empty).
function Store.own(path)
    local l = look()
    return l and l.elements[path] or {}
end

-- A type's value as one element shows it: a media name gets its file, a colour that follows a unit gets the element's
-- unit. nil when it cannot be shown there: the media is not registered this session (a file the client learns of only
-- after a restart, a Latin-only font on a ruRU client), or the element has no unit. The type above then shows instead.
local function forElement(value, unit)
    if type(value) ~= "table" then return value end
    if value.media and value.name then
        local lsm = ns.lsm and ns.lsm()
        local path = lsm and lsm:Fetch(value.media, value.name, true)
        if type(path) ~= "string" or path == "" then return nil end
        return { media = value.media, name = value.name, path = path }
    end
    if value.mode then return unit and { mode = value.mode, unit = unit } or nil end
    return value
end

-- What a path should show: each key from the nearest type that can show it, with its own overrides on top.
-- An own override naming a texture or font that is not registered this session is left out, like a type's.
local function wanted(path)
    local l = look()
    local want = {}
    local i = ns.Catalog.info()[path]
    if l and i and i.type then
        local keys = {}
        for _, t in ipairs(ns.Types.chain(i.type)) do
            for key in pairs(l.types[t] or {}) do keys[key] = true end
        end
        for key in pairs(keys) do
            local value = Store.typeValue(i.type, key, function(v)
                return forElement(v, i.unit) ~= nil
            end)
            if value ~= nil then want[key] = forElement(value, i.unit) end
        end
    end
    for key, value in pairs(l and l.elements[path] or {}) do
        if not ns.Presets or ns.Presets.usable(value) then want[key] = value end
    end
    return want
end

-- Make what a path shows match the look: a key no longer wanted goes back to its original, a new or changed one is
-- written. An element with nothing left loses its edit.
local function reconcileOne(path)
    local d = db()
    local want = wanted(path)
    local edit = d.edits[path]
    local objects = Store.objects(path)
    local changed = false
    if edit then
        for _, key in ipairs(ORDER) do
            if edit.props[key] ~= nil and want[key] == nil then
                for _, object in ipairs(objects) do put(object, key, edit.original[key], "reset") end
                edit.props[key], edit.original[key] = nil, nil
                changed = true
            end
        end
    end
    local i = ns.Catalog.info()[path]
    for key, value in pairs(want) do
        if not (edit and Store.equal(edit.props[key], value)) then
            if Store.write(path, key, value, i and i.label, i and i.kind) == "written" then changed = true end
        end
    end
    edit = d.edits[path]
    if edit and not next(edit.props) then
        d.edits[path] = nil
    elseif edit and changed then
        -- in order: a new texture or font first, colours on top
        for _, object in ipairs(objects) do applyKeys(object, edit, ORDER) end
    end
end

-- Reconcile some paths: a list, or a set (path = true).
function Store.reconcile(paths)
    if not db() or not look() then return end
    for k, v in pairs(paths) do reconcileOne(type(k) == "string" and k or v) end
end

-- Every catalog path of a type or of a type under it (a set).
local function typePaths(t)
    local set = {}
    for path, i in pairs(ns.Catalog.info()) do
        if i.type and ns.Types.within(i.type, t) then set[path] = true end
    end
    return set
end
Store.typePaths = typePaths

-- Replace the whole look (choosing a preset) and show it: every path either look, or what is shown now, touches.
function Store.setLook(l)
    local d = db()
    if not d then return end
    l = copy(l)
    d.look = { types = l.types or {}, elements = l.elements or {} }
    local paths = {}
    for t in pairs(d.look.types) do
        for path in pairs(typePaths(t)) do paths[path] = true end
    end
    for path in pairs(d.edits) do paths[path] = true end
    for path in pairs(d.look.elements) do paths[path] = true end
    Store.reconcile(paths)
end

-- A value as a type keeps it: a media file by name only and a colour mode without a unit (each element puts in its
-- own, see forElement), so two looks that set the same compare equal whatever the files' paths.
local function asTypeValue(value)
    if type(value) ~= "table" then return value end
    if value.media and value.name then return { media = value.media, name = value.name } end
    if value.mode then return { mode = value.mode } end
    return copy(value)
end
Store.asTypeValue = asTypeValue

-- A type's own values (a table, possibly empty).
function Store.typeValues(t)
    local l = look()
    return l and l.types[t] or {}
end

-- The value a type shows for a key, its own or else its nearest ancestor's, and the type it comes from.
-- accept(value), when given, skips a value it rejects: the ancestor shows instead. A font this client has not
-- registered, or a colour that follows a unit the element has none of, falls through that way.
function Store.typeValue(t, key, accept)
    local l = look()
    if not l then return nil end
    local chain = ns.Types.chain(t)
    for i = #chain, 1, -1 do
        local value = l.types[chain[i]] and l.types[chain[i]][key]
        if value ~= nil and (accept == nil or accept(value)) then return value, chain[i] end
    end
end

-- One value of a type's own (nil removes it), on every element of the type and of the types under it. Size,
-- position, scale and visibility are only ever an element's own.
function Store.setType(t, key, value)
    local l = look()
    if not l or not ns.Types.get(t) or not PROPS[key] or PROPS[key].layout then return end
    local values = l.types[t]
    if value == nil then
        if not values or values[key] == nil then return end
        values[key] = nil
        if not next(values) then l.types[t] = nil end
    else
        if not values then values = {}; l.types[t] = values end
        values[key] = asTypeValue(value)
    end
    local paths = typePaths(t)
    for path in pairs(paths) do
        local edit = saved(path)
        if edit then edit.contested = nil end -- changed by hand: try again
    end
    Store.reconcile(paths)
end

-- Remove all of a type's own values.
function Store.clearType(t)
    local l = look()
    if not l or not l.types[t] then return end
    l.types[t] = nil
    Store.reconcile(typePaths(t))
end

-- The type an element's value for a key comes from, when its own override does not set it and a type does.
function Store.source(path, key)
    if Store.own(path)[key] ~= nil then return nil end
    local i = ns.Catalog.info()[path]
    if not i or not i.type then return nil end
    local _, from = Store.typeValue(i.type, key, function(value)
        return forElement(value, i.unit) ~= nil
    end)
    return from
end

-- One override of an element's own; nil removes it (the element falls back to its types, else its original).
function Store.setOwn(path, key, value)
    local l = look()
    if not l then return end
    local own = l.elements[path]
    if value == nil then
        if not own or own[key] == nil then return end
        own[key] = nil
        if not next(own) then l.elements[path] = nil end
    else
        if not own then own = {}; l.elements[path] = own end
        own[key] = type(value) == "table" and copy(value) or value
    end
    local edit = saved(path)
    if edit then edit.contested = nil end -- changed by hand: try again
    reconcileOne(path)
end

-- Remove all of an element's own overrides.
function Store.clearOwn(path)
    local l = look()
    if not l or not l.elements[path] then return end
    l.elements[path] = nil
    reconcileOne(path)
end

--------------------------------------------------------------------------------
-- Loading: find every saved element and put its edit back
--------------------------------------------------------------------------------

function Store.applyAll()
    local d = db()
    if not d then return end
    for path, edit in pairs(d.edits) do
        local objects = Store.objects(path)
        local first = objects[1]
        if first then
            -- an override written while the element was not there has no original yet: it is what shows now
            for key in pairs(edit.props) do
                if edit.original[key] == nil and PROPS[key] then edit.original[key] = Store.get(first, key) or false end
            end
            for _, object in ipairs(objects) do
                keep(object, edit)
                applyKeys(object, edit, ORDER)
            end
            edit.status = "applied"
        else
            edit.status = "not found"
        end
    end
end

-- Another addon declared an item (Api.lua): after login, give it what the look's types set at once. Before login,
-- the look is put on everything at login anyway.
function Store.declared(path)
    if ready then Store.reconcile({ path }) end
end

-- Another addon bound an object to a registered path (Api.lua): after login it gets the path's edit at once, the way
-- applyAll puts one on (originals first noted from it if none are known yet). Before login, applyAll does it.
function Store.attach(path, object)
    bound[object] = path
    if not ready then return end
    local edit = saved(path)
    if not edit then return end
    for key in pairs(edit.props) do
        if edit.original[key] == nil and PROPS[key] then edit.original[key] = Store.get(object, key) or false end
    end
    keep(object, edit)
    applyKeys(object, edit, ORDER)
    edit.status = "applied"
end

-- Put every dynamic colour back on (Dynamic.lua calls this when a unit changes).
function Store.refreshDynamic()
    for object in pairs(bound) do
        local edit = Store.edit(object)
        if edit and not edit.contested then
            for key, value in pairs(edit.props) do
                if PROPS[key] and PROPS[key].dynamic and ns.Dynamic.isDynamic(value) then
                    applyKeys(object, edit, { key })
                end
            end
        end
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event, addon)
    if event == "ADDON_LOADED" and addon == "Atelier" then
        AtelierDB = AtelierDB or {}
        AtelierDB.edits = AtelierDB.edits or {}
        AtelierDB.look = AtelierDB.look or { types = {}, elements = {} }
        AtelierDB.debug = AtelierDB.debug or {}
        return
    end
    if not db() then return end
    if event == "PLAYER_LOGIN" then
        if ns.Picker then ns.Picker.restore() end -- the elements picked before, back in the list (Picker.lua)
        if db().look then Store.setLook(db().look) end -- in step with the catalog and media of this session
        Store.applyAll()
        ready = true
        -- frames some addons and Blizzard make a little after login
        for _, delay in ipairs({ 1, 3, 10 }) do C_Timer.After(delay, Store.applyAll) end
    elseif event == "ADDON_LOADED" then
        Store.applyAll() -- an addon loaded later may have just made a saved element
    end
end)
