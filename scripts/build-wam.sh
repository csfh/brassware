#!/usr/bin/env bash
# Builds wam for distribution, in Docker containers built from the official Rust images (pinned by digest in
# scripts/docker/): no CI, no third-party toolchains, and nothing of this machine in the result.
#
#   scripts/build-wam.sh [--target TARGET]... [--no-tests]
#
# Targets (default: all three):
#   x86_64-unknown-linux-musl    static, runs on any Linux; built and tested natively
#   aarch64-unknown-linux-musl   static; built and smoke-tested in an emulated arm64 container (slow: minutes)
#   x86_64-pc-windows-gnu        built with MinGW-w64; it is not run (no Windows here), only inspected
# macOS needs a Mac and is not built here.
#
# The binaries go to build/wam/VERSION/TARGET/ (wam, wam.exe), with a BUILD-INFO.txt (versions, image digests, hashes; nothing
# about this machine). Then scripts/package-wam.sh checks them, makes the archives and signs. The source must be committed:
# the build is of HEAD, mounted read-only into the container.
#
# --no-tests   skip the full test suite that otherwise runs in the x86_64 musl container

set -euo pipefail

die() {
    echo "build-wam: $*" >&2
    exit 1
}

usage() {
    sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit "${1:-2}"
}

selected=()
run_tests=1
while [ $# -gt 0 ]; do
    case "$1" in
        --target)
            [ $# -ge 2 ] || die "--target needs a value"
            selected+=("$2")
            shift
            ;;
        --no-tests) run_tests=0 ;;
        -h | --help) usage 0 ;;
        *) die "unknown option $1 (see --help)" ;;
    esac
    shift
done
[ "${#selected[@]}" -gt 0 ] || selected=(x86_64-unknown-linux-musl aarch64-unknown-linux-musl x86_64-pc-windows-gnu)

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
command -v docker >/dev/null || die "docker is needed"
[ -z "$(git status --porcelain)" ] || die "the working tree has uncommitted changes: build what is committed
$(git status --short)"
version="$(sed -n 's/^version = "\(.*\)"$/\1/p' wam/Cargo.toml | head -n 1)"
[ -n "$version" ] || die "no version in wam/Cargo.toml"

out="build/wam/$version"
cache="build/cache"
mkdir -p "$out" "$cache"
fixtures="wam/tests/fixtures"

platform_of() {
    case "$1" in
        aarch64-unknown-linux-musl) echo linux/arm64 ;;
        x86_64-unknown-linux-musl | x86_64-pc-windows-gnu) echo linux/amd64 ;;
        *) die "unknown target $1" ;;
    esac
}
dockerfile_of() {
    case "$1" in
        *linux-musl) echo musl ;;
        *windows-gnu) echo windows ;;
    esac
}

# a container of the build image: the source read-only, a writable cargo home and target folder, the caller's own user (so
# nothing in the output is owned by root), and no host path anywhere inside
in_container() { # target, image, command...
    local target="$1" image="$2" platform arch
    shift 2
    platform="$(platform_of "$target")"
    arch="${platform#linux/}"
    # the folders are made here, as the caller: Docker would make a missing mount point as root
    mkdir -p "$root/$cache/cargo-$arch" "$root/$cache/target-$target"
    docker run --rm --platform "$platform" --user "$(id -u):$(id -g)" \
        -e HOME=/tmp -e CARGO_HOME=/cargo -e CARGO_TARGET_DIR=/target \
        -v "$root:/src:ro" -v "$root/$cache/cargo-$arch:/cargo" -v "$root/$cache/target-$target:/target" \
        -w /src/wam "$image" "$@"
}

info="$out/BUILD-INFO.txt"
{
    echo "wam $version"
    echo "source commit: $(git rev-parse HEAD)"
    echo "source date: $(git log -1 --format=%cI)"
    echo "built in containers from the official Rust images, pinned by digest:"
    grep -h '^FROM' scripts/docker/*.Dockerfile | sed 's/^/  /'
} >"$info"

for target in "${selected[@]}"; do
    platform="$(platform_of "$target")"
    kind="$(dockerfile_of "$target")"
    image="wam-build-$kind-${platform#linux/}"
    echo "== $target ($platform)"
    docker build -q --platform "$platform" -f "scripts/docker/$kind.Dockerfile" -t "$image" scripts/docker >/dev/null

    in_container "$target" "$image" cargo build --release --locked --target "$target"
    binary="wam"
    [[ "$target" != *windows* ]] || binary="wam.exe"
    mkdir -p "$out/$target"
    cp "$cache/target-$target/$target/release/$binary" "$out/$target/$binary"
    rustc_version="$(in_container "$target" "$image" rustc -V)"

    case "$target" in
        x86_64-unknown-linux-musl)
            if [ "$run_tests" = 1 ]; then
                echo "-- the test suite, in the container"
                in_container "$target" "$image" cargo test --locked --no-fail-fast --target "$target"
            fi
            echo "-- smoke test: the built binary runs, and verifies a signed release offline"
            "$out/$target/wam" --version
            "$out/$target/wam" release verify "$fixtures/secwrap-0.2.0.toml" --key-file "$fixtures/alice.pub.asc" --archive "$fixtures/Toaster-0.2.0.zip"
            ;;
        aarch64-unknown-linux-musl)
            echo "-- smoke test, in an emulated arm64 container"
            docker run --rm --platform linux/arm64 -v "$root/$out/$target:/w:ro" -v "$root/$fixtures:/f:ro" alpine:3 \
                sh -c '/w/wam --version && /w/wam release verify /f/secwrap-0.2.0.toml --key-file /f/alice.pub.asc --archive /f/Toaster-0.2.0.zip'
            ;;
        x86_64-pc-windows-gnu)
            echo "-- built, not run (no Windows here); the DLLs it imports:"
            in_container "$target" "$image" sh -c "x86_64-w64-mingw32-objdump -p /target/$target/release/wam.exe | grep 'DLL Name' | sort -u"
            ;;
    esac
    {
        echo "$target: $rustc_version"
        echo "  sha256 $(sha256sum "$out/$target/$binary" | cut -d' ' -f1)"
    } >>"$info"
done

echo
echo "built $version for: ${selected[*]} -> $out"
echo "next: scripts/package-wam.sh $version"
