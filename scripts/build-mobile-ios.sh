#!/usr/bin/env bash
# Build the iOS controller application.
#
# Dependency resolution, static analysis, and shared Dart tests, then an
# unsigned development build labeled as development output. A signed IPA
# export happens only when team/provisioning inputs are supplied externally
# through environment variables; the script never downloads secrets and
# never disables certificate validation. Unsigned output is development
# evidence only and is never release evidence.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/app"

if [ -x "$ROOT/.tooling/flutter/bin/flutter" ]; then
    FLUTTER="$ROOT/.tooling/flutter/bin/flutter"
else
    FLUTTER="flutter"
fi

echo "==> dependency resolution"
(cd "$APP" && "$FLUTTER" pub get)

echo "==> flutter analyze"
(cd "$APP" && "$FLUTTER" analyze)

echo "==> shared dart tests"
(cd "$APP" && "$FLUTTER" test)

echo "==> ios artifact"
if [ -n "${FUSION_DESK_IOS_TEAM_ID:-}" ] && [ -n "${FUSION_DESK_IOS_EXPORT_METHOD:-}" ]; then
    EXPORT_PLIST="$APP/ios/ExportOptions.plist"
    trap 'rm -f "$EXPORT_PLIST"' EXIT
    {
        echo "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        echo "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">"
        echo "<plist version=\"1.0\"><dict>"
        echo "    <key>method</key><string>${FUSION_DESK_IOS_EXPORT_METHOD}</string>"
        echo "    <key>teamID</key><string>${FUSION_DESK_IOS_TEAM_ID}</string>"
        if [ -n "${FUSION_DESK_IOS_PROFILE_SPECIFIER:-}" ]; then
            echo "    <key>provisioningProfiles</key>"
            echo "    <dict><key>com.fusion.desk</key><string>${FUSION_DESK_IOS_PROFILE_SPECIFIER}</string></dict>"
        fi
        echo "</dict></plist>"
    } > "$EXPORT_PLIST"
    (cd "$APP" && "$FLUTTER" build ipa --release --export-options-plist="$EXPORT_PLIST")
    rm -f "$EXPORT_PLIST"
    trap - EXIT
    echo "==> signed IPA:"
    ls -l "$APP"/build/ios/ipa/*.ipa 2>/dev/null || true
else
    (cd "$APP" && "$FLUTTER" build ios --release --no-codesign)
    APP_BUNDLE="$APP/build/ios/iphoneos/Runner.app"
    echo "==> UNSIGNED DEVELOPMENT BUILD (not release evidence): ${APP_BUNDLE:-missing}"
fi
