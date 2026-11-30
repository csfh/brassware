# www: the Brassware website

An [Astro](https://astro.build) site (static output) for `https://brassware.csfh.dev`: the addons, how to install them with
wam, and the publisher key wam checks releases against.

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
version and the first sentence of the notes come from the `.toc`), and a package with a `secwrap.toml` has a signed release, so
only those show a `wam use csfh/brassware:<package>` command. Releasing an addon with `scripts/release.sh` is therefore enough to
make the site offer it.

## The publisher key

`public/.well-known/secwrap/key.asc` is the public key wam fetches from `https://brassware.csfh.dev/.well-known/secwrap/key.asc`
before it trusts a release. **The site must keep serving it**: it is part of every build, and `npm test` fails if the built
file differs from the pinned hash or if the fingerprint on the install page is not the key's. To rotate the key, change the
file, the hash in `tests/site.test.mjs` and the fingerprint in `src/pages/install.astro` together.

## Deploying

The site is a classic Cloudflare Pages project named `brassware` (with `brassware.csfh.dev` attached). One script does it:

```sh
export WRANGLER=/path/to/wrangler        # a pinned wrangler of your own, logged in to Cloudflare; see scripts/deploy.sh --help
scripts/deploy.sh --dry-run              # everything except the deploy
scripts/deploy.sh                        # asks first; --yes to skip the question
```

It refuses a dirty working tree (the site is built from the `.toc` and `secwrap.toml` files of the whole repository),
builds and tests the site, checks that the build carries the publisher key, refuses to change the key that is live (a deploy
replaces the whole site, and installers that pinned the old key would refuse a new one; `--allow-key-change` is for a
deliberate rotation), deploys, and then checks that the live site serves the front page and the key. Nothing deploys
automatically: there is no CI. `scripts/test_deploy.sh` tests the script against a stand-in wrangler and a local web server.
