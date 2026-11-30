#!/usr/bin/env bash
# Releases one addon of this monorepo with secwrap (see wam/SPEC.md).
#
#   scripts/release.sh ADDON [--version X.Y.Z] [--publish [--yes]]
#
# ADDON is a package folder at the repository root (toaster, almanac, ...). Its version is the `## Version:` of its .toc.
#
# Without --publish it only works locally: zips the addon folders into dist/ (leaving out Art/, the source icon art the game
# never loads), signs a secwrap.toml for the zip with your gpg key, and checks the result as an installer would. It changes
# files in the working tree (ADDON/secwrap.toml and .asc) and publishes nothing.
#
# With --publish it then, after asking (unless --yes): creates the GitHub Release holding the zip, commits the two signed
# files together, pushes main, and installs the package from GitHub into a scratch folder to see the whole chain work.
# The order matters: the Release must exist before the files that name it are pushed.
#
# Settings (environment): WAM (the wam binary; built if missing), WAM_KEY (your signing key, default: git's
# user.signingkey), WAM_PUBLISHER (default brassware.csfh.dev), WAM_REPO (default csfh/brassware). For tests only:
# WAM_SKIP_HOSTED_CHECK, WAM_SKIP_LIVE_VERIFY, WAM_KEY_FILE.

set -euo pipefail

die() {
    echo "release: $*" >&2
    exit 1
}

usage() {
    sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit "${1:-2}"
}

addon=""
asked_version=""
publish=0
assume_yes=0
while [ $# -gt 0 ]; do
    case "$1" in
        --version)
            [ $# -ge 2 ] || die "--version needs a value"
            asked_version="$2"
            shift 2
            ;;
        --publish) publish=1; shift ;;
        --yes) assume_yes=1; shift ;;
        -h | --help) usage 0 ;;
        -*) die "unknown option $1 (see --help)" ;;
        *)
            [ -z "$addon" ] || die "one addon at a time (got $addon and $1)"
            addon="$1"
            shift
            ;;
    esac
done
[ -n "$addon" ] || usage
[[ "$addon" =~ ^[a-z0-9_-]+$ ]] || die "'$addon' is not a package name (lower-case letters, digits, _ and -)"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
[ -d "$addon" ] || die "there is no folder $addon/ in $root"

repo="${WAM_REPO:-csfh/brassware}"
publisher="${WAM_PUBLISHER:-brassware.csfh.dev}"
key="${WAM_KEY:-$(git config --get user.signingkey || true)}"
[ -n "$key" ] || die "no signing key: set WAM_KEY, or git's user.signingkey"
wam="${WAM:-$root/wam/target/release/wam}"

