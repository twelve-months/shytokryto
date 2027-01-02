# VPS Stack, 3x-ui Auto-SSO, No-Logs & CLI Reference

## Hardened VPS Architecture

```mermaid
flowchart TD
    subgraph Ext["External Internet · Open UFW Firewall Ports"]
        P22["22/tcp · SSH<br/>Key-only access (00-shytokryto.conf)"]
        P80["80/tcp · ACME<br/>Let's Encrypt renewal"]
        P443["443/tcp · Vision (Default)<br/>VLESS Reality (mihomo + sing-box)"]:::accent
        P8443["8443/tcp · XHTTP (Optional)<br/>VLESS Reality (mihomo)"]:::accent
        P8444["8444/tcp · Fallback SNI<br/>Optional Vision backup (OFF by default)"]
        PU443["443/udp · Hysteria2<br/>High-speed QUIC"]:::green
    end
    subgraph Int["Internal Loopback 127.0.0.1 · Closed Externally"]
        Caddy["Caddy Self-SNI · 127.0.0.1:9443<br/>TLS 1.3 site without Server/Alt-Svc + No-Logs (output discard)"]:::green
        XUI["3x-ui Panel · 127.0.0.1:33489<br/>1-click Auto-SSO via SSH + RethinkDNS → Control D DoH"]:::amber
        Cert["sync-hy2-cert.path + .timer<br/>Auto-syncs Let's Encrypt TLS certs → Hysteria2"]
        Subgen["shytokryto-subgen.timer (hourly, daily rules >= 72000s, 3h guard)<br/>Per-profile /sub-TOKEN/ (mihomo.yaml / mihomo-ios.yaml / sing-box.json / sing-box-ios.json) + rules/"]:::accent
    end
    P443 -->|"Internal routing to 127.0.0.1"| Caddy
```

> Keep your server domain (e.g. `edge.example.com`) set to **DNS Only (grey cloud)** in Cloudflare. Always use official upstream `MHSanaei/3x-ui` and `apernet/hysteria`.

## Self-SNI Toggle, Curated Foreign SNI & Fallback Channel (`8444/tcp`)

- **Toggleable `Self-SNI`:** if you don't own a custom domain yet or want to turn off local Caddy TLS termination, toggle **`Self-SNI`** OFF in the **VPS** tab (after confirming the warning dialog) to mask Reality behind curated public TLS 1.3 targets (`www.microsoft.com`, `dl.google.com`, `addons.mozilla.org`, `www.amd.com`, or a custom host).
- **Why `*.vercel.app` and `*.netlify.app` cannot be used for `Self-SNI`:** shared PaaS subdomains terminate TLS on Cloudflare/Fastly edge nodes — you cannot point their A record directly to your VPS IP for Caddy Let's Encrypt issuance, nor do you want shared-tenant censorship collateral risk. Use either an A record you control (`DNS Only` in Cloudflare) or the built-in curated foreign SNI presets.
- **Reusing an existing domain & custom static site:** you do not need to buy a brand-new domain — creating a dedicated subdomain on an existing domain you control (e.g., `edge.example.com` with a direct `A` record to the VPS IP, Cloudflare `DNS Only`) leaves your root site untouched. Keep in mind that DNS records and public Let's Encrypt CT logs link that subdomain to your VPS IP, so avoid tying it to a public personal/work brand if you want separation. A site hosted elsewhere (Vercel/Netlify/etc.) cannot serve `Self-SNI` directly, whereas placing your own static site into `/var/www/shytokryto/` instead of the `Personal notes` decoy works seamlessly (`setup-vps.sh` preserves an existing `index.html`).
- **Optional Fallback SNI (`8444/tcp`, OFF by default):** when enabled in the **VPS** tab (or via `shytokryto vps sni-fallback on`), your server exposes a secondary `VLESS + Reality + Vision` inbound on `8444/tcp` on **direct 1-hop `VPS` entries** with an independent SNI (default `dl.google.com`), while automatically syncing `3x-ui 3.12+` normalized `clients` and `client_inbounds` (`flow_override`) bindings across `443`, `8443` XHTTP, and `8444` (2-hop `VPN → VPS` chains stay on standard `443/tcp` because many commercial VPN providers block egress to port `8444`). Enabling it and syncing profiles before traveling to strict SNI-whitelisting networks gives mobile and desktop clients a ready TLS 1.3 fallback without needing SSH access upon arrival. Internally, direct `VPS` runs a 4-tier strict `type: fallback` wrapper (**`VPS · Основной (443/tcp)` → `VPS (Fallback SNI 8444/tcp)` → `VPN Авто → VPS` → `VPN (БС) Авто → VPS`**; `Hysteria2 443/udp` remains selectable on direct VPS / `sing-box`) hidden from the Routes UI rule list so jitter never causes unnecessary flips, restoring primary automatically once healthy and honoring `strictVpsIpLock` on Mac.
- **Self-Hosted VPS Rule-Sets (`/sub-<token>/rules/*.{srs,mrs}`):** mobile profiles download `.srs`/`.mrs` rule-sets and subscription updates (`vps_hosts`) cleanly via `VPN Auto` (zero `raw.githubusercontent.com` dependency and zero hairpin loops), while commercial subscription hosts route through `🌍 World` when a tunnel is active.
- **SSH Multiplexing & Daemon Self-Healing:** one-shot Mac SSH telemetry/sync calls share a serialized **OpenSSH `ControlMaster=auto`** socket (`45s` persistence + single retry so `ufw limit 22/tcp` bursts never drop connections, while the persistent `3x-ui` loopback tunnel stays isolated with `ControlMaster=no`); stopped `caddy` or `hysteria-server` units are automatically restarted during checks alongside Let's Encrypt expiry monitoring.

