#!/usr/bin/env bash
# Regenerates the fixtures: throwaway OpenPGP keys, files signed with them by real `gpg`, and two release archives with
# signed secwrap.toml files. Only public keys, payloads, signatures and archives are kept; the secret keys live in a temp
# dir that is deleted. Needs gpg and python3.
#   tests/fixtures/make.sh        (from anywhere)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'gpgconf --kill gpg-agent >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
export GNUPGHOME="$work/gnupg"
mkdir -m 700 "$GNUPGHOME"
day=86400
now="$(date +%s)"

gpg_batch() { gpg --batch --yes --pinentry-mode loopback --passphrase '' "$@" 2>/dev/null; }
new_key() { gpg_batch --quick-gen-key "$1 <$1@example.invalid>" "$2" "$3" never; } # name, algo, usage
fingerprint() { gpg --with-colons --list-keys "$1@example.invalid" | awk -F: '/^fpr/ {print $10; exit}'; }

# sign_payload name key stem [epoch]: stem.payload is a small text, stem.sig its detached armoured signature. With an
# epoch the signer's clock is set to it (gpg refuses an expired key, so out-of-validity signatures need a clock).
sign_payload() {
    printf 'a payload signed by %s (%s)\n' "$1" "$3" > "$here/$3.payload"
    local clock=()
    [ -n "${4:-}" ] && clock=(--faked-system-time "$4" --ignore-time-conflict)
    gpg_batch "${clock[@]}" --armor --detach-sign --local-user "$2" --output "$here/$3.sig" "$here/$3.payload"
}

new_key alice ed25519 sign,cert
alice="$(fingerprint alice)"
gpg --armor --export "$alice" > "$here/alice.pub.asc"
sign_payload alice "$alice" alice

# bob: a certification-only primary key with a signing subkey
new_key bob ed25519 cert
bob="$(fingerprint bob)"
gpg_batch --quick-add-key "$bob" ed25519 sign never
gpg --armor --export "$bob" > "$here/bob.pub.asc"
bob_subkey="$(gpg --with-colons --list-keys "$bob" | awk -F: '/^fpr/ {n++; if (n==2) print $10}')"
sign_payload bob "${bob_subkey}!" bob

new_key mallory ed25519 sign,cert
mallory="$(fingerprint mallory)"
gpg --armor --export "$mallory" > "$here/mallory.pub.asc"
sign_payload mallory "$mallory" mallory

# release archives and signed secwrap.toml files (publisher example.test), all signed by alice
make_zip() { # version
    python3 - "$here/Toaster-$1.zip" "$1" <<'PY'
import sys, zipfile
path, version = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
    for name, text in [("Toaster/Toaster.toc", "## Title: Toaster\n## Version: %s\nCore.lua\n" % version), ("Toaster/Core.lua", "-- toaster %s\n" % version)]:
        info = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
        info.compress_type = zipfile.ZIP_DEFLATED
        info.external_attr = 0o644 << 16
        z.writestr(info, text)
PY
}
sign_file() { # path of a text file: writes path.asc
    gpg_batch --armor --detach-sign --local-user "$alice" --output "$1.asc" "$1"
}
write_release() { # stem, version, [repo], [name], [extra top-level lines], [format]
    local stem="$1" version="$2" repo="${3:-csfh/brassware}" name="${4:-toaster}" extra="${5:-}" format="${6:-1}"
    local hash
    hash="$(sha256sum "$here/Toaster-$version.zip" | cut -d' ' -f1)"
    {
        echo "format = $format"
        echo 'publisher = "example.test"'
        echo "repo = \"$repo\""
        echo "name = \"$name\""
        echo "version = \"$version\""
        [ -n "$extra" ] && echo "$extra"
        echo
        echo "[archive]"
        echo "tag = \"$name-v$version\""
        echo "file = \"Toaster-$version.zip\""
        echo "sha256 = \"$hash\""
    } > "$here/$stem.toml"
    sign_file "$here/$stem.toml"
}
make_zip 0.1.0
make_zip 0.2.0
write_release secwrap-0.1.0 0.1.0
write_release secwrap-0.2.0 0.2.0
write_release secwrap-wrong-repo 0.2.0 other/repo
write_release secwrap-wrong-name 0.2.0 csfh/brassware halo
write_release secwrap-expired 0.2.0 csfh/brassware toaster 'expires = "2020-01-01T00:00:00Z"'
write_release secwrap-unknown-field 0.2.0 csfh/brassware toaster 'surprise = "x"'
write_release secwrap-format2 0.2.0 csfh/brassware toaster '' 2

# Signatures made outside a key's validity. gpg will not sign with a key that has expired, so: carol's file is signed
# with a clock set before her key existed; dave's is signed while his key was valid and his lifetime is cut short
# afterwards, so that it ended before the signature; erin does the same with a signing subkey.
new_key carol ed25519 sign,cert
carol="$(fingerprint carol)"
gpg --armor --export "$carol" > "$here/carol.pub.asc"
sign_payload carol "$carol" carol "$((now - 30 * day))"

gpg_batch --faked-system-time "$((now - 60 * day))" --quick-gen-key "dave <dave@example.invalid>" ed25519 sign,cert never
dave="$(fingerprint dave)"
sign_payload dave "$dave" dave "$((now - 10 * day))"
gpg_batch --faked-system-time "$((now - 40 * day))" --quick-set-expire "$dave" 5d
gpg --armor --export "$dave" > "$here/dave.pub.asc"

gpg_batch --faked-system-time "$((now - 60 * day))" --quick-gen-key "erin <erin@example.invalid>" ed25519 cert never
erin="$(fingerprint erin)"
gpg_batch --faked-system-time "$((now - 60 * day))" --quick-add-key "$erin" ed25519 sign never
erin_subkey="$(gpg --with-colons --list-keys "$erin" | awk -F: '/^fpr/ {n++; if (n==2) print $10}')"
sign_payload erin "${erin_subkey}!" erin "$((now - 10 * day))"
gpg_batch --faked-system-time "$((now - 40 * day))" --quick-set-expire "$erin" 5d "$erin_subkey"
gpg --armor --export "$erin" > "$here/erin.pub.asc"

# Alice's key after she revoked it: the revocation certificate travels with the exported public key.
printf 'y\n0\n\ny\n' | gpg --no-tty --yes --pinentry-mode loopback --passphrase '' --command-fd 0 \
    --armor --output "$work/alice.rev" --gen-revoke "$alice" 2>/dev/null
gpg --batch --import "$work/alice.rev" 2>/dev/null
gpg --armor --export "$alice" > "$here/alice-revoked.pub.asc"

{ echo "alice $alice"; echo "bob $bob"; echo "mallory $mallory"; echo "carol $carol"; echo "dave $dave"; echo "erin $erin"; } > "$here/fingerprints.txt"
cat "$here/fingerprints.txt"
