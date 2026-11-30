# The build environment for the static Linux binaries (x86_64 and aarch64): the official Rust image on Alpine, so musl is the
# native target, pinned by the digest of the multi-platform image (rust:1.96-alpine). The image already has gcc and musl-dev;
# python3 and gnupg are only for the test suite, which runs here too.
FROM rust:1.96-alpine@sha256:a41f7740f8b45d45795624eec13a8b42263cc700f19f7e4e86e04d3dda08a479
RUN apk add --no-cache python3 gnupg
