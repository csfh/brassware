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

# the scratch repository
work="$T/wow/brassware"
git init -q -b main "$work"
git -C "$work" config user.name tester
git -C "$work" config user.email tester@example.invalid
git -C "$work" config commit.gpgsign false
mkdir -p "$work/site/scripts" "$work/site/www"
cp "$here/deploy.sh" "$work/site/scripts/deploy.sh"
chmod +x "$work/site/scripts/deploy.sh"
printf '/site/www/dist/\n' >"$work/.gitignore"
printf 'site\n' >"$work/site/www/README.md"
git -C "$work" add -A
git -C "$work" commit -q -m "site"

# the "live" site
live="$T/live"
mkdir -p "$live"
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
fi
exit 0
SHIM
chmod +x "$T/bin/wrangler"
export WRANGLER="$T/bin/wrangler" WRANGLER_LOG="$T/wrangler.log" LIVE_DIR="$live"
export DEPLOY_BASE_URL="$live_url" DEPLOY_CHECK_ATTEMPTS=2 DEPLOY_CHECK_SLEEP=0

set_site() { # what is built (dist) and what is live: both the same, unless told otherwise
    rm -rf "$work/site/www/dist"
    mkdir -p "$work/site/www/dist"
    printf '<h1>Brassware</h1>\n' >"$work/site/www/dist/index.html"
    rm -rf "${live:?}"/*
    printf '<h1>Brassware</h1>\n' >"$live/index.html"
    : >"$WRANGLER_LOG"
    git -C "$work" checkout -q -- . 2>/dev/null
}

deploy() { (cd "$work/site" && scripts/deploy.sh --skip-build "$@" </dev/null); }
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
printf '<h1>Brassware 2</h1>\n' >"$work/site/www/dist/index.html"
out="$(WRANGLER_PUBLISH=1 deploy --yes 2>&1)"
status=$?
[ "$status" = 0 ] && printf '%s' "$out" | grep -q "deployed: " && ok || bad "a deploy succeeds and says the live site is right ($out)"
grep -qx "www pages deploy dist --project-name brassware --branch main" "$WRANGLER_LOG" && ok || bad "wrangler is called once, from www/, with the project and branch (got: $(cat "$WRANGLER_LOG"))"
[ "$(wc -l <"$WRANGLER_LOG" | tr -d ' ')" = 1 ] && ok || bad "wrangler is called exactly once"
DEPLOY_PROJECT=other-site WRANGLER_PUBLISH=1 deploy --yes >/dev/null 2>&1
grep -q "project-name other-site" "$WRANGLER_LOG" && ok || bad "the project can be chosen"

# --- the confirmation --------------------------------------------------------------------------------------------------------
set_site
out="$( (cd "$work/site" && echo n | scripts/deploy.sh --skip-build) 2>&1)"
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
# an addon repository beside the site: dirty is refused too, clean is fine
mkdir -p "$T/wow/addon/src"
git init -q -b main "$T/wow/addon"
git -C "$T/wow/addon" config user.name tester
git -C "$T/wow/addon" config user.email tester@example.invalid
git -C "$T/wow/addon" config commit.gpgsign false
printf '## Title: A\n' >"$T/wow/addon/src/A.toc"
git -C "$T/wow/addon" add -A
git -C "$T/wow/addon" commit -q -m addon
succeeds "a clean addon repository beside the site is fine (dry run)" "dry run" --dry-run
echo edit >>"$T/wow/addon/src/A.toc"
refuses "an addon repository with uncommitted changes" "addon has uncommitted changes" --yes
succeeds "--allow-dirty covers it (dry run)" "dry run" --allow-dirty --dry-run
git -C "$T/wow/addon" checkout -q -- .
set_site
rm "$work/site/www/dist/index.html"
refuses "a build without a front page" "index.html is missing" --yes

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
