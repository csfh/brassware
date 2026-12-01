-- Offline test for the part of Brassware that takes other addons' minimap buttons off the rim once the flyout lists
-- them (Discover.lua: Brassware.tuck, Brassware.collect; Minimap.lua: when it applies, /brassware rim). A tucked button
-- is moved under a see-through frame (shown, alpha 0: a menu opened from it needs a visible owner) with its mouse off, so
-- it is not drawn or clicked there; it keeps its own shown flag and anchors, so its
-- addon's own Show/Hide still means what it meant, and it goes back where it was. Against a stub game. What it cannot
-- show: what the real client's buttons and the addons that own them do when their button's parent changes.
--   lua5.1 tools/test_tuck.lua        (from anywhere)

local here = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local addon = here .. "/../src/"
local W = dofile(here .. "/world.lua")

local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end

local function titles(list)
    local out = {}
    for _, e in ipairs(list) do out[#out + 1] = e.title end
    return table.concat(out, ",")
end

-- A minimap child: a small named button with a click script (width 31 as the rim buttons are), under the minimap.
local function button(name, extra)
    local b = W.newObject("button")
    b.GetName = function() return name end
    b.GetObjectType = function() return "Button" end
    b.width = 31
    b.level, b.strata = 7, "LOW"
    b.clicks = {}
    b.scripts.OnClick = function(self, mouseButton, down) b.clicks[#b.clicks + 1] = { self, mouseButton, down } end
    for k, v in pairs(extra or {}) do b[k] = v end
    return b
end

local function ours(title)
    return { title = title, icon = "Interface\\AddOns\\" .. title .. "\\Media\\" .. title, onClick = function() end }
end

-- A world with these children under the minimap, one of our addons registered, and the player logged in.
local function login(children, config)
    config = config or {}
    config.children = children
    local world = W.boot(config, addon)
    for _, child in ipairs(children) do child.parent = world.env.Minimap end
    if not config.none then world.env.Brassware.Register("halo", ours("Halo")) end
    world.login()
    return world
end

local function holderOf(b) return b.parent end -- (the parent a button has now)

--------------------------------------------------------------------------------
-- Which buttons are tucked, and when
--------------------------------------------------------------------------------

local lib = { calls = {} }
lib.GetButtonList = function() return { "Questie" } end
lib.RegisterCallback = function(owner, event, fn) lib.calls[#lib.calls + 1] = { owner, event, fn } end
local questie = button("LibDBIcon10_Questie")
local hand = button("MyAddonMinimapButton")
local notButton = button("FooMinimap", { GetObjectType = function() return "Frame" end })
local noScript = button("NoScriptMinimapButton")
noScript.scripts.OnClick = nil
local big = button("BigMinimapButton", { width = 200 })
local empty = button("ZeroMinimapButton", { width = 0 })
local noop = button("StuckMinimapButton")
local noopTries = 0
noop.SetParent = function() noopTries = noopTries + 1 end -- an addon that has made its button unmovable
lib.GetMinimapButton = function(_, name) return name == "Questie" and questie or nil end

local children = { questie, hand, notButton, noScript, big, empty, noop }
local world = login(children, { libs = { ["LibDBIcon-1.0"] = lib } })
local B = world.env.Brassware
local minimap = world.env.Minimap

local holder = holderOf(questie)
check(holder ~= nil and holder ~= minimap and holder.shown == true, "a LibDBIcon button is under a shown frame after login (a menu from it must have a visible owner)")
check(W.last(holder, "SetAlpha")[1] == 0, "... which is see-through")
check(W.last(questie, "EnableMouse")[1] == false, "... and the tucked button's mouse is off")
check(holderOf(hand) == holder, "so is a hand-made button, under the same one")
check(questie.shown == true and hand.shown == true, "each keeps its own shown flag: its addon's Show and Hide still mean what they did")
check(notButton.parent == minimap and noScript.parent == minimap, "a frame that is not a button, and a button with no click script, stay on the rim")
check(big.parent == minimap and empty.parent == minimap, "and so do buttons too big or too small to be a rim button")
check(noop.parent == minimap and noopTries == 1, "a button whose parent cannot be changed is left, and not recorded as tucked")
B.collect()
check(noopTries == 1, "...nor tried again")
check(titles(B.others()) == "Big,Foo,My Addon,No Script,Questie,Stuck,Zero",
    "tucked buttons are still listed (a hand-made one is no longer a child of the minimap): " .. titles(B.others()))
local listed = {}
for _, e in ipairs(B.others()) do listed[e.title] = e end
check(listed["My Addon"] ~= nil and listed.Questie ~= nil and listed.Foo ~= nil and listed.Big ~= nil,
    "...and so are the ones left on the rim")
check(B.isTucked(hand) == true and B.isTucked(notButton) == false, "isTucked says which")

-- the row still reaches the real button
listed["My Addon"].onClick("RightButton")
check(#hand.clicks == 1 and hand.clicks[1][1] == hand and hand.clicks[1][2] == "RightButton",
    "a click on its row still runs its own OnClick, with the real button")

-- its addon hides it: it drops out of the list, and stays where it is
hand.shown = false
local gone = true
for _, e in ipairs(B.others()) do if e.title == "My Addon" then gone = false end end
check(gone, "an addon that hides its own button takes it out of the list")
hand.shown = true

-- no addon of ours registered: no rim button, so nothing is tucked
local lonelyButton = button("LonelyMinimapButton")
local lonely = login({ lonelyButton }, { none = true })
check(lonely.env.Brassware.isTucked(lonelyButton) == false and lonelyButton.parent == lonely.env.Minimap,
    "with none of our addons registered nothing is tucked")

--------------------------------------------------------------------------------
-- Giving them back
--------------------------------------------------------------------------------

local slash = world.env.SlashCmdList.BRASSWARE
slash("minimap")
check(hand.parent == minimap and questie.parent == minimap, "hiding Brassware's own button gives every button back to the rim")
check(hand.level == 7 and hand.strata == "LOW", "with the frame level and strata it had")
slash("minimap")
check(holderOf(hand) == holder and holderOf(questie) == holder, "and showing it takes them in again")
slash("rim")
check(hand.parent == minimap and questie.parent == minimap, "/brassware rim leaves them on the rim")
check(world.printed[#world.printed]:find("rim"), "and says so")
check(world.env.BrasswareDB.keepRim == true, "and keeps that")
slash("rim")
check(holderOf(hand) == holder and not world.env.BrasswareDB.keepRim, "again, it takes them in")
world.env.Brassware.Unregister("halo")
check(hand.parent == minimap, "with none of our addons left (so no Brassware button) they are back on the rim")
world.env.Brassware.Register("halo", ours("Halo"))
check(holderOf(hand) == holder, "and they are tucked when one comes back")

--------------------------------------------------------------------------------
-- An addon that moves its button
--------------------------------------------------------------------------------

local other = W.newObject("frame")
hand:SetParent(other)
check(holderOf(hand) == holder, "an addon that moves its tucked button elsewhere finds it back under the hidden frame")
slash("rim")
check(hand.parent == other, "and gets it back where it last asked for it")
check(W.last(hand, "EnableMouse")[1] ~= false, "... with its mouse as it was")
slash("rim")

-- a fight: an addon that moves it back at once, again and again, is let go
local fighter = button("FighterMinimapButton")
children[#children + 1] = fighter
fighter.parent = minimap
B.collect()
check(holderOf(fighter) == holder, "a later button is tucked on the next look")
for _ = 1, 11 do fighter:SetParent(minimap) end
check(fighter.parent == minimap and B.isTucked(fighter) == false, "more than ten moves in a second: it is let go, back on the rim")
B.collect()
check(fighter.parent == minimap, "and not taken again")

local patient = button("PatientMinimapButton")
children[#children + 1] = patient
patient.parent = minimap
B.collect()
for _ = 1, 30 do
    world.clock.now = world.clock.now + 2
    patient:SetParent(minimap)
end
check(holderOf(patient) == holder and B.isTucked(patient), "an addon that now and then moves its button is not let go: the count is by the second")

--------------------------------------------------------------------------------
-- Buttons that come late
--------------------------------------------------------------------------------

local late = button("LateMinimapButton")
children[#children + 1] = late
late.parent = minimap
check(late.parent == minimap, "a button made after login is on the rim at first")
check(#world.timers == 2, "login asks for two more looks")
for _, timer in ipairs(world.timers) do timer[2]() end
check(holderOf(late) == holder, "which take it in")
check(lib.calls[1] and lib.calls[1][2] == "LibDBIcon_IconCreated", "and Brassware listens for LibDBIcon making a button")
local made = button("LibDBIcon10_Later")
children[#children + 1] = made
made.parent = minimap
lib.GetButtonList = function() return { "Questie", "Later" } end
lib.GetMinimapButton = function(_, name) return ({ Questie = questie, Later = made })[name] end
lib.calls[1][3]()
check(holderOf(made) == holder, "and takes it in at once")

-- Neither a creation nor a timer: an addon switches its minimap icon back on (a Show, no new button), or a
-- load-on-demand module makes a button long after login. Opening the flyout looks again.
local rimButton = world.named("BrasswareMinimapButton")
local switched = button("SwitchedMinimapButton")
switched.shown = false
children[#children + 1] = switched
switched.parent = minimap
for _, timer in ipairs(world.timers) do timer[2]() end
switched.shown = true
check(switched.parent == minimap, "a button its addon shows again later is on the rim until something looks")
local wayLate = button("WayLateMinimapButton")
children[#children + 1] = wayLate
wayLate.parent = minimap
rimButton.scripts.OnClick(rimButton, "LeftButton")
check(holderOf(switched) == holder and holderOf(wayLate) == holder, "opening the flyout takes in both, as it lists them")
rimButton.scripts.OnClick(rimButton, "LeftButton")

--------------------------------------------------------------------------------
-- Without the means to hear its owner, nothing is moved
--------------------------------------------------------------------------------

local plain = button("PlainMinimapButton")
local noHook = login({ plain }, { nohook = true })
check(plain.parent == noHook.env.Minimap, "a client with no hooksecurefunc leaves every button where it is")
check(titles(noHook.env.Brassware.others()) == "Plain", "but still lists it")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
