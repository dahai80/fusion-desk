#!/usr/bin/env bash
# Assemble the versioned macOS package: same-revision binaries, UI
# bundle, config examples, lifecycle scripts. No secrets, no dev
# updater, no runtime identity material ever enters the package.
set -eu
cd "$(dirname "$0")/.."

[ -x target/release/fusion-desk-host ] || { echo "run scripts/build.sh first" >&2; exit 1; }

VERSION=$(./target/release/fusion-desk-host --version | cut -d/ -f2)
REV=$(git rev-parse --short=7 HEAD)
STAGE=$(mktemp -d /tmp/fdstage.XXXXXX)
ROOT="$STAGE/fusion-desk-$VERSION-$REV"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$ROOT/bin" "$ROOT/share/web" "$ROOT/share/config" "$ROOT/share/launchd" "$ROOT/var/logs"
chmod 700 "$ROOT/var" "$ROOT/var/logs"

cp target/release/fusion-desk-host target/release/fusion-desk-web target/release/fusion-desk-relay "$ROOT/bin/"
cp target/release/airhand-server "$ROOT/bin/airhand-server"
cp web-ui/dist/index.html "$ROOT/share/web/"
cp -R web-ui/dist/assets "$ROOT/share/web/assets"
cp config/*.example.toml crates/fusion-desk-web/config/*.example.toml "$ROOT/share/config/"
cp packaging/launchd/*.plist "$ROOT/share/launchd/"
cp start.sh scripts/install-local.sh scripts/fusion-desk-qr.sh "$ROOT/bin/"
chmod +x "$ROOT/bin/"*.sh

echo "fusion-desk $VERSION ($REV)" > "$ROOT/share/VERSION"

# Guard: the package must never carry private material.
if find "$ROOT" -type f \( -name "*.key" -o -name "*.pem" -o -name "identity*" -o -name "host.lock" -o -name "web-identity*" \) | grep -q .; then
    echo "refusing to package: private material found" >&2
    exit 1
fi

TARBALL="build/fusion-desk-$VERSION-$REV-macos.tar.gz"
mkdir -p build
tar -czf "$TARBALL" -C "$STAGE" "$(basename "$ROOT")"
echo "packaged $TARBALL"