## No-Logs Default, `3x-ui` 1-Click Auto-SSO & Profile Token Revocation

- **VPS No-Logs Policy (Enabled by Default):**
  - `Caddy` discards access logs (`log { output discard }`);
  - `Xray` inside `3x-ui` runs with `loglevel: none`, `access: none`, `error: none`;
  - `hysteria-server` uses a systemd No-Logs drop-in (`StandardOutput=null`, `StandardError=null`) unless debug logging is temporarily enabled;
  - `systemd-journald` runs with `Storage=volatile` and `MaxRetentionSec=1h` (`RuntimeMaxUse=16M`).
  - For short-term troubleshooting, the **VPS** tab lets you temporarily enable logging for `1`, `3`, `7`, or `30` days and switch back to No-Logs in 1 click; **Clean Logs** (`shytokryto vps clean-logs`) purges `journald` to zero, truncates Xray/Caddy/system log files, and cleans `apt` cache without restarting the active tunnel.
- **1-Click `3x-ui` Auto-SSO with Self-Healing SSH Tunnel:** Port `33489/tcp` stays firewalled externally. Clicking **3x-ui Panel** opens an isolated (`ControlMaster=no`) SSH loopback forward (`127.0.0.1:<port> → 127.0.0.1:33489`) using your local key file exclusively (`-o IdentityAgent=none -o IdentitiesOnly=yes`, defaulting to `~/.ssh/id_ed25519` or matching `IdentityFile` in `~/.ssh/config`, without SSH agents) and automatically respawns on the **exact same local port** if `sing-box` reloads or Wi‑Fi drops. Inside `3x-ui 3.12+`, the UI notice `Security warnings: Panel is served over plain HTTP — set up TLS for production` on `127.0.0.1` is purely cosmetic (`window.location.protocol !== 'https:'`): all traffic is already encrypted inside the OpenSSH tunnel between your Mac and VPS — **never** enable TLS inside `3x-ui` settings (it breaks local forwarding and Auto-SSO).
- **Per-Profile Remote Tokens, Caddy `route { ... }` & Key Rotation (`clean-other-macs`, `rotate-keys`):** Each `RoutingProfile` owns a 256-bit `remoteSubToken` (`/var/www/shytokryto/sub-<token>/{sing-box.json,sing-box-ios.json,mihomo.yaml,mihomo-ios.yaml}`), deduplicating subscription nodes by 12-tuple and writing `/etc/caddy/shytokryto-titles.caddy` with deferred `>profile-title: "shytokryto-<slug>"` headers and `profile-update-interval: "3"` (3h phone refresh backed by an `OnCalendar=hourly` VPS `subgen` timer with daily `72000s` rule-sync gating and `10800s` staleness check). Caddy wraps `@sb_ios` (`try_files` for iOS `SFI`), `@mh_ios` (`try_files` for iOS `RabbitHole`, `Clash Mi`, and `Everywhere` → `mihomo-ios.yaml`), and `@sb_ua_wrong` / `@mh_ua_wrong` rewrites inside a single `route { ... }` block so accurate `Content-Type` headers apply **after** path rewrites. The **VPS** tab also provides **Clean Other Macs' Profiles on VPS** (case-insensitive UUID matching plus legacy `subgen.json["subToken"]` cleanup) and **Rotate VPS Access Keys** (`UUID`, `Short ID`, and `Hysteria2` password pre-checked before SQLite commit, atomically rotating every profile `/sub-<token>/` and purging old `sub-*` folders so all previously issued configs and QR URLs stop immediately).
- **Hysteria2 Cert Timer, Persistent BBR, `LimitNOFILE` & Xray Keep-Alive:** alongside `sync-hy2-cert.path`, a daily `sync-hy2-cert.timer` (`cmp -s`, restarting `hysteria-server` only when certs change) guards renewals; `/etc/modules-load.d/99-shytokryto-bbr.conf` persists `tcp_bbr` across reboots; systemd `LimitNOFILE` drop-ins (`caddy` `65536`, `x-ui` & `hysteria-server` `524288`) prevent socket exhaustion under peak load; Xray enforces `sniffing.routeOnly: true`, `sockopt` (`tcpKeepAliveIdle: 60`), and `ForceIPv4` on `freedom`; and `rotate-keys` preserves `root:hysteria` (`0640`) ownership on `/etc/hysteria/config.yaml`.
- **VPS Internal DoH Priority & SNI (`setup-vps.sh` & `vps sync`):** the `3x-ui` Xray `dns` template scopes Meta/Facebook/Instagram domains (incl. short-links `fb.watch`, `fb.gg`, `instagr.am`, `ig.me`, `m.me`, `meta.com` — full list in [Architecture](01-architecture.md)) to **`Control D (76.76.2.11:443)`** and prioritizes **`RethinkDNS (172.67.70.254:443)` → `Control D (76.76.2.11:443)`** for all other domains (mapping `sky.rethinkdns.com` and `p0.freedns.controld.com`), cutting DNS latency without `journalctl` handshake errors; Hysteria2 keeps pinned **`Control D`**. Existing VPS deployments migrate automatically on `vps sync`.
- **First SSH Key Setup:** if your server only allows password login so far, copy your key first with `ssh-copy-id -i ~/.ssh/id_ed25519.pub -o IdentityAgent=none -o IdentitiesOnly=yes [-p <PORT>] root@203.0.113.10`, then link it in the app or via `shytokryto vps set`.

