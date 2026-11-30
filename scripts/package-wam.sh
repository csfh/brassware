#!/usr/bin/env bash
# Packages built wam binaries for download from https://brassware.csfh.dev/downloads/wam/VERSION/.
#
#   scripts/package-wam.sh VERSION [--from DIR] [--yes] [--no-sign] [--force]
#
# VERSION must be the version in wam/Cargo.toml. The binaries are read from DIR (default build/wam/VERSION, where
# scripts/build-wam.sh puts them): one folder per target holding `wam` (`wam.exe` for Windows):
#
#   x86_64-unknown-linux-musl   aarch64-unknown-linux-musl   x86_64-pc-windows-gnu
#
# Each is checked first, and anything that fails stops the run: Linux binaries must be fully static and of the right
# architecture; Windows binaries must be 64-bit PE files that need no MinGW runtime DLL; none may contain a home folder path
# of whoever built it. Then it makes one archive per target (the binary, LICENSE, THIRD-PARTY-LICENSES.txt, README.md; the
# archives are reproducible: fixed times and ownership, sorted entries), writes SHA256SUMS, signs it with your gpg key
# (after asking, unless --yes), and checks the signature against the key published at /.well-known/secwrap/key.asc, the one
# everyone else will use. The result is written to www/public/downloads/wam/VERSION/, which is committed: every deploy of the
# site carries all releases, so a version, once published, is never rewritten (--force overrides, for an unpublished one).
#
# Settings (environment): WAM_KEY (your signing key, default: git's user.signingkey).
# For tests only: THIRD_PARTY_CHECK (the command that checks the licence notices).
#
# --from DIR   where the built binaries are
# --yes        do not ask before signing
# --no-sign    stop before signing: the output is NOT publishable
# --force      replace an existing www/public/downloads/wam/VERSION

set -euo pipefail

die() {
    echo "package-wam: $*" >&2
    exit 1
}

usage() {
    sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit "${1:-2}"
}

version=""
from=""
assume_yes=0
no_sign=0
force=0
while [ $# -gt 0 ]; do
    case "$1" in
        --from)
            [ $# -ge 2 ] || die "--from needs a folder"
            from="$2"
            shift
            ;;
        --yes) assume_yes=1 ;;
        --no-sign) no_sign=1 ;;
        --force) force=1 ;;
        -h | --help) usage 0 ;;
        -*) die "unknown option $1 (see --help)" ;;
        *)
            [ -z "$version" ] || die "one version at a time (got $version and $1)"
            version="$1"
            ;;
    esac
    shift
done
[ -n "$version" ] || usage
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "'$version' is not a version (x.y.z)"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
[ -n "$from" ] || from="build/wam/$version"

# --- target table -----------------------------------------------------------------------------------------------------------
targets=(x86_64-unknown-linux-musl aarch64-unknown-linux-musl x86_64-pc-windows-gnu)
short_name() {
    case "$1" in
        x86_64-unknown-linux-musl) echo x86_64-linux ;;
        aarch64-unknown-linux-musl) echo aarch64-linux ;;
        x86_64-pc-windows-gnu) echo x86_64-windows ;;
    esac
}
arch_text() {
    case "$1" in
        x86_64-*) echo "x86-64" ;;
        aarch64-*) echo "ARM aarch64" ;;
    esac
}

# --- the source: this version, committed, with its licences ----------------------------------------------------------------
cargo_version="$(sed -n 's/^version = "\(.*\)"$/\1/p' wam/Cargo.toml | head -n 1)"
[ "$cargo_version" = "$version" ] || die "wam/Cargo.toml says $cargo_version, not $version"
[ -z "$(git status --porcelain)" ] || die "the working tree has uncommitted changes: package what is committed
$(git status --short)"
for file in wam/LICENSE wam/THIRD-PARTY-LICENSES.txt wam/README.md; do
    [ -f "$file" ] || die "$file is missing"
done
bash -c "${THIRD_PARTY_CHECK:-python3 scripts/third-party-licenses.py --check}" >/dev/null ||
    die "the third-party licence notices are out of date: run scripts/third-party-licenses.py"
epoch="$(git log -1 --format=%ct)"

out="www/public/downloads/wam/$version"
if [ -e "$out" ] && [ "$force" != 1 ]; then
    die "$out already exists: a published version is never rewritten (--force replaces it)"
fi

# --- the binaries ------------------------------------------------------------------------------------------------------------
[ -d "$from" ] || die "no built binaries in $from (run scripts/build-wam.sh)"
present=()
for target in "${targets[@]}"; do
    [ -d "$from/$target" ] && present+=("$target")
done
[ "${#present[@]}" -gt 0 ] || die "$from holds no target folder (${targets[*]})"

binary_for() {
    case "$1" in
        *windows*) echo "$from/$1/wam.exe" ;;
        *) echo "$from/$1/wam" ;;
    esac
}

