#!/usr/bin/env bash
# Tests release.sh's zip: the folder name, what is left out, the version in the name. Builds only; nothing is published.
#   test_release.sh
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
passed=0; failed=0
ok() { passed=$((passed + 1)); }
bad() { failed=$((failed + 1)); echo "FAIL: $1"; }
mkdir -p "$T/wow/brassware/scripts" "$T/wow/demo/src/Art" "$T/wow/demo/src/Media"
cp "$here/release.sh" "$T/wow/brassware/scripts/release.sh"
printf '## Title: Demo\n## Version: 1.2.3\nCore.lua\n' >"$T/wow/demo/src/Demo.toc"
printf 'x\n' >"$T/wow/demo/src/Core.lua"
printf 'png\n' >"$T/wow/demo/src/Art/Icon.png"
printf 'tga\n' >"$T/wow/demo/src/Media/Demo.tga"
out="$("$T/wow/brassware/scripts/release.sh" demo --out "$T/out" 2>&1)"
zip="$T/out/Demo-1.2.3.zip"
[ -f "$zip" ] && ok || bad "the zip is named <Addon>-<version>.zip ($out)"
names="$(python3 -c "import sys,zipfile; print('\n'.join(sorted(zipfile.ZipFile(sys.argv[1]).namelist())))" "$zip")"
[ "$names" = "$(printf 'Demo/Core.lua\nDemo/Demo.toc\nDemo/Media/Demo.tga')" ] && ok || bad "the zip holds Demo/ without Art/ (got: $names)"
out="$("$T/wow/brassware/scripts/release.sh" demo --out "$T/out" 2>&1)"; [ $? -ne 0 ] && ok || bad "an existing zip is not overwritten"
printf '## Title: Demo\n## Version: 1.2\n' >"$T/wow/demo/src/Demo.toc"
"$T/wow/brassware/scripts/release.sh" demo --out "$T/out2" >/dev/null 2>&1; [ $? -ne 0 ] && ok || bad "a version that is not x.y.z is refused"
"$T/wow/brassware/scripts/release.sh" nothere >/dev/null 2>&1; [ $? -ne 0 ] && ok || bad "an unknown repository is refused"
echo "release.sh: $passed passed, $failed failed"
[ "$failed" = 0 ]
