#!/usr/bin/env bash
# Lifecycle contract: idempotent install, service start/stop/restart via
# the start.sh wrapper, log permissions, retained identity across
# restart, rollback preservation. Runs in an isolated FUSION_DESK_HOME
# with test-only launchd labels; production CrossDesk is never touched.
set -u
cd "$(dirname "$0")/.."

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok - $1"; }
no() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; }

HOME_DIR=$(mktemp -d /tmp/fdlc.XXXXXX)
export FUSION_DESK_HOME="$HOME_DIR/fusion-desk"
LABEL_PREFIX="com.fusion.desk.test"
LOG="$HOME_DIR/lifecycle.log"

cleanup() {
    bash start.sh stop relay web --label-prefix "$LABEL_PREFIX" >/dev/null 2>&1
    [ "${KEEP:-0}" = 1 ] && { echo "keeping $HOME_DIR"; return; }
    rm -rf "$HOME_DIR"
}
trap cleanup EXIT

PKG=$(ls -t build/fusion-desk-*.tar.gz 2>/dev/null | head -1)
[ -n "$PKG" ] || { echo "FAIL - run tests/package.sh first"; exit 1; }

# 1. Idempotent install.
bash scripts/install-local.sh "$PKG" --home "$FUSION_DESK_HOME" --label-prefix "$LABEL_PREFIX" > "$LOG" 2>&1 \
    && ok "first install" || { no "first install failed"; tail -10 "$LOG"; exit 1; }
bash scripts/install-local.sh "$PKG" --home "$FUSION_DESK_HOME" --label-prefix "$LABEL_PREFIX" >> "$LOG" 2>&1 \
    && ok "second install is idempotent" || no "second install failed"
[ -x "$FUSION_DESK_HOME/bin/fusion-desk-host" ] && ok "binaries installed" || no "binaries missing"

# 2. Config examples installed, no secret values.
grep -q "change-me" "$FUSION_DESK_HOME/share/config/web.example.toml" \
    && ok "example config installed with placeholders" || no "example config wrong"

# Test-only runtime config (values are throwaway; never committed).
mkdir -p "$FUSION_DESK_HOME/etc" "$FUSION_DESK_HOME/var/relay"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -keyout "$FUSION_DESK_HOME/etc/web.key" -out "$FUSION_DESK_HOME/etc/web.crt" \
    -days 2 -nodes -subj "/CN=fusion-desk-lifecycle" >/dev/null 2>&1
RELAY_FP=""
cat > "$FUSION_DESK_HOME/etc/relay.toml" <<EOF
listen = "127.0.0.1:15433"
state_dir = "$FUSION_DESK_HOME/var/relay"
server_bin = "$FUSION_DESK_HOME/bin/airhand-server"
EOF
# Start the relay first so web.toml can pin the relay's own certificate
# fingerprint (not the web cert's) — the pin must survive a real handshake.
bash start.sh start relay --home "$FUSION_DESK_HOME" --label-prefix "$LABEL_PREFIX" >> "$LOG" 2>&1 \
    && ok "start relay" || { no "relay start failed"; tail -10 "$LOG"; exit 1; }
for i in $(seq 1 40); do
    [ -f "$FUSION_DESK_HOME/var/relay/cert.pem" ] && break
    sleep 0.25
done
RELAY_FP=$(shasum -a 256 "$FUSION_DESK_HOME/var/relay/cert.pem" 2>/dev/null | cut -d' ' -f1)
[ -n "$RELAY_FP" ] || { no "relay certificate not generated"; exit 1; }
ok "relay certificate generated"
cat > "$FUSION_DESK_HOME/etc/web.toml" <<EOF
relay_addr = "127.0.0.1:15433"
relay_fingerprint = "$RELAY_FP"
web_listen = "127.0.0.1:18443"
password = "lifecycle-test"
cert = "$FUSION_DESK_HOME/etc/web.crt"
key = "$FUSION_DESK_HOME/etc/web.key"
identity = "$FUSION_DESK_HOME/var/identity"
web_root = "$FUSION_DESK_HOME/share/web"
EOF

# 3. Start the loopback pair (the host needs TCC grants: it is started
# by the operator on the console, not by this test).
bash start.sh start relay web --home "$FUSION_DESK_HOME" --label-prefix "$LABEL_PREFIX" >> "$LOG" 2>&1 \
    && ok "start.sh start" || { no "start failed"; tail -10 "$LOG"; exit 1; }
UP=0
for i in $(seq 1 40); do
    # lsof truncates COMMAND names; match the configured ports instead.
    if lsof -nP -iUDP:15433 2>/dev/null | grep -q UDP \
        && lsof -nP -iTCP:18443 -sTCP:LISTEN 2>/dev/null | grep -q LISTEN; then
        UP=1; break
    fi
    sleep 0.5
done
[ "$UP" = 1 ] && ok "services listening" || no "no listener after start"

# 4. Status and logs.
bash start.sh status --home "$FUSION_DESK_HOME" --label-prefix "$LABEL_PREFIX" 2>&1 | grep -qi "running" \
    && ok "status reports running" || no "status does not report running"
# logs is `tail -F` (streaming), so the test reads the log file directly.
[ -s "$FUSION_DESK_HOME/var/logs/relay.log" ] \
    && ok "logs written" || no "relay log empty"

# 5. Everything the services create under var/ is private (owner-only).
BAD=$(find "$FUSION_DESK_HOME/var" -type f -perm +0044 -print)
[ -n "$BAD" ] && no "group/world-readable files under var/: $BAD" \
    || ok "var/ contents are private"

# 6. Identity retained across restart.
IDENT="$FUSION_DESK_HOME/var/identity"
[ -f "$IDENT" ] && SUM1=$(shasum -a 256 "$IDENT" | cut -d' ' -f1) || SUM1=""
bash start.sh restart relay web --home "$FUSION_DESK_HOME" --label-prefix "$LABEL_PREFIX" >> "$LOG" 2>&1 \
    && ok "restart" || no "restart failed"
sleep 1
[ -n "$SUM1" ] && [ "$(shasum -a 256 "$IDENT" | cut -d' ' -f1)" = "$SUM1" ] \
    && ok "host identity retained across restart" || no "identity lost or absent"

# 7. Stop.
bash start.sh stop relay web --home "$FUSION_DESK_HOME" --label-prefix "$LABEL_PREFIX" >> "$LOG" 2>&1 \
    && ok "stop" || no "stop failed"
sleep 1
if lsof -nP -iUDP:15433 2>/dev/null | grep -q UDP \
    || lsof -nP -iTCP:18443 -sTCP:LISTEN 2>/dev/null | grep -q LISTEN; then
    no "listeners still up after stop"
else
    ok "no listeners after stop"
fi

# 8. Rollback: previous package dir preserved on upgrade.
bash start.sh stop relay web --home "$FUSION_DESK_HOME" --label-prefix "$LABEL_PREFIX" >/dev/null 2>&1
mkdir -p "$FUSION_DESK_HOME/versions/old"
echo old > "$FUSION_DESK_HOME/versions/old/marker"
bash scripts/install-local.sh "$PKG" --home "$FUSION_DESK_HOME" --label-prefix "$LABEL_PREFIX" >> "$LOG" 2>&1
[ -f "$FUSION_DESK_HOME/versions/old/marker" ] && ok "previous version dir preserved" || no "upgrade wiped previous version"

echo
echo "passed: $PASS, failed: $FAIL"
[ $FAIL -eq 0 ]
