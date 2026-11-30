# Halo

Part of **Brassware**, our set of World of Warcraft addons (Almanac, Atelier, Halo, Swatch, Tally, Toaster). With the Brassware addon installed, this addon's minimap button goes in Brassware's one button.

A ring round the mouse pointer, so you always find it, and so it carries information. Each signal is its own switch
on the settings page (Esc > Options > AddOns > Halo, or `/halo`), each with a Test button. A minimap button (left-click: the settings, right-click: test every signal, drag to move it) can be
hidden with the last switch on the page or `/halo minimap`.

The ring is drawn on the layer just under the one the minimap is on (asked of the minimap at login and again each
time the world loads, so it follows an addon that moved the minimap by then, not one that moves it later in the
session): under the minimap and the buttons on its rim, so it never covers them, and over the world. That also puts
it under the interface frames that are on the minimap's layer or above.

| Signal | What you see | Read from |
|---|---|---|
| What is under the pointer | ring colour: hostile red, neutral yellow, friendly green, dead grey, usable object cyan, nothing white; pops in larger when it changes | `UnitReaction` of `mouseover`; a world tooltip with the mouse over `WorldFrame` |
| Combat | the ring breathes | `PLAYER_REGEN_*` |
| Cast / channel | an outer ring fills (cast) or drains (channel); flashes red when that cast fails or is interrupted | `UnitCastingDuration` / `UnitChannelDuration`, the castGUID of the failure |
| Global cooldown | a thin arc inside the ring fills | `C_Spell.GetSpellCooldownDuration(61304)` |
| Range | the ring breaks into dashes when your target is out of range of the spell you name | `C_Spell.IsSpellInRange` |
| Low health | a red glow behind the ring, beating, stronger the lower your health | `UnitHealthPercent` through a curve |
| Still pointer | ripples spread from the ring until the pointer moves | `GetCursorPosition` |

On this client some values are secret in combat (health, cooldowns, ranges): Lua cannot compare or calculate with them,
so they go straight to the game's widgets (`SetCooldownFromDurationObject`, `SetAlphaFromBoolean`, `SetAlpha` through a
curve), and the few values compared in Lua are checked with `issecretvalue` first.

Files: `Settings.lua` (what can be set, limits, `HaloDB`), `Page.lua` (widgets, Toaster's plus a choice and a text
input), `Core.lua` (the ring), `Options.lua` (the page, `/halo`), `Minimap.lua` (the button).

`tools/make_rings.py` draws the textures, `tools/test_halo.lua` is the offline test (`lua5.1 tools/test_halo.lua`),
`tools/preview.py` renders `tools/preview.png`.
