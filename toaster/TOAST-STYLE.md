# Toaster: how a card is built

Every toast follows these rules. The code that backs them is `Toaster/Style.lua` (colours, icons, label vocabulary,
`ns.title`, `ns.alert`, `ns.sentence`) and `ns.field` / `ns.hint` / `ns.line` in `Core.lua`. `tools/lint-style.lua`
checks the hooks against the rules: run `luajit tools/lint-style.lua` from this folder before a commit.

## 1. Anatomy

Icon (with an optional badge), **title** (one line: what happened), **description** (up to 5 lines: facts as
label/value, advice last), an optional progress bar, up to 2 buttons. Nothing else.

## 2. Titles

- **Title Case.** Every word capitalised except a, an, the, and, but, or, nor, of, in, on, at, to, for, by, with, as, vs
  (the first and last word always are). Acronyms keep their case: XP, PvP, NPC, COD, BNet. Literal titles go through
  `ns.title("...")`, which also leaves digits, colour codes and already-correct words alone. A piece that ends in one of
  those small words and has more text after it takes `true` as the second argument, so the word stays small and is not
  taken for the title's last: `ns.title("repair for", true) .. " " .. cost` (the lint checks this).
- **The game's own names pass through untouched**: quest, item, area, faction, aura, achievement, player names. When a
  title joins a name and words of ours, only the words of ours go through `ns.title`:
  `colored .. " " .. ns.title("left the group")`.
- **Say what happened, subject first**: "Auldrion Left the Group", "Armor Nearly Broken", "Mail Sent". Events that
  happened are past tense; conditions that go on are present state; an offer names its price: "Repair for 4g 20s".
- **No** trailing "!" or ":", no contractions, no "you" as the subject ("New Mail", not "You've Got Mail"). "you" as the
  object is fine ("Whispered You").
- **Amounts**: a gain leads with sign and unit: "+120 XP", "+3 Honor", "+1g 20s"; a time window follows: "+120 XP This
  Minute". Counts of things go on the badge, except in loot's item title ("Linen Cloth x3").
- **Pairs use one form**: Low Health / Low Mana, Bags Nearly Full / Bags Full, Low on Ammo / Out of Ammo.

## 3. Types

| Type | Means | Examples |
|---|---|---|
| success | something finished or gained that you wanted | level, quest complete, sale, record, hearthstone ready, standing up |
| info | neutral news or running status | XP, reputation up, friend online, joined group, flag wearing off, session summary, vendor offer |
| warning | needs attention soon | low durability, bags nearly full, low mana, debuff, buff running out, enemy nearby, outbid, reputation lost, standing down |
| error | failed, lost, or critical now | low health, durability under 10%, bags full, out of ammo, mail not sent, standing down to Hated or Hostile |
| default | no judgement; shown in its own colour | looted item, currency, whisper, chat mention |

`loading` is not used by hooks.

## 4. Colour

All colours come from `ns.Style.COLORS`. No literal RGB and no `|cff` in a hook (the lint fails on both).

- A card's **type colour** (success green, info blue, warning amber, error red) tints four things: the **icon frame**, the
  **progress fill**, the **title** and the **border** (mixed 30% toward white over the dark frame art). A `default` card
  with no colour of its own keeps the game's gold title and plain frame.
- A hook's own `color` (item quality, class, whisper pink, XP purple, rested blue) replaces the type colour for all four.
- **Named colours**: `xp`, `rested` (= `mana`), `whisper`, `bnet`, `channel`, `junk`, `critical` (= error), `caution`
  (= warning), `muted` (labels and hints).
- **Game colours come from the game**: class (`ns.classColor`), item quality, faction standing, level difficulty, dispel
  type (`Style.DISPEL`), coins (`ns.coins`). Class colour goes on player names and the Class value; quality on item names;
  nothing else is coloured in text. A warning inside a description uses `ns.alert(text)`.

## 5. Icons

- A card about a **thing** shows the thing's icon: item, spell or aura, faction, achievement, skill, the player's class circle
  (fallback: the group or friend icon).
- A card about an **event** takes its icon from `Style.ICONS`, one list per kind of event (the first the client has wins).
  One icon, one kind of event: whispers have the chat bubble, mail the letter, gold the coin, quests their own marks.
  `tools/lint-style.lua` fails when two kinds share a first icon.
