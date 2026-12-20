#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/upstream.env"
SOURCE=${1:-${AIRHAND_SOURCE_CHECKOUT:-}}
[ -n "$SOURCE" ] || { printf 'Pass source checkout as first argument or AIRHAND_SOURCE_CHECKOUT\n' >&2; exit 1; }

[ -d "$SOURCE/.git" ] || { printf 'Source checkout not found\n' >&2; exit 1; }
actual=$(git -C "$SOURCE" rev-parse HEAD)
[ "$actual" = "$AIRHAND_REVISION" ] || { printf 'Unexpected upstream revision\n' >&2; exit 1; }
[ -z "$(git -C "$SOURCE" status --porcelain)" ] || { printf 'Source checkout is not clean\n' >&2; exit 1; }

STAGING=$(mktemp -d "$ROOT/.airhand-import.XXXXXX")
cleanup() {
    rm -rf "$STAGING"
}
trap cleanup EXIT

archive="$STAGING/source.tar"
git -C "$SOURCE" archive --format=tar --output="$archive" "$AIRHAND_REVISION" \
    Cargo.toml Cargo.lock LICENSE README.md README.zh-CN.md assets client crates docs server web
mkdir "$STAGING/tree"
tar -xf "$archive" -C "$STAGING/tree"

for required in crates/airhand-proto crates/airhand-link client/src-tauri client/src web server LICENSE; do
    [ -e "$STAGING/tree/$required" ] || { printf 'Archive missing %s\n' "$required" >&2; exit 1; }
done
for excluded in android ios .git .github; do
    [ ! -e "$STAGING/tree/$excluded" ] || { printf 'Archive contains excluded %s\n' "$excluded" >&2; exit 1; }
done
if /usr/bin/find "$STAGING/tree" -type f \( -name '*.pem' -o -name '*.key' -o -name '*.p12' -o -name '.env' \) | /usr/bin/grep -q .; then
    printf 'Archive contains secret-like files\n' >&2
    exit 1
fi

[ ! -e "$ROOT/vendor/airhand" ] || { printf 'Refusing to overwrite existing vendor/airhand\n' >&2; exit 1; }
mkdir -p "$ROOT/vendor" "$ROOT/third_party"
mv "$STAGING/tree" "$ROOT/vendor/airhand"
cp "$ROOT/vendor/airhand/LICENSE" "$ROOT/third_party/AIRHAND-LICENSE"
(
    cd "$ROOT/vendor/airhand"
    /usr/bin/find . -type f ! -path "./client/dist/*" ! -path "./client/src-tauri/gen/*" ! -path "./target/*" -print | LC_ALL=C sort | xargs shasum -a 256
) > "$ROOT/third_party/airhand-files.sha256"
printf 'Imported Airhand %s\n' "$AIRHAND_REVISION"
