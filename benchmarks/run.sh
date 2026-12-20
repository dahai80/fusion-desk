#!/usr/bin/env bash
# Deterministic local measurement of fusion-desk over loopback.
# Produces benchmarks/results/<rev>/{reconnect,resources,bandwidth}.json
# in the schema analyze.py validates. Estimating a blocked metric here
# is forbidden; see manifest.toml.
set -u
cd "$(dirname "$0")/.."

REV=$(git rev-parse --short=7 HEAD)
OUT="benchmarks/results/$REV"
mkdir -p "$OUT"
RUN=$(mktemp -d /tmp/fdbench.XXXXXX)
DURATION=${DURATION:-60}
[ "${SOAK:-0}" = 1 ] && DURATION=1800

cleanup() {
    LEFTOVER=$(pgrep -f "$RUN" 2>/dev/null || true)
    [ -n "$LEFTOVER" ] && kill -9 $LEFTOVER 2>/dev/null
    [ -n "${RELAY_PID:-}" ] && kill -9 "$RELAY_PID" 2>/dev/null
    [ -n "${HOST_PID:-}" ] && kill -9 "$HOST_PID" 2>/dev/null
    [ "${KEEP:-0}" != 1 ] && rm -rf "$RUN"
    return 0
}
trap cleanup EXIT

# --- bring up relay + host on loopback with throwaway config ---
mkdir -p "$RUN/relay" "$RUN/host" "$RUN/bin"
cp target/release/airhand-server "$RUN/bin/"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -keyout "$RUN/relay/key.pem" -out "$RUN/relay/cert.pem" -days 2 -nodes \
    -subj "/CN=fusion-desk-bench" >/dev/null 2>&1
chmod 600 "$RUN/relay/key.pem"
FP=$(shasum -a 256 "$RUN/relay/cert.pem" | cut -d' ' -f1)

cat > "$RUN/relay.toml" <<EOF
listen = "127.0.0.1:15455"
state_dir = "$RUN/relay"
server_bin = "$RUN/bin/airhand-server"
EOF
cat > "$RUN/host.toml" <<EOF
relay_addr = "127.0.0.1:15455"
relay_fp = "$FP"
state_dir = "$RUN/host"
EOF

target/release/fusion-desk-relay --config "$RUN/relay.toml" > "$RUN/relay.log" 2>&1 &
RELAY_PID=$!
for i in $(seq 1 30); do grep -q "listening" "$RUN/relay.log" 2>/dev/null && break; sleep 0.2; done
grep -q "listening" "$RUN/relay.log" || { echo "relay did not start"; tail -3 "$RUN/relay.log"; exit 1; }

target/release/fusion-desk-host --config "$RUN/host.toml" > "$RUN/host.log" 2>&1 &
HOST_PID=$!
sleep 2

# --- resources: cpu/rss sampling every second ---
lo_bytes() { netstat -ibn | awk '$1 == "lo0" && $3 ~ /Link/ {print $6; exit}'; }
LO1=$(lo_bytes)
END=$((SECONDS + DURATION))
: > "$RUN/resources.csv"
while [ $SECONDS -lt $END ]; do
    SERVER_PID=$(pgrep -f "$RUN/bin/airhand-server" | head -1)
    { ps -o %cpu=,rss= -p "$RELAY_PID" 2>/dev/null; ps -o %cpu=,rss= -p "$SERVER_PID" 2>/dev/null; } \
        | awk -v t=$(date +%s) '{cpu+=$1; rss+=$2} END {print t "," cpu "," rss/1024}' >> "$RUN/resources.csv"
    sleep 1
done
LO2=$(lo_bytes)

python3 - "$RUN/resources.csv" "$DURATION" "$OUT/resources.json" <<'EOF'
import csv, json, sys
rows = list(csv.reader(open(sys.argv[1])))
cpu = [float(r[1]) for r in rows if len(r) >= 3]
rss = [float(r[2]) for r in rows if len(r) >= 3]
json.dump({
    "product": "fusion-desk",
    "conditions": {"resolution": "1920x1080", "codec": "h264",
                    "workload": "static-desktop-cursor", "network": "loopback"},
    "samples": {"cpu_percent": cpu, "rss_mb": rss},
}, open(sys.argv[3], "w"), indent=1)
EOF
echo "resources: $OUT/resources.json ($(wc -l < "$RUN/resources.csv" | tr -d ' ') samples)"

# --- bandwidth ---
python3 -c "
import json
lo1, lo2, secs = $LO1, $LO2, $DURATION
mbps = (lo2 - lo1) * 8 / secs / 1e6
json.dump({'product': 'fusion-desk',
  'conditions': {'resolution': '1920x1080', 'codec': 'h264', 'workload': 'static-desktop-cursor', 'network': 'loopback'},
  'samples': {'bandwidth_mbps': [round(mbps, 3)]}}, open('$OUT/bandwidth.json', 'w'), indent=1)
"
echo "bandwidth: $OUT/bandwidth.json"

# --- reconnect: kill + restart relay, time to listener back ---
python3 - "$RUN" "$OUT/reconnect.json" "$RELAY_PID" <<'EOF'
import json, socket, subprocess, sys, time
run, out, relay_pid = sys.argv[1], sys.argv[2], int(sys.argv[3])

def up(port=15455):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.bind(("127.0.0.1", port))
        s.close()
        return False  # port free: server not listening
    except OSError:
        return True
    finally:
        try:
            s.close()
        except OSError:
            pass

samples = []
for _ in range(10):
    subprocess.run(["kill", str(relay_pid)], check=True)
    time.sleep(0.5)
    start = time.monotonic()
    # restart the relay the same way run.sh does
    subprocess.Popen(["target/release/fusion-desk-relay", "--config", run + "/relay.toml"],
                     stdout=open(run + "/relay.log", "a"), stderr=subprocess.STDOUT)
    while not up():
        if time.monotonic() - start > 30:
            break
        time.sleep(0.05)
    samples.append(round((time.monotonic() - start) * 1000, 1))
    relay_pid = int(subprocess.check_output(
        ["bash", "-c", "lsof -nP -iUDP:15455 -t | head -1"]).decode().strip() or 0)
    time.sleep(0.5)

json.dump({"product": "fusion-desk",
    "conditions": {"resolution": "1920x1080", "codec": "h264",
                    "workload": "static-desktop-cursor", "network": "loopback"},
    "samples": {"reconnect_ms": samples}}, open(out, "w"), indent=1)
EOF
echo "reconnect: $OUT/reconnect.json"

python3 benchmarks/analyze.py "$OUT/resources.json" "$OUT/bandwidth.json" "$OUT/reconnect.json" --out "$OUT/report.md"
echo "report: $OUT/report.md"
