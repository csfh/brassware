# scripts

What belongs to no single Brassware addon: the offline tests that load several of them, the test runner, the release
script and the icon builder. They expect the addon repositories to be checked out side by side in one folder
(`wow/almanac`, `wow/atelier`, `wow/automaton`, `wow/brassware`, `wow/garrison`, `wow/halo`, `wow/swatch`, `wow/tally`, `wow/tether`, `wow/toaster`); this repository is
`wow/brassware`, so these files are in `wow/brassware/scripts`.

| | |
| --- | --- |
| `run_tests.sh` | runs every addon's offline tests (`tools/test_*.lua`, from that repository's root) and the ones below |
| `tests/test_addons.lua` | loads each addon's real `Minimap.lua` against a stub game and a fake Brassware |
| `tests/test_media.lua` | checks Swatch's media against its files (a file Swatch.UI draws itself counts) and against the names Atelier's presets and Tally's bar ask for |
| `tests/test_atelier.lua` | Atelier's real `Catalog.lua`, `Types.lua` and `Api.lua` with Tally on top |
| `tests/test_tokens.lua` | Swatch.UI across the set: every Swatch name a token uses is registered, and every addon that uses the tokens (and Swatch's own Views) declares `## Dependencies: Swatch`, reads only tokens that exist and writes none |
| `tests/test_mvc.lua` | an addon on Swatch's Views (Garrison) keeps only models and controllers: no drawing call, no frame that shows, no token, no style value, only Views and options that exist, and `## Dependencies: Swatch` |
| `release.sh` | builds an addon's installable zip (`<Addon>/` from `src/`, without `Art/`) and, with `--publish`, makes the GitHub Release of it |
| `test_release.sh` | tests the zip `release.sh` builds |
| `tools/make_icons.py` | rebuilds every addon's icon texture from its painted `src/Art/Icon.png` (needs Pillow and NumPy) |

Needs `lua5.1` and `luajit` (Toaster's style lint). The site and its deploy script are in [`../site`](../site/).
