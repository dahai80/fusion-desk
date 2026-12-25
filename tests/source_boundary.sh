#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
EXPECTED=7834ffd7855463e7c22e3084f14ab77ebc048b93
LICENSE_SHA=48d8b8b0d3bdd7ee0b39345f5f88432d01a8fb828b50d503cc7648528fdb13cb

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

[ -d "$ROOT/vendor/airhand" ] || fail "missing vendored source"
. "$ROOT/upstream.env"
[ "$AIRHAND_REVISION" = "$EXPECTED" ] || fail "upstream revision drift"
[ -f "$ROOT/vendor/airhand/LICENSE" ] || fail "missing upstream license"
actual=$(shasum -a 256 "$ROOT/vendor/airhand/LICENSE" | /usr/bin/cut -d' ' -f1)
[ "$actual" = "$LICENSE_SHA" ] || fail "upstream MIT license drift"
cmp -s "$ROOT/vendor/airhand/LICENSE" "$ROOT/third_party/AIRHAND-LICENSE" || fail "notice license differs"

for path in crates/airhand-proto crates/airhand-link client/src-tauri client/src web server; do
    [ -d "$ROOT/vendor/airhand/$path" ] || fail "missing required source: $path"
done
for path in android ios .git .github; do
    [ ! -e "$ROOT/vendor/airhand/$path" ] || fail "excluded path imported: $path"
done

[ -f "$ROOT/third_party/airhand-files.sha256" ] || fail "missing source manifest"
# Hash into a temp file first: piping xargs straight into diff under
# pipefail turns an occasional xargs/shasum SIGPIPE race into a false FAIL.
manifest_now=$(mktemp)
trap 'rm -f "$manifest_now"' EXIT
(
    cd "$ROOT/vendor/airhand"
    /usr/bin/find . -type f \
        ! -path './client/dist/*' ! -path './client/src-tauri/gen/*' ! -path './target/*' \
        -print | LC_ALL=C sort | xargs shasum -a 256 > "$manifest_now"
) || fail "hashing vendored files failed"
diff "$manifest_now" "$ROOT/third_party/airhand-files.sha256" \
    || fail "vendored content differs from manifest (or generated files drifted in)"

if /usr/bin/grep -R -l -E '/Users/dahai/(harness|fusion/fusion-remote)|tmp_file-for-apikey' \
    "$ROOT/vendor/airhand" "$ROOT/upstream.env" "$ROOT/third_party" >/dev/null 2>&1; then
    fail "private checkout or secret path leaked"
fi

secret_paths=$(cd "$ROOT/vendor/airhand" && /usr/bin/find . -type f \
    \( -name '*.pem' -o -name '*.key' -o -name '*.p12' -o -name '.env' \) -print)
[ -z "$secret_paths" ] || fail "secret-like files imported: $secret_paths"

printf 'PASS: source revision, license, required modules, exclusions, and manifest verified\n'
