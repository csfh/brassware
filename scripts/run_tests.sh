#!/usr/bin/env bash
# Runs every offline test of every addon repository (wow/almanac, wow/atelier, wow/brassware, ...), and the tests that need
# several of them (brassware/scripts/tests). This file lives in wow/brassware/scripts, so the repositories are two levels up. Each repository's tests run from that repository's root.
#
#   run_tests.sh [repository ...]        (default: all of them)
#
# Needs lua5.1 and luajit (Toaster's style lint). Exits non-zero if anything fails.

set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
wow="$(cd "$here/../.." && pwd)"
repos=("$@")
[ ${#repos[@]} -gt 0 ] || repos=(almanac atelier automaton brassware garrison halo swatch tally tether toaster)

failed=0
passed=0
run() { # directory, command...
    local dir="$1"
    shift
    if (cd "$dir" && "$@" >/dev/null 2>"${TMPDIR:-/tmp}/run_tests.err"); then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        echo "FAIL: $dir: $*"
        sed 's/^/    /' "${TMPDIR:-/tmp}/run_tests.err" | head -20
    fi
}

for repo in "${repos[@]}"; do
    dir="$wow/$repo"
    [ -d "$dir" ] || { echo "missing: $dir"; failed=$((failed + 1)); continue; }
    for test in "$dir"/tools/test_*.lua; do
        [ -e "$test" ] || continue
        run "$dir" lua5.1 "tools/$(basename "$test")"
    done
    [ -e "$dir/tools/lint-style.lua" ] && run "$dir" luajit tools/lint-style.lua
done
if [ $# -eq 0 ]; then
    for test in "$here"/tests/test_*.lua; do
        run "$here" lua5.1 "tests/$(basename "$test")"
    done
fi

run "$here" bash test_release.sh # (release.sh's zip: the folder name, what is left out)

echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
