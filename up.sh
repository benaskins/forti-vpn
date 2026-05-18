#!/usr/bin/env bash
# Bring up a FortiGate SSL-VPN tunnel via SAML SSO and route only the CIDRs
# listed in ~/.config/forti-vpn/routes.conf through it. Leaves the system
# default route and DNS untouched, except for optional split-DNS via dnsmasq.
#
# Usage: sudo forti-vpn/up.sh
#
# Required config (created by the user, see examples/):
#   ~/.config/forti-vpn/config        — shell vars (CORP_DNS, etc.)
#   ~/.config/forti-vpn/routes.conf   — CIDRs to route through the tunnel
#   ~/.config/openfortivpn/forti.conf — openfortivpn config (host, port)
#
# Optional config (installed if present):
#   ~/.config/forti-vpn/dnsmasq.conf  — split-DNS forwarder snippet
#   ~/.config/forti-vpn/krb5.conf     — Kerberos realm config (clobbers /etc/krb5.conf!)
#   ~/.config/forti-vpn/resolver.conf — written to /etc/resolver/<zone> for each $RESOLVER_DOMAINS entry

set -euo pipefail

if [ "$EUID" -ne 0 ]; then
    echo "ERROR: must be run as root (try: sudo $0)" >&2
    exit 1
fi

ACTUAL_USER="${SUDO_USER:-$USER}"
ACTUAL_HOME=$(eval echo "~$ACTUAL_USER")

CONFIG_DIR="$ACTUAL_HOME/.config/forti-vpn"
CONFIG_FILE="$CONFIG_DIR/config"
ROUTES_FILE="$CONFIG_DIR/routes.conf"
DNSMASQ_SRC="$CONFIG_DIR/dnsmasq.conf"
KRB5_SRC="$CONFIG_DIR/krb5.conf"
RESOLVER_SRC="$CONFIG_DIR/resolver.conf"

DNSMASQ_DST="/opt/homebrew/etc/dnsmasq.d/forti-vpn.conf"
KRB5_DST="/etc/krb5.conf"
PID_FILE="/var/run/forti-openfortivpn.pid"
LOG_FILE="/var/log/forti-openfortivpn.log"

OFV_CONFIG="$ACTUAL_HOME/.config/openfortivpn/forti.conf"

if [ ! -f "$CONFIG_FILE" ]; then
    cat >&2 <<EOF
ERROR: missing forti-vpn config at: $CONFIG_FILE

See examples/config.example for the variables this script reads.
EOF
    exit 1
fi

# shellcheck source=/dev/null
. "$CONFIG_FILE"

: "${CORP_DNS:?CORP_DNS not set in $CONFIG_FILE}"

if [ ! -f "$ROUTES_FILE" ]; then
    echo "ERROR: missing routes file at: $ROUTES_FILE" >&2
    exit 1
fi

if ! command -v openfortivpn >/dev/null; then
    echo "ERROR: openfortivpn not installed. Run: brew install openfortivpn" >&2
    exit 1
fi

if [ ! -f "$OFV_CONFIG" ]; then
    cat >&2 <<EOF
ERROR: missing openfortivpn config at: $OFV_CONFIG

Create it (as $ACTUAL_USER, mode 600) with at minimum:
    host = vpn.example.com
    port = 443

Authentication is SAML SSO — no username/password in this file.
EOF
    exit 1
fi

