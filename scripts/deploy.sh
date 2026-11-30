#!/usr/bin/env bash
# Deploys www/ to the Cloudflare Pages project that serves https://brassware.csfh.dev.
#
#   scripts/deploy.sh [--yes] [--dry-run] [--skip-build] [--allow-dirty] [--allow-key-change]
#
# It refuses to deploy a dirty working tree (the site is built from the .toc files and secwrap.toml files of the whole
# repository, so uncommitted edits would be published), builds www/ and runs its tests, checks that the build carries the
# publisher key (wam fetches it from /.well-known/secwrap/key.asc before it trusts any release, and a deploy replaces the whole
# site), refuses to change the key that is live (installers that pinned it would refuse the new one), refuses to drop or
# replace a published download (a deploy replaces the whole site, and a published version is never rewritten), asks,
# deploys with wrangler, and then checks that the live site serves the key and the front page, and downloads every published
# file back and compares it with the build.
#
# --yes              do not ask
# --dry-run          do everything except deploy
# --skip-build       deploy the dist/ that is there (the checks on it still run)
# --allow-dirty      deploy with uncommitted changes
# --allow-key-change deploy a key that differs from the live one (a deliberate rotation)
# --allow-download-changes  deploy although a published download would be dropped or replaced
#
# Settings (environment): WRANGLER (the wrangler binary; default: wrangler on PATH), DEPLOY_PROJECT (default brassware),
# DEPLOY_BASE_URL (default https://brassware.csfh.dev; tests point it at a local server), DEPLOY_CHECK_ATTEMPTS and
# DEPLOY_CHECK_SLEEP (how long to wait for the live site after a deploy: 20 attempts, 3 s apart).
#
# wrangler is not part of this repository. Install a pinned version somewhere of your own, for example
#   npm install --prefix ~/.local/share/wrangler-tool wrangler@4.169.1
# and set WRANGLER=~/.local/share/wrangler-tool/node_modules/.bin/wrangler; it must be logged in to the Cloudflare account
# (`wrangler login`).

set -euo pipefail

die() {
    echo "deploy: $*" >&2
    exit 1
}

usage() {
    sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit "${1:-2}"
}

assume_yes=0
dry_run=0
skip_build=0
allow_dirty=0
allow_key_change=0
allow_download_changes=0
while [ $# -gt 0 ]; do
    case "$1" in
        --yes) assume_yes=1 ;;
        --dry-run) dry_run=1 ;;
        --skip-build) skip_build=1 ;;
        --allow-dirty) allow_dirty=1 ;;
        --allow-key-change) allow_key_change=1 ;;
        --allow-download-changes) allow_download_changes=1 ;;
        -h | --help) usage 0 ;;
        *) die "unknown option $1 (see --help)" ;;
    esac
    shift
done

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
project="${DEPLOY_PROJECT:-brassware}"
base="${DEPLOY_BASE_URL:-https://brassware.csfh.dev}"
key_path=".well-known/secwrap/key.asc"
[ -d www ] || die "there is no www/ in $root"

# --- what is deployed is what is committed ------------------------------------------------------------------------------
if [ "$allow_dirty" != 1 ] && [ -n "$(git status --porcelain)" ]; then
    die "the working tree has uncommitted changes (commit them, or pass --allow-dirty):
$(git status --short)"
fi

# --- wrangler (only needed to deploy) -----------------------------------------------------------------------------------
wrangler="${WRANGLER:-$(command -v wrangler || true)}"
if [ "$dry_run" != 1 ] && { [ -z "$wrangler" ] || [ ! -x "$wrangler" ]; }; then
    die "no wrangler: install it (see --help) and set WRANGLER, or put it on PATH"
fi

# --- build and test -----------------------------------------------------------------------------------------------------
if [ "$skip_build" != 1 ]; then
    (
        cd www
        [ -d node_modules ] || npm ci --no-audit --no-fund
        npm test
    )
fi

# --- the build must carry the publisher key, exactly ---------------------------------------------------------------------
dist="www/dist"
[ -f "$dist/index.html" ] || die "$dist/index.html is missing: build first"
[ -f "$dist/$key_path" ] || die "the build has no $key_path: a deploy would take the publisher key down"
cmp -s "$dist/$key_path" "www/public/$key_path" || die "$dist/$key_path is not www/public/$key_path"
[ "$(head -n 1 "$dist/$key_path")" = "-----BEGIN PGP PUBLIC KEY BLOCK-----" ] || die "$dist/$key_path is not a public key"
! grep -q PRIVATE "$dist/$key_path" || die "$dist/$key_path contains private key material"

