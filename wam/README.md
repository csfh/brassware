# wam: WoW addon manager

A small command-line addon manager that works only with GitHub and installs **only** what a publisher you trust has
signed. A package is released by a signed `secwrap.toml` (the *secwrap* format, see [SPEC.md](SPEC.md)); anything not signed that way is refused:
there is no "install anyway". There is no key built into wam: the first time it meets a publisher it asks you whether to
trust that publisher's key, and pins your answer.

```sh
cargo build --release     # wam/target/release/wam
wam detect                # your Forever install(s); wam finds a single one by itself
wam use csfh/brassware:toaster  # install the newest verified release and add it to wam.toml
wam install               # make the AddOns folder match wam.toml, verifying every release
wam ls | outdated | up | rm csfh/brassware:toaster | where csfh/brassware:toaster | verify csfh/brassware:toaster@0.2.0 | doctor
wam publisher ls | trust DOMAIN | forget DOMAIN
wam release sign | next | export-key | verify     # for publishers
```

A package is `owner/repo:name`: the folder `name/` of a monorepo that holds its `secwrap.toml` (`csfh/brassware:toaster` is
`toaster/secwrap.toml` in `csfh/brassware`). `owner/repo` alone is a repository that is one package, named like the repository,
with `secwrap.toml` at its root.

| | |
|---|---|
| `wam use owner/repo:name[@version]` | Verify, install, and add the package to `wam.toml` (`latest`, or pinned to the version). |
| `wam install [package...]` (`i`) | Install what `wam.toml` declares. A `latest` package that is locked stays at its locked version, and is verified again every time; nothing is downloaded when it is already there. The same version published with another archive is refused. |
| `wam up [package...]` (`upgrade`) | Move `latest` packages to the newest verified release (never to an older one). Pinned packages stay. |
| `wam rm package` (`remove`, `uninstall`) | Remove the folders wam installed from it, and its line in `wam.toml`. |
| `wam ls` (`list`), `outdated`, `where package` | Look at what is declared, installed, newer, and where it is. |
| `wam verify package[@version]` | Check a release; install nothing. |
| `wam publisher ls \| trust DOMAIN \| forget DOMAIN` | The publishers you trust. `trust` also accepts a changed key, after you have checked it. |
| `wam detect`, `doctor` | Forever installs found; a health check. |
| `wam config [ls \| get \| set \| path]` | Settings; `wam config set addons_dir PATH`. |
| `wam release sign ARCHIVE --repo R --name N --version V --publisher DOMAIN --key FPR` | For publishers: write `secwrap.toml` and `secwrap.toml.asc` for an archive, signed through `gpg`. |
| `wam release next PREVIOUS --repo R --name N --version V` | For publishers: whether version V may follow the release in PREVIOUS (the last `secwrap.toml`): the same package, and strictly later. |
| `wam release export-key --key FPR` | Print your public key, to host at `https://DOMAIN/.well-known/secwrap/key.asc`. |
| `wam release verify secwrap.toml [--archive FILE] [--key-file KEY]` | Check a release the way an installer would. |

`--json` on `ls`, `outdated`, `where`, `detect` and `doctor` prints JSON; `--addons-dir PATH` works on every command;
`--trust-publisher DOMAIN=FINGERPRINT` answers the trust question in advance (needed when nobody is at the terminal).

`wam.toml` is yours to edit (wam keeps its comments when it changes it); `wam.lock`, beside it, records what was
verified and installed:

```toml
# addons_dir = "/path/to/_forever_/Interface/AddOns"   # only needed when wam cannot find it

[addons]
"csfh/brassware:toaster" = "latest"
"someone/else" = "1.2.0"        # pinned

[publishers]                    # written when you approve a publisher; fill one in to pin it out of band
"brassware.csfh.dev" = "83120AC689D4B8408E1FD9CD10B192B51F0201B8"
```

A public repository needs no token. For a private one, put a token that can read it in `GITHUB_TOKEN` (or `GH_TOKEN`), for
example `export GITHUB_TOKEN=$(gh auth token)`. The token is sent only to `api.github.com` (where `secwrap.toml` is read);
never to a publisher's domain, where the key and the archive come from.

