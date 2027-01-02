# Glossary (Plain-Language Reference)

Plain-English explanations of the technologies powering `shytokryto`.

---

## VPS Protocols & Stealth

### VLESS
Lightweight transport protocol that avoids redundant encryption overhead over HTTPS, saving battery and maximizing throughput.

### Reality, Self-SNI & Fallback SNI (`8444/tcp`)
Camouflages your VPS as an ordinary HTTPS website: `Reality` authenticates your client key inside the TLS 1.3 handshake, while censors or browsers receive either a genuine Let's Encrypt site served by local Caddy (**Self-SNI** on your own `DNS Only` domain) or a curated major TLS 1.3 target (`www.microsoft.com`, `dl.google.com`, `addons.mozilla.org`, `www.amd.com`). Shared PaaS subdomains (`*.vercel.app`, `*.netlify.app`) are unsuitable for `Self-SNI` because their TLS terminates at the PaaS CDN rather than your VPS IP. Optional **Fallback SNI (`8444/tcp`)** adds a secondary `Vision` channel used strictly when `443/tcp` fails, automatically restoring primary once recovered.

### Vision (`xtls-rprx-vision`)
Primary `shytokryto` VPS transport on `443/tcp` (default on both **`mihomo`** and **`sing-box`**) that passes inner TLS streams directly without double-encryption signatures.

### XHTTP (`VLESS + Reality + XHTTP`)
Optional HTTP/2 stream transport on `8443/tcp` (selectable for `mihomo` in **VPS** / **Settings**) with post-quantum `X25519MLKEM768` key exchange for networks dropping long TCP sessions.

### Hysteria2 (`UDP / QUIC`)
High-speed UDP/QUIC protocol on `443/udp` resilient against packet loss and TCP throttling on hotel Wi‑Fi and LTE.

### VPS No-Logs Mode & `3x-ui` Auto-SSO
Default server privacy policy: Caddy discards access logs (`output discard`), Xray sets `loglevel: none`, and `journald` stays volatile (`1h` cap). The externally firewalled `3x-ui` panel (`127.0.0.1:33489`) opens in 1 click over SSH with **Auto-SSO** and zero TLS warnings.

---

## Profiles (Schema v2), Routing & Anti-Fraud

### Routing Profile (`RoutingProfile`)
An independent preset (`Main`, `Travel`, `Family`) storing routing mode (`dual` / `vps_only` / `vpn_only`), selected subscriptions, simultaneous directions (`RU` / `BY` / `AZ`), games, and custom rules. `activeProfileId` controls your Mac tunnel while `selectedProfileId` edits cleanly without disconnecting.

### Double Chain (`VPN Auto → VPS` / `Detour`)
Two-hop path from your device through a transit node in your combined VPN subscription pool onward to your personal `VPS` — hiding your VPS IP from your ISP while presenting a clean static VPS IP to target services.

### `Forbid DIRECT` Lock
Per-direction safety toggle (`RU` / `BY` / `AZ`, enabled by default) that strips `DIRECT` from selectors and generated configs so domestic traffic cannot accidentally leak over your local ISP.

### VPS IP Anti-Fraud Lock (`strictVpsIpLock`)
Enabled by default: guarantees categories bound to `VPS` pause cleanly (with a clear issue banner and explanation) if your VPS is unreachable rather than failing over to a shared VPN IP or `DIRECT`. Allowing fallback risks mid-session country/IP jumps that trigger anti-fraud or session locks across streaming, banking, work/cloud accounts, and AI subscriptions (`Claude Code`, `ChatGPT`, `Antigravity`).

### BitTorrent Isolation (`🧲 Torrents`) & Model 2 Routing
- **P2P Ban Protection:** subscription `Torrent`/`P2P` nodes are strictly excluded from every non-torrent group, while `protocol: ["bittorrent"]` (and desktop P2P clients) routes exclusively through `🧲 Torrents` — permitting only `VPN Torrents Auto`, manual `VPN Torrents`, fail-closed `REJECT` (when 0 P2P nodes exist), or deliberate `DIRECT`, never regular VPN exits or personal VPS.
- **Pure Static Presets (Model 2):** **Configurable Presets** (`VPN Manual`, `VPN Games`, `VPN Torrents`, `VPN RU/BY/AZ`) hold static manual server selections (with an `Auto` badge), while all automatic pools sit at top level under **Auto Select** (`VPN Auto`, `VPN (БС) Auto`, `VPN Auto (VPS DE)`, `VPN Games Auto` on Mac, `VPN Torrents Auto`, `VPN RU/BY/AZ Auto`).