## Live Telemetry & Safe Stack Updates

The **VPS** tab provides **VPS Health & Services** and **VPS Stack Updates**:
- **VPS Resources & Daemons:** monitors per-core `CPU`, `RAM` / `Swap`, free `Disk`, all 4 services (`x-ui`, `caddy`, `hysteria-server`, `shytokryto-subgen.timer`), and exact last-checked and `subgen` auto-build timestamps.
- **Uptime & Linux Kernel:** tracks uptime and `/var/run/reboot-required`.
- **VPS Stack Updates (`Check` / `Update` & `shytokryto vps update`):** **Check** runs a live `apt-get update` and GitHub release verification without installing packages; **Update** also re-verifies versions before running (skipping restarts if already updated via SSH) and upgrades Ubuntu/Debian security packages, `Caddy`, `3x-ui`, and `Hysteria2` under `EngineLock` + `Kill Switch` with automatic rollback on failure.

## Unified CLI Reference (`shytokryto`)

```bash
shytokryto status [--no-ip | --json]           # Daemon, Kill Switch, LuLu, profile & route state
shytokryto on | off [--all] | reconnect | apply | fix-core # Tunnel toggle (--all disables KS), rebuild & daemon restart
shytokryto engine [mihomo | sing-box]           # Show or switch active routing core
shytokryto dns-flush                            # Flush macOS DNS cache (passwordless via system daemon)
shytokryto ks <on|off|status>                  # Manage Strict Lockdown pf Kill Switch
shytokryto captive <on|off|status>             # 5-min Captive Wi-Fi pause with Fake-IP flush
shytokryto profile list | use | create [name] | rename | subs | import | delete
shytokryto sub list | add | remove | enable | disable | refresh
shytokryto browser list | policy | webrtc | ext # Manage browser privacy policies, WebRTC & extensions
shytokryto rules sync [--force|--offline] | status
shytokryto route list | set "<group>" "<target>" | save  # e.g. world|ru|by|az|games|push|torrents|vpn-torrents|manual
shytokryto get [key] | set <key> <value>       # Read/update settings (appearance, presence, rules-sync-hours, transport, forbid-direct-<ru|by|az>, menubar-tint-mode <always-colored|monochrome|always-colored-full|monochrome-full>, always-show-qr, auto-generate-profile-name)
shytokryto rule list | add | edit | enable | disable | remove
shytokryto game list | add | edit | enable | disable | remove
shytokryto vps status | set root@203.0.113.10 | check | update | clean-logs | sync | sni-fallback <on|off|status> | clean-other-macs | rotate-keys | clear
shytokryto diag [--fix [id]] [--json]          # 5-group audit with 1-click CLI remediation (incl. fix_cli_mcp)
shytokryto ping [--json] | fix [--json]        # Live captive.apple.com latency probe & transit auto-heal
shytokryto updates | update <app|sing-box|mihomo|lulu|rules_sync|deps|all>
shytokryto migrate [--json]                    # Forward Schema v1 -> v2 migration
shytokryto bg-check [--json]                   # Headless LaunchAgent periodic check
shytokryto mcp [clients|connect|disconnect]    # Local stdio MCP server (31 safe tools) & client setup
shytokryto docs list | read <page> | search    # Read/search built-in guides (incl. VPN provider recommendations)
shytokryto ui state | open [section]           # Inspect active app tab or navigate directly to a section / QR
shytokryto discover connections|lookup|search  # Discover app/game domains, ports & processes via /connections & v2fly
shytokryto backup export | import <path> [--password <pw>]      # Export / restore full system backup (plain / AES-256-GCM)
shytokryto reset [--yes]                       # Reset this Mac & revoke its VPS profiles (VPS stays intact)
shytokryto uninstall [--yes]                   # Uninstall shytokryto from Mac (daemons, pf, brew unpin, app; VPS stays intact)
```

