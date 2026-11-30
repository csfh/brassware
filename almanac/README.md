# Almanac

Part of **Brassware**, our set of World of Warcraft addons (Almanac, Atelier, Halo, Swatch, Tally, Toaster). With the Brassware addon installed, this addon's minimap button goes in Brassware's one button.

A World of Warcraft addon (Interface 16001, the Forever client) that writes a **full snapshot of your character** into
its saved variables every session, so that agents, LLMs and other addons can read it and help you play.

## When it snapshots

Twice per session:

1. **8 seconds after the world first loads** (login or `/reload`), when quests, bags and spells have finished loading
   (`trigger` = `login` or `reload`).
2. **At `PLAYER_LOGOUT`** (logout, quit or `/reload`), `trigger` = `logout`, when the player is still readable.

The game only writes saved variables at logout or `/reload`, so that snapshot is what the file shows as latest.
A real quit can fire after the client has torn the player down (max health 0); that one is skipped and the session's
last good snapshot stays. While you are playing, the file on disk still shows the previous session. Zoning and
instance loads never take snapshots.
`Almanac.Snapshot()` takes one on demand.

## Where the data is

`WTF/Account/<ACCOUNT>/SavedVariables/Almanac.lua`, written by the game when you log out or `/reload`. It is a Lua file
that assigns one table, `AlmanacDB`. Read it with `tools/almanac.lua` (below) or load it in any Lua.

```
AlmanacDB = {
  schema = 1,
  _readme = "...",                       -- this layout, in one paragraph
  settings = { maxSnapshots = 12 },      -- snapshots kept per character (two per session) (oldest are pruned; the latest never is)
                                          -- (and minimap = { angle, hide }: where the minimap button sits, and whether it is hidden)
  latest = { id, character, time, utc, localTime },     -- SENTINEL: the newest snapshot of any character
  characters = {
    ["Name-Realm"] = {
      latest = "<snapshot id>",          -- SENTINEL: this character's newest
      order  = { "<oldest id>", ..., "<newest id>" },
      lastSeen = <epoch>,
      snapshots = { ["<id>"] = { ...snapshot... }, ... },
      caches = { bank = {...}, recipes = {...}, played = {...} },   -- things only readable at a window
    },
  },
}
```

**Finding the newest snapshot:** `AlmanacDB.characters[AlmanacDB.latest.character].snapshots[AlmanacDB.latest.id]`.
That snapshot also carries `isLatest = true`; the flag is removed from the previous one.

## A snapshot

```
id         "20261124-153012-9f3a21bc"   sortable UTC date and time, then 8 hex digits unique to this snapshot
schema     1
isLatest   true                         only on the newest
character  "Name-Realm"
trigger    "login" | "reload" | "logout" | "world" | "manual"
session    "<hex>"                      same for every snapshot of one play session
time       epoch seconds
utc        "2026-11-24T15:30:12Z"
localTime  "2026-11-24 10:30:12"        the player's clock
day        "2026-11-24"                 the player's local day
game       { version, build, buildDate, interface, locale, realm, region, addon }
data       { <section> = table, ... }   see below
errors     { <section> = "message" }    only present if a section failed; the rest is still there
elapsedMs  how long collecting took
```

Money is in **copper**. Item links are the game's raw links (`|Hitem:itemID:enchantID:gem1:...|h[Name]|h`); the item
ID, enchant and gems are also given as plain fields where it matters. A section is **left out** when this client does
not have the API for it, or when the data could not be read (never invented). Values the game hides during combat
restrictions ("secret values") are dropped, not guessed.

## Sections (`snapshot.data.<name>`)

