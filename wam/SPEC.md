# secwrap, format 1

*secwrap*: a publisher's signed wrapper around a release (a small `secwrap.toml`, its signature, and the key that checks it).

A small, general way to release software from a monorepo, so that a client can install one package and know who released
it and that it is the exact archive they meant. wam is the first client (WoW addons); nothing in the format is specific to
it. The trust model is the well-known one of a signed checksum file: a publisher signs a description of the archive, and the
client checks the signature, then the checksum.

## Files

For a package `NAME` in a repository `OWNER/REPO`:

| File | Where | What |
|---|---|---|
| `NAME/secwrap.toml` | in the repository (`secwrap.toml` at the root for a repository that is one package) | the description below |
| `NAME/secwrap.toml.asc` | beside it, committed **in the same commit** | a detached, armoured OpenPGP signature over the exact bytes of `secwrap.toml` |
| the archive | a file on the publisher's own site, at `https://PUBLISHER/PATH` (the `path` of `secwrap.toml`) | what is installed; a zip in format 1 |
| `https://PUBLISHER/.well-known/secwrap/key.asc` | the publisher's own domain | exactly one armoured OpenPGP public key (with its subkeys) |

`secwrap.toml` is never inside the archive: it carries the archive's hash, so it cannot be part of it.

## secwrap.toml

```toml
format    = 1
publisher = "brassware.csfh.dev"   # whose key signed this; where the key is
repo      = "csfh/brassware"             # the repository this release is for
name      = "toaster"              # the package it is for
version   = "0.2.0"                # semver, no leading v
# expires = "2027-06-01T00:00:00Z" # optional, RFC 3339, in quotes

[archive]
path   = "downloads/addons/toaster/0.2.0/toaster-0.2.0.zip"   # where the zip is on PUBLISHER's site
sha256 = "7f3a...64 hex digits"
```

Read strictly: an unknown field, a missing field, or any other `format` is an error (a field a client does not know could
change what the file means; raise `format` to add one). Values that end up in a path, a URL or a comparison are held to narrow
character sets: `name` is `[a-z0-9_-]`, `publisher` is a plain public DNS name (no IP address, port, path, userinfo or
local-network name), and `path` is folders and a file name made of `[A-Za-z0-9._-]` (no part begins with `-` or `.`, none is
empty, there is no leading or trailing `/`, the file ends in `.zip`, 256 characters at most), so that joined to
`https://PUBLISHER/` it can only be a file on that site: nothing that changes the host, the port or the query, nothing that
climbs out of a folder, nothing percent-encoded. It is a path and not a URL on purpose: what is signed cannot name another host.

