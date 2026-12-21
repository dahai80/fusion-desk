#!/usr/bin/env bash
# Manual launcher for a packaged Linux build (no systemd). Starts the
# relay and web console in the background, then the host in the
# foreground so Ctrl+C stops the visible service. Example configs are
# copied on first run; edit them before relying on the deployment.
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PREFIX="${FUSION_DESK_HOME:-$HOME/.fusion-desk}"
mkdir -p "$PREFIX/etc" "$PREFIX/var/logs"

for name in relay host web; do
    if [ ! -f "$PREFIX/etc/$name.toml" ]; then
        example="$(command ls "$ROOT"/share/config/*"$name"*.example.toml 2>/dev/null | head -1 || true)"
        [ -n "$example" ] && cp "$example" "$PREFIX/etc/$name.toml"
    fi
done

"$ROOT/bin/fusion-desk-relay" --config "$PREFIX/etc/relay.toml" \
    >>"$PREFIX/var/logs/relay.log" 2>&1 &
echo "relay started (pid $!), log $PREFIX/var/logs/relay.log"

"$ROOT/bin/fusion-desk-web" --config "$PREFIX/etc/web.toml" \
    >>"$PREFIX/var/logs/web.log" 2>&1 &
echo "web started (pid $!), log $PREFIX/var/logs/web.log"

trap 'kill 0' EXIT
exec "$ROOT/bin/fusion-desk-host" --config "$PREFIX/etc/host.toml" \
    >>"$PREFIX/var/logs/host.log" 2>&1
