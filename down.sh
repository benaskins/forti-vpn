#!/usr/bin/env bash
# Tear down the forti-vpn tunnel and remove the dnsmasq forwarder.
# Routes through the ppp interface are auto-removed when it goes down.
#
# Usage: sudo forti-vpn/down.sh

set -euo pipefail

if [ "$EUID" -ne 0 ]; then
    echo "ERROR: must be run as root (try: sudo $0)" >&2
    exit 1
fi

PID_FILE="/var/run/forti-openfortivpn.pid"
DNSMASQ_DST="/opt/homebrew/etc/dnsmasq.d/forti-vpn.conf"

if [ -f "$DNSMASQ_DST" ]; then
    rm -f "$DNSMASQ_DST"
    echo "==> Removed $DNSMASQ_DST"
    DNSMASQ_PID=$(pgrep -P 1 -f dnsmasq | head -1 || true)
    [ -n "$DNSMASQ_PID" ] && kill -TERM "$DNSMASQ_PID" && echo "    dnsmasq restarted (launchd will relaunch)"
fi

if [ -f "$PID_FILE" ]; then
    PID=$(cat "$PID_FILE")
    if kill -0 "$PID" 2>/dev/null; then
        echo "==> Stopping openfortivpn (PID $PID)"
        kill -TERM "$PID"
        for _ in $(seq 1 10); do
            kill -0 "$PID" 2>/dev/null || break
            sleep 1
        done
        kill -KILL "$PID" 2>/dev/null || true
    fi
    rm -f "$PID_FILE"
fi

# Belt-and-braces: kill any stray openfortivpn matching our config
# (won't touch openfortivpn instances connected to a different VPN).
pkill -TERM -f "openfortivpn.*forti.conf" 2>/dev/null || true

echo "==> forti-vpn down"
