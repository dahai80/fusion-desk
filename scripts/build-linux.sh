#!/usr/bin/env bash
# Reproducible x86_64 Linux build (glibc, dynamically linked) of the three
# binaries. Runs natively on Linux/Ubuntu with the system dev packages:
#   libglib2.0-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev
#   libpulse-dev libxkbcommon-dev libxkbcommon-x11-dev libwayland-dev pkg-config
# Output: target/x86_64-unknown-linux-gnu/release/{fusion-desk-host,web,relay}.
set -eu
cd "$(dirname "$0")/.."

SRC="vendor/airhand/client/src-tauri/src"
[ -e "$SRC/image.rs" ] || ln -s clipboard/image.rs "$SRC/image.rs"

echo "building rust binaries (release, x86_64-unknown-linux-gnu)"
CARGO_TARGET_DIR="$PWD/target" cargo build --release --target x86_64-unknown-linux-gnu \
    -p fusion-desk-host -p fusion-desk-web -p fusion-desk-relay

echo "building vendored relay server (pinned revision)"
(cd vendor/airhand && CARGO_TARGET_DIR="$OLDPWD/build/airhand-target" \
    cargo build --release --target x86_64-unknown-linux-gnu -p airhand-server)
cp build/airhand-target/x86_64-unknown-linux-gnu/release/airhand-server \
   target/x86_64-unknown-linux-gnu/release/airhand-server

echo "linux build complete (web UI is platform-independent: run scripts/build.sh once or reuse web-ui/dist)"
