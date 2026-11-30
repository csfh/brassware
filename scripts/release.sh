#!/usr/bin/env bash
# Builds the installable zip of an addon and, with --publish, makes a GitHub Release of it.
#
#   release.sh REPOSITORY [--publish] [--out DIR]
#
# REPOSITORY is the folder of an addon repository in wow/ (next to brassware/) (atelier, toaster, ...). The version is the `## Version:`
# of src/<Addon>.toc. The zip is <Addon>-<version>.zip and holds one folder, <Addon>/, which is src/ renamed, without Art/
# (the painted icon sources are not needed in the game). Without --publish it only builds the zip (into --out, default a
# temporary folder) and says where it is.
#
# --publish creates the release v<version> on github.com/csfh/<repository> with the zip attached, pointing at the commit that
# is checked out. It refuses unless the working tree is clean, that commit is the one on origin/main, and the release does not
# exist yet: a published version is never rewritten. Nothing runs in CI; this script is the release process.
#
# Needs python3, git, and gh (logged in) for --publish.

set -euo pipefail

die() {
    echo "release: $*" >&2
    exit 1
}

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
wow="$(cd "$here/../.." && pwd)"
repository=""
publish=0
out=""
while [ $# -gt 0 ]; do
    case "$1" in
        --publish) publish=1 ;;
        --out) shift; out="${1:-}" ;;
        -h | --help) sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 0 ;;
        -*) die "unknown option $1" ;;
        *) [ -z "$repository" ] || die "one repository at a time"; repository="$1" ;;
    esac
    shift
done
[ -n "$repository" ] || die "which repository? (release.sh atelier)"
dir="$wow/$repository"
[ -d "$dir/src" ] || die "$dir has no src/"

toc="$(compgen -G "$dir/src/*.toc" | head -n 1 || true)"
[ -n "$toc" ] || die "no .toc in $dir/src"
addon="$(basename "$toc" .toc)"
version="$(sed -n 's/^## Version:[ \t]*\(.*[^ \t]\)[ \t]*$/\1/p' "$toc" | head -n 1 | tr -d '\r')"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version in $toc is not x.y.z: '$version'"

if [ -z "$out" ]; then
    out="$(mktemp -d)"
fi
mkdir -p "$out"
zip="$out/$addon-$version.zip"
[ ! -e "$zip" ] || die "$zip exists already"

python3 - "$dir/src" "$addon" "$zip" <<'PY'
import os, sys, zipfile
src, addon, target = sys.argv[1:4]
with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as z:
    for base, dirs, files in os.walk(src):
        dirs[:] = sorted(d for d in dirs if not (base == src and d == "Art"))
        for name in sorted(files):
            path = os.path.join(base, name)
            rel = os.path.relpath(path, src)
            info = zipfile.ZipInfo(addon + "/" + rel.replace(os.sep, "/"), date_time=(1980, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            with open(path, "rb") as f:
                z.writestr(info, f.read())
PY
echo "built $zip ($(du -h "$zip" | cut -f1))"
[ "$publish" = 1 ] || exit 0

command -v gh >/dev/null || die "gh is needed to publish"
cd "$dir"
[ -z "$(git status --porcelain)" ] || die "$repository has uncommitted changes"
git fetch -q origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || die "HEAD is not origin/main: push first"
tag="v$version"
if gh release view "$tag" --repo "csfh/$repository" >/dev/null 2>&1; then
    die "$tag is already released on csfh/$repository: a published version is never rewritten (bump the version)"
fi
gh release create "$tag" "$zip" --repo "csfh/$repository" --target "$(git rev-parse HEAD)" \
    --title "$addon $version" --notes "Unzip into the game's Interface/AddOns folder (the zip holds the $addon folder)."
echo "released $tag: https://github.com/csfh/$repository/releases/tag/$tag"