# --- the addon folders and the version ---------------------------------------------------------------------------------
folders=()
for dir in "$addon"/*/; do
    name="$(basename "$dir")"
    [ -f "$dir$name.toc" ] && folders+=("$name")
done
[ "${#folders[@]}" -gt 0 ] || die "$addon/ holds no addon folder (a folder X with X/X.toc)"
toc="$addon/${folders[0]}/${folders[0]}.toc"
version="$(sed -n 's/^## Version:[[:space:]]*\([^[:space:]]*\)[[:space:]]*$/\1/p' "$toc" | head -n 1)"
[ -n "$version" ] || die "$toc has no '## Version:' line"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || die "$toc: '$version' is not a version (x.y.z)"
if [ -n "$asked_version" ] && [ "$asked_version" != "$version" ]; then
    die "--version $asked_version, but $toc says $version: change the .toc first"
fi

tag="$addon-v$version"
zip_name="$addon-$version.zip"
title="${folders[0]} $version"

# --- preconditions: release what is committed, once, and only forward ----------------------------------------------------
if ! git diff --quiet -- "$addon" || ! git diff --cached --quiet -- "$addon" ||
    [ -n "$(git ls-files --others --exclude-standard -- "$addon")" ]; then
    # the files this script writes are allowed to be there from an earlier, unpublished run
    changed="$( (git diff --name-only -- "$addon"; git diff --cached --name-only -- "$addon"; git ls-files --others --exclude-standard -- "$addon") | sort -u | grep -v -E "^$addon/secwrap\.toml(\.asc)?$" || true)"
    [ -z "$changed" ] || die "$addon/ has uncommitted changes (release what is committed):
$changed"
fi
# what is released is what is committed: read the previous version from HEAD, not from the working tree (an earlier local
# run of this script rewrites ADDON/secwrap.toml there)
previous="$(git show "HEAD:$addon/secwrap.toml" 2>/dev/null | sed -n 's/^version = "\(.*\)"$/\1/p' | head -n 1 || true)"
if [ -n "$previous" ]; then
    [ "$previous" != "$version" ] || die "$addon $version is already released (secwrap.toml says so): bump the .toc version"
    newest="$(printf '%s\n%s\n' "$previous" "$version" | sort -V | tail -n 1)"
    [ "$newest" = "$version" ] || die "$addon $version is older than the released $previous: wam never goes back"
fi
if [ "$publish" = 1 ]; then
    [ "$(git rev-parse --abbrev-ref HEAD)" = "main" ] || die "--publish releases from main (you are on $(git rev-parse --abbrev-ref HEAD))"
    command -v gh >/dev/null || die "--publish needs the gh command"
    if gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then
        die "the GitHub Release $tag already exists"
    fi
fi

# --- wam ---------------------------------------------------------------------------------------------------------------
if [ ! -x "$wam" ]; then
    echo "building wam..."
    (cd wam && cargo build --release --locked --quiet)
fi
[ -x "$wam" ] || die "no wam binary at $wam"

# --- the archive -------------------------------------------------------------------------------------------------------
mkdir -p dist
rm -f "dist/$zip_name"
(cd "$addon" && zip -X -q -r "../dist/$zip_name" "${folders[@]}" -x '*/Art/*')
echo "built dist/$zip_name ($(unzip -Z1 "dist/$zip_name" | grep -vc '/$') files)"

# --- sign, and check as an installer would -----------------------------------------------------------------------------
sign_args=(release sign "dist/$zip_name" --repo "$repo" --name "$addon" --version "$version" --publisher "$publisher" --key "$key" --out "$addon")
[ -z "${WAM_SKIP_HOSTED_CHECK:-}" ] || sign_args+=(--skip-hosted-check)
"$wam" "${sign_args[@]}"
verify_args=(release verify "$addon/secwrap.toml" --archive "dist/$zip_name")
[ -z "${WAM_KEY_FILE:-}" ] || verify_args+=(--key-file "$WAM_KEY_FILE")
"$wam" "${verify_args[@]}"

if [ "$publish" = 0 ]; then
    echo
    echo "Built and signed locally; nothing was published. To publish: scripts/release.sh $addon --publish"
    exit 0
fi

# --- publish -----------------------------------------------------------------------------------------------------------
ahead="$(git rev-list --count origin/main..main 2>/dev/null || echo "?")"
echo
echo "About to publish $addon $version:"
echo "  1. create the GitHub Release $tag in $repo with dist/$zip_name"
echo "  2. commit $addon/secwrap.toml and $addon/secwrap.toml.asc"
echo "  3. push main ($ahead commit(s) ahead of origin/main, this one included)"
if [ "$assume_yes" != 1 ]; then
    printf 'Go ahead? [y/N] '
    read -r answer || answer=""
    case "$answer" in y | Y | yes | YES) ;; *) die "not published" ;; esac
fi

gh release create "$tag" "dist/$zip_name" --repo "$repo" --target main --title "$title" --notes "$title"
git add "$addon/secwrap.toml" "$addon/secwrap.toml.asc"
git commit -q -m "release($addon): secwrap.toml for $version, signed" \
    -m "Release $tag of $repo; the archive $zip_name is attached to it. secwrap.toml and its signature are committed together, as the format requires."
git push origin main

# --- see it work: install from GitHub into a scratch folder, trusting only the key that signed -------------------------------
if [ -n "${WAM_SKIP_LIVE_VERIFY:-}" ]; then
    echo "published $addon $version (live check skipped)"
    exit 0
fi
fingerprint="$(gpg --with-colons --list-keys "$key" | awk -F: '/^fpr/ {print $10; exit}')"
[ -n "$fingerprint" ] || die "published, but could not read the fingerprint of $key for the live check"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/AddOns"
if XDG_CONFIG_HOME="$scratch/config" APPDATA="$scratch/config" GITHUB_TOKEN="${GITHUB_TOKEN:-$(gh auth token)}" \
    "$wam" use "$repo:$addon" --addons-dir "$scratch/AddOns" --trust-publisher "$publisher=$fingerprint"; then
    for folder in "${folders[@]}"; do
        [ -d "$scratch/AddOns/$folder" ] || die "published, but the live install is missing $folder/"
    done
    echo "published $addon $version, and a fresh install from GitHub works"
else
    die "published, but the live install from GitHub FAILED: see the message above"
fi
