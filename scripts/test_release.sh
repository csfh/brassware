#!/usr/bin/env bash
# Tests scripts/release.sh in a scratch repository: a throwaway gpg key (never yours), a bare repository standing in for
# GitHub, and a stand-in deploy command that records what the repository looked like when it was called. Nothing outside
# the scratch folder is touched, and nothing goes over the network.
#
#   scripts/test_release.sh           (WAM=path/to/wam to use a built binary; otherwise wam is built)

set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(dirname "$here")"
for tool in git gpg zip unzip; do
    command -v "$tool" >/dev/null || { echo "test_release: $tool is needed" >&2; exit 2; }
done
wam="${WAM:-$repo_root/wam/target/release/wam}"
if [ ! -x "$wam" ]; then
    echo "building wam..."
    (cd "$repo_root/wam" && cargo build --release --locked --quiet) || exit 2
fi

passed=0
failed=0
ok() { passed=$((passed + 1)); }
bad() { failed=$((failed + 1)); echo "FAIL: $1"; }
expect() { # description, command...  (the command must succeed)
    local what="$1"
    shift
    if "$@" >/dev/null 2>&1; then ok; else bad "$what"; fi
}
expect_not() { # description, command...  (the command must fail)
    local what="$1"
    shift
    if "$@" >/dev/null 2>&1; then bad "$what"; else ok; fi
}

refuses() { # description, a pattern the message must contain, release.sh arguments
    local what="$1" pattern="$2" out status
    shift 2
    out="$(release "$@" 2>&1)"
    status=$?
    if [ "$status" -ne 0 ] && printf '%s' "$out" | grep -q -- "$pattern"; then ok; else bad "$what (exit $status; wanted '$pattern'; got: $out)"; fi
}

# the scratch repository must not see your own git configuration (your signing key, commit signing)
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

# a short path: gpg-agent's socket cannot have a long one
T="$(mktemp -d /tmp/rt.XXXXXX)"
export GNUPGHOME="$T/gnupg"
mkdir -m 700 "$GNUPGHOME"
cleanup() {
    gpgconf --kill gpg-agent >/dev/null 2>&1 || true
    rm -rf "$T"
}
trap cleanup EXIT

gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key "tester <tester@example.invalid>" ed25519 sign,cert never 2>/dev/null
fpr="$(gpg --with-colons --list-keys tester@example.invalid | awk -F: '/^fpr/ {print $10; exit}')"
"$wam" release export-key --key "$fpr" >"$T/key.asc" 2>/dev/null

# the scratch repository, with a bare "origin"
git init -q --bare "$T/remote.git"
work="$T/work"
git init -q -b main "$work"
git -C "$work" config user.name tester
git -C "$work" config user.email tester@example.invalid
git -C "$work" config commit.gpgsign false
git -C "$work" config user.signingkey "$fpr"
git -C "$work" remote add origin "$T/remote.git"
mkdir -p "$work/scripts" "$work/demo/Demo/Art"
cp "$here/release.sh" "$work/scripts/release.sh"
chmod +x "$work/scripts/release.sh"
printf '/dist/\n' >"$work/.gitignore"
printf '## Title: Demo\n## Version: 1.2.3\nCore.lua\n' >"$work/demo/Demo/Demo.toc"
printf -- '-- demo\n' >"$work/demo/Demo/Core.lua"
printf 'source art\n' >"$work/demo/Demo/Art/source.png"
git -C "$work" add -A
git -C "$work" commit -q -m "demo addon"
git -C "$work" push -q -u origin main

