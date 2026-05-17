#!/usr/bin/env bash
# Resolve a hostname via corporate DNS (through the tunnel) and add the
# resulting /32 route(s) to ~/.config/forti-vpn/routes.conf. If the tunnel
# is up and running as root, also adds the live routes immediately.
#
# Usage: forti-vpn/add-domain.sh <hostname>
#        sudo forti-vpn/add-domain.sh <hostname>   # to also add live routes

set -euo pipefail

if [ $# -lt 1 ]; then
    echo "usage: $0 <hostname>" >&2
    exit 1
fi

HOST="$1"

ACTUAL_USER="${SUDO_USER:-$USER}"
ACTUAL_HOME=$(eval echo "~$ACTUAL_USER")
CONFIG_DIR="$ACTUAL_HOME/.config/forti-vpn"
CONFIG_FILE="$CONFIG_DIR/config"
ROUTES_FILE="$CONFIG_DIR/routes.conf"

if [ ! -f "$CONFIG_FILE" ]; then
    echo "ERROR: missing forti-vpn config at: $CONFIG_FILE" >&2
    exit 1
fi

# shellcheck source=/dev/null
. "$CONFIG_FILE"

: "${CORP_DNS:?CORP_DNS not set in $CONFIG_FILE}"

if [ ! -f "$ROUTES_FILE" ]; then
    echo "ERROR: missing routes file at: $ROUTES_FILE" >&2
    exit 1
fi

PPP_IF=$(ifconfig 2>/dev/null | awk '
    /^ppp[0-9]+:/  { iface=$1; sub(":","",iface); next }
    /^[^[:space:]]/ { iface="" }
    iface != "" && /inet [0-9]+\./ { print iface; exit }')
if [ -z "$PPP_IF" ]; then
    echo "WARNING: no ppp interface up — will record routes but can't apply them live"
fi

echo "==> Resolving $HOST via $CORP_DNS"
IPS=$(dig +short +time=2 +tries=1 "$HOST" @"$CORP_DNS" 2>/dev/null | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' || true)

if [ -z "$IPS" ]; then
    echo "ERROR: no A records returned. Is the tunnel up? Is $HOST resolvable via $CORP_DNS?" >&2
    exit 1
fi

DATE=$(date +%Y-%m-%d)
ADDED=0
for ip in $IPS; do
    CIDR="$ip/32"
    ip_escaped="${ip//./\\.}"
    if grep -qE "^\s*${ip_escaped}(/32)?\s*(#.*)?$" "$ROUTES_FILE"; then
        echo "    = $CIDR ($HOST) already in routes.conf"
        continue
    fi
    echo "$CIDR    # $HOST  added $DATE" >> "$ROUTES_FILE"
    echo "    + $CIDR ($HOST) appended to routes.conf"
    ADDED=$((ADDED + 1))

    if [ -n "$PPP_IF" ] && [ "$EUID" -eq 0 ]; then
        if route -n add -host "$ip" -interface "$PPP_IF" 2>/dev/null; then
            echo "      live route added via $PPP_IF"
        else
            echo "      live route already present"
        fi
    elif [ -n "$PPP_IF" ]; then
        echo "      (re-run with sudo to add the live route immediately, or restart the tunnel)"
    fi
done

echo "==> $ADDED new entries"
