# forti-vpn

On-demand FortiGate SSL-VPN tunnel for macOS that routes **only the IPs you
specify** through the tunnel. Everything else — including DNS for unrelated
domains — stays on your normal network. Built on
[openfortivpn](https://github.com/adrienverge/openfortivpn) with SAML SSO
support. No FortiClient kernel extensions required.

Useful if you want to access a few corporate IPs without giving up your normal
LAN, DNS, or default route.

## How it works

- `up.sh` starts openfortivpn with `--saml-login`, completes SSO in your
  browser, then adds routes from `~/.config/forti-vpn/routes.conf` over the
  resulting `ppp` interface. Default route and system DNS are untouched.
- Optionally installs a dnsmasq snippet for split-DNS, an `/etc/resolver/`
  entry for AD-internal `.local` zones, and `/etc/krb5.conf` for Kerberos.
  All three are skipped if you don't provide the corresponding config files.
- `down.sh` tears it all down. Routes vanish with the `ppp` interface.

## Requirements

- macOS with Homebrew
- `openfortivpn` (`brew install openfortivpn`)
- A FortiGate VPN endpoint configured for SAML SSO
- (Optional) `dnsmasq` for split-DNS — `brew install dnsmasq`
- (Optional) [SwiftBar](https://swiftbar.app) for the menubar indicator

## Setup

1. Clone this repo somewhere stable (e.g. `~/dev/forti-vpn`).

2. Install openfortivpn:
   ```
   brew install openfortivpn
   ```

3. Create the openfortivpn config at `~/.config/openfortivpn/forti.conf`
   (mode 600). At minimum:
   ```
   host = vpn.example.com
   port = 443
   ```
   No credentials here — authentication is SAML SSO via your browser.
   ```
   mkdir -p ~/.config/openfortivpn
   chmod 700 ~/.config/openfortivpn
   chmod 600 ~/.config/openfortivpn/forti.conf
   ```

4. Create `~/.config/forti-vpn/` and copy whichever examples apply:
   ```
   mkdir -p ~/.config/forti-vpn
   cp examples/config.example       ~/.config/forti-vpn/config
   cp examples/routes.conf.example  ~/.config/forti-vpn/routes.conf

   # Optional split-DNS (requires dnsmasq running locally):
   cp examples/dnsmasq.conf.example ~/.config/forti-vpn/dnsmasq.conf

   # Optional Kerberos + .local resolver (for AD-backed services):
   cp examples/krb5.conf.example    ~/.config/forti-vpn/krb5.conf
   cp examples/resolver.conf.example ~/.config/forti-vpn/resolver.conf
   ```
   Edit each to match your environment (VPN host, internal DNS server, AD
   realm, CIDRs, etc.). See the comments inside each `.example` file.

5. Run one-time setup (configures Chrome SPNEGO auth allowlist if you set
   `CHROME_AUTH_DOMAINS` in your config — Safari needs no setup):
   ```
   ./setup.sh
   ```

## Daily use

```
sudo ./up.sh         # bring tunnel up + apply routes + install optional configs
sudo ./down.sh       # tear it all down
```

When the tunnel is up:
- Only the IPs/CIDRs listed in `routes.conf` go through the tunnel
- If you configured dnsmasq split-DNS, the listed zones resolve via corporate DNS
- Everything else uses your normal default route and DNS
- If `KRB_PRINCIPAL` is set in your config, `up.sh` runs `kinit` after the
  tunnel is up so Safari/Chrome can do SPNEGO/Negotiate against internal
  web apps without prompting for basic auth (skipped if a valid TGT is
  already cached)

## Discovering new hosts

When you hit a corporate hostname whose IP isn't covered:

```
sudo ./add-domain.sh internal-tool.example.com
```

This resolves the host via `CORP_DNS` (from your config), appends the IPs to
`~/.config/forti-vpn/routes.conf` with a dated comment, and (if the tunnel is
up and running as root) adds the live route immediately. Edit `routes.conf` by
hand for ranges, CIDRs, or cleanup.

## Authentication: SAML SSO

`up.sh` invokes openfortivpn with `--saml-login`:

1. openfortivpn prints an SSO URL and `up.sh` opens it in your default browser
2. Sign in to your IdP, complete MFA
3. Browser redirects back to openfortivpn's localhost callback with the SAML cookie
4. Tunnel comes up

`--persistent` is intentionally NOT set: each reconnect would require a fresh
SAML sign-in anyway. If the tunnel drops, re-run `up.sh` manually.

Troubleshooting:
- Verbose logs: `tail -100 /var/log/forti-openfortivpn.log` (openfortivpn runs with `-v`)
- Previous run preserved at `/var/log/forti-openfortivpn.log.prev`
- If the browser doesn't open automatically, the SSO URL is in the log

## Menubar indicator (SwiftBar)

The `swiftbar/forti-vpn.10s.sh` plugin shows tunnel state in the menubar —
green padlock when connected (with interface / IP / uptime / PID on click),
grey crossed-out padlock when not. The display name is read from
`DISPLAY_NAME` in your config.

```
brew install --cask swiftbar
open -a SwiftBar
```

On first launch SwiftBar prompts for a plugins folder. Point it at
`swiftbar/` in your clone, or symlink `forti-vpn.10s.sh` into an existing
SwiftBar plugins folder.

## Coexistence with FortiClient

You can leave the official FortiClient app installed and untouched — this
workflow doesn't fight it. **Don't connect both at once**: openfortivpn and
FortiClient's VPN provider extension will both try to manage tunnels and will
conflict.

FortiClient's packet filter / proxy system extensions stay loaded regardless.
They add a small amount of LAN latency but don't break openfortivpn. To
fully remove them, uninstall FortiClient via its uninstaller app.

## License

MIT — see [LICENSE](LICENSE).
