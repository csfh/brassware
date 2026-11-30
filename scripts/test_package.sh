#!/usr/bin/env bash
# Tests scripts/package-wam.sh in a scratch repository with fixture binaries (a real static ELF, one patched to claim aarch64,
# a hand-built PE file) and a throwaway gpg key (never yours). Nothing outside the scratch folder is touched.
#
#   scripts/test_package.sh

set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for tool in git gpg gcc python3 file strings zip unzip tar; do
    command -v "$tool" >/dev/null || { echo "test_package: $tool is needed" >&2; exit 2; }
done

passed=0
failed=0
ok() { passed=$((passed + 1)); }
bad() { failed=$((failed + 1)); echo "FAIL: $1"; }

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
T="$(mktemp -d /tmp/pt.XXXXXX)"
export GNUPGHOME="$T/gnupg"
mkdir -m 700 "$GNUPGHOME"
cleanup() {
    gpgconf --kill gpg-agent >/dev/null 2>&1 || true
    rm -rf "$T"
}
trap cleanup EXIT

gen_key() { # name -> fingerprint
    gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key "$1 <$1@example.invalid>" ed25519 sign,cert never 2>/dev/null
    gpg --with-colons --list-keys "$1@example.invalid" | awk -F: '/^fpr/ {print $10; exit}'
}
fpr="$(gen_key publisher)"
other_fpr="$(gen_key stranger)"

# --- fixture binaries ------------------------------------------------------------------------------------------------------
fx="$T/fixtures"
mkdir -p "$fx"
printf 'int main(void){return 0;}\n' >"$fx/h.c"
gcc -static -o "$fx/elf-x86" "$fx/h.c"
gcc -o "$fx/elf-dynamic" "$fx/h.c"
cp "$fx/elf-x86" "$fx/elf-arm"
printf '\xb7\x00' | dd of="$fx/elf-arm" bs=1 seek=18 conv=notrunc 2>/dev/null
cp "$fx/elf-x86" "$fx/elf-home"
printf '\0/home/someone/.cargo/registry/src/x.rs\0' >>"$fx/elf-home"
python3 - "$fx/pe" <<'PY'
import struct, sys
dos = bytearray(0x40); dos[0:2] = b'MZ'; struct.pack_into('<I', dos, 0x3c, 0x40)
coff = struct.pack('<HHIIIHH', 0x8664, 1, 0, 0, 0, 0xF0, 0x22)
opt = bytearray(0xF0); struct.pack_into('<H', opt, 0, 0x20b); struct.pack_into('<I', opt, 16, 0x1000)
struct.pack_into('<Q', opt, 24, 0x140000000); struct.pack_into('<II', opt, 32, 0x1000, 0x200)
struct.pack_into('<H', opt, 68, 3); struct.pack_into('<I', opt, 108, 16)
sec = bytearray(40); sec[0:5] = b'.text'; struct.pack_into('<IIII', sec, 8, 0x1000, 0x1000, 0x200, 0x200)
struct.pack_into('<I', sec, 36, 0x60000020)
image = (bytes(dos) + b'PE\0\0' + coff + bytes(opt) + bytes(sec)).ljust(0x200, b'\0') + b'\0' * 0x200
open(sys.argv[1], 'wb').write(image)
PY
cp "$fx/pe" "$fx/pe-dll"
printf '\0libgcc_s_seh-1.dll\0KERNEL32.dll\0' >>"$fx/pe-dll"
cp "$fx/pe" "$fx/pe-ok"
printf '\0KERNEL32.dll\0msvcrt.dll\0' >>"$fx/pe-ok"

# --- the scratch repository ------------------------------------------------------------------------------------------------
work="$T/work"
git init -q -b main "$work"
git -C "$work" config user.name tester
git -C "$work" config user.email tester@example.invalid
git -C "$work" config commit.gpgsign false
git -C "$work" config user.signingkey "$fpr"
mkdir -p "$work/scripts" "$work/wam" "$work/www/public/.well-known/secwrap"
cp "$here/package-wam.sh" "$work/scripts/package-wam.sh"
chmod +x "$work/scripts/package-wam.sh"
printf '[package]\nname = "wam"\nversion = "0.9.9"\n' >"$work/wam/Cargo.toml"
printf 'MIT License\n' >"$work/wam/LICENSE"
printf 'third party\n' >"$work/wam/THIRD-PARTY-LICENSES.txt"
printf '# wam\n' >"$work/wam/README.md"
gpg --armor --export-options export-minimal --export "$fpr" >"$work/www/public/.well-known/secwrap/key.asc"
printf '/build/\n' >"$work/.gitignore"
git -C "$work" add -A
GIT_AUTHOR_DATE="2021-03-04T05:06:08Z" GIT_COMMITTER_DATE="2021-03-04T05:06:08Z" git -C "$work" commit -q -m "wam 0.9.9" # long ago: archive times must come from the commit, not the clock

