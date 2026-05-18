#!/usr/bin/env bash
# One-time per-machine setup for forti-vpn. Idempotent — safe to re-run.
#
# Currently handles:
#   - Chrome SPNEGO/Negotiate auth allowlist (so internal web apps don't
#     fall back to basic auth prompts). Reads CHROME_AUTH_DOMAINS from
#     ~/.config/forti-vpn/config.
#
# Does NOT need sudo — all changes are per-user.
#
# Usage: ./setup.sh

set -euo pipefail

CONFIG_FILE="$HOME/.config/forti-vpn/config"

if [ ! -f "$CONFIG_FILE" ]; then
    cat >&2 <<EOF
ERROR: missing forti-vpn config at: $CONFIG_FILE

Copy examples/config.example to that path first, then re-run setup.sh.
EOF
    exit 1
fi

# shellcheck source=/dev/null
. "$CONFIG_FILE"

if [ -n "${CHROME_AUTH_DOMAINS:-}" ]; then
    echo "==> Configuring Chrome Negotiate auth for: $CHROME_AUTH_DOMAINS"
    defaults write com.google.Chrome AuthServerAllowlist -string "$CHROME_AUTH_DOMAINS"
    defaults write com.google.Chrome AuthNegotiateDelegateAllowlist -string "$CHROME_AUTH_DOMAINS"
    echo "    set. Fully quit and reopen Chrome (Cmd-Q) for it to take effect."
else
    echo "==> CHROME_AUTH_DOMAINS not set, skipping Chrome policy"
fi

echo
echo "==> setup complete"
