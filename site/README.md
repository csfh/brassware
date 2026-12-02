# site

The source of [brassware.csfh.dev](https://brassware.csfh.dev): an Astro site (`www/`) that lists the Brassware addons,
and the script that deploys it (`scripts/deploy.sh`). See [`www/README.md`](www/README.md).

The addon list is read from the addons' repositories (`almanac`, `atelier`, `automaton`, `brassware`, `garrison`, `halo`, `swatch`, `tally`, `tether`,
`toaster`), which must be checked out side by side in one folder; this repository is one of them (`wow/brassware`, with
the site in `site/`).
