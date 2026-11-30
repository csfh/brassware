#!/usr/bin/env bash
# Tests scripts/deploy.sh in a scratch repository, with a stand-in wrangler that records what it was asked to do and a local
# web server standing in for the live site. Nothing outside the scratch folder is touched and nothing goes to Cloudflare.
# The build step (npm ci, npm test in www/) is not exercised here: every case passes --skip-build.
#
#   scripts/test_deploy.sh

set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for tool in git curl python3; do
    command -v "$tool" >/dev/null || { echo "test_deploy: $tool is needed" >&2; exit 2; }
done

passed=0
failed=0
ok() { passed=$((passed + 1)); }
bad() { failed=$((failed + 1)); echo "FAIL: $1"; }

T="$(mktemp -d /tmp/dt.XXXXXX)"
server_pid=""
cleanup() {
    [ -z "$server_pid" ] || kill "$server_pid" 2>/dev/null
    rm -rf "$T"
}
trap cleanup EXIT

KEY=$'-----BEGIN PGP PUBLIC KEY BLOCK-----\nfake public key\n-----END PGP PUBLIC KEY BLOCK-----'
OTHER_KEY=$'-----BEGIN PGP PUBLIC KEY BLOCK-----\nanother key\n-----END PGP PUBLIC KEY BLOCK-----'

# the scratch repository
work="$T/work"
git init -q -b main "$work"
git -C "$work" config user.name tester
git -C "$work" config user.email tester@example.invalid
git -C "$work" config commit.gpgsign false
mkdir -p "$work/scripts" "$work/www/public/.well-known/secwrap"
cp "$here/deploy.sh" "$work/scripts/deploy.sh"
chmod +x "$work/scripts/deploy.sh"
printf '/www/dist/\n' >"$work/.gitignore"
printf '%s\n' "$KEY" >"$work/www/public/.well-known/secwrap/key.asc"
git -C "$work" add -A
git -C "$work" commit -q -m "site"

# the "live" site
live="$T/live"
mkdir -p "$live/.well-known/secwrap"
(cd "$live" && python3 -u -m http.server 0 --bind 127.0.0.1 >"$T/server.log" 2>&1 & echo $! >"$T/server.pid")
server_pid="$(cat "$T/server.pid")"
for _ in $(seq 1 50); do
    port="$(sed -n 's/.*port \([0-9][0-9]*\).*/\1/p' "$T/server.log" | head -n 1)"
    [ -n "$port" ] && break
    sleep 0.1
done
[ -n "${port:-}" ] || { echo "test_deploy: the local server did not start" >&2; exit 2; }
live_url="http://127.0.0.1:$port"

# a stand-in wrangler
mkdir -p "$T/bin"
cat >"$T/bin/wrangler" <<'SHIM'
#!/usr/bin/env bash
echo "$(basename "$PWD") $*" >>"$WRANGLER_LOG"
[ -z "${WRANGLER_FAIL:-}" ] || exit 1
if [ -n "${WRANGLER_PUBLISH:-}" ]; then
    cp -R dist/. "$LIVE_DIR/"
    [ -z "${WRANGLER_CORRUPT:-}" ] || printf 'x' >>"$LIVE_DIR"/downloads/wam/0.1.0/wam-0.1.0-x86_64-linux.tar.gz
fi
exit 0
SHIM
chmod +x "$T/bin/wrangler"
export WRANGLER="$T/bin/wrangler" WRANGLER_LOG="$T/wrangler.log" LIVE_DIR="$live"
export DEPLOY_BASE_URL="$live_url" DEPLOY_CHECK_ATTEMPTS=2 DEPLOY_CHECK_SLEEP=0

write_manifest() { # a site folder: downloads/index.json listing every file under downloads/wam with its sha256
    python3 - "$1" <<'PY'
import hashlib, json, os, sys
root = sys.argv[1]
files = {}
for base, _, names in os.walk(os.path.join(root, "downloads", "wam")):
    for name in names:
        path = os.path.join(base, name)
        files[os.path.relpath(path, root)] = hashlib.sha256(open(path, "rb").read()).hexdigest()
os.makedirs(os.path.join(root, "downloads"), exist_ok=True)
json.dump({"files": files}, open(os.path.join(root, "downloads", "index.json"), "w"), indent=2)
PY
}
add_download() { # site folder, version, content
    mkdir -p "$1/downloads/wam/$2"
    printf '%s' "$3" >"$1/downloads/wam/$2/wam-$2-x86_64-linux.tar.gz"
    write_manifest "$1"
}