if [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
    echo "openfortivpn already running (PID $(cat "$PID_FILE")). Run down.sh first." >&2
    exit 1
fi

# Rotate the log so we can cleanly scan for THIS run's SAML URL
[ -f "$LOG_FILE" ] && mv "$LOG_FILE" "${LOG_FILE}.prev"

echo "==> Starting openfortivpn with SAML SSO"
echo "    A browser tab will open for SSO sign-in. Complete sign-in there"
echo "    (including any MFA prompts)."

# --saml-login: do SAML SSO flow on a localhost callback
# --no-routes: ignore server-pushed routes (we add only what's in routes.conf)
# --no-dns / --pppd-no-peerdns: don't touch /etc/resolv.conf or accept peer DNS
# -v: verbose so failures surface in the log
# Note: --persistent intentionally omitted — each retry forces a new SAML
# sign-in. Re-run up.sh manually if the connection drops.
openfortivpn -c "$OFV_CONFIG" \
    --saml-login \
    --no-routes \
    --no-dns \
    --pppd-no-peerdns \
    -v \
    > "$LOG_FILE" 2>&1 &
echo $! > "$PID_FILE"

echo "==> Waiting for SAML URL (up to 20s)..."
SAML_URL=""
for _ in $(seq 1 40); do
    SAML_URL=$( { grep -oE "https?://[^[:space:]']+" "$LOG_FILE" 2>/dev/null \
                  | grep -E '(saml|sso)' | head -1; } || true)
    [ -n "$SAML_URL" ] && break
    sleep 0.5
done

if [ -n "$SAML_URL" ]; then
    echo "    opening: $SAML_URL"
    sudo -u "$ACTUAL_USER" -H open "$SAML_URL" 2>/dev/null \
        || echo "    (couldn't auto-open — visit the URL above manually)"
else
    echo "    WARNING: no SAML URL appeared after 20s. Check $LOG_FILE"
fi

echo "==> Waiting for ppp interface (up to 180s — SAML + MFA flow)..."
PPP_IF=""
for _ in $(seq 1 180); do
    PPP_IF=$(ifconfig 2>/dev/null | awk '
        /^ppp[0-9]+:/  { iface=$1; sub(":","",iface); next }
        /^[^[:space:]]/ { iface="" }
        iface != "" && /inet [0-9]+\./ { print iface; exit }')
    if [ -n "$PPP_IF" ]; then
        break
    fi
    sleep 1
done

if [ -z "$PPP_IF" ]; then
    echo "ERROR: ppp interface never came up. Tail of $LOG_FILE:" >&2
    tail -30 "$LOG_FILE" >&2
    kill "$(cat "$PID_FILE")" 2>/dev/null || true
    rm -f "$PID_FILE"
    exit 1
fi

echo "    tunnel up on $PPP_IF"

echo "==> Adding routes via $PPP_IF"
ADDED=0
SKIPPED=0
while IFS= read -r line; do
    line="${line%%#*}"
    line="${line## }"
    line="${line%% }"
    [ -z "$line" ] && continue

    if route -n add -net "$line" -interface "$PPP_IF" 2>/dev/null; then
        echo "    + $line"
        ADDED=$((ADDED + 1))
    else
        echo "    ? $line (already routed or invalid)"
        SKIPPED=$((SKIPPED + 1))
    fi
done < "$ROUTES_FILE"
echo "    $ADDED added, $SKIPPED skipped"

if [ -f "$DNSMASQ_SRC" ]; then
    echo "==> Installing dnsmasq forwarder -> $DNSMASQ_DST"
    cp "$DNSMASQ_SRC" "$DNSMASQ_DST"
    # SIGHUP only flushes cache — it does NOT re-read config files. We need
    # a full restart to pick up the new conf-dir snippet. Find the launchd-
    # supervised dnsmasq (PPID=1) and SIGTERM it; KeepAlive=true relaunches.
    DNSMASQ_PID=$(pgrep -P 1 -f dnsmasq | head -1 || true)
    if [ -n "$DNSMASQ_PID" ]; then
        kill -TERM "$DNSMASQ_PID"
        echo "    dnsmasq restarted (was PID $DNSMASQ_PID, launchd will relaunch)"
    else
        echo "    WARNING: no launchd-managed dnsmasq found; split-DNS won't take effect"
    fi
fi

if [ -f "$RESOLVER_SRC" ] && [ -n "${RESOLVER_DOMAINS:-}" ]; then
    mkdir -p /etc/resolver
    for ZONE in $RESOLVER_DOMAINS; do
        RESOLVER_DST="/etc/resolver/$ZONE"
        if [ ! -f "$RESOLVER_DST" ] || ! cmp -s "$RESOLVER_SRC" "$RESOLVER_DST"; then
            echo "==> Installing $RESOLVER_DST"
            cp "$RESOLVER_SRC" "$RESOLVER_DST"
        fi
    done
fi

if [ -f "$KRB5_SRC" ]; then
    if [ ! -f "$KRB5_DST" ] || ! cmp -s "$KRB5_SRC" "$KRB5_DST"; then
        echo "==> Installing $KRB5_DST"
        cp "$KRB5_SRC" "$KRB5_DST"
    fi
fi

if [ -n "${KRB_PRINCIPAL:-}" ]; then
    if sudo -u "$ACTUAL_USER" klist -s 2>/dev/null; then
        echo "==> Kerberos TGT already cached, skipping kinit"
    else
        echo "==> Acquiring Kerberos TGT for $KRB_PRINCIPAL"
        if ! sudo -u "$ACTUAL_USER" -H kinit "$KRB_PRINCIPAL"; then
            echo "    WARNING: kinit failed — browser SSO will fall back to basic auth" >&2
        fi
    fi
fi

echo
echo "==> forti-vpn up. Interface: $PPP_IF. PID: $(cat "$PID_FILE")."
echo "    Log: $LOG_FILE"
echo "    Add a host: forti-vpn/add-domain.sh <hostname>"
echo "    Tear down:  sudo forti-vpn/down.sh"