place() { # target fixture
    local dir="$work/build/wam/0.9.9/$1"
    mkdir -p "$dir"
    case "$1" in
        *windows*) cp "$fx/$2" "$dir/wam.exe" ;;
        *) cp "$fx/$2" "$dir/wam" ;;
    esac
}
reset_build() {
    rm -rf "$work/build" "$work/www/public/downloads"
    place x86_64-unknown-linux-musl elf-x86
    place aarch64-unknown-linux-musl elf-arm
    place x86_64-pc-windows-gnu pe-ok
}
export THIRD_PARTY_CHECK=true # the licence notices have their own tests; here the check is a stand-in
pkg() { (cd "$work" && scripts/package-wam.sh "$@" </dev/null); }
out_dir="$work/www/public/downloads/wam/0.9.9"
refuses() { # description, pattern, arguments: fails, says why, and leaves no output
    local what="$1" pattern="$2" out status
    shift 2
    out="$(pkg "$@" 2>&1)"
    status=$?
    if [ "$status" -ne 0 ] && printf '%s' "$out" | grep -q -- "$pattern" && [ ! -e "$out_dir" ]; then ok; else bad "$what (exit $status; wanted '$pattern'; output dir exists: $([ -e "$out_dir" ] && echo yes || echo no); got: $out)"; fi
}

# --- 1. all three targets ----------------------------------------------------------------------------------------------------
reset_build
out="$(pkg 0.9.9 --yes 2>&1)"
status=$?
[ "$status" = 0 ] && ok || bad "packaging succeeds ($out)"
for f in wam-0.9.9-x86_64-linux.tar.gz wam-0.9.9-aarch64-linux.tar.gz wam-0.9.9-x86_64-windows.zip SHA256SUMS SHA256SUMS.asc; do
    [ -f "$out_dir/$f" ] && ok || bad "$f is written"
done
(cd "$out_dir" && sha256sum -c SHA256SUMS >/dev/null 2>&1) && ok || bad "SHA256SUMS matches the archives"
[ "$(wc -l <"$out_dir/SHA256SUMS" | tr -d ' ')" = 3 ] && ok || bad "SHA256SUMS lists the three archives"
gpg --verify "$out_dir/SHA256SUMS.asc" "$out_dir/SHA256SUMS" >/dev/null 2>&1 && ok || bad "the signature verifies"
printf '%s' "$out" | grep -q "signed by $fpr, and verified against the published key" && ok || bad "it says who signed ($out)"
tar -tzf "$out_dir/wam-0.9.9-x86_64-linux.tar.gz" | sort | tr '\n' ' ' | grep -q "wam-0.9.9-x86_64-linux/LICENSE wam-0.9.9-x86_64-linux/README.md wam-0.9.9-x86_64-linux/THIRD-PARTY-LICENSES.txt wam-0.9.9-x86_64-linux/wam" && ok || bad "the Linux archive holds the binary and the three documents"
unzip -Z1 "$out_dir/wam-0.9.9-x86_64-windows.zip" | grep -qx "wam-0.9.9-x86_64-windows/wam.exe" && ok || bad "the Windows archive holds wam.exe"
tar -tvzf "$out_dir/wam-0.9.9-x86_64-linux.tar.gz" | grep -E "wam$" | grep -q "^-rwxr-xr-x 0/0" && ok || bad "the binary is executable and owned by nobody in particular"
TZ=UTC tar --full-time -tvzf "$out_dir/wam-0.9.9-x86_64-linux.tar.gz" | grep -q "2021-03-04 05:06:08" && ok || bad "the tar archive's times are the commit time, not the clock"
unzip -l "$out_dir/wam-0.9.9-x86_64-windows.zip" | grep -q "2021-03-04 05:06" && ok || bad "the zip archive's times are the commit time, not the clock"
unzip -l "$out_dir/wam-0.9.9-x86_64-windows.zip" | grep -qE "20(2[2-9]|[3-9][0-9])-" && bad "no entry of the zip carries a later date" || ok
cp "$out_dir/SHA256SUMS" "$T/sums-first"