# a stand-in deploy: records what the repository looked like at the moment it was called (is the release committed? has
# anything been pushed yet?), and can be made to fail
mkdir -p "$T/bin"
cat >"$T/bin/deploy" <<'SHIM'
#!/usr/bin/env bash
{
    echo "args: $*"
    echo "head: $(git rev-parse HEAD)"
    echo "remote: $(git --git-dir="$REMOTE" rev-parse main)"
    echo "files: $(git show --name-only --format= HEAD | sort | tr '\n' ' ')"
} >>"$DEPLOY_LOG"
[ -z "${DEPLOY_FAIL:-}" ]
SHIM
chmod +x "$T/bin/deploy"
export DEPLOY="$T/bin/deploy" DEPLOY_LOG="$T/deploy.log" REMOTE="$T/remote.git"
: >"$DEPLOY_LOG"

export PATH="$T/bin:$PATH" WAM="$wam" WAM_PUBLISHER=example.test WAM_REPO=owner/demo
export WAM_SKIP_HOSTED_CHECK=1 WAM_SKIP_LIVE_VERIFY=1 WAM_KEY_FILE="$T/key.asc"
site=www/public/downloads/addons/demo

release() { (cd "$work" && scripts/release.sh "$@" </dev/null); }
remote_head() { git -C "$T/remote.git" rev-parse main; }
reset_work() {
    git -C "$work" reset -q --hard origin/main
    git -C "$work" clean -qfd
    git -C "$work" checkout -q main
    git -C "$work" branch -q -D side 2>/dev/null
    git -C "$work" remote set-url origin "$T/remote.git"
    : >"$DEPLOY_LOG"
}
# main as published, then the addon bumped to $1 and committed: a releasable starting point
base_state() {
    reset_work
    printf '## Title: Demo\n## Version: %s\nCore.lua\n' "$1" >"$work/demo/Demo/Demo.toc"
    git -C "$work" commit -q -am "demo $1"
}

# --- 1. without --publish: built, signed, checked, and nothing else -----------------------------------------------------
before="$(remote_head)"
out="$(release demo 2>&1)"
status=$?
[ "$status" = 0 ] && ok || bad "a local run succeeds ($out)"
zip="$work/$site/1.2.3/demo-1.2.3.zip"
expect "the zip is built where the site serves it from" test -f "$zip"
expect "the zip holds the addon" bash -c "unzip -Z1 '$zip' | grep -qx 'Demo/Demo.toc'"
expect_not "the zip leaves out Art/" bash -c "unzip -Z1 '$zip' | grep -q 'Art/'"
expect "secwrap.toml names that path on the publisher's site, and no Release" bash -c "grep -q '^path = \"downloads/addons/demo/1.2.3/demo-1.2.3.zip\"$' '$work/demo/secwrap.toml' && ! grep -q -E '^(tag|file) =' '$work/demo/secwrap.toml'"
expect "secwrap.toml is written" grep -q '^version = "1.2.3"$' "$work/demo/secwrap.toml"
expect "it names the publisher and repo" bash -c "grep -q 'publisher = \"example.test\"' '$work/demo/secwrap.toml' && grep -q 'repo = \"owner/demo\"' '$work/demo/secwrap.toml'"
expect "the signature is written" test -f "$work/demo/secwrap.toml.asc"
expect "the output says nothing was published" bash -c "echo '$out' | grep -q 'nothing was published'"
expect "the site was not deployed" test ! -s "$DEPLOY_LOG"
expect "nothing was committed" test "$(git -C "$work" rev-list --count origin/main..main)" = 0
expect "nothing was pushed" test "$(remote_head)" = "$before"
expect "wam accepts what was made" "$wam" release verify "$work/demo/secwrap.toml" --archive "$zip" --key-file "$T/key.asc"

# --- 2. a second local run is fine (the files are not committed yet) ---------------------------------------------------
expect "a local run can be repeated" release demo

# --- 3. --publish, answering no: nothing happens --------------------------------------------------------------------------
expect_not "declining stops" bash -c "cd '$work' && echo n | scripts/release.sh demo --publish"
expect "declining deployed nothing" test ! -s "$DEPLOY_LOG"
expect "declining committed nothing" test "$(git -C "$work" rev-list --count origin/main..main)" = 0