## Common Fixes

1. **Subscription provider blocks datacenter VPS IP (`subgen` warning):** save a rule on Mac or run `shytokryto sub refresh` — `provider_cache.json` seeds onto your VPS and rebuilds mobile profiles immediately.
2. **Reality stalls after laptop sleep:** check **System Clock Accuracy** in **Diagnostics** (must stay within `45–60s`).
3. **Chain `VPN Auto → VPS` stalls while direct `VPS` works:** click **Heal** in **Routes** or run `shytokryto fix` to swap the transit hop without changing your exit VPS IP (calls always take a fast 1-hop route via the hidden **`Calls Auto`** pool).
4. **Push notifications lag, WhatsApp/Telegram calls appear only after opening the app, or Telegram video quality drops on macOS:**
   - Run `shytokryto diag` and verify **`Push Notifications (APNs / FCM)`** (`APNs 5223` + `FCM 5228`, Real-IP, `🔔 Push → VPN Auto`) and **`Calls · World`**.
   - In **Telegram** (Mac & phone), set `Privacy and Security → Calls → Peer-to-Peer → Never` and keep built-in `Proxy` **OFF**; on Android enable `Keep-Alive Service / Background Connection` (the direct APK from `telegram.org` lacks Google FCM, so Play Store builds are more reliable) and set **Use Less Data for Calls → Never** if shown.
   - In **WhatsApp**, turn ON `Privacy → Advanced → Protect IP address in calls`.
   - On **Android / HyperOS**, grant **both** messengers `Battery: Unrestricted`, `Autostart`, `Other permissions → Display pop-up windows while running in the background / Show on Lock screen → Always allow`, `Full-screen notifications`, recents padlock 🔒, keep OS `Private DNS` **Off**, and tap **`↻`** in your VPN client.
