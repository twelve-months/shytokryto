# Choosing a VPN Provider & Combining Subscriptions

In `shytokryto`, commercial VPN subscriptions serve two roles: as an **encrypted transit hop** hiding your personal VPS IP from your local ISP (`VPN Auto → VPS`), and as **regional exit pools** (`🇷🇺 RU`, `🇧🇾 BY`, `🇦🇿 AZ`) or low-latency **gaming relays** (`🎮 Games`).

## How Multi-Subscriptions Work Inside `shytokryto`

```mermaid
flowchart TD
    Subs["Global Subscriptions in VPN Subscriptions<br/>Provider A + Provider B + Backup Links"]:::accent --> Filter["Per-Profile Subscription Selection<br/>& Subscription-Userinfo Quota / Expiry Checks"]
    Filter --> Cache["Offline Safeguard (provider_cache.json)<br/>Protects VPS if a provider blocks datacenter IPs"]
    Cache --> Dedup["Full 12-Tuple Deduplication (Round-Robin)<br/>• TCP Transit Pool to VPS (EU / Nearby · No UDP Gaming)<br/>• Regional RU / BY / AZ Pools<br/>• Gaming (incl. Hysteria2/GAMING) & Sleeping БС (WS/CDN) Pools"]:::green
```

---

## Compatible Subscription Formats

| Format / Characteristic | Support | Why It Matters in `shytokryto` |
| --- | --- | --- |
| **Any Standard Format (10 protocols: `Clash YAML`, `VLESS`/`XHTTP`, `Trojan`, `Hysteria2`, `TUIC`, `Shadowsocks`, `VMess`, `AnyTLS`, `WireGuard`/`AmneziaWG`, `SOCKS5`, `HTTP`, JSON/`base64`)** | **100%** | Universal normalization parses every format (including Remnawave panels via standard `x-hwid` headers), extracts hidden Xray `БС`/`WL` nodes, preserves `ws-opts.headers.Host`/`alpn` & `amnezia-wg-option` (in `mihomo`), strips stub placeholders, and embeds normalized configs into `sing-box` (`WireGuard` via `endpoints[]`) and `mihomo` with zero UA node loss |
| **Proprietary app-only VPNs** *(closed login apps, OpenVPN-only `.ovpn`, custom protocols without YAML/URI/JSON feeds)* | **Incompatible** | Cannot plug into nested `detour` (`VPN → VPS`), simultaneous `RU/BY/AZ` pools, shared `Fake-IP`, or Strict Lockdown `pf` Kill Switch (`WireGuard`/`AWG` configs with standard YAML/`wireguard://` feeds are supported) |
| **Plain unencrypted `HTTP/SOCKS` proxies** | **Not recommended** | Easily fingerprinted by DPI and provides no transport encryption to the entry hop |

---

## Selection Criteria

1. **Nearby & European Transit Locations (`DE`, `NL`, `CH`, `FI`, `IT`, `SK`, `SE`):**
   - For the `VPN Auto → VPS` chain, total latency equals `Mac → Transit Node` + `Transit Node → VPS`.
   - Look for providers with fast, uncrowded EU locations geographically close to your personal server.
2. **Regional Nodes (`🇷🇺 RU`, `🇧🇾 BY`, `🇦🇿 AZ`) When Living or Traveling Abroad:**
   - If you enable `RU`, `BY`, or `AZ` directions in profile parameters with **`Forbid DIRECT`** enabled, verify that at least one active subscription includes live nodes in those countries.
   - While `Forbid DIRECT` is ON and zero regional nodes are available, domestic domains stay safely blocked instead of leaking over your foreign ISP.
3. **Provider Redundancy & Mobile Balancing (2+ Subscriptions):**
   - Add two or more independent providers under **VPN Subscriptions** and enable them per profile.
   - `shytokryto` merges all enabled links (embedding universal normalized inline `proxies:` into `mihomo.yaml`/`mihomo-ios.yaml` so even providers that strip `Whitelist2` under `User-Agent: clash.meta` keep 100% of their nodes), deduplicates overlapping endpoints by full **12-tuple** (including `ws-opts.headers.Host`), round-robin balances providers inside compact mobile pools (`VPN Быстрый Авто`, `VPN Резерв Авто` [`8` slots Android `mihomo`, `4` Android `sing-box`, `2` `SFI` iOS, `1` `mihomo-ios`], `VPN Авто → VPS`, `Звонки Авто`, and iOS `mihomo-ios.yaml`), groups UI dropdowns by provider with `[Provider]` pills, and lets **`VPN РФ Авто` (`tolerance: 50`)** pick clean fast RU exits when a Russian WAF (such as ServicePipe on `cian.ru` / `cian.site`) blocks one provider's datacenter IP.
   - Stacking two or more providers (e.g., fast `DE`/`NL` nodes from one provider alongside `Whitelist2`/RU/P2P nodes from another) automatically gives every fallback tier (`Fast EU → Reserve → БС` & `Torrents`) combined redundancy without extra profiles.