# --- 4. --publish --yes: commit, deploy, push, in that order -------------------------------------------------------------
: >"$DEPLOY_LOG"
out="$(release demo --publish --yes 2>&1)"
status=$?
[ "$status" = 0 ] && ok || bad "publishing succeeds ($out)"
head_now="$(git -C "$work" rev-parse main)"
expect "the site was deployed once, without being asked again" bash -c "test \"\$(grep -c '^args:' '$DEPLOY_LOG')\" = 1 && grep -q '^args: --yes$' '$DEPLOY_LOG'"
expect "at deploy time the release was already committed here" bash -c "grep -q '^head: $head_now$' '$DEPLOY_LOG'"
expect "at deploy time nothing had been pushed yet" bash -c "! grep -q '^remote: $head_now$' '$DEPLOY_LOG'"
expect "at deploy time the commit held the zip and the two signed files" bash -c "grep -q '^files: demo/secwrap.toml demo/secwrap.toml.asc $site/1.2.3/demo-1.2.3.zip $' '$DEPLOY_LOG'"
expect "no commit is left unpushed" test "$(git -C "$work" rev-list --count origin/main..main)" = 0
expect "it was pushed after the deploy" test "$(remote_head)" = "$head_now"
expect "the commit holds exactly the zip and the two signed files" bash -c "test \"\$(git -C '$work' show --name-only --format= HEAD | sort | tr '\n' ' ')\" = 'demo/secwrap.toml demo/secwrap.toml.asc $site/1.2.3/demo-1.2.3.zip '"
expect "its subject names the addon and version" bash -c "git -C '$work' log -1 --format=%s | grep -q 'release(demo)'"
expect "the working tree is clean" test -z "$(git -C "$work" status --porcelain)"
expect "the archive is committed in the repository" git -C "$work" cat-file -e "HEAD:$site/1.2.3/demo-1.2.3.zip"

# --- 5. the same version again is refused ---------------------------------------------------------------------------------
refuses "an already released version is refused, and says so" "already released" demo

# --- 6. a bump: uncommitted changes refuse, committed ones pass, going back refuses --------------------------------------
sed -i 's/^## Version: 1.2.3/## Version: 1.3.0/' "$work/demo/Demo/Demo.toc"
refuses "an uncommitted change in the addon is refused" "uncommitted changes" demo
git -C "$work" commit -q -am "bump demo"
expect "the committed bump is released" release demo
expect "and a local run can be repeated after a publish (the rewritten secwrap.toml is not 'already released')" release demo
base_state 1.1.0
refuses "a version older than the released one is refused" "older than the released 1.2.3" demo
base_state 1.2.3-rc.1
refuses "a prerelease of the released version comes before it, as wam orders versions" "older than the released 1.2.3" demo
expect "and a refused run leaves nothing behind" test -z "$(git -C "$work" status --porcelain)"
base_state 1.3.1
mkdir -p "$work/demo/DemoExtra"
printf '## Title: Demo Extra\n## Version: 1.3.0\n' >"$work/demo/DemoExtra/DemoExtra.toc"
git -C "$work" add demo/DemoExtra
git -C "$work" commit -q -m "a second addon folder, left at another version"
refuses "addon folders of one package at different versions are refused" "a package is released at one version" demo
sed -i 's/^## Version: 1.3.0/## Version: 1.3.1/' "$work/demo/DemoExtra/DemoExtra.toc"
git -C "$work" commit -q -am "the second folder brought to the same version"
expect "addon folders of one package at the same version are released" release demo
grep -q 'DemoExtra/DemoExtra.toc' <(unzip -Z1 "$work/$site/1.3.1/demo-1.3.1.zip") && ok || bad "the zip holds both folders"

