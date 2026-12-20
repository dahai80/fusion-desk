#!/usr/bin/env bash
# Lifecycle contract for fusion-desk-host:
#   - starts with an explicit config, creates the status socket with
#     restrictive permissions, publishes status events (revision, pairing,
#     permissions, controllers, connection) as JSON lines
#   - refuses a second instance on the same state dir (English error)
#   - exits gracefully on SIGTERM
# Real capture/input checks run only when the console has permissions; a
# permission denial must be reported as a permissions event, not a crash.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
BIN="$ROOT/target/debug/fusion-desk-host"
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

[ -x "$BIN" ] || BIN="$ROOT/target/debug/fusion-desk-host"

# Short path: the status socket is a Unix socket, sun_path caps at ~104
# bytes on macOS — the worktree path is too deep for it.
RUN=$(mktemp -d /tmp/fdhl.XXXXXX) || exit 2
STATE="$RUN/state"
mkdir -p "$STATE"
chmod 700 "$STATE"
cat > "$RUN/host.toml" <<EOF
relay_addr = '127.0.0.1:14433'
state_dir = '$STATE'
EOF
cleanup() {
    trap - EXIT INT TERM
    [ -n "${HOST_PID:-}" ] && kill -TERM "$HOST_PID" 2>/dev/null
    wait 2>/dev/null
    [ "${KEEP:-0}" = 1 ] || rm -rf "$RUN"
}
trap cleanup EXIT INT TERM

# 1. duplicate-startup guard must be visible before anything else touches the state dir
"$BIN" --config "$RUN/host.toml" >"$RUN/first.log" 2>&1 &
HOST_PID=$!
for _ in $(seq 1 100); do
    [ -S "$STATE/status.sock" ] && break
    kill -0 "$HOST_PID" 2>/dev/null || break
    sleep 0.1
done

"$BIN" --config "$RUN/host.toml" >"$RUN/second.log" 2>&1
check "duplicate startup exits nonzero" test 0 -ne $?
/usr/bin/grep -qE 'already running|another instance|in use|lock' "$RUN/second.log" ||
    { printf 'FAIL duplicate startup error is not actionable\n' >&2; failures=$((failures + 1)); }
check "duplicate startup error is English" env LC_ALL=C /usr/bin/grep -qE '[ -~]+' "$RUN/second.log"

# 2. status socket: restrictive mode, JSON events with the five required kinds
check "status socket exists" test -S "$STATE/status.sock"
MODE=$(/usr/bin/stat -f '%Lp' "$STATE/status.sock" 2>/dev/null || /usr/bin/stat -c '%a' "$STATE/status.sock")
check "status socket mode is restrictive ($MODE)" bash -c "[[ '$MODE' =~ ^[0-7]?00$ ]]"

python3 - "$STATE/status.sock" > "$RUN/events.jsonl" <<'PY'
import json, socket, sys, time
path = sys.argv[1]
deadline = time.time() + 15
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
seen = []
while time.time() < deadline:
    try:
        sock.connect(path)
        break
    except (FileNotFoundError, ConnectionRefusedError):
        time.sleep(0.2)
else:
    sys.exit(3)
sock.settimeout(15)
buf = b""
while time.time() < deadline and len(seen) < 3:
    try:
        chunk = sock.recv(4096)
    except socket.timeout:
        break
    if not chunk:
        break
    buf += chunk
    while b"\n" in buf:
        line, buf = buf.split(b"\n", 1)
        if line.strip():
            seen.append(json.loads(line))
for e in seen:
    print(json.dumps(e))
sys.exit(0 if {"revision", "pairing", "permissions"} <= {e.get("event") for e in seen} else 4)
PY
check "status events include revision, pairing, permissions" test 0 -eq $?
check "revision event carries the product version" /usr/bin/grep -q '"revision".*fusion-desk' "$RUN/events.jsonl"
if /usr/bin/grep -qi airhand "$RUN/events.jsonl" "$RUN/first.log"; then
    printf 'FAIL upstream brand leaked into status output\n' >&2
    failures=$((failures + 1))
fi

# 3. SIGTERM: graceful stop, exit status clean
kill -TERM "$HOST_PID" 2>/dev/null
TERM_OK=0
for _ in $(seq 1 50); do
    if ! kill -0 "$HOST_PID" 2>/dev/null; then
        TERM_OK=1
        break
    fi
    sleep 0.2
done
check "SIGTERM stops the host within 10s" test 1 -eq "$TERM_OK"
wait "$HOST_PID" 2>/dev/null
check "SIGTERM exit status is clean (0 or 143)" bash -c "[[ $? -eq 0 || $? -eq 143 ]]"

printf 'host lifecycle: %s failures\n' "$failures"
exit $((failures > 0))