check_binary() {
    local target="$1" bin description
    bin="$(binary_for "$target")"
    [ -f "$bin" ] || die "$target: $bin is missing"
    description="$(file -b "$bin")"
    case "$target" in
        *linux*)
            [[ "$description" == "ELF 64-bit"* ]] || die "$target: not a 64-bit ELF program ($description)"
            [[ "$description" == *"statically linked"* || "$description" == *"static-pie linked"* ]] ||
                die "$target: not fully static, so it would not run everywhere ($description)"
            [[ "$description" == *"$(arch_text "$target")"* ]] || die "$target: wrong architecture ($description)"
            ;;
        *windows*)
            [[ "$description" == "PE32+"* && "$description" == *"x86-64"* ]] || die "$target: not a 64-bit Windows program ($description)"
            if strings -a "$bin" | grep -qiE '(^|[^a-z0-9_])lib(gcc|winpthread|stdc\+\+)[a-z0-9_-]*\.dll'; then
                die "$target: needs a MinGW runtime DLL that would have to be shipped with it"
            fi
            ;;
    esac
    if strings -a "$bin" | grep -qE '/home/[A-Za-z0-9_.-]+|/Users/[A-Za-z0-9_.-]+|[A-Za-z]:\\Users\\'; then
        die "$target: the binary contains the build machine's home folder path (build with the path remapping in scripts/build-wam.sh)"
    fi
}
for target in "${present[@]}"; do
    check_binary "$target"
done

# --- sign (or not) needs a key ---------------------------------------------------------------------------------------------
key=""
if [ "$no_sign" != 1 ]; then
    key="${WAM_KEY:-$(git config --get user.signingkey || true)}"
    [ -n "$key" ] || die "no signing key: set WAM_KEY, or git's user.signingkey (or --no-sign)"
    [ -f www/public/.well-known/secwrap/key.asc ] || die "www/public/.well-known/secwrap/key.asc is missing: the signature is checked against it"
fi

# --- archives ----------------------------------------------------------------------------------------------------------------
staging="$(mktemp -d)"
complete=0
cleanup() {
    rm -rf "$staging"
    [ "$complete" = 1 ] || rm -rf "$out"
    return 0
}
trap cleanup EXIT
rm -rf "$out"
mkdir -p "$out"

for target in "${present[@]}"; do
    name="$(short_name "$target")"
    dir="wam-$version-$name"
    mkdir -p "$staging/$dir"
    case "$target" in
        *windows*) install -m 755 "$(binary_for "$target")" "$staging/$dir/wam.exe" ;;
        *) install -m 755 "$(binary_for "$target")" "$staging/$dir/wam" ;;
    esac
    install -m 644 wam/LICENSE "$staging/$dir/LICENSE"
    install -m 644 wam/THIRD-PARTY-LICENSES.txt "$staging/$dir/THIRD-PARTY-LICENSES.txt"
    install -m 644 wam/README.md "$staging/$dir/README.md"
    find "$staging/$dir" -exec touch -h -d "@$epoch" {} +
    case "$target" in
        *windows*)
            (cd "$staging" && find "$dir" | LC_ALL=C sort | TZ=UTC zip -X -q "$root/$out/$dir.zip" -@)
            ;;
        *)
            tar --sort=name --mtime="@$epoch" --owner=0 --group=0 --numeric-owner -cf - -C "$staging" "$dir" | gzip -n -9 >"$out/$dir.tar.gz"
            ;;
    esac
done
[ ! -f "$from/BUILD-INFO.txt" ] || install -m 644 "$from/BUILD-INFO.txt" "$out/BUILD-INFO.txt"
(cd "$out" && LC_ALL=C sha256sum -- wam-"$version"-* | LC_ALL=C sort -k2 >SHA256SUMS)

echo "packaged $version for: ${present[*]}"
cat "$out/SHA256SUMS"

if [ "$no_sign" = 1 ]; then
    complete=1
    echo "NOT SIGNED (--no-sign): this is not publishable"
    exit 0
fi

# --- sign, then check the signature the way everyone else will -------------------------------------------------------------
if [ "$assume_yes" != 1 ]; then
    printf 'Sign SHA256SUMS with the gpg key %s? [y/N] ' "$key"
    read -r answer || answer=""
    case "$answer" in y | Y | yes | YES) ;; *) die "not signed, nothing written" ;; esac
fi
gpg --armor --detach-sign --local-user "$key" --output "$out/SHA256SUMS.asc" "$out/SHA256SUMS"

verify_home="$(mktemp -d /tmp/pv.XXXXXX)"
chmod 700 "$verify_home"
verified=0
if GNUPGHOME="$verify_home" gpg --batch --quiet --import www/public/.well-known/secwrap/key.asc 2>/dev/null; then
    published="$(GNUPGHOME="$verify_home" gpg --with-colons --list-keys | awk -F: '/^fpr/ {print $10; exit}')"
    if GNUPGHOME="$verify_home" gpg --batch --status-fd 1 --verify "$out/SHA256SUMS.asc" "$out/SHA256SUMS" 2>/dev/null |
        grep -q "^\[GNUPG:\] VALIDSIG $published "; then
        verified=1
    fi
fi
GNUPGHOME="$verify_home" gpgconf --kill gpg-agent >/dev/null 2>&1 || true
rm -rf "$verify_home"
[ "$verified" = 1 ] || die "the signature does not verify against the published key (www/public/.well-known/secwrap/key.asc): is $key the key published there? Nothing was kept."

complete=1
echo "signed by $published, and verified against the published key"
echo "written to $out: commit it, then scripts/deploy.sh"
