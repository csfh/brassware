#!/usr/bin/env bash
# Releases one addon of this monorepo with secwrap (see wam/SPEC.md).
#
#   scripts/release.sh ADDON [--version X.Y.Z] [--publish [--yes]]
#
# ADDON is a package folder at the repository root (toaster, almanac, ...). Its version is the `## Version:` of its .toc.
# The archive is hosted on the site (https://PUBLISHER/downloads/addons/ADDON/VERSION/ADDON-VERSION.zip), never on GitHub
# Releases: it lives in the repository under www/public/downloads/, committed, and goes live with the site.
#
# Without --publish it only works locally: zips the addon folders into www/public/downloads/addons/ADDON/VERSION/ (leaving
# out Art/, the source icon art the game never loads), signs a secwrap.toml for the zip with your gpg key, and checks the
# result as an installer would. It changes files in the working tree (the zip, ADDON/secwrap.toml and .asc) and
# publishes nothing.
#
# With --publish it then, after asking (unless --yes): commits the zip and the two signed files together, deploys the site
# (scripts/deploy.sh, so the archive is live), pushes main, and installs the package from GitHub and the site into a
# scratch folder, with no token, to see the whole chain work. The order matters: the archive must be live before the
# signed file is pushed, because wam finds the signed file on GitHub and then downloads the archive from the site.
#
# Settings (environment): WAM (the wam binary; built if missing), WAM_KEY (your signing key, default: git's
# user.signingkey), WAM_PUBLISHER (default brassware.csfh.dev), WAM_REPO (default csfh/brassware). For tests only:
# WAM_SKIP_HOSTED_CHECK, WAM_SKIP_LIVE_VERIFY, WAM_KEY_FILE, DEPLOY (the deploy command).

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

zip_name="$addon-$version.zip"
site_dir="www/public/downloads/addons/$addon/$version"
zip_path="$site_dir/$zip_name"
archive_path="downloads/addons/$addon/$version/$zip_name"
deploy="${DEPLOY:-$root/scripts/deploy.sh}"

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
# a published archive is never rewritten: zip -X is not reproducible (file times come from the checkout), so a second zip of
# the same version would be other bytes than the ones people may already have verified
if [ -n "$(git ls-tree -r --name-only HEAD -- "$site_dir" 2>/dev/null)" ]; then
    die "the archive of $addon $version is already committed ($site_dir): bump the .toc version"
fi
if [ "$publish" = 1 ]; then
    [ "$(git rev-parse --abbrev-ref HEAD)" = "main" ] || die "--publish releases from main (you are on $(git rev-parse --abbrev-ref HEAD))"
    [ -x "$deploy" ] || die "no deploy command at $deploy"
fi

# --- wam ---------------------------------------------------------------------------------------------------------------
if [ ! -x "$wam" ]; then
    echo "building wam..."
    (cd wam && cargo build --release --locked --quiet)
fi
[ -x "$wam" ] || die "no wam binary at $wam"

# --- the archive -------------------------------------------------------------------------------------------------------
rm -rf "$site_dir"
mkdir -p "$site_dir"
(cd "$addon" && zip -X -q -r "$root/$zip_path" "${folders[@]}" -x '*/Art/*')
echo "built $zip_path ($(unzip -Z1 "$zip_path" | grep -vc '/$') files)"

# --- sign, and check as an installer would -----------------------------------------------------------------------------
sign_args=(release sign "$zip_path" --repo "$repo" --name "$addon" --version "$version" --publisher "$publisher" --path "$archive_path" --key "$key" --out "$addon")
[ -z "${WAM_SKIP_HOSTED_CHECK:-}" ] || sign_args+=(--skip-hosted-check)
"$wam" "${sign_args[@]}"
verify_args=(release verify "$addon/secwrap.toml" --archive "$zip_path")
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
echo "  1. commit $zip_path, $addon/secwrap.toml and $addon/secwrap.toml.asc together"
echo "  2. deploy the site, so the archive is live at https://$publisher/$archive_path"
echo "  3. push main ($ahead commit(s) ahead of origin/main, this one included): GitHub gets the signed file only now"
echo "  4. install it back from GitHub and the site, with no token"
if [ "$assume_yes" != 1 ]; then
    printf 'Go ahead? [y/N] '
    read -r answer || answer=""
    case "$answer" in y | Y | yes | YES) ;; *) die "not published" ;; esac
fi

git add "$zip_path" "$addon/secwrap.toml" "$addon/secwrap.toml.asc"
git commit -q -m "release($addon): $version, signed, archive on the site" \
    -m "The archive $zip_name is served by the site at https://$publisher/$archive_path; secwrap.toml and its signature name it and are committed with it, together, as the format requires."

"$deploy" --yes ||
    die "the deploy FAILED, so nothing was pushed: the release is committed here but the archive is not live. Fix the cause, then run: scripts/deploy.sh && git push origin main"

git push origin main ||
    die "DEPLOYED, BUT THE PUSH FAILED: the archive is live at https://$publisher/$archive_path but GitHub does not have the signed file yet, so wam cannot install $addon $version. Push it: git push origin main"

# --- see it work: install from GitHub and the site into a scratch folder, trusting only the key that signed, with no token ----
if [ -n "${WAM_SKIP_LIVE_VERIFY:-}" ]; then
    echo "published $addon $version (live check skipped)"
    exit 0
fi
fingerprint="$(gpg --with-colons --list-keys "$key" | awk -F: '/^fpr/ {print $10; exit}')"
[ -n "$fingerprint" ] || die "published, but could not read the fingerprint of $key for the live check"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/AddOns"
if env -u GITHUB_TOKEN -u GH_TOKEN XDG_CONFIG_HOME="$scratch/config" APPDATA="$scratch/config" \
    "$wam" use "$repo:$addon" --addons-dir "$scratch/AddOns" --trust-publisher "$publisher=$fingerprint"; then
    for folder in "${folders[@]}"; do
        [ -d "$scratch/AddOns/$folder" ] || die "published, but the live install is missing $folder/"
    done
    echo "published $addon $version, and a fresh install with no token works"
else
    die "published, but the live install FAILED: see the message above"
fi