# --- the live key must not change by accident -----------------------------------------------------------------------------
live_key="$(curl -fsS --max-time 20 "$base/$key_path" 2>/dev/null || true)"
if [ -z "$live_key" ]; then
    echo "note: could not read the live key at $base/$key_path (not deployed yet, or offline)"
elif [ "$live_key" != "$(cat "$dist/$key_path")" ]; then
    [ "$allow_key_change" = 1 ] || die "the key at $base/$key_path differs from the one in this build: installers that pinned the live one would refuse the new one. If this is a deliberate rotation, pass --allow-key-change"
    echo "note: the live key will change (--allow-key-change)"
fi

# --- published downloads: the build's manifest must be true, and a deploy must not drop or change a published one --------
manifest="$dist/downloads/index.json"
manifest_lines() { # a manifest file: "<path> <sha256>" per published file; fails if it is not a manifest
    python3 - "$1" <<'PY'
import json, sys
files = json.load(open(sys.argv[1]))["files"]
for path in sorted(files):
    print(path, files[path])
PY
}
if [ -f "$manifest" ]; then
    new_files="$(manifest_lines "$manifest")" || die "$manifest is not a manifest"
else
    new_files=""
fi
while read -r path hash; do
    [ -n "$path" ] || continue
    [ -f "$dist/$path" ] || die "the build's manifest lists $path, which is not in $dist"
    [ "$(sha256sum "$dist/$path" | cut -d' ' -f1)" = "$hash" ] || die "$path does not match the hash in the build's manifest"
done <<<"$new_files"

live_manifest="$(mktemp)"
trap 'rm -f "$live_manifest"' EXIT
if curl -fsS --max-time 20 -o "$live_manifest" "$base/downloads/index.json" 2>/dev/null && live_files="$(manifest_lines "$live_manifest" 2>/dev/null)"; then
    problems=""
    while read -r path hash; do
        [ -n "$path" ] || continue
        new_hash="$(printf '%s\n' "$new_files" | awk -v p="$path" '$1 == p {print $2}')"
        if [ -z "$new_hash" ]; then
            problems="$problems
  would drop    $path"
        elif [ "$new_hash" != "$hash" ]; then
            problems="$problems
  would change  $path"
        fi
    done <<<"$live_files"
    if [ -n "$problems" ]; then
        [ "$allow_download_changes" = 1 ] || die "this deploy would remove or replace published downloads:$problems
A published version is never rewritten: commit the missing files, or pass --allow-download-changes if this is deliberate."
        echo "note: published downloads will change (--allow-download-changes):$problems"
    fi
else
    echo "note: could not read the live downloads manifest (nothing published yet, or offline)"
fi

echo "About to deploy $dist/ ($(find "$dist" -type f | wc -l | tr -d ' ') files) to the Pages project $project, serving $base"
if [ "$dry_run" = 1 ]; then
    echo "dry run: not deployed"
    exit 0
fi
if [ "$assume_yes" != 1 ]; then
    printf 'Go ahead? [y/N] '
    read -r answer || answer=""
    case "$answer" in y | Y | yes | YES) ;; *) die "not deployed" ;; esac
fi

# --- deploy, then see it live ----------------------------------------------------------------------------------------------
(cd www && "$wrangler" pages deploy dist --project-name "$project" --branch main)

attempts="${DEPLOY_CHECK_ATTEMPTS:-20}"
for ((attempt = 1; attempt <= attempts; attempt++)); do
    served_key="$(curl -fsS --max-time 20 "$base/$key_path" 2>/dev/null || true)"
    front="$(curl -fsS --max-time 20 "$base/" 2>/dev/null || true)"
    files_ok=1
    while read -r path hash; do
        [ -n "$path" ] || continue
        [ "$(curl -fsS --max-time 60 "$base/$path" 2>/dev/null | sha256sum | cut -d' ' -f1)" = "$hash" ] || { files_ok=0; break; }
    done <<<"$new_files"
    if [ "$served_key" = "$(cat "$dist/$key_path")" ] && printf '%s' "$front" | grep -q "Brassware" && [ "$files_ok" = 1 ]; then
        echo "deployed: $base serves the front page, the publisher key and every published download ($(printf '%s\n' "$new_files" | grep -c .) files, checked by hash)"
        exit 0
    fi
    sleep "${DEPLOY_CHECK_SLEEP:-3}"
done
die "deployed, but $base does not serve the expected front page, key and downloads after a minute. The previous deployment is still available: roll back in the Cloudflare dashboard (Workers & Pages > $project > Deployments)"
