-- Halo: a ring round the mouse pointer. It makes the pointer easy to find and carries information through it.
--
--   Inner ring    always there; its colour is what is under the pointer: hostile / neutral / friendly by UnitReaction,
--                 grey for a dead unit, cyan for something you can interact with, white for nothing. It breathes in
--                 combat, snaps in larger when what is under the pointer changes, and breaks into dashes when your
--                 target is out of range of the spell you named.
--   GCD arc       a thin ring inside it that fills over the global cooldown.
--   Cast ring     outside it, only while you cast or channel: it fills as a cast goes and drains as a channel does.
--                 A failed or interrupted cast flashes it red.
--   Low health    a red glow behind the ring, beating, stronger the lower your health is.
--   Ripple        after the pointer has been still for a while, rings spread out from it: here it is.
--
-- Each of these is one switch (Settings.lua, Options.lua). Everything is read from the game's own statements, never
-- guessed. On this client some values are "secret" (health, cooldowns, ranges, in combat): Lua may not compare or
-- calculate with them, only hand them to the game's own widgets. So the cast and the global cooldown go to their
-- Cooldown frames as duration objects, the range to SetAlphaFromBoolean, the health through UnitHealthPercent and a
-- curve to SetAlpha, and the few values we do compare (a reaction, a castGUID) are checked with issecretvalue first.
-- A secret is never an error and never a guess: it is simply not used.
--
-- Our own frames only. The ring never takes the mouse; it hides while the camera is turned with the mouse.

local _, ns = ...
local cfg = ns.cfg

local Halo = {}
_G.Halo = Halo
ns.Halo = Halo

