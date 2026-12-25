#!/usr/bin/env bash
# Install a fusion-desk package into FUSION_DESK_HOME (default
# $HOME/.fusion-desk). Idempotent; never touches other products, the
# production CrossDesk install, or any running training job. User-level
# launchd agents only: no root, no privileged helper, no updater.
#
# Usage: install-local.sh <package.tar.gz> [--home DIR] [--label-prefix LABEL]
set -eu

PKG=""
FUSION_DESK_HOME="${FUSION_DESK_HOME:-$HOME/.fusion-desk}"
LABEL_PREFIX="com.fusion.desk"

while [ $# -gt 0 ]; do
    case "$1" in
        --home) FUSION_DESK_HOME="$2"; shift 2 ;;
        --label-prefix) LABEL_PREFIX="$2"; shift 2 ;;
        *) PKG="$1"; shift ;;
    esac
done
[ -n "$PKG" ] && [ -f "$PKG" ] || { echo "usage: install-local.sh <package.tar.gz> [--home DIR] [--label-prefix LABEL]" >&2; exit 1; }

STAGE=$(mktemp -d /tmp/fdinst.XXXXXX)
trap 'rm -rf "$STAGE"' EXIT
tar -xzf "$PKG" -C "$STAGE"
SRC="$(find "$STAGE" -maxdepth 1 -type d ! -path "$STAGE" | head -1)/"

mkdir -p "$FUSION_DESK_HOME"/{bin,share,var/logs} "$FUSION_DESK_HOME/versions"
chmod 700 "$FUSION_DESK_HOME" "$FUSION_DESK_HOME/var" "$FUSION_DESK_HOME/var/logs"
# launchd creates log files world-readable by default; pre-create them
# private so console output never leaks to other local users.
for log in relay web host; do
    touch "$FUSION_DESK_HOME/var/logs/$log.log"
    chmod 600 "$FUSION_DESK_HOME/var/logs/$log.log"
done

# Keep the previous release for rollback before replacing binaries.
if [ -d "$FUSION_DESK_HOME/bin" ] && [ -x "$FUSION_DESK_HOME/bin/fusion-desk-host" ]; then
    OLD=$(cat "$FUSION_DESK_HOME/share/VERSION" 2>/dev/null || echo unknown)
    mkdir -p "$FUSION_DESK_HOME/versions/$OLD"
    cp -R "$FUSION_DESK_HOME/bin" "$FUSION_DESK_HOME/share" "$FUSION_DESK_HOME/versions/$OLD/" 2>/dev/null || true
fi

cp -R "$SRC/bin/"* "$FUSION_DESK_HOME/bin/"
cp -R "$SRC/share/web" "$SRC/share/config" "$SRC/share/launchd" "$SRC/share/VERSION" "$FUSION_DESK_HOME/share/"
chmod +x "$FUSION_DESK_HOME/bin/"*.sh
if [ -f "$FUSION_DESK_HOME/bin/fusion-desk-qr.sh" ]; then
    ln -sf "fusion-desk-qr.sh" "$FUSION_DESK_HOME/bin/fusion-desk-qr"
fi

# Render launchd plists with this install's paths and labels.
for tpl in "$FUSION_DESK_HOME/share/launchd/"*.plist; do
    name=$(basename "$tpl" .plist)
    svc=${name/#com.fusion.desk/$LABEL_PREFIX}
    rendered="$HOME/Library/LaunchAgents/$svc.plist"
    mkdir -p "$HOME/Library/LaunchAgents"
    sed -e "s|@FUSION_DESK_HOME@|$FUSION_DESK_HOME|g" \
        -e "s|com\.fusion\.desk|$LABEL_PREFIX|g" "$tpl" > "$rendered"
done

echo "installed $(cat "$FUSION_DESK_HOME/share/VERSION") into $FUSION_DESK_HOME (labels: $LABEL_PREFIX.*)"