set_site() { # what is built (dist) and what is live: both the same, unless told otherwise
    rm -rf "$work/www/dist"
    mkdir -p "$work/www/dist/.well-known/secwrap"
    printf '<h1>Brassware</h1>\n' >"$work/www/dist/index.html"
    printf '%s\n' "$KEY" >"$work/www/dist/.well-known/secwrap/key.asc"
    rm -rf "${live:?}"/*
    mkdir -p "$live/.well-known/secwrap"
    printf '<h1>Brassware</h1>\n' >"$live/index.html"
    printf '%s\n' "$KEY" >"$live/.well-known/secwrap/key.asc"
    add_download "$work/www/dist" 0.1.0 "published archive 0.1.0"
    add_download "$live" 0.1.0 "published archive 0.1.0"
    : >"$WRANGLER_LOG"
    git -C "$work" checkout -q -- . 2>/dev/null
}

deploy() { (cd "$work" && scripts/deploy.sh --skip-build "$@" </dev/null); }
refuses() { # description, pattern, deploy.sh arguments: must fail, say why, and never call wrangler
    local what="$1" pattern="$2" out status
    shift 2
    out="$(deploy "$@" 2>&1)"
    status=$?
    if [ "$status" -ne 0 ] && printf '%s' "$out" | grep -q -- "$pattern" && [ ! -s "$WRANGLER_LOG" ]; then ok; else bad "$what (exit $status; wanted '$pattern'; wrangler log: $(cat "$WRANGLER_LOG"); got: $out)"; fi
}
succeeds() { # description, pattern, arguments
    local what="$1" pattern="$2" out status
    shift 2
    out="$(deploy "$@" 2>&1)"
    status=$?
    if [ "$status" -eq 0 ] && printf '%s' "$out" | grep -q -- "$pattern"; then ok; else bad "$what (exit $status; wanted '$pattern'; got: $out)"; fi
}

# --- a dry run does everything but deploy ---------------------------------------------------------------------------------
set_site
succeeds "a dry run succeeds and says it did not deploy" "dry run: not deployed" --dry-run
[ ! -s "$WRANGLER_LOG" ] && ok || bad "a dry run never calls wrangler"
WRANGLER=/nonexistent succeeds "a dry run does not need wrangler" "dry run" --dry-run

# --- a deploy ----------------------------------------------------------------------------------------------------------------
set_site
printf '<h1>Brassware 2</h1>\n' >"$work/www/dist/index.html"
out="$(WRANGLER_PUBLISH=1 deploy --yes 2>&1)"
status=$?
[ "$status" = 0 ] && printf '%s' "$out" | grep -q "deployed: " && ok || bad "a deploy succeeds and says the live site is right ($out)"
grep -qx "www pages deploy dist --project-name brassware --branch main" "$WRANGLER_LOG" && ok || bad "wrangler is called once, from www/, with the project and branch (got: $(cat "$WRANGLER_LOG"))"
[ "$(wc -l <"$WRANGLER_LOG" | tr -d ' ')" = 1 ] && ok || bad "wrangler is called exactly once"
DEPLOY_PROJECT=other-site WRANGLER_PUBLISH=1 deploy --yes >/dev/null 2>&1
grep -q "project-name other-site" "$WRANGLER_LOG" && ok || bad "the project can be chosen"

# --- the confirmation --------------------------------------------------------------------------------------------------------
set_site
out="$( (cd "$work" && echo n | scripts/deploy.sh --skip-build) 2>&1)"
status=$?
[ "$status" -ne 0 ] && printf '%s' "$out" | grep -q "not deployed" && [ ! -s "$WRANGLER_LOG" ] && ok || bad "answering no deploys nothing ($out)"
refuses "no answer at all deploys nothing" "not deployed"

# --- refusals ------------------------------------------------------------------------------------------------------------------
set_site
WRANGLER=/nonexistent refuses "no wrangler" "no wrangler" --yes
refuses "an unknown option" "unknown option" --frobnicate
echo dirty >"$work/untracked.txt"
refuses "a dirty working tree" "uncommitted changes" --yes
succeeds "--allow-dirty goes ahead (dry run)" "dry run" --allow-dirty --dry-run
rm -f "$work/untracked.txt"

set_site
rm "$work/www/dist/.well-known/secwrap/key.asc"
refuses "a build without the key" "no .well-known/secwrap/key.asc" --yes
set_site
rm "$work/www/dist/index.html"
refuses "a build without a front page" "index.html is missing" --yes
set_site
printf '%s\n' "$OTHER_KEY" >"$work/www/dist/.well-known/secwrap/key.asc"
refuses "a built key that is not the one in public/" "is not www/public" --yes --allow-dirty
set_site
printf 'hello\n' >"$work/www/dist/.well-known/secwrap/key.asc"
printf 'hello\n' >"$work/www/public/.well-known/secwrap/key.asc"
refuses "a key file that is not a public key" "is not a public key" --yes --allow-dirty
set_site
printf '%s\nPRIVATE\n' "$KEY" >"$work/www/dist/.well-known/secwrap/key.asc"
printf '%s\nPRIVATE\n' "$KEY" >"$work/www/public/.well-known/secwrap/key.asc"
refuses "private key material" "private key material" --yes --allow-dirty

# --- the live key must not change by accident ---------------------------------------------------------------------------------
set_site
printf '%s\n' "$OTHER_KEY" >"$live/.well-known/secwrap/key.asc"
refuses "a key that differs from the live one" "differs from the one in this build" --yes
succeeds "--allow-key-change allows it (dry run)" "live key will change" --allow-key-change --dry-run
set_site
DEPLOY_BASE_URL="http://127.0.0.1:1" succeeds "a live site that cannot be read is a note, not a refusal (dry run)" "could not read the live key" --dry-run

# --- published downloads: never dropped, never replaced -------------------------------------------------------------------------
set_site
add_download "$live" 0.0.9 "an older published archive"
refuses "a deploy that would drop a published download" "would drop    downloads/wam/0.0.9/" --yes
succeeds "--allow-download-changes allows it (dry run)" "published downloads will change" --allow-download-changes --dry-run
set_site
add_download "$live" 0.1.0 "the same version with other bytes"
refuses "a deploy that would replace a published download" "would change  downloads/wam/0.1.0/" --yes
set_site
add_download "$work/www/dist" 0.2.0 "a new archive"
succeeds "a new version is simply added (dry run)" "dry run" --dry-run
set_site
rm "$live/downloads/index.json"
succeeds "a live site without a manifest is a note, not a refusal (dry run)" "could not read the live downloads manifest" --dry-run
set_site
rm "$work/www/dist/downloads/wam/0.1.0/wam-0.1.0-x86_64-linux.tar.gz"
refuses "a manifest that lists a file the build does not have" "which is not in" --yes
set_site
printf 'tampered' >"$work/www/dist/downloads/wam/0.1.0/wam-0.1.0-x86_64-linux.tar.gz"
refuses "a build file that does not match its manifest" "does not match the hash" --yes
set_site
add_download "$work/www/dist" 0.2.0 "a second, sound archive: it sorts after the corrupted one, so only a check of every file notices"
out="$(WRANGLER_PUBLISH=1 WRANGLER_CORRUPT=1 deploy --yes 2>&1)"
status=$?
[ "$status" -ne 0 ] && printf '%s' "$out" | grep -q "does not serve the expected" && ok || bad "a published file that is corrupted on the way is caught by the download check ($out)"
set_site
out="$(WRANGLER_PUBLISH=1 deploy --yes 2>&1)"
status=$?
[ "$status" = 0 ] && printf '%s' "$out" | grep -q "every published download (" && ok || bad "a good deploy says it checked the downloads ($out)"

# --- after the deploy ----------------------------------------------------------------------------------------------------------
set_site
printf '<h1>Something else</h1>\n' >"$live/index.html"
out="$(deploy --yes 2>&1)"
status=$?
[ "$status" -ne 0 ] && printf '%s' "$out" | grep -q "does not serve the expected" && printf '%s' "$out" | grep -q "roll back" && ok || bad "a live site that is not right after the deploy is reported, with how to roll back ($out)"
set_site
out="$(WRANGLER_FAIL=1 deploy --yes 2>&1)"
status=$?
[ "$status" -ne 0 ] && ! printf '%s' "$out" | grep -q "deployed: " && ok || bad "a failing wrangler fails the run ($out)"

echo "scripts/deploy.sh: $passed passed, $failed failed"
[ "$failed" = 0 ]
