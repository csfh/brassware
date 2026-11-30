# www: the Brassware website

An [Astro](https://astro.build) site (static output) for `https://brassware.csfh.dev`: the addons and where to get them.

```sh
cd www
npm install
npm run dev        # http://localhost:4321
npm run build      # dist/
npm test           # builds, then checks the output against the repository
```

Needs Node 22.23.4 or newer.

## What is generated

The addon list is read from the repository at build time: every folder `<package>/<Name>/<Name>.toc` is an addon (title,
version and the first sentence of the notes come from the `.toc`).

## Deploying

The site is a classic Cloudflare Pages project named `brassware` (with `brassware.csfh.dev` attached). One script does it:

```sh
export WRANGLER=/path/to/wrangler        # a pinned wrangler of your own, logged in to Cloudflare; see scripts/deploy.sh --help
scripts/deploy.sh --dry-run              # everything except the deploy
scripts/deploy.sh                        # asks first; --yes to skip the question
```

It refuses a dirty working tree (the site is built from the `.toc` files of the whole repository), builds and tests the
site, asks, deploys, and then checks that the live site serves the front page. Nothing deploys automatically: there is no
CI. `scripts/test_deploy.sh` tests the script against a stand-in wrangler and a local web server.
