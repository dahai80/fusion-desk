#!/usr/bin/env bash
# fusion-desk service lifecycle: start/stop/restart/status/logs.
# Wraps launchctl user agents installed by scripts/install-local.sh.
# Only ever touches com.fusion.desk.* labels (or the --label-prefix
# override); the production CrossDesk install is never affected.
set -u

FUSION_DESK_HOME="${FUSION_DESK_HOME:-$HOME/.fusion-desk}"
LABEL_PREFIX="com.fusion.desk"
SERVICES=""
ACTION=""
SVC=""
LOG_SVC=""

usage() {
    echo "usage: start.sh start|stop|restart|status|logs [relay|web|host] [--home DIR] [--label-prefix LABEL]" >&2
    exit 2
}

while [ $# -gt 0 ]; do
    case "$1" in
        start|stop|restart|status|logs) ACTION="$1"; shift ;;
        relay|web|host) SERVICES="$SERVICES $1"; LOG_SVC="$1"; shift ;;
        --home) FUSION_DESK_HOME="$2"; shift 2 ;;
        --label-prefix) LABEL_PREFIX="$2"; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$ACTION" ] || usage

SERVICES="${SERVICES:-relay web host}"

label_of() { echo "$LABEL_PREFIX.$1"; }

plist_of() { echo "$HOME/Library/LaunchAgents/$(label_of "$1").plist"; }

loaded() { launchctl print "gui/$(id -u)/$(label_of "$1")" >/dev/null 2>&1; }

load_one() {
    local svc=$1
    local plist
    plist=$(plist_of "$svc")
    [ -f "$plist" ] || { echo "missing $plist (run install-local.sh first)" >&2; return 1; }
    # Config files must exist before the service can run; examples do not count.
    local cfg="$FUSION_DESK_HOME/etc/$svc.toml"
    [ -f "$cfg" ] || { echo "missing $cfg (copy share/config/*.example.toml and fill it in)" >&2; return 1; }
    loaded "$svc" || launchctl load "$plist"
}

unload_one() {
    local svc=$1
    local plist
    plist=$(plist_of "$svc")
    if [ -f "$plist" ] && loaded "$svc"; then
        launchctl unload "$plist"
    fi
}

case "$ACTION" in
    start)
        for s in $SERVICES; do load_one "$s" || exit 1; done
        for s in $SERVICES; do
            loaded "$s" && launchctl kickstart -k "gui/$(id -u)/$(label_of "$s")"
        done
        echo "started: $SERVICES"
        ;;
    stop)
        for s in $SERVICES; do unload_one "$s"; done
        echo "stopped: $SERVICES"
        ;;
    restart)
        for s in $SERVICES; do
            unload_one "$s"
            load_one "$s" || exit 1
            launchctl kickstart -k "gui/$(id -u)/$(label_of "$s")"
        done
        echo "restarted: $SERVICES"
        ;;
    status)
        rc=0
        for s in $SERVICES; do
            if loaded "$s"; then
                echo "$s: running"
            else
                echo "$s: stopped"
                rc=1
            fi
        done
        exit $rc
        ;;
    logs)
        LOG_SVC="${LOG_SVC:-relay}"
        exec tail -n 100 -F "$FUSION_DESK_HOME/var/logs/$LOG_SVC.log"
        ;;
esac