### `БС` (Carrier Whitelist Bypass), `VPN (БС) Авто` & `VPN (БС) Авто → VPS`
**`БС` (White Lists / белые списки)** denotes mobile carrier allowlist filtering where only core domestic sites remain reachable and standard VLESS/Reality nodes are blocked. Dedicated bypass nodes (**`БС`** — `VLESS + XHTTP + Reality` with `x-padding-bytes` or WebSocket + TLS `http/1.1` Domain Fronting verified via live TLS/WS `101` probing) are separated from the normal fast pool into two explicit groups:
- **`VPN (БС) Авто`** — auto-failover pool restricted strictly to `БС` nodes. In `sing-box` it uses `urltest` (lowest RTT among live WS nodes), while in **`Mihomo`** (Mac default, `RabbitHole`, and `Clash Mi`) **`VPN (БС) Авто`** uses strict-priority **`type: fallback`** (`30s` Mac / `45s` mobile / `60s` deep, `timeout: 3000ms`, `max-failed-times: 1`, ranking `XHTTP+Reality > alive WS > tls-fragment`) and serves as Tier 3 inside `VPN Авто`'s `25s` `type: fallback` (`Fast EU → Reserve → БС`) with automatic recovery.
- **`VPN (БС) Авто → VPS`** — 2-hop chain (`working БС transit → your personal VPS`, using multi-candidate `url-test` across `XHTTP+Reality` & `WS` `#1..#3` on Mac and Android Mihomo): lets your phone connect through carrier allowlist lockdowns while exiting from your personal static `VPS` IP for banks, streaming, and AI accounts.
- **`Звонки Авто` & `Звонки (БС)`** — 1-hop voice/video pool (`VPN Быстрый Авто → VPS → VPN Авто` without `Hysteria2`) placed above gaming and `UDP/443 REJECT`; when `БС` nodes exist, `sing-box` adds the 1-tap **`Звонки (БС)`** selector (`[Звонки Авто / VPN Авто, VPN (БС) Авто]`).
- Inside mobile route selectors, `БС` presets sit right beneath the primary options (`VPN Авто → VPS` → `VPN (БС) Авто → VPS` → `VPN Авто` → `VPN (БС) Авто`) for quick 1-tap switching.

### Gaming Netcode (`🎮 Games`: Real-IP & Raw Battle Ports)
Online multiplayer titles (`Mobile Legends`, `PUBG Mobile`, `Brawl Stars`, `Wild Rift`, `CoD Mobile`, `Roblox`, `Steam` / `CS2` / `Dota 2`) depend on consistent UDP NAT mappings and strict IP affinity between domain-based lobby servers and raw-IP battle servers:
- **Game domains (`MLBB` without TikTok `byteoversea.com` overlap) always bypass Fake-IP (`198.18.x.x`):** when `Games = DIRECT`, they resolve via `dns-local`/`system` for nearest-region matchmaking; when `Games` uses a VPN route, they resolve to real IPs over encrypted DoH.
- **Carved battle UDP/TCP ports** (`4001–4009`, `5000–5700`, `7000–7881`, `7883–8010`, `9000–9010`, `9443`, `9992`, `10003`, `20000–20002`, `27000–27250`, `30000–31000`, `3074`, `4380`, `9339`, `17000`, `17500` — excluding LiveKit `7882`, `5060–5061`, `5222–5223`, `5228–5230`, `5242–5243`, `5349`, `5432`, `6881–6999`) and Android `package_name` (plus Mac desktop processes) route to **`🎮 Игры`** above `STUN/DTLS` and `UDP/443 REJECT`. Ephemeral WebRTC (`49152–65535/udp`) uses **`Звонки Авто`**, while unmatched non-443 raw UDP (`1–49151`, `NETWORK,udp → 🎮 Игры`) before `MATCH` catches dynamic battle UDP ports on iOS without match↔lobby reconnect loops.
- Use **`DIRECT`** for unblocked games and single-hop static **`VPN Games`** (or `VPN Games Auto` on Mac, `tolerance: 150`) for region-blocked games — never a 2-hop `VPN Auto → VPS` chain.