- Square game icons get the type-coloured frame; atlases and UI textures do not.
- **Badge**: the one number you need at a glance (level, count, percent, points), short; gear shows its item level,
  otherwise the count. A quest objective's "12/15" is the one longer badge.

## 6. Description

- Order: identity (Player, Item, Quest) → state → quantities → money → one muted hint last.
- **Label**: Title Case, one to three words, no colon, from `Style.LABELS` (or "To ..."). **Value**: sentence case; numbers
  through `ns.commas` / `ns.short` (Format.lua), time `ns.duration` (estimates start with "~"), money `ns.coins`, percent "NN%" through `ns.percent`, ranges
  "a / b".
- **Hint** (`ns.hint`): a sentence, capital first, no final period, last, at most one.
- **Raw text** appears only when the game wrote it (an achievement's description, an instance message), first.
- At most 5 lines (a blank line between blocks counts).

One word per meaning: `You Have` (money, currency), `Owned` (items), `Sells For` (coins), `Worth` (share of a level),
`Rested XP`, `To Level N` / `To Next Level` / `To Cap`.

## 7. Buttons

Title Case, one or two words, verb first, in the game's own text where it has one (`WHISPER`, `TALENTS`). The action is
the main button; a second one only on offers, and it is "Not Now". Standard set: Reply (answer a message), Whisper (start
one), Learn All, Repair All, Sell Junk, Whole Session.

## 8. Timing

As built, by kind: a confirmation or a gain 3 to 6 s, a warning 5 to 10 s (longer when you need to act, shorter when it
repeats: low health is 4 s), an offer 15 s. `duration = 0` only while the condition lasts (enemy nearby, trainer). One
stable `id` per subject so an update replaces the card. Every family has an `option` so it can be switched off. (Durations
are not checked by the lint.)

## 9. The settings page and the Test button

Every family (hook) is a card on the Toasts tab of the settings page (`Toaster/Options.lua`), in one of its groups
(`GROUPS`: Progress, Loot and Trade, Social, Danger, Town; a family in none lands under "Other", and the lint fails). A
card shows the family's `label` and `description` from `RegisterHook`, its finer switches (`SUBOPTIONS`), and a **Test**
button that runs the family's `preview`.

- `preview` goes in the `RegisterHook` info table. It shows one or two toasts the family makes, from the hook's own show
  functions with sample data where those are at file level, or literal ones built the same way (title through `ns.title`,
  fields and hints from the vocabulary). Its buttons have no `onClick`: they only close the card.
- While a preview runs (`ns.previewHook`, Core.lua) every toast gets a `preview:` id and goes to the front, so a second
  press replaces the sample and a sample never replaces a real card; the family's finer switches (`ns.option`) read as on
  and `ns.after` does nothing, so a sample works with its option off and leaves no follow-up behind.
- The lint fails a hook without a `preview` and a hook in no group.

## 10. Same player again

A toast about a player (friend or guild member online, group join or leave, whisper, mention, enemy player nearby) asks `ns.quiet(key)` before it
makes a NEW card; `true` means stay quiet (the Display tab's "Same player again" wait, off by default). The key names the
kind and the player ("friend:Zoe", "whisper:Zoe"), so one kind of news never holds back another, and a card that is still up
is updated without asking (the enemies card is one card: a player back within the wait joins it without bringing it to the front). Enemy players have their own wait, `enemyAgain` (on, 60 s, by default), counted from when the player was last seen leaving (`ns.touch`), so someone going in and out of range stays quiet; the others share `again` (off by default). A sample (Test) is never held back.

## Adding a toast

1. Pick the type from the table above. 2. Title through `ns.title` (or the game's name). 3. Icon from `Style.ICONS` (or the
thing's own). 4. Description from `ns.field` (label from `Style.LABELS`; add a word there only if no existing one fits) and
at most one `ns.hint`. 5. Colours from `Style.COLORS`. 6. A new family: add `preview` to its `RegisterHook` info and put
its name in a group in `Options.lua`. 7. A toast about a player asks `ns.quiet` first (§10). 8. Run `luajit tools/lint-style.lua`.
