#!/usr/bin/env bash
# SwiftBar plugin: forti-vpn status indicator.
# Refresh interval is encoded in the filename (10s).
#
# <swiftbar.title>forti-vpn status</swiftbar.title>
# <swiftbar.desc>Shows whether the forti-vpn openfortivpn tunnel is up.</swiftbar.desc>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
# <swiftbar.refreshOnOpen>true</swiftbar.refreshOnOpen>

PID_FILE="/var/run/forti-openfortivpn.pid"
CONFIG_FILE="$HOME/.config/forti-vpn/config"

DISPLAY_NAME="VPN"
if [ -f "$CONFIG_FILE" ]; then
    # shellcheck source=/dev/null
    . "$CONFIG_FILE"
fi

RUNNING=0
PID=""

# `kill -0` against a root-owned process returns EPERM for non-root callers,
# even though the process exists. Use `ps -p` instead — it just reads from
# the proc table and doesn't need to signal.
if [ -f "$PID_FILE" ]; then
    PID=$(cat "$PID_FILE" 2>/dev/null)
    if [ -n "$PID" ] && ps -p "$PID" -o pid= >/dev/null 2>&1; then
        RUNNING=1
    fi
fi

if [ $RUNNING -eq 1 ]; then
    read -r PPP_IF PPP_IP PPP_PEER < <(ifconfig 2>/dev/null | awk '
        /^ppp[0-9]+:/   { iface=$1; sub(":","",iface); next }
        /^[^[:space:]]/ { iface="" }
        iface != "" && /inet [0-9]+\./ { print iface, $2, $4; exit }')
    UPTIME=$(ps -p "$PID" -o etime= 2>/dev/null | tr -d ' ')

    echo "$DISPLAY_NAME | sfimage=lock.fill color=systemGreen"
    echo "---"
    echo "$DISPLAY_NAME — Connected | color=systemGreen"
    echo "---"
    [ -n "${PPP_IF:-}" ]   && echo "Interface  $PPP_IF"
    [ -n "${PPP_IP:-}" ]   && echo "Tunnel IP  $PPP_IP"
    [ -n "${PPP_PEER:-}" ] && echo "Peer       $PPP_PEER"
    [ -n "${UPTIME:-}" ]   && echo "Uptime     $UPTIME"
    echo "PID        $PID"
else
    echo "$DISPLAY_NAME | sfimage=lock.slash color=systemGray"
    echo "---"
    echo "$DISPLAY_NAME — Disconnected | color=systemGray"
fi
