#!/usr/bin/env bash
# Contract test for scripts/fusion-desk-qr.sh: builds a throwaway FUSION_DESK_HOME
# with a sample web.toml, host runtime config, and a self-signed certificate,
# then asserts the printed import link carries the endpoint, session code, and
# the certificate's SHA-256 fingerprint. Missing files must exit nonzero with
# an English error. No production state is read or mutated.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/fusion-desk-qr.sh"

if [[ ! -x "$SCRIPT" && ! -f "$SCRIPT" ]]; then
    printf 'FAIL: %s does not exist\n' "$SCRIPT" >&2
    exit 1
fi

WORK="$(mktemp -d -t fusion-desk-qr-test.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

HOME_DIR="$WORK/home"
mkdir -p "$HOME_DIR/etc" "$HOME_DIR/state/host" "$HOME_DIR/state/web"

openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$HOME_DIR/state/web/web.key" \
    -out "$HOME_DIR/state/web/web.crt" \
    -days 1 -subj '/CN=fusion-desk-qr-test' >/dev/null 2>&1

EXPECTED_FP="$(openssl x509 -in "$HOME_DIR/state/web/web.crt" -outform der | shasum -a 256 | awk '{print $1}')"

cat > "$HOME_DIR/etc/web.toml" <<EOF
# Fusion Desk web listener config
web_listen = "100.64.0.2:8443" # mesh address
cert = "$HOME_DIR/state/web/web.crt" # enrollment certificate
key = "$HOME_DIR/state/web/web.key"
EOF

cat > "$HOME_DIR/state/host/config.toml" <<'EOF'
[host]
key = "test-key"

[code]
code = 342666
secret = "test-secret"
EOF

# Case 1: happy path with qrencode absent (fallback link-only).
OUT="$(FUSION_DESK_HOME="$HOME_DIR" PATH="/usr/bin:/bin" bash "$SCRIPT" 2>&1)" || {
    printf 'FAIL: script exited nonzero on happy path\n%s\n' "$OUT" >&2
    exit 1
}
printf '%s\n' "$OUT"

case "$OUT" in
    *"fusiondesk://connect?v=1&endpoint=https%3A%2F%2F100.64.0.2%3A8443&code=342666&cert=$EXPECTED_FP"*) ;;
    *)
        printf 'FAIL: link missing endpoint/code/cert\nOUT=%s\n' "$OUT" >&2
        exit 1
        ;;
esac

# Case 2: missing web.toml -> nonzero exit, English error.
EMPTY_HOME="$WORK/empty"
mkdir -p "$EMPTY_HOME"
if FUSION_DESK_HOME="$EMPTY_HOME" bash "$SCRIPT" >"$WORK/missing.out" 2>&1; then
    printf 'FAIL: expected nonzero exit with missing web.toml\n' >&2
    exit 1
fi
if ! grep -qi 'error' "$WORK/missing.out"; then
    printf 'FAIL: missing-file error message not printed\n' >&2
    exit 1
fi

printf 'PASS: fusion_desk_qr.sh\n'