--------------------------------------------------------------------------------
-- Look. Sizes are UI units (UIParent's scale), like every other frame.
--------------------------------------------------------------------------------

local MEDIA = "Interface\\AddOns\\Halo\\Media\\"
local INNER = 44            -- diameter of the pointer ring
local GLOW = 70             -- ... of the low-health glow
local GAP = 1.5             -- between one ring and the next, in UI units, whatever the thickness

-- The rings sit tight against each other: each is sized from the one inside it, so the gap is GAP and no more.
-- These are the pixel radii of the drawn rings in the textures (tools/make_rings.py draws them; keep the two in step):
local RING_EDGES = { thin = { 54, 58 }, medium = { 51, 58 }, thick = { 47, 58 } } -- ring_*.tga, 64 px from the middle
local GCD_EDGES, GCD_HALF = { 57, 62 }, 64      -- gcd.tga
local CAST_EDGES, CAST_HALF = { 115, 126 }, 128 -- cast.tga

-- The diameters of the arc inside the ring and of the cast ring outside it, for a thickness.
local function geometry(thickness)
    local edges = RING_EDGES[thickness]
    local ringInner = INNER / 2 * edges[1] / 64
    local ringOuter = INNER / 2 * edges[2] / 64
    return {
        gcd = 2 * (ringInner - GAP) * GCD_HALF / GCD_EDGES[2],
        cast = 2 * (ringOuter + GAP) * CAST_HALF / CAST_EDGES[1],
    }
end
local OUTER = geometry("medium").cast   -- (the same for every thickness: they share an outer edge)
local GCD_SPELL = 61304     -- the game's "Global Cooldown" spell
local COMBAT_PULSE_HZ = 1.1
local COMBAT_SCALE = 0.10   -- how much the ring swells at the top of a pulse
local COMBAT_ALPHA = 0.35   -- how much it fades at the bottom of one
local SNAP = 0.30           -- extra size when what is under the pointer changes; settles in SNAP_TIME
local SNAP_TIME = 0.25
local EASE = 14             -- colour and combat easing speed
local FLASH_TIME = 0.45
local RIPPLE_TIME = 1.6     -- one ripple, from the ring out to nothing
local RIPPLE_REACH = 1.5    -- ... and how far beyond the ring it gets (a multiple of its size)
local BEAT_HZ = 1.3         -- the low-health glow's heartbeat

local COLORS = {
    none     = { 0.92, 0.92, 0.92 },
    hostile  = { 1.00, 0.22, 0.18 },
    neutral  = { 1.00, 0.84, 0.20 },
    friendly = { 0.30, 0.95, 0.42 },
    dead     = { 0.50, 0.50, 0.50 },
    object   = { 0.35, 0.85, 1.00 },
}
local CAST_COLOR    = { 1.00, 0.82, 0.30 }
local CHANNEL_COLOR = { 0.40, 0.80, 1.00 }
local FAIL_COLOR    = { 1.00, 0.22, 0.18 }
local GCD_COLOR     = { 1.00, 1.00, 1.00 }
local GLOW_COLOR    = { 1.00, 0.10, 0.08 }
local TRACK_ALPHA   = 0.18  -- the full circle behind a cast, so you see how far there is to go
local GCD_ALPHA     = 0.8

local function secret(value) return issecretvalue(value) end

--------------------------------------------------------------------------------
-- What is under the pointer
--------------------------------------------------------------------------------

local opt = {}              -- the settings as read on the last apply (so a frame never validates them)
local worldTooltip = false  -- the game is showing a tooltip for something in the world (an object, a node, a corpse)

-- One of COLORS' keys. UnitReaction: 1-3 hostile, 4 neutral, 5-8 friendly. A unit wins over an object.
function Halo.classify()
    if opt.hover and UnitExists("mouseover") then
        if UnitIsDead("mouseover") then return "dead" end
        local reaction = UnitReaction("player", "mouseover")
        if not secret(reaction) and reaction then
            if reaction <= 3 then return "hostile" end
            if reaction == 4 then return "neutral" end
            return "friendly"
        end
    end
    if worldTooltip and opt.objects and not UnitExists("mouseover") then return "object" end
    return "none"
end

-- The tooltip is the game's own statement that something is under the pointer; the mouse focus says it is the world
-- and not a button; and no unit is there, because a unit's tooltip is the same kind of tooltip. Read when the tooltip
-- shows, not every frame (GetMouseFoci makes a table). A tooltip fades out a moment after the pointer leaves, so a
-- unit that comes under the pointer ends the object too (UPDATE_MOUSEOVER_UNIT), or the ring would flash cyan after
-- every unit.
local function tooltipShown()
    if UnitExists("mouseover") then worldTooltip = false; return end
    local foci = GetMouseFoci()
    worldTooltip = foci ~= nil and foci[1] == WorldFrame
end
local function mouseoverChanged()
    if UnitExists("mouseover") then worldTooltip = false end
end
local function tooltipHidden() worldTooltip = false end

--------------------------------------------------------------------------------
-- Frames
--------------------------------------------------------------------------------

local root, inner, ring, dash, shadow, gcdCooldown, glowFrame, glow, ripple, rippleTexture
local cast, track, cooldown, driver

local function newCooldown(parent, texture)
    local c = CreateFrame("Cooldown", nil, parent, "CooldownFrameTemplate")
    c:SetPoint("CENTER")
    c:SetSwipeTexture(MEDIA .. texture)
    c:SetDrawEdge(false)
    c:SetDrawBling(false)
    c:SetHideCountdownNumbers(true)
    c.noCooldownCount = true -- keeps cooldown-text addons off it
    return c
end

-- The ring is drawn on the layer just under the one the minimap is on, so it never covers the minimap or the buttons
-- on its rim (they are drawn over it). The minimap's own layer is asked for, not assumed: another addon may move it.
-- Under a layer the ring does not know it stays where it was, on top, rather than lose its place.
local STRATA = { "BACKGROUND", "LOW", "MEDIUM", "HIGH", "DIALOG", "FULLSCREEN", "FULLSCREEN_DIALOG", "TOOLTIP" }

local function layerUnderMinimap()
    local minimap = Minimap and Minimap.GetFrameStrata and Minimap:GetFrameStrata()
    for i, name in ipairs(STRATA) do
        if name == minimap then return STRATA[math.max(1, i - 1)] end
    end
    return "TOOLTIP"
end

local layerNow -- the layer the ring is on

-- A frame and every frame under it: a child made before the move is not left behind.
local function setLayer(frame, strata)
    frame:SetFrameStrata(strata)
    for _, child in ipairs({ frame:GetChildren() }) do setLayer(child, strata) end
end

local function layer()
    if not root then return end
    local wanted = layerUnderMinimap()
    if wanted == layerNow then return end
    layerNow = wanted
    setLayer(root, wanted)
end

local function build()
    root = CreateFrame("Frame", "HaloFrame", UIParent)
    root:SetSize(OUTER, OUTER)
    layerNow = layerUnderMinimap()
    root:SetFrameStrata(layerNow) -- (the ring's frames, made next, start on it)
    root:SetFrameLevel(100)
    root:EnableMouse(false)

    glowFrame = CreateFrame("Frame", nil, root)
    glowFrame:SetSize(GLOW, GLOW)
    glowFrame:SetPoint("CENTER")
    glowFrame:EnableMouse(false)
    glow = glowFrame:CreateTexture(nil, "BACKGROUND")
    glow:SetAllPoints()
    glow:SetTexture(MEDIA .. "glow")
    glow:SetVertexColor(GLOW_COLOR[1], GLOW_COLOR[2], GLOW_COLOR[3], 1)
    glow:SetAlpha(0)

    ripple = CreateFrame("Frame", nil, root)
    ripple:SetSize(INNER, INNER)
    ripple:SetPoint("CENTER")
    ripple:EnableMouse(false)
    ripple:Hide()
    rippleTexture = ripple:CreateTexture(nil, "ARTWORK")
    rippleTexture:SetAllPoints()

    inner = CreateFrame("Frame", nil, root)
    inner:SetSize(INNER, INNER)
    inner:SetPoint("CENTER")
    inner:EnableMouse(false)

    shadow = inner:CreateTexture(nil, "BACKGROUND")
    shadow:SetAllPoints()
    shadow:SetTexture(MEDIA .. "shadow")

    ring = inner:CreateTexture(nil, "ARTWORK")
    ring:SetAllPoints()
    dash = inner:CreateTexture(nil, "ARTWORK")
    dash:SetAllPoints()
    dash:SetAlpha(0)

    gcdCooldown = newCooldown(inner, "gcd")
    gcdCooldown:SetReverse(true)                -- fills
    gcdCooldown:SetSwipeColor(GCD_COLOR[1], GCD_COLOR[2], GCD_COLOR[3], GCD_ALPHA)

    cast = CreateFrame("Frame", nil, root)
    cast:SetSize(OUTER, OUTER)
    cast:SetPoint("CENTER")
    cast:EnableMouse(false)
    cast:Hide()
    track = cast:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    track:SetTexture(MEDIA .. "cast")
    cooldown = newCooldown(cast, "cast")
    cooldown:SetAllPoints()

    driver = CreateFrame("Frame") -- separate from root, which is hidden during mouselook
end

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local state = "none"
local color = { COLORS.none[1], COLORS.none[2], COLORS.none[3] }
local snap = 0              -- 1 right after a change, down to 0
local inCombat = false
local combatMix = 0         -- 0..1, eases with inCombat so a pulse starts and ends softly
local clock = 0
local casting = false
local castID = nil          -- castGUID of the cast last shown; a failure flashes only if it is this cast's
local flash = 0             -- 1 right after a failed cast, down to 0
local shown = false
local lastX, lastY, still = nil, nil, 0
local rangeSpell = nil      -- spell ID of the spell named in the settings, if the game knows it
local rangeShown = false    -- the dashes are being driven by a range check (so they can be put back)
local healthCurve, healthCurveFor
local demo = nil            -- a running test: { kinds = {...}, t = seconds, length = seconds }

local function demoing(kind) return demo ~= nil and demo.kinds[kind] == true end

-- Equal, and neither a secret nor missing.
local function sameCast(a, b)
    if a == nil or b == nil or secret(a) or secret(b) then return false end
    return a == b
end

-- The player's cast, from the game and never from the events themselves, so a missed or reordered event cannot leave
-- the ring wrong. The timing goes to the Cooldown as the game's own duration object (it may be a secret). The one
-- thing taken from an event is the castGUID of a failure, to know whose it is.
local function refreshCast(event, eventCastID)
    if not opt.cast or demoing("cast") then return end
    local duration = UnitCastingDuration("player")
    local fill, tint = true, CAST_COLOR
    if duration then
        castID = select(7, UnitCastingInfo("player"))
    else
        duration = UnitChannelDuration("player")
        fill, tint = false, CHANNEL_COLOR
    end

    if duration then
        casting = true
        flash = 0
        cast:Show()
        track:SetVertexColor(tint[1], tint[2], tint[3], TRACK_ALPHA)
        cooldown:SetReverse(fill)       -- a cast fills the ring; a channel drains it
        cooldown:SetSwipeColor(tint[1], tint[2], tint[3], 1)
        cooldown:SetCooldownFromDurationObject(duration)
        return
    end

    casting = false
    cooldown:Clear()
    -- FAILED also fires for attempts that never became a cast (not ready, no resource, out of range), and STOP
    -- comes in either order with it. So flash only for a failure of the very cast the ring showed.
    if (event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_FAILED") and sameCast(eventCastID, castID) then
        castID = nil            -- one flash per cast, even if both events arrive
        flash = 1
        track:SetVertexColor(FAIL_COLOR[1], FAIL_COLOR[2], FAIL_COLOR[3], flash)
        cast:Show()
    elseif flash <= 0 then
        cast:Hide()
    end
end

-- The global cooldown: the game's duration object for its pseudo-spell. Zero when there is none, which the Cooldown
-- shows as nothing.
local function refreshGCD()
    if not opt.gcd or demoing("gcd") then return end
    local duration = C_Spell.GetSpellCooldownDuration(GCD_SPELL)
    if duration then gcdCooldown:SetCooldownFromDurationObject(duration) else gcdCooldown:Clear() end
end

-- Low health: the player's health fraction through a curve to the glow's opacity. 0 (nothing) at and above the
-- threshold, then a step up to 40% and on to 100% at zero. The curve works on secrets; Lua never sees the number.
local function curve(threshold)
    if healthCurveFor ~= threshold then
        local t = threshold / 100
        healthCurve = C_CurveUtil.CreateCurve()
        healthCurve:SetType(Enum.LuaCurveType.Linear)
        healthCurve:AddPoint(0.0, 1)
        healthCurve:AddPoint(t, 0.4)
        healthCurve:AddPoint(t + 0.001, 0)
        healthCurve:AddPoint(1.0, 0)
        healthCurveFor = threshold
    end
    return healthCurve
end

local function refreshHealth()
    if demoing("health") then return end
    if opt.health == 0 or UnitIsDeadOrGhost("player") then
        glow:SetAlpha(0)
        return
    end
    glow:SetAlpha(UnitHealthPercent("player", true, curve(opt.health)))
end

-- The spell named in the settings, as the game knows it. A name, or an ID.
local function resolveRangeSpell()
    rangeSpell = nil
    local text = opt.rangeSpell
    if text and text ~= "" then
        local info = C_Spell.GetSpellInfo(tonumber(text) or text)
        rangeSpell = info and info.spellID or nil
    end
end

-- The solid ring and the dashed ring trade places on the range check, which may be a secret: SetAlphaFromBoolean takes it.
local function setRange()
    if demoing("range") then return end
    if rangeSpell and UnitExists("target") then
        local inRange = C_Spell.IsSpellInRange(rangeSpell, "target")
        -- nil is the game saying nothing about range (the spell cannot be used on that target): no dashes then
        if secret(inRange) or inRange ~= nil then
            ring:SetAlphaFromBoolean(inRange, 1, 0)
            dash:SetAlphaFromBoolean(inRange, 0, 1)
            rangeShown = true
            return
        end
    end
    if rangeShown then
        ring:SetAlpha(1)
        dash:SetAlpha(0)
        rangeShown = false
    end
end

local function refreshAll()
    if not root then return end
    refreshCast()
    refreshGCD()
    refreshHealth()
    setRange()
end

--------------------------------------------------------------------------------
-- A test: what the ring would do, without the game having to do it
--------------------------------------------------------------------------------

local ALL = { hover = true, combat = true, cast = true, gcd = true, range = true, health = true, idle = true }
local DEMO_STATES = { "hostile", "neutral", "friendly", "dead", "object", "none" }

-- Halo.demo(kind): "hover", "combat", "cast", "gcd", "range", "health", "idle"; nil runs them all together.
-- A test is never held back by the switches: it shows what that switch would do.
function Halo.demo(kind, length)
    if not root then return end
    if demo then cast:Hide(); cooldown:Clear(); gcdCooldown:Clear() end
    demo = { kinds = kind and { [kind] = true } or ALL, t = 0, length = length or (kind and 5 or 9) }
end

local function stopDemo()
    demo = nil
    casting = false
    flash = 0
    cast:Hide()
    cooldown:Clear()
    gcdCooldown:Clear()
    ring:SetAlpha(1)
    dash:SetAlpha(0)
    rangeShown = false
    glow:SetAlpha(0)
    refreshAll()
end

local function driveDemo()
    local t = demo.t
    if demoing("cast") then
        local slot = math.floor(t / 3.2)
        if demo.cast ~= slot then
            demo.cast = slot
            local fill = slot % 2 == 0
            local tint = fill and CAST_COLOR or CHANNEL_COLOR
            cast:Show()
            track:SetVertexColor(tint[1], tint[2], tint[3], TRACK_ALPHA)
            cooldown:SetReverse(fill)
            cooldown:SetSwipeColor(tint[1], tint[2], tint[3], 1)
            cooldown:SetCooldown(GetTime(), 3)
        end
    end
    if demoing("gcd") then
        local slot = math.floor(t / 2)
        if demo.gcd ~= slot then
            demo.gcd = slot
            gcdCooldown:SetCooldown(GetTime(), 1.5)
        end
    end
    if demoing("range") then
        local out = math.floor(t / 1.2) % 2 == 1
        ring:SetAlpha(out and 0 or 1)
        dash:SetAlpha(out and 1 or 0)
    end
    if demoing("health") then
        glow:SetAlpha(0.4 + 0.6 * (0.5 + 0.5 * math.sin(t * 1.6)))
    end
end

--------------------------------------------------------------------------------
-- Every frame
--------------------------------------------------------------------------------

local function onUpdate(_, dt)
    if IsMouselooking() then
        if shown then root:Hide(); shown = false end
        return
    end
    if not shown then root:Show(); shown = true end

    -- Follow the pointer.
    local x, y = GetCursorPosition()
    local s = UIParent:GetEffectiveScale()
    root:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / s, y / s)

    clock = clock + dt
    if demo then
        demo.t = demo.t + dt
        if demo.t > demo.length then stopDemo() else driveDemo() end
    end
    local k = 1 - math.exp(-dt * EASE)

    -- Colour follows what is under the pointer.
    local now = demoing("hover") and DEMO_STATES[math.floor(demo.t / 0.8) % #DEMO_STATES + 1] or Halo.classify()
    if now ~= state then
        state = now
        if opt.snap then snap = 1 end
    end
    local target = COLORS[state]
    for i = 1, 3 do color[i] = color[i] + (target[i] - color[i]) * k end
    ring:SetVertexColor(color[1], color[2], color[3], 1)
    dash:SetVertexColor(color[1], color[2], color[3], 1)

    -- Size and opacity: the combat pulse, the snap, and the settings.
    local fighting = demoing("combat") or (opt.combat and inCombat)
    combatMix = combatMix + ((fighting and 1 or 0) - combatMix) * k
    snap = math.max(0, snap - dt / SNAP_TIME)
    local wave = 0.5 + 0.5 * math.sin(clock * 2 * math.pi * COMBAT_PULSE_HZ)
    local grow = opt.size * (1 + combatMix * COMBAT_SCALE * wave + SNAP * snap)
    inner:SetScale(grow)                -- (the GCD arc is inside it and swells with it)
    inner:SetAlpha(opt.opacity * (1 - combatMix * COMBAT_ALPHA * (1 - wave)))
    cast:SetScale(grow)                 -- so the cast ring stays exactly one GAP outside however the ring swells
    glowFrame:SetScale(opt.size)

    -- Low health: the heartbeat (the glow's strength is set from the game's health, not here).
    local beat = 0.5 + 0.5 * math.sin(clock * 2 * math.pi * BEAT_HZ)
    glowFrame:SetAlpha(0.45 + 0.55 * beat * beat)

    -- The range check follows the target as it moves.
    setRange()

    -- A failed cast flashes the outer ring and fades.
    if flash > 0 then
        flash = math.max(0, flash - dt / FLASH_TIME)
        track:SetVertexColor(FAIL_COLOR[1], FAIL_COLOR[2], FAIL_COLOR[3], flash)
        if flash == 0 and not casting then cast:Hide() end
    end

    -- Still pointer: ripples spread from the ring until it moves.
    if x == lastX and y == lastY then still = still + dt else still = 0 end
    lastX, lastY = x, y
    local waiting = demoing("idle") and demo.t or (opt.idle > 0 and still >= opt.idle and still - opt.idle)
    if waiting then
        local phase = (waiting % RIPPLE_TIME) / RIPPLE_TIME
        local eased = 1 - (1 - phase) * (1 - phase)
        ripple:Show()
        ripple:SetScale(opt.size * (1 + (RIPPLE_REACH - 1) * eased))
        ripple:SetAlpha(0.8 * (1 - phase))
        rippleTexture:SetVertexColor(color[1], color[2], color[3], 1)
    elseif ripple:IsShown() then
        ripple:Hide()
    end
end

--------------------------------------------------------------------------------
-- Events and settings
--------------------------------------------------------------------------------

local CAST_EVENTS = {
    "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED",
    "UNIT_SPELLCAST_DELAYED", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_STOP",
    "UNIT_SPELLCAST_CHANNEL_UPDATE",
}
local HEALTH_EVENTS = { "UNIT_HEALTH", "UNIT_MAXHEALTH" }
local LIFE_EVENTS = { "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST" }
local COMBAT_EVENTS = { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }

local function listen(events, on, unit)
    for _, event in ipairs(events) do
        if on then
            if unit then driver:RegisterUnitEvent(event, unit) else driver:RegisterEvent(event) end
        else
            driver:UnregisterEvent(event)
        end
    end
end

local function onEvent(_, event, _, eventCastID)
    if event == "PLAYER_REGEN_DISABLED" then
        inCombat = true
    elseif event == "PLAYER_REGEN_ENABLED" then
        inCombat = false
    elseif event == "PLAYER_ENTERING_WORLD" then
        layer() -- the minimap may have been moved to another layer by an addon since the last look
        inCombat = opt.combat and UnitAffectingCombat("player") and true or false
        refreshAll()
    elseif event == "SPELL_UPDATE_COOLDOWN" then
        refreshGCD()
    elseif event == "SPELLS_CHANGED" then
        resolveRangeSpell()
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        mouseoverChanged()
    elseif event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH" or event == "PLAYER_DEAD" or event == "PLAYER_ALIVE"
        or event == "PLAYER_UNGHOST" then
        refreshHealth()
    else
        refreshCast(event, eventCastID)
    end
end

-- Reads the settings and puts the ring, its textures and its events as they say. Switching a signal off stops
-- listening for it; nothing runs for what is off.
local function apply()
    if not root then return end
    for _, key in ipairs(cfg.order) do opt[key] = cfg.get(key) end

    local on = opt.enabled
    listen(CAST_EVENTS, on and opt.cast, "player")
    listen(COMBAT_EVENTS, on and opt.combat)
    listen({ "SPELL_UPDATE_COOLDOWN" }, on and opt.gcd)
    listen(HEALTH_EVENTS, on and opt.health > 0, "player")
    listen(LIFE_EVENTS, on and opt.health > 0)
    listen({ "SPELLS_CHANGED" }, on and opt.rangeSpell ~= "")
    listen({ "UPDATE_MOUSEOVER_UNIT" }, on and opt.objects)
    if not opt.objects then worldTooltip = false end
    if on then driver:RegisterEvent("PLAYER_ENTERING_WORLD") else driver:UnregisterEvent("PLAYER_ENTERING_WORLD") end

    if not on then
        driver:SetScript("OnUpdate", nil)
        root:Hide()
        shown = false
        demo = nil
        return
    end
    driver:SetScript("OnUpdate", onUpdate)

    local g = geometry(opt.thickness)
    gcdCooldown:SetSize(g.gcd, g.gcd)
    cast:SetSize(g.cast, g.cast)
    root:SetSize(g.cast, g.cast)

    ring:SetTexture(MEDIA .. "ring_" .. opt.thickness)
    dash:SetTexture(MEDIA .. "dash_" .. opt.thickness)
    rippleTexture:SetTexture(MEDIA .. "ring_thin")

    inCombat = opt.combat and UnitAffectingCombat("player") and true or false
    resolveRangeSpell()
    if not opt.cast and not demoing("cast") then casting = false; flash = 0; cast:Hide(); cooldown:Clear() end
    if not opt.gcd and not demoing("gcd") then gcdCooldown:Clear() end
    if opt.rangeSpell == "" and rangeShown and not demoing("range") then
        ring:SetAlpha(1); dash:SetAlpha(0); rangeShown = false
    end
    refreshAll()
end

local function start()
    build()
    layer()
    driver:SetScript("OnEvent", onEvent)
    GameTooltip:HookScript("OnShow", tooltipShown)
    GameTooltip:HookScript("OnHide", tooltipHidden)
    cfg.listen(apply)
    apply()
end

-- SavedVariables are there from PLAYER_LOGIN on.
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    start()
end)

-- The spell the settings name, as the game knows it (nil if it does not).
function Halo.rangeSpellName()
    if not rangeSpell then return nil end
    local info = C_Spell.GetSpellInfo(rangeSpell)
    return info and info.name or nil
end

-- Tests drive these directly.
Halo._test = {
    start = start,
    update = function(dt) onUpdate(nil, dt) end,
    event = function(event, castGUID) onEvent(nil, event, "player", castGUID) end,
    frames = function()
        return { root = root, inner = inner, ring = ring, dash = dash, cast = cast, track = track, cooldown = cooldown,
            gcd = gcdCooldown, glow = glow, glowFrame = glowFrame, ripple = ripple, driver = driver }
    end,
    colors = COLORS,
    constants = { INNER = INNER, OUTER = OUTER, GAP = GAP, SNAP = SNAP, FLASH_TIME = FLASH_TIME, RIPPLE_TIME = RIPPLE_TIME,
        GCD_SPELL = GCD_SPELL },
    geometry = geometry,
    edges = { ring = RING_EDGES, gcd = GCD_EDGES, gcdHalf = GCD_HALF, cast = CAST_EDGES, castHalf = CAST_HALF },
    tooltipShown = tooltipShown,
    tooltipHidden = tooltipHidden,
}