5. **`Gemini Live` drops, logs show `(packet-tunnel) reloading service`, Wi‑Fi ↔ LTE stalls at `0 kB/s`, or YouTube/Instagram buffers:**
   1. When mobile carriers throttle direct VPS IPs on LTE, switch `🌍 World` to **`VPN Auto → VPS`** (`443/tcp` 2-hop keeping your static VPS IP); otherwise use direct **`VPS`**.
   2. Run `shytokryto vps sync` (updates VPS Xray DoH, `/etc/ssh/sshd_config.d/00-shytokryto.conf`, the hourly `subgen` timer, and `profile-update-interval: "3"`).
   3. On your phone: turn VPN Off → tap **`↻`** → turn VPN On (pulls lightweight `sing-box-ios.json` / `mihomo-ios.yaml`, Real-IP for `Dzen`/`Magnit`/Games, 1-hop static CDN paths, 3-tier DoH, HTTP/3 exemptions for `Gemini Live`/Meta, and 25s auto-`БС` fallback).
   4. On **iOS**, keep **Connect on Demand** ON and turn **Auto Update** **Off** (or `180`m) in `sing-box`; on **Android**, clear **`Google`** / **`Gemini`** **cache**, set `Battery: Unrestricted` (+ `Autostart` on HyperOS), and disable `Wi‑Fi Assistant`.
