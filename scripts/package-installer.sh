#!/usr/bin/env bash
# Build the double-click .pkg installer alongside the tarball. Payload
# goes to /opt/fusion-desk; postinstall copies a per-user working tree
# into ~/.fusion-desk and renders user LaunchAgents (no root daemon).
set -eu
export COPYFILE_DISABLE=1
cd "$(dirname "$0")/.."

[ -x target/release/fusion-desk-host ] || { echo "run scripts/build.sh first" >&2; exit 1; }

VERSION=$(./target/release/fusion-desk-host --version | cut -d/ -f2)
REV=$(git rev-parse --short=7 HEAD)
STAGE=$(mktemp -d /tmp/fdpkg.XXXXXX)
ROOT="$STAGE/root/opt/fusion-desk"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$ROOT/bin" "$ROOT/share/web" "$ROOT/share/config" "$ROOT/share/launchd"
cp target/release/fusion-desk-host target/release/fusion-desk-web target/release/fusion-desk-relay "$ROOT/bin/"
cp target/release/airhand-server "$ROOT/bin/airhand-server"
cp web-ui/dist/index.html "$ROOT/share/web/"
cp -R web-ui/dist/assets "$ROOT/share/web/assets"
cp config/*.example.toml crates/fusion-desk-web/config/*.example.toml "$ROOT/share/config/"
cp packaging/launchd/*.plist "$ROOT/share/launchd/"
cp start.sh scripts/install-local.sh "$ROOT/bin/"
chmod +x "$ROOT/bin/"*.sh
echo "fusion-desk $VERSION ($REV)" > "$ROOT/share/VERSION"
mkdir -p "$ROOT/share/docs"
cp docs/deployment.md docs/certificate-enrollment.md docs/operations.md "$ROOT/share/docs/"

if /usr/bin/find "$ROOT" -type f \( -name "*.key" -o -name "*.pem" -o -name "identity*" -o -name "host.lock" \) | /usr/bin/grep -q .; then
    echo "refusing to package: private material found" >&2
    exit 1
fi

SCRIPTS="$STAGE/scripts"
mkdir -p "$SCRIPTS"
cp packaging/pkg/scripts/postinstall "$SCRIPTS/"
chmod +x "$SCRIPTS/postinstall"

mkdir -p build
PKG="build/fusion-desk-$VERSION-$REV-macos.pkg"
/usr/bin/xattr -cr "$STAGE/root"
/usr/bin/pkgbuild --root "$STAGE/root" --scripts "$SCRIPTS" \
    --identifier "com.fusion.desk.pkg" --version "$VERSION" \
    --install-location / "$PKG"
echo "packaged $PKG"