## Finding the game

The AddOns folder is, in order: `--addons-dir`, `$WAM_ADDONS_DIR`, `addons_dir` in `wam.toml`, then the Forever install
wam finds. It looks for a `_forever_` folder holding the client and `Interface/AddOns` in Wine prefixes (`$WINEPREFIX`,
`~/.wine`, `~/Games` including Heroic, Lutris, Bottles, Steam, CrossOver), Windows Program Files and macOS Applications.
It uses one install if there is exactly one, refuses to choose between several, and never replaces a folder you gave it.
Other flavours (`_retail_`, `_classic_`) are not looked at. Checked on Linux against a Battle.net Wine prefix; the
Windows and macOS locations are Battle.net's defaults and have not been seen on those systems.

## What "verified" means

The anchor is **your approval of a publisher's key**, nothing built into wam. A package is installed only if, in this order
(the full chain and what each step defends against is in [SPEC.md](SPEC.md)):

1. its `secwrap.toml` names the publisher it was installed from (a package never changes publisher on its own: if a repository
   edit names another, wam refuses and does not even fetch the other key);
2. the publisher's key (`https://<publisher>/.well-known/secwrap/key.asc`, exactly one key, fetched over HTTPS with no
   credentials and no redirects) is the one you pinned, or you approve it now with its fingerprint in front of you; a key that
   later differs from the pin is refused, never turned into another question;
3. the detached signature over the exact bytes of `secwrap.toml` is valid under that key (primary key or a bound signing
   subkey, not revoked, inside its validity: a publisher can revoke by publishing the revocation);
4. the signed text is for the repository and package you asked for and has not expired, and its version is not older than
   the one installed;
5. the archive downloaded from the publisher's own site (`https://<publisher>/<the signed path>`, HTTPS, no credentials, no
   redirects) has the SHA-256 that was signed, checked before anything is unpacked or written to the AddOns folder;
6. the unpack is safe: no `..`, no links, size caps, and only folders wam owns.