### Multi-Subscription Deduplication & `Subscription-Userinfo`
Combines multiple provider URLs and deduplicates identical servers by full **12-tuple** (grouping servers by provider with `[Provider]` badges whenever 2+ subscriptions are active), parses `Subscription-Userinfo` for expiry/quota telemetry, and preserves `provider_cache.json` during outages.

### Clean Rule-Sets (`cli/rules_sync.py`)
Automated compiler producing clean `.mrs` / `.srs` / `.yaml` rule-sets (`ru-blocked`, **`ru-blocked-ip`**, `by-blocked`, `by-domains`, `az-blocked`, `az-domains`) with embedded offline baselines while stripping IP checkers (`ipify`, `2ip`) and domestic banks (`raschet.by`).

---

## Security, DNS & Clients

### Strict Lockdown Kill Switch (`com.apple/shytokryto` `pf` Anchor)
Isolated reference-counted macOS packet filter (`pfctl -E` / `pfctl -X`) that locks external traffic (`Blocked · Offline`) whenever VPN is OFF or drops while Kill Switch is ON, leaving only `localhost`, LAN/AirDrop, and DHCP open.

### `SecretsVault` (`AES-256-GCM`) & `127.0.0.1:9090` Bearer Auth
Encrypted local vault (`secrets.vault` + `vault.key` `0600`) keeping raw secrets out of `config_state.json` and eliminating Keychain ACL popups on ad-hoc builds. Local Clash API port `9090` enforces 256-bit `Authorization: Bearer` tokens and strict `http://127.0.0.1` CORS.

### DoH, Fake-IP (`198.18.0.0/15`) & `HTTPS/SVCB` Block
Instant `0 ms` virtual IP replies with domain names resolved over pinned encrypted DoH (`Control D` & `RethinkDNS`) inside the tunnel; `AAAA`, `HTTPS`, and `SVCB` queries return empty `NOERROR` so browsers cannot bypass `Fake-IP` via `ipv4hint`.

### `RabbitHole`, `Clash Mi` & `sing-box`
Three verified clients with 100% `shytokryto` parity: native **`RabbitHole`** (**Recommended** · authentic `Mihomo 1.19+` engine on iPhone, iPad, Mac & Android with zero manual config setup and 25s/3s `БС` automatic fallback), free cross-platform **`Clash Mi`** (ideal for standalone offline `.zip` backups without a VPS), and free official **`sing-box`** (`sing-box MT` / `SFA` — top pick for Apple TV, Android TV, and OpenWrt / Keenetic routers).

### TUN Stacks (`mips`, `system`, `gvisor`, `mixed`)
How the virtual `TUN` adapter handles TCP/UDP packet reassembly in user space:
- **`mips`** (*MetaCubeX mipstack*) — lightweight pure-Go network stack used for **`RabbitHole` and `Clash Mi` on iPhone / iPad (iOS / iPadOS)** (`mtu: 1280`) together with `excludeLocalNetworks` / `excludeDeviceCommunication` flags so iOS Wi‑Fi onboarding, DHCP, and AirDrop work cleanly without disconnecting VPN.
- **`system`** — native Apple network stack used by **`sing-box` on iOS (`SFI`)** (`mtu: 1400`, minimizing packet buffers under iOS's strict 50 MB RAM limit).
- **`gvisor`** — sandboxed userspace TCP/IP stack for **Android (phones & tablets) / TV** (`SFA`, Android `RabbitHole` / `Clash Mi`, `mtu: 1400`) avoiding non-root `VpnService` socket drops.
- **`mixed`** — desktop hybrid stack on **macOS** (`mtu: 1500` matching physical `en0` without WebRTC jumbo bufferbloat) used by both `mihomo` and `sing-box`.

### `AppUpdater` & Encrypted Backups (`PBKDF2-HMAC-SHA256`)
Built-in GitHub Releases self-updater (supporting public/private repos, `SHA256SUMS`, `codesign`, and Schema v2 migration) with zero tunnel downtime, paired with optional password-encrypted Mac backups (`AES-256-GCM`, 210k iterations).
