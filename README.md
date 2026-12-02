# Brassware

Part of **Brassware**, our set of World of Warcraft addons (Almanac, Atelier, Automaton, Garrison, Halo, Swatch, Tally, Tether, Toaster). This is the
addon of the same name: **one minimap button for all of them.**

Each of our addons has its own round minimap button. With Brassware installed they stop drawing those on the minimap's
rim and put them in one flyout instead: a single Brassware button on the rim, and a click opens a small list with a
row per addon: its round icon and its name. A left or right click on a row does exactly what it did on the addon's own
button, and hovering it shows the addon's own tooltip. Without Brassware nothing changes: every addon keeps its own button.

- **Other addons' buttons are listed too, and taken off the rim.** Under our addons the flyout draws a rule and then a
  row for every other addon that has a button on the minimap, by name. A row shows the button's own icon, and a click
  on it runs the button's own click handler (left or right as you clicked; a button with its own tooltip function shows
  it). The list is read each time it opens, so a button an addon makes late is there the next time. The list is one column of
  at most sixteen rows (less on a small screen); a longer one scrolls with the mouse wheel, and a thin bar at its edge
  shows where you are. The rows are as wide as the longest name needs (158 to 268 pixels; a longer name is cut
  short with an ellipsis). The icons are 28 pixels in the list and 26 on the rim button (40 pixels across).
  While the Brassware button is on the screen, those other buttons are moved under a see-through frame (alpha 0, their mouse off) so they are not drawn
  or clicked twice. Only the parent changes: the button keeps its shown flag and its place, so its addon's own "hide the minimap
  icon" switch still works (a button its addon hides leaves the list), and it goes back where it was when Brassware's
  button is hidden, when none of our addons is registered, on `/brassware rim`, or when Brassware is removed. Only real
  buttons are moved (a button-type frame about rim-button size with a click script); anything else is listed and left
  on the rim. An addon that keeps moving its button back, more than ten times in a second, is let go. Without
  `hooksecurefunc` nothing is moved.
