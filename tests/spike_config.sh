#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$ROOT/scripts/spike-upstream.sh"
VERIFY="$ROOT/scripts/verify-spike.sh"
fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}
[ -f "$SCRIPT" ] || fail "missing spike script"
[ -f "$VERIFY" ] || fail "missing spike verification script"
for required in 'AIRHAND_LISTEN=127.0.0.1:' 'AIRHAND_SERVER=127.0.0.1:' 'AIRHAND_WEB_LISTEN=127.0.0.1:' 'SPIKE_RUNTIME_DIR' 'AIRHAND_SERVER_FP' 'H264' 'CARGO_TARGET_DIR'; do
    /usr/bin/grep -q "$required" "$SCRIPT" || fail "missing private spike setting: $required"
done
for forbidden in 'pkill.*CrossDesk' 'killall.*CrossDesk' '0.0.0.0:4433' 'AIRHAND_SERVER_TRUST' 'tauri.*update' 'npm run tauri'; do
    if /usr/bin/grep -E -q "$forbidden" "$SCRIPT"; then
        fail "forbidden spike behavior: $forbidden"
    fi
done
/usr/bin/grep -q 'ulimit -f' "$SCRIPT" || fail "missing bounded output limit"
/usr/bin/grep -q 'trap.*cleanup' "$SCRIPT" || fail "missing process cleanup"
/usr/bin/grep -q 'logs' "$SCRIPT" || fail "missing retained logs"
/usr/bin/grep -q 'skipped' "$VERIFY" || fail "verification must report skipped checks"
bash -n "$SCRIPT" "$VERIFY"
printf 'PASS: private isolated spike configuration verified\n'
