#!/usr/bin/env bash
# Build the Android controller application.
#
# Dependency resolution, static analysis, shared Dart tests, Android unit
# tests, then a debug APK labeled as unsigned development output. Release
# signing happens only when signing inputs are supplied externally through
# environment variables; the script never downloads secrets and never
# disables certificate validation. Unsigned output is development evidence
# only and is never release evidence.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/app"
ANDROID="$APP/android"

if [ -x "$ROOT/.tooling/flutter/bin/flutter" ]; then
    FLUTTER="$ROOT/.tooling/flutter/bin/flutter"
else
    FLUTTER="flutter"
fi

if [ -n "${FUSION_DESK_JAVA_HOME:-}" ]; then
    export JAVA_HOME="$FUSION_DESK_JAVA_HOME"
elif [ -z "${JAVA_HOME:-}" ] && [ -x "/opt/homebrew/opt/openjdk@17/bin/java" ]; then
    export JAVA_HOME="/opt/homebrew/opt/openjdk@17"
fi

echo "==> dependency resolution"
(cd "$APP" && "$FLUTTER" pub get)

echo "==> flutter analyze"
(cd "$APP" && "$FLUTTER" analyze)

echo "==> shared dart tests"
(cd "$APP" && "$FLUTTER" test)

echo "==> android unit tests"
(cd "$ANDROID" && ./gradlew testDebugUnitTest --console=plain --no-daemon)

echo "==> android artifact"
if [ -n "${FUSION_DESK_ANDROID_KEYSTORE_PATH:-}" ] &&
    [ -n "${FUSION_DESK_ANDROID_KEYSTORE_PASSWORD:-}" ] &&
    [ -n "${FUSION_DESK_ANDROID_KEY_ALIAS:-}" ] &&
    [ -n "${FUSION_DESK_ANDROID_KEY_PASSWORD:-}" ]; then
    KEY_PROPERTIES="$ANDROID/key.properties"
    trap 'rm -f "$KEY_PROPERTIES"' EXIT
    {
        echo "storeFile=${FUSION_DESK_ANDROID_KEYSTORE_PATH}"
        echo "storePassword=${FUSION_DESK_ANDROID_KEYSTORE_PASSWORD}"
        echo "keyAlias=${FUSION_DESK_ANDROID_KEY_ALIAS}"
        echo "keyPassword=${FUSION_DESK_ANDROID_KEY_PASSWORD}"
    } > "$KEY_PROPERTIES"
    (cd "$APP" && "$FLUTTER" build apk --release && "$FLUTTER" build appbundle --release)
    rm -f "$KEY_PROPERTIES"
    trap - EXIT
    echo "==> signed release artifacts:"
    ls -l "$APP"/build/app/outputs/flutter-apk/*.apk "$APP"/build/app/outputs/bundle/release/*.aab 2>/dev/null || true
else
    (cd "$APP" && "$FLUTTER" build apk --debug)
    APK="$(ls "$APP"/build/app/outputs/flutter-apk/*.apk 2>/dev/null | head -1)"
    echo "==> UNSIGNED DEVELOPMENT BUILD (not release evidence): ${APK:-missing}"
fi
