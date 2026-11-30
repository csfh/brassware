-- Toaster core: the public API (modelled on shadcn Sonner) and the stack.
--
--   local id = ToastMix.toast("Message", opts)          default type
--   ToastMix.success / error / warning / info / loading (message, opts)
--   ToastMix.update(id, { message=, description=, type=, icon=, duration=, color=, progress=, ... })   change in place
--   ToastMix.dismiss(id)    ToastMix.dismiss()           one toast, or all of them
--   ToastMix.RegisterHook(name, setupFn, info)           built-in (or other addons') toasts; info = { label=, description= }
--                                                        for the settings panel. Switched on and off there (live), saved
--                                                        in ToastMixDB.hooks.
--
-- opts: description (wraps; never cut off), icon (texture path, file ID or atlas name, or a list of them: the first
-- the client has; nil = the type's icon, false = none), iconCoords ({l,r,t,b}), iconColor ({r,g,b} of the frame round
-- a game icon), badge (short text on the icon),
-- duration (seconds, default 5, 0 = stays until dismissed; loading toasts stay until updated), id (a second call with
-- the same id updates that toast in place and restarts its timer), color ({r,g,b}, overrides the type's colour),
-- action = { label=, onClick= } and cancel = { label=, onClick= } (buttons under the text; either closes the toast),
-- progress (0-1, a bar along the bottom), progressColor, countdown (true: the bar shows the time left), onDismiss,
-- onAutoClose, dismissible (default true: a click dismisses), raise (true: an update also brings the toast back to the
-- front of the stack), hold (with countdown: at zero the toast stays, bar empty, until it is updated or dismissed, so
-- the caller decides what the end means), describe (a function of the seconds left, for a countdown: its text is the
-- description, written again each time the whole seconds change; false, or a new description without one, stops it),
-- option (a ns.option key: switching that option off closes the toast).
-- Never raises on bad input.
--
-- The stack: newest on top. Collapsed, the older ones tuck behind it, smaller and fainter; hovering fans them out
-- and pauses the timers (not a countdown's: its deadline is someone else's). Only the front card counts down. Only the
-- visible cards take clicks. Our own frames only: the game's own frames and dialogs are never touched.

local _, ns = ...

local ToastMix = {}
_G.ToastMix = ToastMix
ns.ToastMix = ToastMix

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

local TOP_OFFSET = -90      -- below the top centre of the screen, in screen units whatever the scale
local WIDTH = 330
local GAP = 10              -- between cards when fanned out
local PEEK = 10             -- how much of each older card shows below the front one when collapsed
local SCALE_STEP = 0.05     -- each older card is this much smaller
local STACK_ALPHA = { 1, 0.6, 0.3 } -- by position; beyond these, hidden
local MAX_EXPANDED = 8      -- fanned out
local MAX_TOASTS = 20       -- beyond this the oldest is dismissed
local DEFAULT_DURATION = 5
local SLIDE = 20            -- enter and exit travel
local SMOOTH = 14           -- easing speed

ns.WIDTH = WIDTH
ns.TOP_OFFSET = TOP_OFFSET

-- The display settings (ToastMixDB.display, set on the settings page): size of the cards as a fraction of full size,
-- a multiplier on how long they stay, and how many cards show in the collapsed stack. A missing or odd value is the
-- default, so the look is what it always was until someone changes it.
local DISPLAY = {
    size     = { default = 1, min = 0.8, max = 1.3, step = 0.05 },
    duration = { default = 1, min = 0.5, max = 2, step = 0.1 },
    stack    = { default = 3, min = 1, max = 3, step = 1 },
    again    = { default = 0, min = 0, max = 300, step = 5 }, -- seconds a player's toast waits before the next one; 0 = off
    enemyAgain = { default = 60, min = 0, max = 300, step = 5 }, -- the same for an enemy player coming into range
}
ns.DISPLAY = DISPLAY

function ns.display(key)
    local spec = DISPLAY[key]
    local saved = ToastMixDB and ToastMixDB.display and ToastMixDB.display[key]
    if type(saved) ~= "number" or saved ~= saved then return spec.default end
    return math.max(spec.min, math.min(spec.max, saved))
end

function ns.scale() return ns.display("size") end

local TYPES = { default = true, success = true, error = true, warning = true, info = true, loading = true }

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local container = CreateFrame("Frame", "ToastMixContainer", UIParent)
container:SetSize(WIDTH, 1)
container:SetPoint("TOP", UIParent, "TOP", 0, TOP_OFFSET) -- (Anchor.lua places it, in the container's own scaled units)
container:SetFrameStrata("FULLSCREEN_DIALOG")
container:Hide()
ns.container = container

local lastShown = {} -- ns.quiet: key -> when a toast about it last showed
local previewing = false -- inside a hook's `preview` (the settings page's Test button): see ns.previewHook
local list = {}   -- newest first; includes toasts that are fading out
local byId = {}
local nextId = 0
local hovered = false
local clock = 0

-- How long a toast stays: its own duration (or the default) times the display setting; 0 (stays until dismissed) and a
-- countdown (its deadline is someone else's) are never scaled.
local function effectiveDuration(t)
    local duration = t.duration
    if duration == nil then duration = t.type == "loading" and 0 or DEFAULT_DURATION end
    if duration > 0 and not t.countdown then duration = duration * ns.display("duration") end
    return duration
end

--------------------------------------------------------------------------------
-- Layout: where each toast wants to be (the OnUpdate eases towards it)
--------------------------------------------------------------------------------

local function relayout()
    local active = {}
    for _, t in ipairs(list) do
        if not t.leaving then active[#active + 1] = t end
    end
    local n = #active
    -- fanned out, every card shows all its text; stacked, each shows the first lines
    for _, t in ipairs(active) do
        t.height = t.frame:SetExpanded(hovered) or t.height
    end
    local frontHeight = n > 0 and active[1].height or 0
    local y, extent = 0, 0
    for i, t in ipairs(active) do
        if hovered then
            t.frame:SetTucked(nil)
            t.ty, t.ts, t.ta = -y, 1, i <= MAX_EXPANDED and 1 or 0
            if i <= MAX_EXPANDED then extent = y + t.height; y = y + t.height + GAP end
        else
            -- tucked behind the front card at its height (like Sonner), so a taller card never pokes out above it
            local height = i == 1 and t.height or frontHeight
            t.frame:SetTucked(i > 1 and frontHeight or nil)
            local scale = math.max(1 - (i - 1) * SCALE_STEP, 0.5)
            t.ts = scale
            t.ta = i <= ns.display("stack") and STACK_ALPHA[i] or 0
            -- the older card's bottom edge peeks out below the front card's bottom edge
            t.ty = -frontHeight - (i - 1) * PEEK + height * scale
            if i <= ns.display("stack") then extent = math.max(extent, frontHeight + (i - 1) * PEEK) end
        end
        t.frame:SetLevel(100 + (n - i) * 4)
        -- only what can be seen takes clicks: not a tucked card, nor one faded out past the visible few
        t.frame:SetInteractive(t.ta > 0 and (hovered or i == 1))
    end
    container:SetHeight(math.max(extent, 1))
end

--------------------------------------------------------------------------------
-- Closing
--------------------------------------------------------------------------------

local function close(t, reason)
    if t.leaving then return end
    t.leaving = true
    t.ta = 0
    t.ty = t.cy + SLIDE
    t.frame:SetInteractive(false)
    local callback = reason == "auto" and t.onAutoClose or t.onDismiss
    if type(callback) == "function" then
        local ok, err = pcall(callback, t.id)
        if not ok then geterrorhandler()(err) end
    end
    relayout()
end

local function remove(t)
    for i, other in ipairs(list) do
        if other == t then table.remove(list, i); break end
    end
    if byId[t.id] == t then byId[t.id] = nil end
    ns.releaseFrame(t.frame)
    t.frame = nil
end

function ns.clicked(t)
    if t.dismissible then close(t, "manual") end
end

function ns.actionClicked(t, which)
    local action = which == "cancel" and t.cancel or t.action
    if type(action) == "table" and type(action.onClick) == "function" then
        local ok, err = pcall(action.onClick, t.id)
        if not ok then geterrorhandler()(err) end
    end
    close(t, "manual")
end

--------------------------------------------------------------------------------
-- The driver: hover, timers and easing, only while there is something shown
--------------------------------------------------------------------------------

local function settle(value, target, factor)
    local delta = target - value
    if math.abs(delta) < 0.25 then return target end
    return value + delta * factor
end

local function onUpdate(_, dt)
    dt = math.min(dt or 0, 0.1)
    clock = clock + dt
    local refit = false -- a card whose text drew taller than measured, and grew

    local over = container:IsMouseOver()
    if over ~= hovered then
        hovered = over
        relayout()
    end

    -- Only one toast counts down at a time: the newest one that will leave by itself. A toast tucked behind it waits, so
    -- it is never dismissed unseen, and the stack unwinds one card after another. Toasts that stay until dismissed
    -- (duration 0, loading) never hold the others back. A countdown toast always counts: its deadline is
    -- someone else's, not ours.
    local running
    for _, t in ipairs(list) do
        if not t.leaving and not t.countdown and effectiveDuration(t) > 0 then running = t; break end
    end

    local factor = 1 - math.exp(-SMOOTH * dt)
    local phase = math.floor(clock * 2.5) % 3 + 1
    for _, t in ipairs(list) do
        if not t.leaving then
            if (t == running and not hovered) or t.countdown then
                local duration = effectiveDuration(t)
                if duration > 0 then
                    t.remaining = t.remaining - dt
                    if t.remaining <= 0 then
                        if t.hold and t.countdown then t.remaining = 0 else close(t, "auto") end
                    end
                end
            end
            if t.type == "loading" then t.frame:SetPhase(phase) end
            if t.countdown then
                local duration = effectiveDuration(t)
                if duration > 0 then t.frame:SetProgress(t.remaining / duration) end
                if t.describe and t.describedSecond ~= math.floor(t.remaining) then
                    t.describedSecond = math.floor(t.remaining)
                    local ok, text = pcall(t.describe, t.remaining)
                    if ok and type(text) == "string" then
                        t.description = text ~= "" and text or nil
                        local height = t.frame:SetDescription()
                        if height ~= t.height then t.height = height; refit = true end
                    elseif not ok then
                        t.describe = nil -- a broken describer is reported once, then the text stays as it is
                        geterrorhandler()(text)
                    end
                end
            end
            t.frame:SetHover(t.frame:IsMouseOver())
        end
        t.cy = settle(t.cy, t.ty, factor)
        t.cs = settle(t.cs, t.ts, factor)
        t.ca = settle(t.ca, t.ta, factor)
        local f = t.frame
        if not t.leaving then
            local grown = f:Refit()
            if grown then t.height = grown; refit = true end
        end
        f:SetScale(math.max(t.cs, 0.1))
        f:SetAlpha(t.ca)
        f:ClearAllPoints()
        f:SetPoint("TOP", container, "TOP", 0, t.cy / math.max(t.cs, 0.1))
    end
    if refit then relayout() end
    -- remove the faded-out ones (a copy: removing changes the list)
    for i = #list, 1, -1 do
        local t = list[i]
        if t.leaving and t.ca <= 0.02 then remove(t) end
    end
    if #list == 0 then
        container:SetScript("OnUpdate", nil)
        container:Hide()
        hovered = false
    end
end

local function start()
    if not container:IsShown() then container:Show() end
    container:SetScript("OnUpdate", onUpdate)
end

--------------------------------------------------------------------------------
-- The API
--------------------------------------------------------------------------------

local function apply(t, opts)
    if opts.message ~= nil then t.message = tostring(opts.message) end
    if opts.description ~= nil then
        t.description = (opts.description and opts.description ~= "") and tostring(opts.description) or nil
    end
    if opts.icon ~= nil then t.icon = opts.icon end -- false: no icon at all
    if opts.type ~= nil and TYPES[opts.type] then t.type = opts.type end
    if opts.color ~= nil then t.color = type(opts.color) == "table" and opts.color or nil end
    if opts.action ~= nil then t.action = type(opts.action) == "table" and opts.action or nil end
    if opts.cancel ~= nil then t.cancel = type(opts.cancel) == "table" and opts.cancel or nil end
    if opts.progress ~= nil then t.progress = tonumber(opts.progress) end
    if opts.progressColor ~= nil then t.progressColor = type(opts.progressColor) == "table" and opts.progressColor or nil end
    if opts.countdown ~= nil then t.countdown = opts.countdown and true or nil end
    if opts.iconCoords ~= nil then t.iconCoords = type(opts.iconCoords) == "table" and opts.iconCoords or nil end
    if opts.iconColor ~= nil then t.iconColor = type(opts.iconColor) == "table" and opts.iconColor or nil end
    if opts.badge ~= nil then t.badge = opts.badge and tostring(opts.badge) or nil end
    if opts.dismissible ~= nil then t.dismissible = opts.dismissible and true or false end
    if opts.onDismiss ~= nil then t.onDismiss = opts.onDismiss end
    if opts.onAutoClose ~= nil then t.onAutoClose = opts.onAutoClose end
    if opts.duration ~= nil then t.duration = tonumber(opts.duration) end
    if opts.hold ~= nil then t.hold = opts.hold and true or nil end
    if opts.description ~= nil and opts.describe == nil then t.describe = nil end -- a text of its own ends the rewriting
    if opts.describe ~= nil then t.describe = type(opts.describe) == "function" and opts.describe or nil end
    if opts.option ~= nil then t.option = type(opts.option) == "string" and opts.option or nil end
    t.height = t.frame:SetContent(t)
    t.remaining = effectiveDuration(t)
    t.describedSecond = nil -- (a restarted countdown writes its text afresh)
end

-- Bring a toast to the front of the stack (opts.raise).
local function raise(t)
    if list[1] == t then return end
    for i, other in ipairs(list) do
        if other == t then table.remove(list, i); break end
    end
    table.insert(list, 1, t)
end

-- toastType nil = the plain toast(): a new one is "default", an update keeps the type it has.
local function show(toastType, message, opts)
    opts = type(opts) == "table" and opts or {}
    local id = opts.id
    if id == nil then nextId = nextId + 1; id = "toast" .. nextId end

    local merged = { message = message, type = toastType }
    for key, value in pairs(opts) do merged[key] = value end
    merged.message, merged.type = message, toastType or opts.type
    if previewing then
        -- a sample is never a live card: its own id (so it cannot replace a real warning), always in front, and not
        -- closed with a finer switch (an option the user has off is the reason to press Test)
        id = "preview:" .. tostring(id)
        merged.id, merged.raise, merged.option = id, true, false
    end

    local t = byId[id]
    if t and not t.leaving then
        apply(t, merged)
        if merged.raise then raise(t) end
        relayout()
        return id
    end

    t = { id = id, type = "default", dismissible = true, cy = 0, cs = 1, ca = 0, ty = 0, ts = 1, ta = 1, height = 56,
          owner = ns.currentHook() } -- the hook that made it: switching that hook off takes its toasts with it
    start() -- shown before it is measured
    t.frame = ns.acquireFrame(container)
    table.insert(list, 1, t)
    byId[id] = t
    apply(t, merged)
    relayout()
    t.cy, t.cs, t.ca = t.ty + SLIDE, t.ts, 0 -- slide down into place
    local shown = 0
    for _, other in ipairs(list) do if not other.leaving then shown = shown + 1 end end
    for i = #list, 1, -1 do -- too many: the oldest go
        if shown <= MAX_TOASTS then break end
        if not list[i].leaving then close(list[i], "manual"); shown = shown - 1 end
    end
    start()
    return id
end

function ToastMix.toast(message, opts) return show(nil, message, opts) end
function ToastMix.success(message, opts) return show("success", message, opts) end
function ToastMix.error(message, opts) return show("error", message, opts) end
function ToastMix.warning(message, opts) return show("warning", message, opts) end
function ToastMix.info(message, opts) return show("info", message, opts) end
function ToastMix.loading(message, opts) return show("loading", message, opts) end

function ToastMix.update(id, opts)
    local t = byId[id]
    if not t or t.leaving or type(opts) ~= "table" then return false end
    apply(t, opts)
    if opts.raise then raise(t) end
    relayout()
    return true
end

function ToastMix.dismiss(id)
    if id == nil then
        for _, t in ipairs({ unpack(list) }) do close(t, "manual") end
        return true
    end
    local t = byId[id]
    if t and not t.leaving then close(t, "manual"); return true end
    return false
end

--------------------------------------------------------------------------------
-- Hooks
--------------------------------------------------------------------------------

-- A hook is set up when it is switched on and goes fully quiet when it is switched off: its event frames stop, its
-- pending timers and bound callbacks do nothing, and its toasts close. Switching it on again sets it up afresh (new
-- state), so nothing it counted before carries over. To know whose code is running, every event, timer and bound
-- callback of a hook runs with that hook as `current`; each one-off instance is told apart by `generation`.

local hooks, hookByName = {}, {}
local current -- the hook whose code is running now, or nil

function ns.currentHook() return current end

function ToastMix.RegisterHook(name, setup, info)
    if type(name) ~= "string" or type(setup) ~= "function" or hookByName[name] then return end
    local hook = { name = name, setup = setup, generation = 0, active = false, frames = {},
        label = type(info) == "table" and info.label or nil, description = type(info) == "table" and info.description or nil,
        preview = type(info) == "table" and type(info.preview) == "function" and info.preview or nil }
    hooks[#hooks + 1] = hook
    hookByName[name] = hook
end

-- Run fn(...) as `hook`'s code; errors go to the error handler and `current` is put back either way.
local function within(hook, fn, ...)
    local previous = current
    current = hook
    local ok, err = pcall(fn, ...)
    current = previous
    if not ok then geterrorhandler()(err) end
end

-- Whether code captured from `hook` at `generation` may still run (code outside any hook always may).
local function live(hook, generation)
    return hook == nil or (hook.active and hook.generation == generation)
end

local function enable(hook)
    if hook.active then return end
    hook.generation = hook.generation + 1
    hook.active, hook.frames = true, {}
    within(hook, hook.setup)
end

local function disable(hook)
    if not hook.active then return end
    hook.active = false
    hook.generation = hook.generation + 1
    for _, frame in ipairs(hook.frames) do
        frame:UnregisterAllEvents()
        frame:SetScript("OnEvent", nil)
    end
    hook.frames = {}
    for _, t in ipairs({ unpack(list) }) do
        if t.owner == hook then close(t, "manual") end
    end
end

-- The hooks in the order they were registered: { name, label, description, preview } for the settings page.
function ns.hookList()
    local result = {}
    for _, hook in ipairs(hooks) do
        result[#result + 1] = { name = hook.name, label = hook.label or hook.name, description = hook.description,
            preview = hook.preview ~= nil }
    end
    return result
end

-- The master switch (ToastMixDB.enabled, on unless switched off): off, every hook is down whatever its own switch says,
-- and the hooks' own switches are kept, so on again brings back exactly what was on.
function ns.isMasterEnabled() return not (ToastMixDB and ToastMixDB.enabled == false) end

-- A hook's own switch (what the page shows; whether it runs also needs the master).
function ns.isHookEnabled(name) return not (ToastMixDB and ToastMixDB.hooks and ToastMixDB.hooks[name] == false) end

local function applyHook(hook)
    if ns.isMasterEnabled() and ns.isHookEnabled(hook.name) then enable(hook) else disable(hook) end
end

function ns.setHookEnabled(name, on)
    local hook = hookByName[name]
    if not hook or not ToastMixDB then return end
    ToastMixDB.hooks[name] = on and true or false
    applyHook(hook)
end

function ns.setMasterEnabled(on)
    if not ToastMixDB then return end
    ToastMixDB.enabled = on and true or false
    for _, hook in ipairs(hooks) do applyHook(hook) end
end

-- One or two samples of what a hook shows (its `preview`), made as that hook, whether it is on or not. While it runs,
-- show() gives every toast a "preview:" id and brings it to the front, and the hook's finer switches and timers are
-- out of play (ns.option, ns.after), so a sample never touches a card the game made.
function ns.previewHook(name)
    local hook = hookByName[name]
    if not (hook and hook.preview) then return end
    previewing = true
    within(hook, hook.preview) -- (errors go to the handler; the flag is put back either way)
    previewing = false
end

-- The display settings take hold: the size of the cards (and so where the stack hangs), the stack and the timers.
function ns.applyDisplay()
    container:SetScale(ns.scale())
    if ns.applyAnchor then ns.applyAnchor() end -- (Anchor.lua)
    relayout()
end

-- Everything on the settings page back to what a fresh install has.
function ns.resetAll()
    if not ToastMixDB then return end
    ToastMixDB.hooks, ToastMixDB.options = {}, {}
    ToastMixDB.enabled, ToastMixDB.display, ToastMixDB.position = nil, nil, nil
    for key in pairs(lastShown) do lastShown[key] = nil end
    for _, hook in ipairs(hooks) do
        ToastMixDB.hooks[hook.name] = true
        applyHook(hook)
    end
    ns.applyDisplay()
    ns.setMinimapButtonShown(true) -- (Minimap.lua)
end

-- "Same player again": the quiet time (seconds, a display setting: `again`, or the one a hook names) after a toast about a
-- player before the next one about them. A hook asks before it makes a NEW card for `key` (a name of its own kind:
-- "friend:Zoe", "whisper:Zoe", so a whisper is not held back by the same player coming online). True = stay quiet;
-- otherwise the moment is noted. ns.touch(key) notes a moment without asking (someone seen leaving), which starts the
-- wait over: a player who keeps coming and going stays quiet until they have been away for the whole wait. Off (0) and a sample (Test button) never hold anything back; a card that is still up is updated,
-- not asked about.
function ns.quiet(key, setting)
    local wait = ns.display(setting or "again")
    if previewing or wait <= 0 or not GetTime then return false end
    local now = GetTime()
    local last = lastShown[key]
    if last and now - last < wait then return true end
    lastShown[key] = now
    return false
end

function ns.touch(key)
    if not previewing and GetTime then lastShown[key] = GetTime() end
end

-- Finer switches inside a hook (the XP minute summary, the gray item summary...), read when a toast is about to be
-- shown: ToastMixDB.options[key], on unless switched off. Switching one off closes the toasts made with option = key
-- (the ones that stay up, such as the enemies card, would otherwise be left with nobody to close them).
function ns.option(key)
    if previewing then return true end -- (a sample shows whatever the finer switches say)
    return not (ToastMixDB and ToastMixDB.options and ToastMixDB.options[key] == false)
end
function ns.setOption(key, on)
    if not ToastMixDB then return end
    ToastMixDB.options[key] = on and true or false
    if not on then
        for _, t in ipairs({ unpack(list) }) do
            if t.option == key then close(t, "manual") end
        end
    end
end

-- C_Timer.After for hook code: does nothing if the hook has been switched off (or off and on again) meanwhile.
function ns.after(seconds, fn)
    if previewing then return end -- (a sample's follow-up would update a live card of the same kind)
    local hook, generation = current, current and current.generation
    C_Timer.After(seconds, function()
        if live(hook, generation) then within(hook, fn) end
    end)
end

-- fn wrapped the same way, for callbacks the game calls (hooksecurefunc and the like), which cannot be removed.
function ns.bind(fn)
    local hook, generation = current, current and current.generation
    return function(...)
        if live(hook, generation) then within(hook, fn, ...) end
    end
end

-- Helpers for the hook files.

-- A GlobalString format ("You receive loot: %s.") as a Lua pattern.
function ns.pattern(format)
    if type(format) ~= "string" then return nil end
    local pattern = format:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
    pattern = pattern:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
    return "^" .. pattern .. "$"
end

-- string.match that tolerates secret or missing text.
function ns.match(text, pattern)
    if type(text) ~= "string" or not pattern then return end
    if issecretvalue and issecretvalue(text) then return end
    local result = { pcall(string.match, text, pattern) }
    if result[1] then return unpack(result, 2) end
end

-- One frame listening for the given events ({ EVENT = function(...) }); events this client lacks are skipped.
-- `unitEvents` ({ UNIT_HEALTH = "player" }) lists events to listen to for one unit only, so a busy raid does not
-- call us for every unit.
-- Made during a hook's setup, the frame belongs to that hook and stops when it is switched off.
function ns.listen(handlers, unitEvents)
    local hook, generation = current, current and current.generation
    local frame = CreateFrame("Frame")
    if hook then hook.frames[#hook.frames + 1] = frame end
    for event in pairs(handlers) do
        local unit = unitEvents and unitEvents[event]
        if unit and frame.RegisterUnitEvent then
            pcall(frame.RegisterUnitEvent, frame, event, unit)
        else
            pcall(frame.RegisterEvent, frame, event)
        end
    end
    frame:SetScript("OnEvent", function(_, event, ...)
        local handler = handlers[event]
        if handler and live(hook, generation) then within(hook, handler, ...) end
    end)
    return frame
end

-- A value that may be secret (combat restrictions): nil when it is, so callers can just skip.
function ns.readable(value)
    if issecretvalue and issecretvalue(value) then return nil end
    return value
end

-- A description's lines, one fact each: the non-empty pieces, one under the other.
function ns.line(...)
    local parts = {}
    for i = 1, select("#", ...) do
        local piece = select(i, ...)
        if piece and piece ~= "" then parts[#parts + 1] = piece end
    end
    return #parts > 0 and table.concat(parts, "\n") or nil
end

-- One labelled fact for a description line, like a definition list: the label muted, the value as the text is. Nothing
-- (so ns.line leaves it out) when there is no value.
local function muted() return ns.hex(ns.Style.COLORS.muted) end
function ns.field(label, value)
    if value == nil or value == "" then return nil end
    return muted() .. label .. "|r  " .. tostring(value)
end

-- A line of advice or explanation ("repair at a vendor"), muted like a label: not a fact of the toast.
function ns.hint(text)
    if text == nil or text == "" then return nil end
    return muted() .. text .. "|r"
end

-- A class's icon: texture and coordinates (from the class file name, "WARRIOR"), or nil.
function ns.classIcon(classFile)
    classFile = ns.readable(classFile)
    local coords = type(classFile) == "string" and CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[classFile:upper()]
    if coords then return "Interface\\TargetingFrame\\UI-Classes-Circles", coords end
end

-- A class's colour as {r,g,b} and "|cffrrggbb", or nil.
function ns.classColor(classFile)
    classFile = ns.readable(classFile)
    local c = type(classFile) == "string" and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile:upper()]
    if c then return { c.r, c.g, c.b }, string.format("|cff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255) end
end

-- A class's file name ("WARRIOR") from its localized name ("Warrior"), for the friend list, which gives only that.
function ns.classFileFromName(className)
    className = ns.readable(className)
    if type(className) ~= "string" then return nil end
    for _, names in ipairs({ LOCALIZED_CLASS_NAMES_MALE or {}, LOCALIZED_CLASS_NAMES_FEMALE or {} }) do
        for file, name in pairs(names) do
            if name == className then return file end
        end
    end
end

-- A fixed window that sums what is added to it: the first add(key, n) opens it, and `seconds` later
-- onFlush(totals) runs with { key = sum } and the window starts empty again. Nothing added, nothing runs.
function ns.window(seconds, onFlush)
    local window = { totals = {}, open = false }
    local function flush()
        local totals = window.totals
        window.totals, window.open = {}, false
        onFlush(totals)
    end
    function window.add(key, n)
        window.totals[key] = (window.totals[key] or 0) + (n or 1)
        if not window.open then
            window.open = true
            ns.after(seconds, flush)
        end
    end
    return window
end

-- A kill that gave experience: the mob's name and the XP, from the game's "%s dies, you gain %d experience." line.
-- Every named variant (rested bonus, group bonus, raid penalty) starts with that sentence, so only the start is
-- matched. XP without a name (quests, exploration) is not a kill and gives nil.
local killPattern
function ns.killed(message)
    if killPattern == nil then
        local format = type(_G.COMBATLOG_XPGAIN_FIRSTPERSON) == "string" and _G.COMBATLOG_XPGAIN_FIRSTPERSON
            or "%s dies, you gain %d experience."
        local pattern = ns.pattern((format:gsub("%.$", "")))
        killPattern = pattern and pattern:gsub("%$$", "") or false
    end
    if not killPattern then return end
    local name, xp = ns.match(message, killPattern)
    if name then return name, tonumber(xp) end
end

-- A gained link in a chat line. `specs` is tried in order, each { globalName, english }: the game's string, or the
-- English when this client lacks it. A multiple form has to come before the single form that would swallow its count.
-- A global whose name contains MULTIPLE carries a count; any other match counts as one. Returns the link, its id,
-- the count and the spec that matched. Nothing when none match, and no later spec when the first link has no id.
local compiledGains = setmetatable({}, { __mode = "k" })

function ns.matchGain(message, specs, kind)
    local patterns = compiledGains[specs]
    if not patterns then
        patterns = {}
        for _, spec in ipairs(specs) do
            local format = type(_G[spec[1]]) == "string" and _G[spec[1]] or spec[2]
            local pattern = ns.pattern(format)
            if pattern then
                patterns[#patterns + 1] = { pattern = pattern, spec = spec, multiple = spec[1]:find("MULTIPLE", 1, true) ~= nil }
            end
        end
        compiledGains[specs] = patterns
    end
    for _, p in ipairs(patterns) do
        local link, count = ns.match(message, p.pattern)
        if link then
            local id = tonumber(link:match(kind .. ":(%d+)"))
            if not id then return end
            return link, id, p.multiple and tonumber(count) or 1, p.spec
        end
    end
end

-- Your own loot line: the item link, its item id, the count, and how it came ("loot", "pushed" for an item handed to
-- you, "created" for crafting). Nil for someone else's loot, or a line with no item. Multiple forms come first.
local LOOT_SPECS = {
    { "LOOT_ITEM_SELF_MULTIPLE", "You receive loot: %sx%d." }, { "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "You receive item: %sx%d." },
    { "LOOT_ITEM_CREATED_SELF_MULTIPLE", "You create: %sx%d." },
    { "LOOT_ITEM_SELF", "You receive loot: %s." }, { "LOOT_ITEM_PUSHED_SELF", "You receive item: %s." },
    { "LOOT_ITEM_CREATED_SELF", "You create: %s." },
}

function ns.ownLoot(message)
    local link, itemID, count, spec = ns.matchGain(message, LOOT_SPECS, "item")
    if not link then return end
    local how = spec[1]:find("PUSHED", 1, true) and "pushed" or spec[1]:find("CREATED", 1, true) and "created" or "loot"
    return link, itemID, count, how
end

-- A colour as "|cffrrggbb" text.
function ns.hex(c)
    return string.format("|cff%02x%02x%02x", (c[1] or 1) * 255, (c[2] or 1) * 255, (c[3] or 1) * 255)
end

SLASH_TOASTER1 = "/toaster"
SlashCmdList.TOASTER = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "clear" then ToastMix.dismiss()
    elseif (msg == "unlock" or msg == "move") and ns.setUnlocked then -- (Anchor.lua)
        ns.setUnlocked(msg == "unlock" or not ns.isUnlocked())
    elseif msg == "lock" and ns.setUnlocked then ns.setUnlocked(false)
    elseif msg == "reset" and ns.resetAnchor then ns.resetAnchor()
    elseif msg == "minimap" then -- (Minimap.lua)
        ns.setMinimapButtonShown(not ns.isMinimapButtonShown())
        print("|cff55ff55Toaster|r minimap button " .. (ns.isMinimapButtonShown() and "shown" or "hidden; /toaster minimap brings it back"))
    elseif ns.openSettings then ns.openSettings() -- (Options.lua)
    else print("|cff55ff55Toaster|r /toaster clear - dismiss every toast; /toaster unlock, lock, reset - move the stack; /toaster minimap - show or hide the minimap button") end
end

local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    ToastMixDB = type(ToastMixDB) == "table" and ToastMixDB or {}
    ToastMixDB.hooks = type(ToastMixDB.hooks) == "table" and ToastMixDB.hooks or {}
    ToastMixDB.options = type(ToastMixDB.options) == "table" and ToastMixDB.options or {}
    ns.atLogin = true -- hooks set up now are set up by the login, not by a switch in the settings
    for _, hook in ipairs(hooks) do
        if ToastMixDB.hooks[hook.name] == nil then ToastMixDB.hooks[hook.name] = true end -- listed in the saved file
        if ToastMixDB.enabled ~= false and ToastMixDB.hooks[hook.name] ~= false then enable(hook) end
    end
    ns.atLogin = nil
    within(nil, ns.applyDisplay) -- (the cards' size, and where the stack hangs: Anchor.lua)
    if ns.createMinimapButton then within(nil, ns.createMinimapButton) end -- (Minimap.lua)
    if ns.registerSettings then within(nil, ns.registerSettings) end -- (Options.lua)
end)
