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

# Sign the binaries when a code-signing identity is available. A stable
# identity keeps macOS TCC grants (screen recording, accessibility)
# valid across rebuilt host binaries; ad-hoc signatures invalidate them
# on every rebuild.
if security find-identity -v -p codesigning | grep -q 'Apple Development'; then
    # find-identity prints "<index>) <hash> \"<name>\""; field 2 is the hash.
    IDENTITY=$(security find-identity -v -p codesigning | grep 'Apple Development' | head -1 | awk '{print $2}')
    for bin in fusion-desk-host fusion-desk-web fusion-desk-relay airhand-server; do
        codesign --force --sign "$IDENTITY" --identifier "com.fusion.desk.${bin#fusion-desk-}" "$ROOT/bin/$bin"
    done
    echo "signed binaries with: $IDENTITY"

    # Wrap the host in a minimal .app bundle: TCC records screen-recording
    # grants against the bundle identifier with a certificate-based
    # requirement, so the grant survives any rebuild of the inner binary.
    APP="$ROOT/bin/FusionDeskHost.app"
    rm -rf "$APP"
    mkdir -p "$APP/Contents/MacOS"
    cp "$ROOT/bin/fusion-desk-host" "$APP/Contents/MacOS/fusion-desk-host"
    cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>com.fusion.desk.host</string>
    <key>CFBundleName</key>
    <string>FusionDeskHost</string>
    <key>CFBundleExecutable</key>
    <string>fusion-desk-host</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST
    codesign --force --sign "$IDENTITY" --identifier com.fusion.desk.host "$APP"
    echo "signed host bundle: $APP"
else
    echo "warning: no Apple Development identity found; binaries stay ad-hoc (TCC grants reset on rebuild)" >&2
fi
cp web-ui/dist/index.html "$ROOT/share/web/"
cp -R web-ui/dist/assets "$ROOT/share/web/assets"
cp config/*.example.toml crates/fusion-desk-web/config/*.example.toml "$ROOT/share/config/"
cp packaging/launchd/*.plist "$ROOT/share/launchd/"
if [ -d "$ROOT/bin/FusionDeskHost.app" ]; then
    sed -i '' 's|@FUSION_DESK_HOME@/bin/fusion-desk-host|@FUSION_DESK_HOME@/bin/FusionDeskHost.app/Contents/MacOS/fusion-desk-host|' \
        "$ROOT/share/launchd/com.fusion.desk.host.plist"
fi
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
