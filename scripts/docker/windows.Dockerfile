# The build environment for the Windows binary: the official Rust image on Debian, pinned by digest (rust:1.96-bookworm), with
# Debian's MinGW-w64 cross compiler and the Windows target. Nothing here comes from a third-party image.
FROM rust:1.96-bookworm@sha256:a339861ae23e9abb272cea45dfafde21760d2ce6577a70f8a926153677902663
RUN apt-get update \
    && apt-get install -y --no-install-recommends gcc-mingw-w64-x86-64 binutils-mingw-w64-x86-64 \
    && rm -rf /var/lib/apt/lists/* \
    && rustup target add x86_64-pc-windows-gnu
