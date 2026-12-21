#!/usr/bin/env bash
# Reproducible x86_64 Linux build (musl static) of the three binaries.
# Must run on Linux or in a matching cross toolchain; musl target needs
# musl-cross (macOS) or the native musl toolchain (Linux).
# Output: target/x86_64-unknown-linux-musl/release/{fusion-desk-host,web,relay}.
set -eu
cd "$(dirname "$0")/.."

SRC="vendor/airhand/client/src-tauri/src"
[ -e "$SRC/image.rs" ] || ln -s clipboard/image.rs "$SRC/image.rs"

echo "building rust binaries (release, x86_64-unknown-linux-musl)"
CARGO_TARGET_DIR="$PWD/target" cargo build --release --target x86_64-unknown-linux-musl \
    -p fusion-desk-host -p fusion-desk-web -p fusion-desk-relay

echo "building vendored relay server (pinned revision)"
(cd vendor/airhand && CARGO_TARGET_DIR="$OLDPWD/build/airhand-target" \
    cargo build --release --target x86_64-unknown-linux-musl -p airhand-server)
cp build/airhand-target/x86_64-unknown-linux-musl/release/airhand-server \
   target/x86_64-unknown-linux-musl/release/airhand-server

echo "linux build complete (web UI is platform-independent: run scripts/build.sh once or reuse web-ui/dist)"
