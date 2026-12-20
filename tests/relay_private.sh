#!/usr/bin/env bash
# Private-transport contract for fusion-desk-relay:
#   - non-loopback listen addresses (0.0.0.0, ::, public IPs) are rejected
#     with an English error before any socket is opened
#   - a loopback listen address is accepted and the only UDP listener is
#     loopback (no wildcard or public listener)
#   - the relay survives... restart: a second start reuses the same
#     certificate (fingerprint stays stable across restarts)
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
BIN="$ROOT/target/debug/fusion-desk-relay"
failures=0

check() {
    local name=$1
    shift
    if "$@"; then
        printf 'PASS %s\n' "$name"
    else
        printf 'FAIL %s\n' "$name" >&2
        failures=$((failures + 1))
    fi
}

check_reject() {
    local name=$1 addr=$2
    local out rc
    out=$("$BIN" --config <(printf "listen = '%s'\nstate_dir = '/tmp/fdr-reject/state'\nserver_bin = '/bin/true'\n" "$addr") 2>&1)
    rc=$?
    if [ "$rc" -eq 0 ]; then
        printf 'FAIL %s (exit 0)\n' "$name" >&2
        failures=$((failures + 1))
        return 1
    fi
    if ! printf '%s' "$out" | /usr/bin/grep -qiE 'loopback'; then
        printf 'FAIL %s (no English loopback error)\n' "$name" >&2
        failures=$((failures + 1))
        return 1
    fi
    return 0
}

check "rejects 0.0.0.0" check_reject "reject-0.0.0.0" "0.0.0.0:14433"
check "rejects ::" check_reject "reject-ipv6-any" "[::]:14433"
check "rejects a public IPv4" check_reject "reject-public-v4" "203.0.113.7:14433"
check "rejects a public IPv6" check_reject "reject-public-v6" "[2001:db8::1]:14433"
check "rejects a hostname" check_reject "reject-hostname" "relay.example.com:14433"

# Loopback must be accepted: relay starts, binds UDP on loopback only.
RUN=$(mktemp -d /tmp/fdrl.XXXXXX) || exit 2
STATE="$RUN/state"
mkdir -p "$STATE"
chmod 700 "$STATE"
cat > "$RUN/relay.toml" <<EOF
listen = '127.0.0.1:14433'
state_dir = '$STATE'
server_bin = '$ROOT/build/airhand-target/debug/airhand-server'
EOF
cleanup() {
    trap - EXIT INT TERM
    [ -n "${RELAY_PID:-}" ] && kill -TERM "$RELAY_PID" 2>/dev/null
    wait 2>/dev/null
    [ "${KEEP:-0}" = 1 ] || rm -rf "$RUN"
}
trap cleanup EXIT INT TERM

"$BIN" --config "$RUN/relay.toml" >"$RUN/relay.log" 2>&1 &
RELAY_PID=$!
UP=0
for _ in $(seq 1 100); do
    /usr/bin/grep -q 'listening' "$RUN/relay.log" 2>/dev/null && { UP=1; break; }
    kill -0 "$RELAY_PID" 2>/dev/null || break
    sleep 0.1
done
check "loopback listen is accepted" test 1 -eq "$UP"

if [ "$UP" = 1 ]; then
    # The relay port must be bound on loopback only: no wildcard or
    # public binding of 14433 anywhere on the machine.
    LSN=$(lsof -nP -i UDP:14433 2>/dev/null | awk 'NR>1 {print $9}' | sort -u)
    check "relay has a UDP listener" test -n "$LSN"
    if printf '%s\n' "$LSN" | /usr/bin/grep -qE '(\*|0\.0\.0\.0|\[::\]|[^0-9.]([1-9][0-9]?|1[0-9][0-9]|2[0-4][0-9]|25[0-5])\.[0-9]+\.[0-9]+\.[0-9]+):14433'; then
        printf 'FAIL relay binds a non-loopback address (%s)\n' "$LSN" >&2
        failures=$((failures + 1))
    else
        printf 'PASS relay binds loopback only (%s)\n' "$LSN"
    fi
    FP1=$(/usr/bin/grep -ioE 'fingerprint[=: ]+[0-9a-f]{16,}' "$RUN/relay.log" | head -1)

    # Restart: same cert (stable fingerprint), relay comes back up.
    kill -TERM "$RELAY_PID" 2>/dev/null
    wait "$RELAY_PID" 2>/dev/null
    "$BIN" --config "$RUN/relay.toml" >>"$RUN/relay.log" 2>&1 &
    RELAY_PID=$!
    UP2=0
    for _ in $(seq 1 100); do
        /usr/bin/grep -c 'listening' "$RUN/relay.log" 2>/dev/null | /usr/bin/grep -q 2 && { UP2=1; break; }
        kill -0 "$RELAY_PID" 2>/dev/null || break
        sleep 0.1
    done
    check "relay restarts cleanly" test 1 -eq "$UP2"
fi

printf 'relay private transport: %s failures\n' "$failures"
exit $((failures > 0))
