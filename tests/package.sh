#!/usr/bin/env bash
# Package contract: same-revision binaries and UI, no secrets, no dev
# updater, shell scripts syntactically valid.
set -u
cd "$(dirname "$0")/.."

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok - $1"; }
no() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; }

bash tests/source_boundary.sh > build/package-boundary.log 2>&1 || { echo "FAIL - source boundary"; tail -5 build/package-boundary.log; exit 1; }
ok "vendored source matches patched manifest"

bash scripts/build.sh > build/package-build.log 2>&1 || { echo "FAIL - build.sh"; tail -20 build/package-build.log; exit 1; }
ok "build.sh completes"

bash scripts/package-macos.sh > build/package.log 2>&1 || { echo "FAIL - package-macos.sh"; tail -20 build/package.log; exit 1; }
ok "package-macos.sh completes"

PKG=$(ls -t build/fusion-desk-*.tar.gz 2>/dev/null | head -1)
[ -n "$PKG" ] && ok "package tarball exists: $PKG" || { no "no package tarball"; exit 1; }

STAGE=$(mktemp -d /tmp/fdpkg.XXXXXX)
tar -xzf "$PKG" -C "$STAGE"
ROOT=$(find "$STAGE" -maxdepth 1 -type d ! -path "$STAGE" | head -1)

# 1. Artifacts present.
for bin in fusion-desk-host fusion-desk-web fusion-desk-relay; do
    [ -x "$ROOT/bin/$bin" ] && ok "binary $bin" || no "missing binary $bin"
done
[ -x "$ROOT/bin/airhand-server" ] && ok "binary airhand-server (vendored relay server)" || no "missing airhand-server"
[ -f "$ROOT/share/web/index.html" ] && ok "web UI bundle" || no "missing web UI"
for cfg in host.example.toml relay.example.toml web.example.toml; do
    [ -f "$ROOT/share/config/$cfg" ] && ok "example config $cfg" || no "missing $cfg"
done

# 2. Same-revision binaries.
V1=$("$ROOT/bin/fusion-desk-host" --version)
for bin in fusion-desk-web fusion-desk-relay; do
    V=$("$ROOT/bin/$bin" --version)
    [ "$V" = "$V1" ] && ok "$bin version matches ($V)" || no "$bin version $V != $V1"
done
echo "$V1" | grep -q "fusion-desk/" && ok "version carries product name" || no "version string wrong: $V1"

# 3. No dev updater, no secrets/runtime identities.
find "$ROOT" -name "*.key" -o -name "*.pem" -o -name "identity*.json" -o -name "host.lock" | grep -q . \
    && no "package contains key/cert/identity material" || ok "no key/cert/identity material"
grep -rqi "updater" "$ROOT/share/config" 2>/dev/null && no "updater config present" || ok "no dev updater"
find "$ROOT" -name "*.example.toml" -exec grep -l "change-me" {} \; | grep -q . \
    && ok "examples carry placeholders only" || no "examples should keep placeholders"

# 4. Shell scripts in the package parse.
for sh in "$ROOT"/bin/*.sh "$ROOT"/bin/start.sh; do
    [ -e "$sh" ] || continue
    bash -n "$sh" && ok "syntax: $(basename "$sh")" || no "syntax error: $sh"
done

rm -rf "$STAGE"

# 5. Double-click .pkg installer: payload and postinstall script valid.
bash scripts/package-installer.sh > build/package-installer.log 2>&1 \
    && ok "package-installer.sh completes" || { no "package-installer.sh failed"; tail -5 build/package-installer.log; exit 1; }
INSTALLER=$(ls -t build/fusion-desk-*-macos.pkg | head -1)
EXPAND=$(mktemp -d /tmp/fdpkgexp.XXXXXX)
rmdir "$EXPAND"
pkgutil --expand-full "$INSTALLER" "$EXPAND" > /dev/null 2>&1 && ok "pkg expands" || no "pkg expansion failed"
[ -x "$EXPAND/Payload/opt/fusion-desk/bin/fusion-desk-host" ] \
    && ok "pkg payload has host binary" || no "pkg payload missing host"
[ -x "$EXPAND/Payload/opt/fusion-desk/bin/airhand-server" ] \
    && ok "pkg payload has vendored server" || no "pkg payload missing vendored server"
[ -f "$EXPAND/Payload/opt/fusion-desk/share/web/index.html" ] \
    && ok "pkg payload has web UI" || no "pkg payload missing web UI"
[ -f "$EXPAND/Payload/opt/fusion-desk/share/docs/deployment.md" ] \
    && ok "pkg payload has operator docs" || no "pkg payload missing docs"
bash -n "$EXPAND/Scripts/postinstall" && ok "postinstall syntax" || no "postinstall syntax error"
grep -q 'identifier="com.fusion.desk.pkg"' "$EXPAND/PackageInfo" && ok "pkg identifier" || no "pkg identifier wrong"
[ -z "$(find "$EXPAND/Payload" -name '._*' -print -quit)" ] \
    && ok "payload tree free of AppleDouble files" || no "AppleDouble files in payload tree"
rm -rf "$EXPAND"

echo
echo "passed: $PASS, failed: $FAIL"
[ $FAIL -eq 0 ]