- **Click** the Brassware button to open or close the list. It also closes when you click a row (before the
  addon's window opens, so it is not covered), on Escape, and a moment after the pointer has left it.
- **Drag** the button to move it round the minimap. Where it sits is saved (`BrasswareDB.angle`).
- `/brassware` opens the flyout, `/brassware minimap` hides or shows the button (`BrasswareDB.hide`), `/brassware rim`
  leaves other addons' buttons on the rim or keeps them in the flyout (`BrasswareDB.keepRim`).
- Each addon's own "minimap button" switch (on its settings page, or its `/addon minimap`) now decides whether that
  addon is in the flyout. The Brassware button is only on the screen while some of our addons has a button in it (other addons' buttons alone do not
  bring it up, but `/brassware` still opens their list).
- Removing Brassware brings every addon's own button back where it was: they keep their saved place and switch while
  they are grouped.

## For addons: how to join

(The set's design tokens are not here but in Swatch, as `Swatch.UI`: an addon that uses them declares
`## Dependencies: Swatch`; see Swatch's README.)

Brassware is an **optional** dependency (`## OptionalDeps: Brassware` in the addon's toc). The addon checks for the global
`Brassware` **at `PLAYER_LOGIN`**, when every addon has loaded, so load order never matters, and registers its button
instead of drawing one:

```lua
local group = rawget(_G, "Brassware")
if group and group.Register and group.Register("Halo", {
    title = "Halo",                                        -- shown in tooltips and used to order the entries
    icon = "Interface\\AddOns\\Halo\\Media\\Halo",         -- the icon, shown round beside the title (masked like the rim button)
    onClick = function(mouseButton) end,                   -- "LeftButton" or "RightButton"
    tooltip = function(tooltip) end,                       -- fills GameTooltip, which is already owned (optional)
}) then
    -- grouped: do not create the rim button; use group.SetShown("Halo", on) for the addon's own switch
else
    -- Brassware is not installed (or refused the entry): make the addon's own rim button as before
end
```

| Call | |
|---|---|
| `Brassware.Register(id, { title, icon, onClick, tooltip })` | `true`, or `nil` for an entry it cannot use (no id, no icon, no click function). Registering an id again replaces it and keeps whether it was shown. |
| `Brassware.SetShown(id, on)` | The addon's own "show my button" switch. An entry starts shown. |
| `Brassware.Unregister(id)` | |
| `Brassware.Entries()` | `{ { id, title, icon, shown }, ... }` by title: a copy. |
| `Brassware.VERSION` | `1` |

Entries can arrive before Brassware's own button exists, and in any order: the button and the flyout follow the
entries. Brassware needs no other addon and no textures but the game's own.

### Finding the other addons' buttons

A row's name is found, not kept in a table: the title the owning addon gives itself in its toc (looked up with
`GetAddOnMetadata(name, "Title")`, or `C_AddOns.GetAddOnMetadata`, trying the name LibDBIcon lists the button by and
the frame's name without its `LibDBIcon10_` prefix and its `MinimapButton`-style ending), cleaned of colour codes, inline icons and a trailing version ("Questie v12.16.0" is "Questie"); else the `label` of the button's LibDBIcon data object; else the name pulled apart into words
(`ForeverDungeonJournalMinimapButton` is "Forever Dungeon Journal", `Leatrix_Plus` is "Leatrix Plus").

`Brassware.others()` (Discover.lua) returns `{ { id, name, title, frame, icon, atlas, coords, onClick, tooltip }, ... }` by title.
It reads LibDBIcon-1.0's button list when some addon carries that library, and the minimap's children whose name reads
as a button (`LibDBIcon10_*`, or one containing `MinimapButton`, `MinimapFrame`, `MinimapIcon`, `_Minimap_`, or ending in
`Minimap`). It leaves out frames without a name, hidden, forbidden or protected ones, names ending in a digit (pin pools), Blizzard's own (names the game
protects), map pins (`HandyNotes`, `TomTom`, `GatherMate` and the like), and Brassware's own button.

## Files

`src/Brassware.lua` (the registry), `Discover.lua` (finds the other addons' buttons), `Flyout.lua` (the window), `Minimap.lua` (the button, `BrasswareDB`,
`/brassware`), `Media/Brassware.tga` (the icon; the 1024 px source is `Art/Icon.png`).

`scripts/tools/make_icons.py` rebuilds the icon texture of every addon in the set (`<repo>/src/Media/<Addon>.tga`, 256 px) from its
painted source `Art/Icon.png`: it cuts the dark purple background out (drawn inside the round mask it showed as a
magenta ring), crops so the subject fills the mask, and writes an uncompressed 32-bit TGA. Needs Pillow and NumPy:
`python3 scripts/tools/make_icons.py [addon ...]`.

Offline checks, run from anywhere with `lua5.1`: `tools/test_brassware.lua` (the registry, the layout, the button and
the flyout against a stub game; `tools/world.lua` is the stub) and `scripts/tests/test_addons.lua` (loads each of the nine
addons' real `Minimap.lua` and checks what they do with a Brassware that takes, refuses or is missing) and
`tools/test_discover.lua` (the other addons' buttons: what is found and filtered, the two groups and the rule, the
columns) and `tools/test_tuck.lua` (taking them off the rim and giving them back), `tools/test_names.lua` (the names) and `tools/test_width.lua` (how wide the flyout is). None can show how it looks in the game, or that the client's real buttons, and the addons that own them, behave like the stubs.

Lint, from the repository root: `luacheck --std lua51 src/` (the settings are in `.luacheckrc`).

## Installing

For the Forever client (interface 16001). Download `Brassware-<version>.zip` from the
[latest release](https://github.com/csfh/brassware/releases/latest) and unzip it into the game's `Interface/AddOns` folder (the zip
holds the `Brassware` folder). Or, from a checkout, copy `src/Brassware.toc`, `src/*.lua` and `src/Media` into `Interface/AddOns/Brassware` (leave out `src/Art`, the 2 MB source painting, as the zip does).

## Licence

MIT, see [LICENSE](LICENSE).

## What is in this repository

| | |
| --- | --- |
| `src/` | the Brassware addon (copy it into `Interface/AddOns` as `Brassware` without `Art/`, or take the zip from the latest release) |
| `tools/` | its offline tests |
| `scripts/` | what serves all the Brassware addons: the test runner, the release script, the cross-addon tests and the icon builder ([`scripts/README.md`](scripts/README.md)) |
| `site/` | the source of [brassware.csfh.dev](https://brassware.csfh.dev) and its deploy script ([`site/README.md`](site/README.md)) |
