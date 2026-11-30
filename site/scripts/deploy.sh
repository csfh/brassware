#!/usr/bin/env bash
# Deploys www/ to the Cloudflare Pages project that serves https://brassware.csfh.dev.
#
#   scripts/deploy.sh [--yes] [--dry-run] [--skip-build] [--allow-dirty]
#
# It refuses to deploy a dirty working tree (the site is built from this repository and from the .toc files of the addon
# repositories that sit beside it in wow/, so uncommitted edits in any of them would be published), builds www/ and runs its tests,
# asks, deploys with wrangler, and then checks that the live site serves the front page.
#
# --yes          do not ask
# --dry-run      do everything except deploy
# --skip-build   deploy the dist/ that is there
# --allow-dirty  deploy with uncommitted changes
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
while [ $# -gt 0 ]; do
    case "$1" in
        --yes) assume_yes=1 ;;
        --dry-run) dry_run=1 ;;
        --skip-build) skip_build=1 ;;
        --allow-dirty) allow_dirty=1 ;;
        -h | --help) usage 0 ;;
        *) die "unknown option $1 (see --help)" ;;
    esac
    shift
done

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
project="${DEPLOY_PROJECT:-brassware}"
base="${DEPLOY_BASE_URL:-https://brassware.csfh.dev}"
[ -d www ] || die "there is no www/ in $root"

# --- what is deployed is what is committed ------------------------------------------------------------------------------
if [ "$allow_dirty" != 1 ]; then
    if [ -n "$(git status --porcelain)" ]; then
        die "the working tree has uncommitted changes (commit them, or pass --allow-dirty):
$(git status --short)"
    fi
    for dir in "$root"/../../*/; do # the addon repositories (wow/*): every <repository>/src/*.toc is an addon
        compgen -G "$dir/src/*.toc" >/dev/null || continue
        [ -e "$dir/.git" ] || continue
        if [ -n "$(git -C "$dir" status --porcelain)" ]; then
            die "$(basename "$dir") has uncommitted changes (the site is built from its .toc; commit them, or pass --allow-dirty):
$(git -C "$dir" status --short)"
        fi
    done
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

dist="www/dist"
[ -f "$dist/index.html" ] || die "$dist/index.html is missing: build first"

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
    front="$(curl -fsS --max-time 20 "$base/" 2>/dev/null || true)"
    if printf '%s' "$front" | grep -q "Brassware"; then
        echo "deployed: $base serves the front page"
        exit 0
    fi
    sleep "${DEPLOY_CHECK_SLEEP:-3}"
done
die "deployed, but $base does not serve the expected front page after a minute. The previous deployment is still available: roll back in the Cloudflare dashboard (Workers & Pages > $project > Deployments)"