The chain has two hosts. GitHub holds the signed `secwrap.toml` (and with it the archive's hash); the publisher's own site holds
the key and the archive. A site that is compromised can swap the archive but not the hash it is checked against; GitHub, if
compromised, cannot make a signature. Neither alone gets an altered archive installed.

## The chain a client follows

```
 PUBLISHER (release time)                      GITHUB (untrusted)                 CLIENT (install time)
 ------------------------                      ------------------                 ---------------------
 1 build the archive
 2 put it on your site  -------------------->  (your own site, see below)
 3 write secwrap.toml:
     publisher / repo / name   <- bound to who, where, what
     version                   <- compared with what is installed
     archive.sha256            <- bound to these exact bytes
 4 gpg --detach-sign  ----> secwrap.toml.asc
 5 commit both files together ---------------->  default branch
 6 serve the public key at /.well-known/secwrap/key.asc on the publisher's domain
                                                                                   wam use OWNER/REPO:NAME
                                  secwrap.toml + .asc (one commit) <----------------- 1 fetch both from one commit
                                                                                     2 read ONLY the publisher
                                                                                       (strictly), and refuse if it is
                                                                                       not the one this package was
                                                                                       installed from
                                  https://PUBLISHER/.well-known/... <----------------- 3 fetch the key (HTTPS, no
                                                                                         credentials, no redirects, 64 KB)
                                                                                     4 the key is the one you pinned,
                                                                                       or you approve its fingerprint
                                                                                       now and it is pinned; a changed
                                                                                       key is refused
                                                                                     5 the signature is valid over the
                                                                                       exact bytes (primary key or bound
                                                                                       signing subkey, not revoked,
                                                                                       inside its validity)
                                                                                     6 only now read the text: repo and
                                                                                       name are the ones asked for, not
                                                                                       expired, version not older than
                                                                                       installed, same version = same hash
                    https://PUBLISHER/PATH (the archive)  <--------------- 7 download it (HTTPS, no credentials,
                                                                                         no redirects, 128 MB at most)
                                                                                     8 SHA-256 equals the signed one
                                                                                     9 unpack safely, only into folders
                                                                                       the client owns
```

Nothing is unpacked or written to the AddOns folder before step 8 has passed. (A publisher you approve in step 4 is recorded in
`wam.toml` as soon as you approve it, even if a later step then fails: it is your decision about that key, not about the release.)

## What each check stops

| Attack | Stopped by |
|---|---|
| Someone edits `secwrap.toml` or swaps the archive on GitHub | the signature (5) and the checksum (8) |
| Someone with write access to the repository but not your key | they cannot make a valid signature |
| Your genuine signed file for package A offered as package B | the signed `name` (6) |
| Your genuine signed file copied into another repository | the signed `repo` (6) |
| A repository edit that names a different publisher, with its own key | the publisher is bound to the installed package (2): refused, and that publisher's key is not even fetched. A package never installed before is the only case where a new publisher is asked about |
| The publisher's web server serves a different key later | the key no longer matches the pin (4): refused, never turned into a question; the user must run `wam publisher trust DOMAIN` after checking the new fingerprint |
| An old genuine release replayed to force a downgrade | the version is not lower than the installed one (6) |
| The same version re-published with other bytes | the same version must have the same SHA-256 (6) |
| `secwrap.toml` and its signature taken from different states | both are read from one commit (1) |
| The key or archive fetch used to reach other hosts or leak a credential | HTTPS only, no redirects, the domain must be a plain public name, and no token is ever sent to it (a client of its own, never the GitHub one) |
| The signed text steering the download to another host or file | `archive.path` is joined to the signed publisher's own address and may hold nothing that changes host, port, query or folder |
| A malicious archive (path tricks, links, huge) | the safe unpack (9) |

## What it does not stop

A stolen private key, or a bad signature by mistake (revoke the key and publish the revocation at the key URL); a user who
approves the wrong fingerprint on first contact; updates being withheld (an `expires` makes a stale release visible); the very
first install of an old genuine release (nothing installed to compare with); a public name that resolves to a private address;
and the client program itself, which nothing verifies.

## Publishing, short

1. `wam release export-key --key FPR` and serve the output at `https://PUBLISHER/.well-known/secwrap/key.asc`.
2. Zip the package and put the zip on your site at a path of your choice, for example
   `downloads/addons/NAME/X.Y.Z/NAME-X.Y.Z.zip`. Never replace a file that is already published.
3. Optionally `wam release next PREVIOUS --repo OWNER/REPO --name NAME --version X.Y.Z`, with the last `secwrap.toml` as
   PREVIOUS: it fails unless X.Y.Z is strictly later, since no installer will take an update that goes back.
4. `wam release sign ARCHIVE --repo OWNER/REPO --name NAME --version X.Y.Z --publisher PUBLISHER --path PATH --key FPR --out NAME`
   writes and **self-checks** `secwrap.toml` and `secwrap.toml.asc`.
5. Make the archive live, **then** commit both files together and push: a client finds the signed file first and the archive
   second, so a signed file that is visible before its archive is a release that cannot be installed yet.

Rotating the key: publish the new key at the URL; every user is asked once to approve the new fingerprint
(`wam publisher trust PUBLISHER`). Revoking: publish the key with its revocation certificate; installers refuse anything
signed with it.
