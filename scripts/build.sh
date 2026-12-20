#!/usr/bin/env bash
# Reproducible build of the three binaries and the browser UI.
# Output: target/release/{fusion-desk-host,web,relay} and web-ui/dist.
set -eu
cd "$(dirname "$0")/.."

# Vendored Rust module-resolution alias (clipboard/image.rs re-exported as
# image.rs); gitignored inside vendor, recreated on every clean checkout.
SRC="vendor/airhand/client/src-tauri/src"
[ -e "$SRC/image.rs" ] || ln -s clipboard/image.rs "$SRC/image.rs"

echo "building rust binaries (release)"
CARGO_TARGET_DIR="$PWD/target" cargo build --release \
    -p fusion-desk-host -p fusion-desk-web -p fusion-desk-relay

echo "building vendored relay server (pinned revision)"
(cd vendor/airhand && CARGO_TARGET_DIR="$OLDPWD/build/airhand-target" cargo build --release -p airhand-server)
cp build/airhand-target/release/airhand-server target/release/airhand-server

echo "building web UI"
(cd web-ui && npm ci --no-audit --no-fund && npm run build)

echo "build complete"