4. **Datacenter IP Blocking Workaround (`provider_cache.json`):**
   - Some subscription panels block fetch requests originating from VPS hosting IPs (`shytokryto-subgen.timer`).
   - Your Mac automatically pushes cached subscription payloads (`provider_cache.json`) to your VPS over SSH whenever you refresh or edit rules (retaining cached `_supplementary_wl` entries if a transient fetch fails), keeping mobile profiles (`RabbitHole`, `Clash Mi`, `sing-box`) up to date. Automatic subscription refresh (every 6h) can be toggled in **Settings**.
5. **Mobile Carrier Whitelist (`БС`) Failover (Provider-Agnostic):**
   - Hard L3 IP-whitelists on carrier routers (packet filters by `dst_ip`) cannot be bypassed directly to a foreign VPS — bypass relies on `БС` relays inside allowed IPs or CDNs from your subscription (`VLESS + XHTTP/splithttp + Reality` with `x-padding-bytes`, or `VLESS`/`Trojan + WebSocket + TLS` Domain Fronting marked `Whitelist`/`БС`/`WL`/`Обход`).
   - `subgen` probes WS `БС` backends via TLS + WebSocket `101` (demoting `502` hosts), extracts hidden Xray/v2rayNG JSON-array or URI relays with `_supplementary_wl` caching, ranks `XHTTP + Reality` first inside strict **`type: fallback`** **`VPN (БС) Авто`** (`30s` Mac / `45s` mobile, Tier 3 inside `VPN Авто`; up to `5` `БС` nodes on iOS), and puts **`VPN (БС) Авто → VPS`** and **`VPN (БС) Авто`** near the top (`sing-box` adds **`dns-bs`** DoH fallback and keeps `БС` outside normal `urltest` pools, plus a 1-tap **`Звонки (БС)`** call selector).
   - If another provider uses RU whitelist SNIs over Reality (`sber.ru`, `rzd.ru`, `x5.ru`, `max.ru`, `yandex.ru`), round-robin balancing combines both techniques in one profile. Subscriptions without `БС` nodes omit `VPN (БС) Авто`.
6. **UDP Gaming Isolation (`Hysteria2` / `TUIC` / `GAMING`) & P2P Ban Protection (`🧲 Torrents` + `VPN Torrents Auto`):**
   - `VPN Быстрый Авто`, `VPN Резерв Авто`, `VPN Авто → VPS`, and `Звонки Авто` restrict selection to TCP exits (`exclude-type: "hysteria2|tuic"` in `mihomo.yaml`) so YouTube/Instagram never stall on 2-hop UDP. `GAMING` nodes remain selectable under **`🎮 Games`** (`VPN Games Auto` on Mac & **`VPN Games`**) and **`VPN Manual`**.
   - **BitTorrent / P2P strictly via `Torrent`/`P2P` nodes (6 layers):** `Torrent`/`P2P` nodes stay excluded from non-torrent groups, and BitTorrent/DHT traffic is captured across 6 layers (`protocol: ["bittorrent"]`, trackers, ports `6881–6999`/`8621`/`51413`, desktop processes, and Android/TV `package_name` for `TorrServe`/`Flud`/`LibreTorrent`/`uTorrent`/`AceStream`/`Zona`/`Stremio` — prefer GitHub `SFA` APK on Android) into **`🧲 Torrents`** (`VPN Torrents Auto`, static **`VPN Torrents`**, fail-closed **`REJECT`** at `0` P2P nodes, or deliberate **`DIRECT`**). Inactive stubs (`⚠️ Подписка неактивна ⚠️`) and unsupported/engine-specific entries increment `skippedNodes`/`skippedReasons` in UI and `diag`.

---

## Recommended Stack & Tested Compatibility

`shytokryto` is completely portable for any new user from a clean install — zero hardcoded IPs, domains, or provider lock-in:

| Deployment Model | Best For | How It Works Out of the Box |
| --- | --- | --- |
| **VPN Only (`1–2+` subscriptions, no VPS)** | Quick start without renting a server or domain | Onboarding automatically configures `vpn_only` mode: split directions (`RU`/`BY`/`AZ`), `Fake-IP`/DoH, strict Mac `pf` Kill Switch, offline mobile exports (`.zip`/`.yaml`/`.json`), and 1-tap `БС` bypass work immediately |
| **VPS Only (dedicated server, no commercial subs)** | Single dedicated static IP with zero third-party VPN subs | All provisioning scripts are bundled right inside `shytokryto.dmg`: 1-click setup of a clean `Ubuntu 22.04+` or `Debian 12+` (Ubuntu 24.04 / Debian 12 recommended) server over SSH from the welcome wizard (`Vision` `443/tcp`, `XHTTP` `8443/tcp`, `Hysteria2` `443/udp`, `Self-SNI` + Caddy + `3x-ui 3.12+`) |
| **Dual: 2 Independent Subscriptions + Personal VPS** *(Recommended)* | Maximum uptime under ISP filtering & strict anti-fraud | Two providers back each other up (e.g., fast `DE`/`NL` exits alongside alternative `Whitelist2`/`БС`/`RU`/P2P nodes with 25s 3-tier auto-fallback and round-robin balancing), while your VPS anchors a dedicated IP (`strictVpsIpLock`) and rebuilds HTTPS QR mobile profiles hourly (`3h` client refresh) |

### Tested Real-World Matrix

- **Desktop & Server:** macOS Sequoia / Tahoe (15+) (`mihomo 1.19+` default + `sing-box 1.14+`, `pf` Kill Switch, `LuLu`), Ubuntu 22.04+ / Debian 12+ VPS (`3x-ui 3.12+`, `Caddy`, `Hysteria2`, No-Logs mode).
- **Mobile, TV & Routers:** iPhone / iPad (`RabbitHole`, `Clash Mi`, `sing-box MT`), Android phones & tablets including Xiaomi HyperOS (`RabbitHole`, `Clash Mi`, `sing-box SFA` GitHub APK for `package_name` routing of games/`TorrServe`/`ru.zen.android`), Apple TV, Android TV, OpenWrt & Keenetic.
- **Verified Subscription Formats & Stacks:** all 10 supported protocols via `Clash YAML`, `VLESS` (incl. `XHTTP`), `Trojan`, `Hysteria2`, `TUIC`, `Shadowsocks`, `VMess`, `AnyTLS`, `WireGuard`/`AmneziaWG`, `SOCKS5`, `HTTP`, JSON/`base64`, and `Remnawave` panels (battle-tested in production with dual-provider stacks such as **BlancVPN + LibertyVPN** paired with a personal VPS, as well as standalone `vpn_only` profiles). Keeping **2 independent providers** is recommended for carrier-blocking redundancy and clean `RU`/`P2P` fallbacks.

> **Why free public proxy aggregators should not be your primary route:** shared free proxy lists from public GitHub repos suffer rapid IP reputation exhaustion, daytime dropouts, and zero server privacy guarantees. If you ever want an experimental external `XHTTP` / `WS` / `БС` feed, you can add its URL manually under **VPN Subscriptions**, but daily drivers should always rely on trusted paid providers and/or a dedicated personal VPS.

> **Tip (and how `RU` / `BY` / `AZ` rule-sets work without a VPS):** Even without a personal VPS, you can run any profile in **`VPN Only · Subscriptions` (`vpn_only`)** mode (all VPS credentials are stripped from generated configs). **On Mac**, local `cli/rules_sync.py` still compiles the full `Re-filter` (domains + `ru-blocked-ip` IPs) + `CitizenLab` + `geoip`/`geosite` lists without a VPS (with automatic `cdn.jsdelivr.net` mirror fallback if GitHub Raw is throttled). **On mobile or TV without a VPS:** **`Clash Mi .zip`** exports bundle all full Mac-compiled `.mrs`/`.yaml` lists directly inside the archive (recommended without a VPS for full rule-sets), while standalone **`.yaml`** (`RabbitHole`) and **`.json`** (`sing-box`) exports pull `category-ru` and `geoip-ru/by/az` from GitHub via `VPN Auto` and substitute expanded embedded domain baselines. However, for online banking, streaming platforms, work/cloud accounts, and region-sensitive AI subscriptions (`Claude Code`, `ChatGPT`, `Antigravity`), pairing **2+ Independent Subscriptions + Personal Dedicated-IP VPS** provides strong anti-fraud stability.
