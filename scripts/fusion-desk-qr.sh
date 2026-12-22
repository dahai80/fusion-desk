#!/usr/bin/env bash
# Print a one-tap import link (and QR when qrencode is available) for the
# Flutter controller. Reads the live fusion-desk configuration under
# FUSION_DESK_HOME (default ~/.fusion-desk):
#   etc/web.toml            -> web_listen, cert
#   state/host/config.toml  -> [code].code
# The link is fusiondesk://connect?v=1&endpoint=...&code=...&cert=<sha256>.
# The access password is never included; the controller prompts for it.
set -euo pipefail

HOME_DIR="${FUSION_DESK_HOME:-$HOME/.fusion-desk}"
WEB_TOML="$HOME_DIR/etc/web.toml"
HOST_CONFIG="$HOME_DIR/state/host/config.toml"

fail() {
    printf 'error: %s\n' "$1" >&2
    exit 1
}

[[ -f "$WEB_TOML" ]] || fail "web config not found at $WEB_TOML; install and configure fusion-desk first"
[[ -f "$HOST_CONFIG" ]] || fail "host runtime config not found at $HOST_CONFIG; start the host once to generate a session code"

# Extract a TOML string value by key from a file. Ignores full-line and inline
# comments; a quoted string value keeps its content and drops any trailing
# "# ..." comment after the closing quote.
toml_string() {
    local key="$1" file="$2"
    awk -F '=' -v k="$key" '
        /^[[:space:]]*#/ { next }
        {
            split($1, a, /[[:space:]]+/)
            if (a[1] == k) {
                sub(/^[^=]*=[[:space:]]*/, "", $0)
                if (match($0, /^"[^"]*"/)) {
                    $0 = substr($0, RSTART + 1, RLENGTH - 2)
                } else {
                    sub(/[[:space:]]*#.*$/, "", $0)
                    gsub(/^"|"$/, "", $0)
                }
                print $0
                exit
            }
        }
    ' "$file"
}

WEB_LISTEN="$(toml_string web_listen "$WEB_TOML")"
CERT_PATH="$(toml_string cert "$WEB_TOML")"
CODE="$(awk -F '=' '
    /^\[code\]/ { incode = 1; next }
    /^\[/ { incode = 0 }
    incode && $1 ~ /^[[:space:]]*code[[:space:]]*$/ {
        gsub(/[[:space:]]/, "", $2)
        print $2
        exit
    }
' "$HOST_CONFIG")"

[[ -n "$WEB_LISTEN" ]] || fail "web_listen missing in $WEB_TOML"
[[ -n "$CERT_PATH" ]] || fail "cert path missing in $WEB_TOML"
[[ -f "$CERT_PATH" ]] || fail "certificate not found at $CERT_PATH"
[[ "$CODE" =~ ^[0-9]{1,10}$ ]] || fail "session code missing or invalid in $HOST_CONFIG"

FINGERPRINT="$(openssl x509 -in "$CERT_PATH" -outform der 2>/dev/null | shasum -a 256 | awk '{print $1}')"
[[ "$FINGERPRINT" =~ ^[0-9a-f]{64}$ ]] || fail "could not compute SHA-256 fingerprint for $CERT_PATH"

# Percent-encode the endpoint for the query string (RFC 3986 unreserved kept).
urlencode() {
    local input="$1" out="" i c
    for ((i = 0; i < ${#input}; i++)); do
        c="${input:i:1}"
        case "$c" in
            [a-zA-Z0-9.~_-]) out+="$c" ;;
            *) printf -v hex '%%%02X' "'$c"; out+="$hex" ;;
        esac
    done
    printf '%s' "$out"
}

ENDPOINT="https://$WEB_LISTEN"
LINK="fusiondesk://connect?v=1&endpoint=$(urlencode "$ENDPOINT")&code=$CODE&cert=$FINGERPRINT"

printf 'Import link:\n%s\n\n' "$LINK"

if command -v qrencode >/dev/null 2>&1; then
    qrencode -t ANSIUTF8 "$LINK"
else
    printf 'qrencode not installed; scan unavailable. Install with: brew install qrencode\n'
    printf 'Alternatively, copy the link above into the controller import field.\n'
fi

printf '\nThe access password is not encoded; enter it on the controller after import.\n'
