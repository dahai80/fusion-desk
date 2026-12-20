#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
LOG_DIR=${SPIKE_LOG_DIR:-$ROOT/build/spike-logs}
REPORT="$ROOT/docs/verification/spike-2026-12-19.md"
failures=0
skipped=0

for name in root link-no-client web ui host; do
    if [ ! -f "$LOG_DIR/$name.log" ]; then
        printf 'FAIL: missing %s log\n' "$name" >&2
        failures=$((failures + 1))
    fi
done
for name in e2e-roundtrip e2e-reconnect sck-capture mac-input; do
    if [ ! -f "$LOG_DIR/$name.log" ]; then
        printf 'SKIPPED: %s has no log\n' "$name"
        skipped=$((skipped + 1))
    elif /usr/bin/grep -E -q 'Skipping|skipped|permission' "$LOG_DIR/$name.log"; then
        printf 'REVIEW: %s may contain skipped or permission-limited checks\n' "$name"
        skipped=$((skipped + 1))
    fi
done
[ -f "$REPORT" ] || { printf 'FAIL: feasibility report missing\n' >&2; failures=$((failures + 1)); }
printf 'Verification: %s missing failures, %s skipped/review checks\n' "$failures" "$skipped"
[ "$failures" -eq 0 ]
