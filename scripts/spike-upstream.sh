#!/usr/bin/env bash
set -euo pipefail
ulimit -f 1048576

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SOURCE="$ROOT/vendor/airhand"
MODE=${1:-offline}
SPIKE_LOG_DIR=${SPIKE_LOG_DIR:-$ROOT/build/spike-logs}
mkdir -p "$SPIKE_LOG_DIR"
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$ROOT/build/airhand-target}
export AIRHAND_LISTEN=127.0.0.1:14433
export AIRHAND_SERVER=127.0.0.1:14433
export AIRHAND_WEB_LISTEN=127.0.0.1:18443
export AIRHAND_VIDEO_CODEC=H264
PIDS=()
# Optional network-mirror config (build/cargo-mirror.toml) for constrained networks:
# SPIKE_CARGO_MIRROR=1 appends --config <file> to every cargo invocation.
MIRROR=()
if [ "${SPIKE_CARGO_MIRROR:-0}" = "1" ] && [ -f "$ROOT/build/cargo-mirror.toml" ]; then
    MIRROR=(--config "$ROOT/build/cargo-mirror.toml")
fi

cleanup() {
    local status=$?
    trap - EXIT INT TERM
    for pid in "${PIDS[@]:-}"; do
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
            kill -TERM "$pid" 2>/dev/null || true
        fi
    done
    for pid in "${PIDS[@]:-}"; do
        if [ -n "$pid" ]; then
            wait "$pid" 2>/dev/null || true
        fi
    done
    if [ -n "${SPIKE_RUNTIME_DIR:-}" ] && [ -d "$SPIKE_RUNTIME_DIR" ]; then
        rm -rf "$SPIKE_RUNTIME_DIR"
    fi
    exit "$status"
}
trap cleanup EXIT INT TERM

run_suite() {
    local name=$1
    shift
    local log="$SPIKE_LOG_DIR/$name.log"
    printf 'RUN %s\n' "$name"
    if "$@" >"$log" 2>&1; then
        printf 'PASS %s\n' "$name"
    else
        local status=$?
        printf 'FAIL %s (exit %s, log %s)\n' "$name" "$status" "$log" >&2
        /usr/bin/tail -60 "$log" >&2
        return "$status"
    fi
}

case "$MODE" in
    offline)
        run_suite root cargo test "${MIRROR[@]}" --manifest-path "$SOURCE/Cargo.toml"
        run_suite link-no-client cargo test "${MIRROR[@]}" --manifest-path "$SOURCE/Cargo.toml" -p airhand-link --no-default-features
        run_suite web cargo test "${MIRROR[@]}" --manifest-path "$SOURCE/web/Cargo.toml"
        if [ ! -d "$SOURCE/client/node_modules" ]; then
            run_suite npm-ci npm --prefix "$SOURCE/client" ci
        fi
        run_suite ui npm --prefix "$SOURCE/client" test
        run_suite host cargo test "${MIRROR[@]}" --manifest-path "$SOURCE/client/src-tauri/Cargo.toml" --lib
        ;;
    native|web)
        : "${AIRHAND_WEB_PASSWORD:?Set a non-empty disposable password in the environment}"
        [ ${#AIRHAND_WEB_PASSWORD} -ge 16 ] || { printf 'Disposable password must have at least 16 characters\n' >&2; exit 2; }
        mkdir -p "$ROOT/build"
        SPIKE_RUNTIME_DIR=$(mktemp -d "$ROOT/build/spike-runtime.XXXXXX")
        chmod 700 "$SPIKE_RUNTIME_DIR"
        export SPIKE_RUNTIME_DIR
        export AIRHAND_CERT="$SPIKE_RUNTIME_DIR/relay-cert.pem"
        export AIRHAND_KEY="$SPIKE_RUNTIME_DIR/relay-key.pem"
        export AIRHAND_DB="$SPIKE_RUNTIME_DIR/relay.db"
        export AIRHAND_CERT_NAMES=localhost
        export AIRHAND_WEB_IDENTITY="$SPIKE_RUNTIME_DIR/controller-key.txt"
        export AIRHAND_WEB_CERT="$SPIKE_RUNTIME_DIR/web-cert.pem"
        export AIRHAND_WEB_KEY="$SPIKE_RUNTIME_DIR/web-key.pem"
        export AIRHAND_WEB_CERT_NAMES=localhost
        export AIRHAND_WEB_ROOT="$SOURCE/client/dist"
        run_suite relay-build cargo build "${MIRROR[@]}" --manifest-path "$SOURCE/Cargo.toml" -p airhand-server
        "$CARGO_TARGET_DIR/debug/airhand-server" >"$SPIKE_LOG_DIR/relay.log" 2>&1 &
        PIDS+=("$!")
        for _ in $(seq 1 50); do
            if /usr/bin/grep -q 'Certificate SHA-256 fingerprint:' "$SPIKE_LOG_DIR/relay.log"; then
                break
            fi
            sleep 0.2
        done
        AIRHAND_SERVER_FP=$(/usr/bin/sed -n 's/.*Certificate SHA-256 fingerprint: \([0-9a-f]*\).*/\1/p' "$SPIKE_LOG_DIR/relay.log" | /usr/bin/head -1)
        [ ${#AIRHAND_SERVER_FP} -eq 64 ] || { printf 'Relay fingerprint was not emitted\n' >&2; exit 1; }
        export AIRHAND_SERVER_FP
        run_suite host-build cargo build "${MIRROR[@]}" --manifest-path "$SOURCE/client/src-tauri/Cargo.toml" --example headless_host
        if [ "$MODE" = native ]; then
            run_suite e2e-roundtrip cargo test --manifest-path "$SOURCE/client/src-tauri/Cargo.toml" --lib e2e_roundtrip -- --ignored --nocapture
            run_suite e2e-reconnect cargo test --manifest-path "$SOURCE/client/src-tauri/Cargo.toml" --lib e2e_reconnect -- --ignored --nocapture
            run_suite sck-capture cargo test --manifest-path "$SOURCE/client/src-tauri/Cargo.toml" --lib sck_capture -- --ignored --nocapture
            run_suite mac-input cargo test --manifest-path "$SOURCE/client/src-tauri/Cargo.toml" --lib mac_move_to_center -- --ignored --nocapture
        else
            run_suite ui-build npm --prefix "$SOURCE/client" run build
            run_suite web-build cargo build "${MIRROR[@]}" --manifest-path "$SOURCE/web/Cargo.toml"
            "$CARGO_TARGET_DIR/debug/airhand-web" >"$SPIKE_LOG_DIR/web.log" 2>&1 &
            PIDS+=("$!")
            "$CARGO_TARGET_DIR/debug/examples/headless_host" >"$SPIKE_LOG_DIR/host.log" 2>&1 &
            PIDS+=("$!")
            printf 'Web spike ready at https://localhost:18443; press Enter to stop and dispose runtime state\n'
            read -r _
        fi
        ;;
    *)
        printf 'Usage: %s [offline|native|web]\n' "$0" >&2
        exit 2
        ;;
esac