`secwrap.toml` and its signature are read from one commit of the repository (the newest that changed `secwrap.toml`, or the
one an older pinned version is found in by walking the file's history), so they cannot come from different states.

## Installing

An addon is a folder `X` holding `X.toc` (or `X_Mainline.toc`, `X-Classic.toc`...); the outermost such folder is the addon, so
one archive can hold several, and a bundled library with its own toc stays part of its addon. An archive with a toc at its
very top installs as one addon named after the toc. The archive is the release's own zip: addon folders at its top level, no
wrapper folder.

wam refuses an archive with `..` or absolute paths or symlinks in it, caps what it will unpack, stages the install and
swaps folders in, and **never touches a folder it did not install**: if one with the same name is already there, nothing is
installed at all. What wam installed is recorded in `wam.lock`. Both files live in `$XDG_CONFIG_HOME/wam` (`~/.config/wam`)
on Linux and macOS and in `%APPDATA%\\wam` on Windows.

## Making a release

You need a `gpg` key and a site that can serve static files: your key, and one archive per version. Archives are not put on
GitHub Releases; they are served by the publisher.

```sh
# once: publish your public key at https://DOMAIN/.well-known/secwrap/key.asc
wam release export-key --key FINGERPRINT > key.asc

# per release, from the repository root: zip the addon folders at the top level of the archive
(cd toaster && zip -r ../Toaster-0.2.0.zip Toaster)         # the zip holds Toaster/Toaster.toc ...
# put the zip on your site at a path of your choice, never replacing one that is published, and deploy
#   https://DOMAIN/downloads/addons/toaster/0.2.0/Toaster-0.2.0.zip
wam release sign Toaster-0.2.0.zip --repo csfh/brassware --name toaster --version 0.2.0 \
    --publisher DOMAIN --path downloads/addons/toaster/0.2.0/Toaster-0.2.0.zip \
    --key FINGERPRINT --out toaster                        # writes toaster/secwrap.toml and toaster/secwrap.toml.asc
# then, once the archive is live: commit toaster/secwrap.toml and toaster/secwrap.toml.asc TOGETHER in one commit and push
```

In this repository one script does all of that for an addon, from its `.toc` version:

```sh
scripts/release.sh toaster              # zip (without Art/), sign, check; publishes nothing
scripts/release.sh toaster --publish    # then, after asking: commit, deploy the site, push, and a live install check
```

It signs with git's `user.signingkey` (or `WAM_KEY`) through your gpg, so gpg may ask for your passphrase. It releases only
what is committed, only forward, only once, and only from `main` (forward and once are `wam release next`'s call, against
the `secwrap.toml` at `HEAD`, so the script and an installer order versions the same way); it keeps the archive in the repository under
`www/public/downloads/addons/` (committed, so every deploy of the site carries it, and never rewritten), and it deploys the
site before pushing the signed files. `scripts/test_release.sh` tests it in a scratch repository with a throwaway key and a
stand-in for the deploy.

`wam release sign` writes the two files, and before it says anything it checks them the way an installer would against the
public key gpg exports for your key; it also warns when the key at your domain is not the one that signed. Commit both files
in the same commit, always: an older version can only be found again if its two files are in the same commit.

## Builds

There is no CI: wam is built by hand, on a machine of the kind it is for.

```sh
cd wam && cargo build --release --locked     # target/release/wam (wam.exe on Windows)
cargo test --locked --no-fail-fast
```

The targets wam is meant to build for:

| OS | x86_64 | arm64 |
|---|---|---|
| Linux (glibc) | `x86_64-unknown-linux-gnu` | `aarch64-unknown-linux-gnu` |
| Linux (static, any distro, Alpine too) | `x86_64-unknown-linux-musl` | `aarch64-unknown-linux-musl` |
| Windows | `x86_64-pc-windows-msvc` | `aarch64-pc-windows-msvc` |
| macOS | `x86_64-apple-darwin` (Intel) | `aarch64-apple-darwin` (Apple Silicon) |

`rustup target add <target>` then `cargo build --release --target <target>`. TLS uses `ring` through rustls and the system's
certificate store, so building needs only the platform's own C compiler (a musl C compiler for the static Linux builds).
The binaries are **not** signed by wam's key (wam cannot verify itself), nor code-signed or notarized: macOS Gatekeeper and
Windows SmartScreen will warn about a downloaded binary.

What has been run: the full suite, clippy and a release build on Linux x86_64. One GitHub Actions run (since removed)
built and tested the Linux arm64, both musl and both macOS targets successfully; the Windows ones failed on line endings in
the test fixtures, which is fixed (`.gitattributes`) but has not been run on Windows again. Signed files must never have their line
endings rewritten, which is why the repository marks `secwrap.toml`, `secwrap.toml.asc` and `key.asc` as `-text`.

## Known limits

- Stolen private keys and a user approving the wrong fingerprint cannot be defended against. A publisher whose key is stolen
  should revoke it and publish the revocation at the key URL (installers then refuse everything signed with it).
- Withheld updates look the same as no updates; an optional `expires` in `secwrap.toml` makes a stale release visible.
- The very first install of a package can be an old genuine release: there is no installed version to compare with.
- Fetching a publisher's key tells that server your address. A public name that resolves to a private address is not
  prevented, only plain local names and IP addresses.
- wam itself is not verified by anything: check a downloaded binary yourself.
- Untested: the interactive prompt, the "marked for signing" check on a subkey (`gpg` will not sign with a subkey that is not),
  the rollback of a half-finished folder swap, the real HTTPS-only setting of the key and archive fetches, and a real
  download of an archive from the publisher's site over TLS (the fetches are tested against servers on this machine).

## Development

```sh
cargo test --locked --no-fail-fast && cargo clippy --all-targets -- -D warnings && cargo fmt --check
tests/fixtures/make.sh     # regenerates the signed fixtures (throwaway keys, real archives; needs gpg and python3)
```

## Licence

wam is MIT-licensed (`LICENSE`). A binary also carries the licences of the 312 crates it is built from:
`THIRD-PARTY-LICENSES.txt`, generated by `scripts/third-party-licenses.py` from the crates Cargo resolved (ring's three licence
files whole; for the nine crates that ship no licence file, the standard MIT or BSD-3 text, marked as such). `cargo test`
fails when it is out of date, so run the script after any change to `Cargo.lock`.