# a wam without `release next` is said to be too old, not mistaken for a refused version
printf '#!/bin/sh\nexit 2\n' >"$T/old-wam"
chmod +x "$T/old-wam"
base_state 1.5.0
out="$(WAM="$T/old-wam" release demo 2>&1)" && bad "an old wam is refused" || { printf '%s' "$out" | grep -q "has no 'release next'" && ok || bad "an old wam is named as the problem (got: $out)"; }

# --- 7. refusals, each from a releasable starting point, each for its own reason ---------------------------------------------
base_state 1.4.0
refuses "no addon given" "release.sh ADDON"
refuses "a name that is not a package name" "not a package name" '../x'
refuses "an addon that does not exist" "no folder nope/" nope
refuses "an unknown option" "unknown option" demo --frobnicate
refuses "two addons" "one addon at a time" demo other
refuses "--version that disagrees with the .toc" "change the .toc first" demo --version 9.9.9
expect "--version that agrees is fine" release demo --version 1.4.0
mkdir -p "$work/$site/1.4.0"
printf 'an archive that is out there\n' >"$work/$site/1.4.0/demo-1.4.0.zip"
git -C "$work" add -f "$site"
git -C "$work" commit -q -m "an archive of 1.4.0 without its release"
refuses "an archive of this version that is already committed is refused" "already committed" demo --publish --yes
expect "and nothing was deployed" test ! -s "$DEPLOY_LOG"
git -C "$work" reset -q --hard HEAD~1
git -C "$work" checkout -q -b side
refuses "--publish from a branch other than main is refused" "releases from main" demo --publish --yes
git -C "$work" checkout -q main
mkdir -p "$work/empty"
refuses "a folder with no addon in it" "no addon folder" empty
base_state 1.4.1
printf '## Title: NoVersion\n' >"$work/demo/Demo/Demo.toc"
git -C "$work" commit -q -am "no version"
refuses "a .toc without a version" "no '## Version:' line" demo
printf '## Version: one.two\n' >"$work/demo/Demo/Demo.toc"
git -C "$work" commit -q -am "odd version"
refuses "a version that is not x.y.z" "not a version" demo

# --- 7b. failures after the commit: a failed deploy pushes nothing, a failed push after the deploy says so loudly --------------
base_state 1.6.0
head_before="$(git -C "$work" rev-parse main)"
remote_before="$(remote_head)"
out="$(DEPLOY_FAIL=1 release demo --publish --yes 2>&1)"
status=$?
[ "$status" -ne 0 ] && ok || bad "a failing deploy fails the run"
expect "the failed deploy says nothing was pushed and how to go on" bash -c "echo '$out' | grep -q 'deploy FAILED, so nothing was pushed' && echo '$out' | grep -q 'git push origin main'"
expect "nothing was pushed after the failed deploy" test "$(remote_head)" = "$remote_before"
expect "the release is committed here, one commit" test "$(git -C "$work" rev-list --count "$head_before"..main)" = 1

base_state 1.7.0
remote_before="$(remote_head)"
git -C "$work" remote set-url origin "$T/does-not-exist.git"
out="$(release demo --publish --yes 2>&1)"
status=$?
[ "$status" -ne 0 ] && ok || bad "a failing push fails the run"
expect "the failed push says that the archive is live and GitHub lacks the signed file" bash -c "echo '$out' | grep -q 'DEPLOYED, BUT THE PUSH FAILED' && echo '$out' | grep -q 'cannot install demo 1.7.0'"
expect "the site had been deployed before the push was tried" bash -c "grep -q '^args: --yes$' '$DEPLOY_LOG'"
expect "nothing reached the remote" test "$(remote_head)" = "$remote_before"
git -C "$work" remote set-url origin "$T/remote.git"

# --- 8. no signing key -----------------------------------------------------------------------------------------------------
reset_work
base_state 1.5.0
git -C "$work" config --unset user.signingkey
refuses "no signing key is refused" "no signing key" demo

echo "scripts/release.sh: $passed passed, $failed failed"
[ "$failed" = 0 ]
