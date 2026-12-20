#!/usr/bin/env bash
# Benchmark contract: the analyzer rejects missing samples, unequal
# conditions, unlabelled estimates, and leadership claims without a
# measured comparator; accepts well-formed results.
set -u
cd "$(dirname "$0")/.."

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok - $1"; }
no() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; }
T=$(mktemp -d /tmp/fdbench.XXXXXX)
trap 'rm -rf "$T"' EXIT

good() {
    cat > "$T/$1"
}

# 1. Well-formed single-product results analyze cleanly.
good good.json <<'EOF'
{
    "product": "fusion-desk",
    "conditions": {"resolution": "1920x1080", "codec": "h264", "workload": "static-desktop", "network": "loopback"},
    "samples": {
        "reconnect_ms": [412, 395, 421, 402, 388],
        "cpu_percent": [3.1, 3.4, 3.0, 3.2, 3.3],
        "frame_interval_ms": [16.7, 16.6, 16.8, 16.7, 16.9]
    }
}
EOF
python3 benchmarks/analyze.py "$T/good.json" --out "$T/good.md" >/dev/null 2>&1 \
    && ok "valid results accepted" || no "valid results rejected"
grep -q "fusion-desk" "$T/good.md" 2>/dev/null && ok "report names the product" || no "report incomplete"

# 2. Missing samples rejected.
echo '{"product":"x","conditions":{"resolution":"1920x1080"},"samples":{"reconnect_ms":[]}}' > "$T/empty.json"
python3 benchmarks/analyze.py "$T/empty.json" >/dev/null 2>&1 \
    && no "empty sample set accepted" || ok "empty sample set rejected"

echo '{"product":"x","conditions":{"resolution":"1920x1080"},"samples":{}}' > "$T/none.json"
python3 benchmarks/analyze.py "$T/none.json" >/dev/null 2>&1 \
    && no "missing metrics accepted" || ok "missing metrics rejected"

# 3. Unequal conditions rejected when comparing two products.
good b.json <<'EOF'
{"product":"b","conditions":{"resolution":"1920x1080","codec":"h264"},"samples":{"reconnect_ms":[400,410,405]}}
EOF
good b2.json <<'EOF'
{"product":"b","conditions":{"resolution":"1280x720","codec":"h264"},"samples":{"reconnect_ms":[400,410,405]}}
EOF
python3 benchmarks/analyze.py "$T/b.json" "$T/b2.json" >/dev/null 2>&1 \
    && no "unequal conditions accepted" || ok "unequal conditions rejected"

# 4. Unlabelled estimates rejected: values must carry a source label.
good est.json <<'EOF'
{"product":"x","conditions":{"resolution":"1920x1080"},"samples":{"reconnect_ms":[400]},
 "estimates": {"glass_to_glass_ms": 90}}
EOF
python3 benchmarks/analyze.py "$T/est.json" >/dev/null 2>&1 \
    && no "unlabelled estimate accepted" || ok "unlabelled estimate rejected"

good estok.json <<'EOF'
{"product":"x","conditions":{"resolution":"1920x1080"},"samples":{"reconnect_ms":[400]},
 "estimates": {"glass_to_glass_ms": {"value": 90, "source": "vendor-advertised", "verified": false}}}
EOF
python3 benchmarks/analyze.py "$T/estok.json" >/dev/null 2>&1 \
    && ok "labelled estimate accepted" || no "labelled estimate rejected"

# 5. Leadership claim with no measured comparator is rejected.
python3 benchmarks/analyze.py "$T/good.json" --claim-leading >/dev/null 2>&1 \
    && no "leadership claimed without comparator" || ok "leadership without comparator rejected"

# 6. Leadership claim with a measured comparator of equal conditions passes.
good c.json <<'EOF'
{"product":"crossdesk","conditions":{"resolution":"1920x1080","codec":"h264","workload":"static-desktop","network":"loopback"},"samples":{"reconnect_ms":[700,720,710]}}
EOF
python3 benchmarks/analyze.py "$T/good.json" "$T/c.json" --claim-leading reconnect_ms >/dev/null 2>&1 \
    && ok "leadership with measured comparator accepted" || no "leadership with comparator rejected"

echo
echo "passed: $PASS, failed: $FAIL"
[ $FAIL -eq 0 ]