6. **Xiaomi Mi Home opens slowly or local LAN device discovery stalls on Wi‑Fi:** updated profiles automatically keep broadcast/multicast (`255.255.255.255/32`, `224.0.0.0/4`) `DIRECT`, resolve `ot.io.mi.com` / `ott.io.mi.com` via `Real-IP DNS`, and route Mi Home cloud endpoints (`io.mi.com`, `mi-img.com`, `miot-spec.org`, `account.xiaomi.com`) over fast 1-hop `VPN Auto` (location-independent inside and outside RU). Tap **`↻`** in your mobile client to pull the updated profile.
7. **On Android, `↻` fails with `dial tcp 198.18.x.x:443: connect: connection refused` or TCP stops:** turn **VPN OFF** in `sing-box` (and clear `sing-box` app cache to drop stale `198.18.x.x` entries), tap **`↻`** while disconnected to pull `stack: gvisor` and Real-IP DNS for the VPS domain, then turn **VPN ON** again.
8. **Cellular carrier restricts internet to a whitelist ("белые списки" LTE) or Russian WAF/ServicePipe sites like `cian.ru` fail:**
   - For carrier `БС` whitelists, enable bypass nodes in your subscription provider (for example `Extra settings` + `Whitelist bypass` in BlancVPN, or a subscription using `VLESS + XHTTP + Reality` / RU whitelist SNIs / `WS` domain fronting), run `shytokryto sub refresh && shytokryto apply && shytokryto vps sync`, and tap **`↻`** on mobile — the generator probes WS backends live via TLS + WebSocket `101` (demoting `502` nodes), orders `XHTTP + Reality` ahead of `tls-fragment` WS in Mihomo with up to 5 `БС` nodes on iOS inside strict-priority **`type: fallback`** **`VPN (БС) Авто`**, and exposes **`VPN (БС) Авто → VPS`** and **`VPN (БС) Авто`** near the top (backed in mobile `sing-box` by `urltest` + **`dns-bs`** DoH fallback outside `VPN Авто` whenever normal nodes exist so normal Wi‑Fi/LTE avoids `HTTP 502`).
   - For online gaming rubberbanding or match↔lobby reconnect loops (`Mobile Legends`, `PUBG Mobile`, `Steam`, `Roblox`): keep **`🎮 Games → DIRECT`** for unblocked games (or single-hop **`VPN Games`** for blocked ones) and tap `↻` — game domains (`MLBB` without `byteoversea.com` overlap) bypass Fake-IP via Real-IP DNS while carved battle UDP/TCP ports (`4001–4009`, `5000–5700`, `7000–7881`, `7883–8010`, `9000–9010`, `9443`, `9992`, `10003`, `20000–20002`, `27000–27250`, `30000–31000`, excluding `5060–5061`, `5222–5223`, `5228–5230`, `5242–5243`, `5349`, `5432`, `6881–6999`, `7882`) and Android `package_name` preserve strict lobby IP affinity above `STUN/DTLS` and `UDP/443 REJECT`, while any unmatched non-443 UDP `1–49151` before `MATCH` (below `49152–65535/udp → Звонки Авто`) falls back universally to **`🎮 Games`** (keep Telegram `Peer-to-Peer → Never` & WhatsApp `Protect IP in calls → ON`; `sniff` `50ms`, `tolerance: 150`).
   - For strict Russian WAFs (ServicePipe on `cian.ru`, `cian.site`, and `servicepipe.tech`, which can silently drop certain datacenter IPs), `VPN РФ Авто` (`tolerance: 50`) automatically prefers the fastest responsive RU exit across your enabled subscriptions, while `ru-blocked-ip` (`re-filter`) separates blocked CIDRs cleanly above TCP `geoip-ru`. If `raw.githubusercontent.com` is throttled on your Mac or VPS, `shytokryto rules sync` falls back automatically to the `cdn.jsdelivr.net` mirror.
9. **Torrent client (`qBittorrent`, `Transmission`, `TorrServe`, `Flud`, `Ace Link`) stays blocked (`REJECT`), or subscription warns about P2P key rotation:**
   - To prevent subscription bans and personal VPS DMCA takedowns, `Torrent`/`P2P` nodes are excluded from all non-torrent groups, and P2P traffic is captured across 6 layers (`protocol: bittorrent`, DHT/trackers, ports `6881–6999`/`8621`/`51413`, Mac processes, and Android/TV `package_name` across both `sing-box` and `mihomo`) into **`🧲 Torrents`**, which blocks regular `VPN Auto` and `VPS` and allows only **`VPN Torrents Auto`**, static **`VPN Torrents`**, **`REJECT`** (fail-closed default at 0 P2P nodes), or deliberate **`DIRECT`**.
   - On **Android phones and Android TV**, install the official **`SFA` APK from GitHub Releases** (the Google Play build blocks `QUERY_ALL_PACKAGES` / `package_name` matching for encrypted MSE/PE peers unless Shizuku/Root is used) and tap **VPN Off → `↻` → VPN On** on every device after updates or key rotations.
   - If your provider offers P2P nodes (`Torrent` / `P2P` in the node name), run `shytokryto sub refresh` and keep **`Routes → 🧲 Torrents → VPN Torrents Auto`** (or pick a fixed P2P location via **`VPN Torrents`**); if 0 P2P nodes exist and direct downloading is acceptable on your ISP, switch `🧲 Torrents` to **`DIRECT`** (`shytokryto route set torrents direct && shytokryto route save`).