| Section | What it holds |
|---|---|
| `character` | name, guid, class, race, sex, faction, level, money, xp (current, max, rested), guild and rank, hearthstone location, resting, power type, max health and power, honor, current title, **last `/played`**, stats (strength to spirit with buffs), armor, attack power, speeds, crit, dodge, parry, block, haste, resistances, spell power, mana regen, combat ratings (non-zero), PvP kills |
| `equipment` | every worn item and equipped bag: slot, item ID, name, link, quality, item level, enchant ID, gem IDs, durability, broken; average item level |
| `bags` | every bag (and keyring, reagent bag): name, size, free, every item: slot, item ID, name, link, count, quality, bound, lootable, item level (gear) |
| `bank` | what the bank held **the last time its window was open**, with `at` (epoch). Absent if the bank was never opened |
| `quests` | the whole quest log with zone header, level, objectives (have/need), tag, ready-to-turn-in, waypoint, tracked; `completed` (every completed quest ID, sorted), counts, max, watched, super-tracked. `hiddenByCollapse` is set if collapsed zones hid quests that could not be expanded |
| `spells` | the spellbook by line (General, class, professions): spell ID, name, rank, type (Spell, FutureSpell, Flyout...), passive, off-spec; pet spells |
| `talents` | active spec, trait-tree config, every purchased node (node, entry, spell ID, name, rank/max), unspent points, saved configs, selected PvP talents |
| `skills` | every skill line (professions, weapons, languages) with rank and max, and the profession list |
| `recipes` | per profession, the recipes known **the last time that profession's window was open**, with `at` |
| `reputation` | every faction: standing, value, floor, ceiling, at war, watched |
| `currencies` | every currency: quantity, max, weekly earned and cap, total earned |
| `achievements` | completed achievements with date, and total points (if the client has them) |
| `titles` | known titles and the current one |
| `auras` | buffs and debuffs now: spell ID, name, stacks, duration, `remaining` seconds, dispel type |
| `world` | zone, subzone, map (ID, name, x, y), instance, saved instances |
| `group` | in group or raid, members (name, class, level, role), friend counts only |
| `actionbars` | every filled action slot (spell, macro, item) |
| `macros` | account and character macros with their full text |
| `bindings` | every key bound to a command |
| `collections` | owned mounts. `pets.owned` counts all owned pet IDs. `pets.list` holds the available details for the first 400 IDs returned by the pet journal. |
| `addons` | installed addons: name, title, loaded, version |

Other addons can add sections: `Almanac.RegisterSection("name", function(caches) return { ... } end)`. A section that
raises an error is recorded in `errors` and never loses the others.

## Reading it

```
lua tools/almanac.lua <path to Almanac.lua> list                       every character and snapshot
lua tools/almanac.lua <path> latest                                     newest snapshot of any character, as JSON
lua tools/almanac.lua <path> latest <Name-Realm>
lua tools/almanac.lua <path> get <Name-Realm> <snapshot id>
lua tools/almanac.lua <path> section <Name-Realm> <section> [id]        e.g. section Grimwes-Doomhammer quests
```

Works with Lua 5.1 to 5.4 and LuaJIT; no libraries needed.

From another addon: `Almanac.GetLatest()` (this character), `Almanac.GetLatest("Name-Realm")`, `Almanac.GetLatest("*")`
(newest overall), `Almanac.GetSnapshot(key, id)`, `Almanac.Characters()`, `Almanac.OnSnapshot(function(snapshot, key) end)`.

## In the game

A minimap button (or `/almanac`) opens a window with the newest snapshot of the character you are playing: when it was
taken and why, how many snapshots are kept, and a row per section saying how much it holds (a failed section shows its
error in red). It reads the snapshot already in memory, so it shows this session's first snapshot from 8 seconds after
the world loads, and redraws when a new one is taken while it is open. Drag the button to move it; `/almanac minimap`
hides it or brings it back. The viewer only reads: it never takes a snapshot or changes one.

## Good to know

- The saved file grows with every snapshot; `settings.maxSnapshots` (default 12 per character, i.e. six sessions) prunes the oldest. A real snapshot is a few hundred KB (the completed-quest list, spellbook, bank and addon list are the big parts), and the game parses the whole file at every login, so raise the number with care.
- It contains your macros, your party members' names and your bank and bags: treat the file as private.
- Reading the quest log, reputations and currencies briefly expands collapsed headers and collapses them again.
- Not captured: other characters' data that the game does not expose, quest rewards, trade skill materials, the guild
  roster and friend names (counts only).

## Files

`Almanac/Util.lua` (cleaning, ids), `Core.lua` (snapshots, sentinels, pruning, API, triggers), `Sections/*.lua` (one
per area), `Viewer.lua` (the window) and `Minimap.lua` (its button and `/almanac`), `tools/almanac.lua` (reader).

Offline checks, run from this folder with `lua tools/<name>.lua`: `tools/test_played.lua` (which snapshot `/played` goes
into), `tools/test_actions.lua` (the `actionbars` section), `tools/test_bags.lua` (the `bags` collector), `tools/test_character.lua` (the `character` section),
`tools/test_equipment.lua` (the `equipment` section),
`tools/test_skills.lua` (the professions of the `skills` section), `tools/test_talents.lua` (the `talents` section) and
`tools/test_viewer.lua` (the viewer window and the minimap button,
against a stub game; `tools/world.lua` is the stub).