# --- 2. reproducible ---------------------------------------------------------------------------------------------------------
sleep 2 # a different moment, so that a clock leaking into the archives would show
pkg 0.9.9 --yes --force >/dev/null 2>&1
cmp -s "$out_dir/SHA256SUMS" "$T/sums-first" && ok || bad "packaging the same inputs again gives the same archives, byte for byte"

# --- 3. a subset, and no signing ----------------------------------------------------------------------------------------------
reset_build
rm -rf "$work/build/wam/0.9.9/aarch64-unknown-linux-musl" "$work/build/wam/0.9.9/x86_64-pc-windows-gnu"
pkg 0.9.9 --yes >/dev/null 2>&1
[ "$(ls "$out_dir" | grep -c 'wam-0.9.9')" = 1 ] && ok || bad "only the targets that were built are packaged"
reset_build
out="$(pkg 0.9.9 --no-sign 2>&1)"
[ ! -f "$out_dir/SHA256SUMS.asc" ] && [ -f "$out_dir/SHA256SUMS" ] && printf '%s' "$out" | grep -q "NOT SIGNED" && ok || bad "--no-sign leaves SHA256SUMS unsigned and says so ($out)"
rm -rf "$work/www/public/downloads"

# --- 4. refusals: each for its own reason, each leaving nothing behind ---------------------------------------------------------
reset_build
refuses "a version that is not Cargo.toml's" "says 0.9.9, not 0.9.8" 0.9.8 --yes
refuses "a malformed version" "not a version" 1.2 --yes
refuses "an unknown option" "unknown option" 0.9.9 --frobnicate
echo dirty >"$work/untracked.txt"
refuses "a dirty working tree" "uncommitted changes" 0.9.9 --yes
rm -f "$work/untracked.txt"
THIRD_PARTY_CHECK=false refuses "out-of-date licence notices" "notices are out of date" 0.9.9 --yes
place x86_64-unknown-linux-musl elf-dynamic
refuses "a dynamically linked Linux binary" "not fully static" 0.9.9 --yes
reset_build
place aarch64-unknown-linux-musl elf-x86
refuses "an x86 binary offered as aarch64" "wrong architecture" 0.9.9 --yes
reset_build
place x86_64-pc-windows-gnu pe-dll
refuses "a Windows binary that needs a MinGW DLL" "MinGW runtime DLL" 0.9.9 --yes
reset_build
place x86_64-unknown-linux-musl elf-home
refuses "a binary that contains a home folder path" "home folder path" 0.9.9 --yes
reset_build
place x86_64-pc-windows-gnu elf-x86
refuses "a Linux program offered as the Windows one" "not a 64-bit Windows program" 0.9.9 --yes
reset_build
rm "$work/build/wam/0.9.9/x86_64-unknown-linux-musl/wam"
refuses "a target folder without its binary" "is missing" 0.9.9 --yes
rm -rf "$work/build"
mkdir -p "$work/build/wam/0.9.9"
refuses "no built target at all" "holds no target folder" 0.9.9 --yes
rm -rf "$work/build"
refuses "no build folder" "no built binaries" 0.9.9 --yes
reset_build
git -C "$work" config --unset user.signingkey
refuses "no signing key" "no signing key" 0.9.9 --yes
git -C "$work" config user.signingkey "$other_fpr"
refuses "a signature that does not verify against the published key" "does not verify against the published key" 0.9.9 --yes
git -C "$work" config user.signingkey "$fpr"
out="$( (cd "$work" && echo n | scripts/package-wam.sh 0.9.9) 2>&1)"
status=$?
[ "$status" -ne 0 ] && printf '%s' "$out" | grep -q "not signed, nothing written" && [ ! -e "$out_dir" ] && ok || bad "answering no signs nothing and leaves nothing ($out)"
refuses "no answer at all" "not signed, nothing written" 0.9.9

# --- 5. a published version is never rewritten --------------------------------------------------------------------------------
pkg 0.9.9 --yes >/dev/null 2>&1
git -C "$work" add -A && git -C "$work" commit -q -m "publish 0.9.9" # as one does, before anything else
out="$(pkg 0.9.9 --yes 2>&1)"
status=$?
[ "$status" -ne 0 ] && printf '%s' "$out" | grep -q "never rewritten" && [ -f "$out_dir/SHA256SUMS.asc" ] && ok || bad "an existing version is refused and left intact ($out)"

echo "scripts/package-wam.sh: $passed passed, $failed failed"
[ "$failed" = 0 ]
