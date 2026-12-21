#!/usr/bin/env bash
# Live security checks for fusion-desk-web: fail-closed configuration and
# the full login / session / logout flow over HTTPS with curl.
set -u
cd "$(dirname "$0")/../.."

PASS=0
FAIL=0
KEEP=${KEEP:-0}
RUN=$(mktemp -d /tmp/fdws.XXXXXX)
BIN="$(git rev-parse --show-toplevel)/target/debug/fusion-desk-web"
PORT=18443
FP=3c403318b23a533860f3fae73c4d14c61551cb91217cf9b1bc0afcc6b76d32ef

cleanup() {
    [ "$KEEP" = 1 ] && echo "keeping $RUN" && return
    pkill -f "fusion-desk-web --config $RUN" 2>/dev/null
    rm -rf "$RUN"
}
trap cleanup EXIT

ok() { PASS=$((PASS + 1)); echo "ok - $1"; }
no() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; }

check_reject() {
    local name=$1 cfg=$2 want=$3
    if OUT=$("$BIN" --config "$cfg" 2>&1); then
        no "$name: unexpectedly started"
    elif echo "$OUT" | grep -qi "$want"; then
        ok "$name"
    else
        no "$name: wrong error: $OUT"
    fi
}

write_cfg() {
    # write_cfg <file> <relay_addr> <fingerprint> <listen> [password]
    cat > "$1" <<EOF
relay_addr = "$2"
relay_fingerprint = "$3"
web_listen = "$4"
password = "${5-s3cret}"
cert = "$RUN/cert.pem"
key = "$RUN/key.pem"
identity = "$RUN/identity.json"
web_root = "$RUN/webroot"
EOF
}

CARGO_TARGET_DIR="$(git rev-parse --show-toplevel)/target" cargo build -p fusion-desk-web 2>&1 | grep -E "^error" && { echo "build failed"; exit 1; }
[ -x "$BIN" ] || { echo "binary missing"; exit 1; }

mkdir -p "$RUN/webroot"
echo '<html>fusion-desk</html>' > "$RUN/webroot/index.html"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -keyout "$RUN/key.pem" -out "$RUN/cert.pem" -days 2 -nodes \
    -subj "/CN=fusion-desk-web" >/dev/null 2>&1

# 1. Fail-closed configuration.
write_cfg "$RUN/empty-pass.toml" "127.0.0.1:14433" "$FP" "127.0.0.1:$PORT" ""
check_reject "empty password refused" "$RUN/empty-pass.toml" "password is required"

sed 's/^relay_fingerprint.*/relay_fingerprint = "deadbeef"/' "$RUN/empty-pass.toml" \
    > /dev/null # placeholder to keep diffing simple
write_cfg "$RUN/badfp.toml" "127.0.0.1:14433" "deadbeef" "127.0.0.1:$PORT"
sed -i '' 's/deadbeef/deadbeef/' "$RUN/badfp.toml" 2>/dev/null || true
check_reject "short fingerprint refused" "$RUN/badfp.toml" "fingerprint"

write_cfg "$RUN/wild.toml" "127.0.0.1:14433" "$FP" "0.0.0.0:$PORT"
check_reject "wildcard listen refused" "$RUN/wild.toml" "wildcard"

write_cfg "$RUN/nocert.toml" "127.0.0.1:14433" "$FP" "127.0.0.1:$PORT"
rm -f "$RUN/cert.pem"
check_reject "missing certificate refused" "$RUN/nocert.toml" "certificate"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -keyout "$RUN/key.pem" -out "$RUN/cert.pem" -days 2 -nodes \
    -subj "/CN=fusion-desk-web" >/dev/null 2>&1

# 2. Live flow over HTTPS.
write_cfg "$RUN/live.toml" "127.0.0.1:14433" "$FP" "127.0.0.1:$PORT"
"$BIN" --config "$RUN/live.toml" > "$RUN/server.log" 2>&1 &
SRV=$!
for i in $(seq 1 50); do
    grep -q "listening" "$RUN/server.log" && break
    kill -0 $SRV 2>/dev/null || { no "server exited early: $(tail -3 "$RUN/server.log")"; exit 1; }
    sleep 0.1
done
grep -q "listening" "$RUN/server.log" && ok "server starts with valid config" \
    || { no "server never listened"; tail -5 "$RUN/server.log"; exit 1; }

URL="https://127.0.0.1:$PORT"
CURL="curl -sk --max-time 5"

CODE=$($CURL -o /dev/null -w '%{http_code}' "$URL/")
[ "$CODE" = 401 ] && ok "anonymous request is 401" || no "anonymous request: $CODE"

CODE=$($CURL -o /dev/null -w '%{http_code}' -u "any:wrong" "$URL/")
[ "$CODE" = 401 ] && ok "wrong password is 401" || no "wrong password: $CODE"

HSTS=$($CURL -sI -u "any:s3cret" "$URL/" | grep -i strict-transport-security | tr -d '\r')
echo "$HSTS" | grep -q "max-age=31536000" && ok "HSTS header present" || no "HSTS missing: $HSTS"

RESP=$($CURL -si -u "any:s3cret" "$URL/")
COOKIE=$(echo "$RESP" | grep -i '^set-cookie:' | sed 's/^[Ss]et-[Cc]ookie: //' | cut -d';' -f1)
echo "$COOKIE" | grep -q "^fusion_desk_auth=" && ok "login sets session cookie" || no "no cookie: $RESP"
echo "$RESP" | grep -qi "httponly" && echo "$RESP" | grep -qi "samesite=strict" && echo "$RESP" | grep -qi "secure" \
    && ok "cookie flags HttpOnly/SameSite=Strict/Secure" || no "cookie flags wrong"

CODE=$($CURL -o /dev/null -w '%{http_code}' -H "Cookie: $COOKIE" "$URL/")
[ "$CODE" = 200 ] && ok "session cookie grants access" || no "cookie rejected: $CODE"

# Foreign-origin logout is rejected; session survives.
CODE=$($CURL -o /dev/null -w '%{http_code}' -X POST -H "Cookie: $COOKIE" \
    -H "Origin: https://evil.example" -H "Host: 127.0.0.1:$PORT" "$URL/logout")
[ "$CODE" = 403 ] && ok "foreign-origin logout is 403" || no "foreign-origin logout: $CODE"
CODE=$($CURL -o /dev/null -w '%{http_code}' -H "Cookie: $COOKIE" "$URL/")
[ "$CODE" = 200 ] && ok "session survives rejected logout" || no "session lost: $CODE"

# Same-origin logout works and kills the session.
CODE=$($CURL -o /dev/null -w '%{http_code}' -X POST -H "Cookie: $COOKIE" \
    -H "Origin: https://127.0.0.1:$PORT" "$URL/logout")
[ "$CODE" = 200 ] && ok "same-origin logout is 200" || no "same-origin logout: $CODE"
CODE=$($CURL -o /dev/null -w '%{http_code}' -H "Cookie: $COOKIE" "$URL/")
[ "$CODE" = 401 ] && ok "logged-out session is 401" || no "session still live: $CODE"

kill $SRV 2>/dev/null
wait $SRV 2>/dev/null

echo
echo "passed: $PASS, failed: $FAIL"
[ $FAIL -eq 0 ]
