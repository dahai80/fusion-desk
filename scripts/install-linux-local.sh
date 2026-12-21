#!/usr/bin/env bash
# Install a fusion-desk Linux package into FUSION_DESK_HOME (default
# $HOME/.fusion-desk). Idempotent; never touches other products or the
# production CrossDesk install. User-level systemd units only: no root,
# no privileged helper, no updater.
#
# Usage: install-linux-local.sh <package.tar.gz> [--home DIR]
#
# The X11 session drop-in (share/systemd/95fusion-desk-import) needs one
# root step to become /etc/X11/Xsession.d/95fusion-desk-import; without
# it, run `systemctl --user import-environment DISPLAY XAUTHORITY`
# manually before starting the host.
set -eu

PKG=""
FUSION_DESK_HOME="${FUSION_DESK_HOME:-$HOME/.fusion-desk}"

while [ $# -gt 0 ]; do
    case "$1" in
        --home) FUSION_DESK_HOME="$2"; shift 2 ;;
        *) PKG="$1"; shift ;;
    esac
done
[ -n "$PKG" ] && [ -f "$PKG" ] || { echo "usage: install-linux-local.sh <package.tar.gz> [--home DIR]" >&2; exit 1; }

STAGE=$(mktemp -d /tmp/fdinst.XXXXXX)
trap 'rm -rf "$STAGE"' EXIT
tar -xzf "$PKG" -C "$STAGE"
SRC="$(find "$STAGE" -maxdepth 1 -type d ! -path "$STAGE" | head -1)/"

mkdir -p "$FUSION_DESK_HOME"/{bin,share,var/logs} "$FUSION_DESK_HOME/versions"
chmod 700 "$FUSION_DESK_HOME" "$FUSION_DESK_HOME/var" "$FUSION_DESK_HOME/var/logs"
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

cp "$SRC/bin/"* "$FUSION_DESK_HOME/bin/"
cp -R "$SRC/share/web" "$SRC/share/config" "$SRC/share/systemd" "$SRC/share/VERSION" "$FUSION_DESK_HOME/share/"
chmod +x "$FUSION_DESK_HOME/bin/"*.sh

# Render systemd user units with this install's paths.
UNIT_DIR="$HOME/.config/systemd/user"
mkdir -p "$UNIT_DIR"
for tpl in "$FUSION_DESK_HOME/share/systemd/"*.service; do
    sed "s|@FUSION_DESK_HOME@|$FUSION_DESK_HOME|g" "$tpl" > "$UNIT_DIR/$(basename "$tpl")"
done
systemctl --user daemon-reload 2>/dev/null || true

echo "installed $(cat "$FUSION_DESK_HOME/share/VERSION") into $FUSION_DESK_HOME"
echo "next: sudo cp $FUSION_DESK_HOME/share/systemd/95fusion-desk-import /etc/X11/Xsession.d/  # one-time, root"
echo "      systemctl --user enable --now fusion-desk-relay.service fusion-desk-web.service"
echo "      systemctl --user start fusion-desk-host.service  # inside the X11 session"
