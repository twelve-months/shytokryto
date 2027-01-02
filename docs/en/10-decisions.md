# Architectural Decisions & Comparisons

This document records the core engineering tradeoffs behind `shytokryto`: why two headless engines are paired on Mac, why only specific mobile/Apple clients achieve 100% parity, why inverted anti-fraud routing beats generic split tunneling, why `rules_sync.py` filters public lists, and how local isolation protects secrets and traffic.

## System Design Overview

```mermaid
flowchart TD
    Root["shytokryto v0.1.5 Architecture (Schema v2)"]:::accent --> Eng["Dual Headless Engines on Mac<br/>mihomo 1.19+ (Primary · Vision/XHTTP) + sing-box 1.14+ (1-Click)"]:::green
    Root --> Mob["100% Parity Clients<br/>RabbitHole · Clash Mi · sing-box MT/SFA"]:::accent
    Root --> Rte["Inverted Anti-Fraud Routing<br/>Multi-Direction RU/BY/AZ + Forbid DIRECT"]:::green
    Root --> Rules["Clean Rule-Sets (rules_sync.py)<br/>Excludes IP checkers & domestic banks"]:::amber
    Root --> Sec["Security & Isolation<br/>SecretsVault · Bearer 9090 · pf Strict Lockdown · No-Logs"]:::red
```

---

## 1. Dual Headless Engines (`mihomo` + `sing-box`) vs. `Xray-core` & GUI Apps

| Option | Role in `shytokryto` | Strengths & Rationale | Tradeoff as a Single Core on Mac |
| --- | --- | --- | --- |
| **`mihomo` 1.19+** (`VLESS Reality Vision` `443/tcp` default / optional `XHTTP` `8443/tcp` + `Hysteria2` `443/udp`) | **Primary Engine** (`LaunchDaemon`) | Native 25s strict `type: fallback` (`Fast EU → Reserve → БС` & 4-tier `VPS`) + 20s Mac guard, `30s` `url-test` across `VPN Авто → VPS` & multi-candidate `VPN (БС) Авто → VPS` (`#1..#3`), strict `type: fallback` (`30s`/`45s`) on `VPN (БС) Авто` (`XHTTP+Reality > alive WS > tls-fragment`), selectable `Vision` or `XHTTP` (with post-quantum `X25519MLKEM768`), L7 `parse-pure-ip` sniffing, compiled `.mrs` rule-sets, native YAML for `RabbitHole`, `Clash Mi`, and routers | Keeping an independent `sing-box` stack preserves 1:1 JSON parity with mobile `SFA` and OpenWrt `HomeProxy` |
| **`sing-box` 1.14+** (`VLESS Reality Vision` `443/tcp` + `Hysteria2` `443/udp`) | **1-Click Secondary Engine** (Settings) | Native `detour` for `VPN → VPS`, `mixed` TUN & Android `SFA` `gvisor` TUN (`find_process: true`), compiled binary `.srs` rule-sets, 1:1 JSON parity with mobile `sing-box MT` / `SFA` | Lacks native 25s 3-tier `type: fallback` and omits `БС` from mobile `urltest` auto-pools when normal nodes exist |
| **`Xray-core`** (on VPS inside `3x-ui`) | **Server-Side Core Only** | Reference `Reality` (`Vision` + `XHTTP`) server implementation and clean `3x-ui` integration | Lacks macOS system-wide `TUN` + `Fake-IP` + multi-tier `detour` selectors on par with `sing-box`/`mihomo` |
| **Third-Party Mac GUI Clients** (ClashX, Nekoray, V2Box, etc.) | **Excluded** | Pre-built window | Unpredictable popups, overwritten DNS/TUN rules, no coordination with `pf` Kill Switch, and wasted idle memory |

**Decision:** Running `sing-box` and `mihomo` headlessly via root `LaunchDaemon` (`local.shytokryto.core`, woken via non-blocking FIFO `wakeup.pipe` with `0` idle forks) guarantees passwordless switching, resilience against protocol throttling, and consistent behavior across Mac, mobile, and routers.

---

## 2. Mobile & Apple Clients: `RabbitHole`, `Clash Mi` & `sing-box` vs. `Stash` & Mass Wrappers

| Client | Core | Cost & Platforms | `VPN → VPS`, `RU/BY/AZ` & `Forbid DIRECT` Parity | Decision & Reasoning |
| --- | --- | --- | --- | --- |
| **`RabbitHole`** | `mihomo` 1.19+ | **Free** · iPhone, iPad, macOS, Android *(phones & tablets)* | **100%** (direct `HTTPS YAML` QR, `rabbithole://add/...`, `.yaml`) | **Primary recommended mobile client (replaces `Stash`):** authentic `Mihomo` core, ultra-clean UI without mandatory `No Overwrite` overrides (~21 MB RAM on iOS/iPadOS, smooth LTE ↔ Wi‑Fi handover, 25s/3s auto-БС) |
| **`Clash Mi`** | `mihomo` 1.19+ | **Free, open-source UI** · iOS, Android, TV, macOS, Windows, Linux | **100%** (direct HTTPS YAML QR, `.yaml` & `.zip` backup) | **Cross-platform & offline `.zip` pick:** ships standalone pre-configured `.zip` backups without a VPS (`mips`/`1280` + `excludeLocalNetworks` + `DNS Overwrite = OFF` on iOS) and 25s native fallback |
| **`sing-box` (`sing-box MT` / `SFA`)** | `sing-box` | **Free** · iOS, iPadOS, macOS, tvOS, Android, Android TV | **100%** (identical JSON, QR Remote Profile & `.json`) | **Primary pick for Apple TV (`Import from Nearby Device`), Android TV & Routers** (plus GitHub APK `package_name` game/`TorrServe` capture and clean 1-tap `БС` backup on iPhone) |
| **`Stash`** | Proprietary Swift | Paid · iOS, iPadOS, macOS, tvOS | **Compatibility risks** (`#Proxy` DoH & `DST-PORT` ranges) | **Dropped in favor of free `RabbitHole`:** closed Swift engine that diverges from upstream `Mihomo` syntax on `#VPN Авто` `nameserver` routing and `DST-PORT` port ranges in gaming/VoIP `AND` rules |
| **`Shadowrocket`** | Proprietary | Paid · iOS | **No** (custom INI syntax) | Cannot consume `sing-box.json` or nested `mihomo.yaml` `detour` + `.srs` pipelines without manual rewrites |
| **`Streisand` / `v2rayTun`** | `Xray` / wrappers | Free/paid · iOS | **No** | Built around flat node lists; cannot enforce nested `detour` chains, simultaneous directions, or strict DoH/`Fake-IP` |
| **`Karing` / `Hiddify` / `Happ`** | Template wrappers | Free · iOS/Android | **No** | Overwrite imported `route` and `dns` sections with opinionated templates, breaking anti-fraud IP pinning |
| **`AmneziaVPN` (Self-Hosted VPS)** | `AmneziaWG` / `Xray` | Free · cross-platform | **No** | Designed for 1-hop `AmneziaWG` / `Xray` personal VPS setups with manual split-tunnel lists; lacks 2-hop `VPN → VPS` chains, 3-tier `БС` probing, and Schema v2 sync |

---

## 3. Inverted Anti-Fraud Routing + Multi-Direction + `Forbid DIRECT` vs. Generic VPNs

Generic VPNs route either "everything through one shared server" or "a small blacklist via VPN, everything else `DIRECT`". For banking, payment gateways, and geo-restricted AI/work tools, both approaches fail:

| Approach | Behavior on Unknown Domains / New CDNs | Real-IP Leak / Account Lockout Risk | Exit IP Seen by AI & Work SaaS |
| --- | --- | --- | --- |
| **Naive Blacklist VPN** *(direct by default)* | Any unlisted API or CDN subdomain leaks directly through your ISP | **High** — split location signals and ISP IP exposure | Inconsistent / leaks |
| **Generic Commercial VPN** *(all traffic to shared pool)* | Traffic lands on crowded datacenter VPN IPs | **High anti-fraud friction** — shared IP bans, endless CAPTCHAs; local banks break | Crowded shared VPN IP |
| **`zapret` / `ByeDPI` / `bypass-rkn-blocks`** *(local DPI desync without VPS)* | Tweaks TLS/SNI packets straight toward the destination server | **High exposure / fragile** — sites still see your real home ISP IP; fails on server-side geo-blocks (AI platforms, foreign SaaS) and breaks on TSPU updates | Home ISP IP exposed |
| **Free Public Proxy Config Aggregators** *(shared GitHub node bundles)* | Routes through unvetted public relay hosts | **Critical reliability & privacy risk** — public abused IPs (instant CAPTCHAs/bans), frequent daytime outages, zero operator privacy guarantees | Unpredictable public IPs |
| **Flat Xray-List Wrappers** *(simple bypass utilities like ПроБел / MyAppVPN)* | Basic single-server toggle + static RU domain exception | **No anti-fraud isolation** — no 2-hop `VPN → VPS`, no 3-tier `БС` failover, no Real-IP gaming/Push separation or P2P isolation | Single shared node IP |
| **`RoscomVPN Routing`** *(prebuilt Happ / INCY / Mihomo deeplinks & rulesets)* | Merges RU and BY into one `direct` pool, includes IP checkers (`ipify`, `2ip`) in `category-ru`, routes Yandex DNS (`77.88.8.8`) and torrents `DIRECT` | **No per-country or 2-hop control** — lacks `VPN → VPS`, `Forbid DIRECT`, `strictVpsIpLock`, 1-hop VoIP pooling, Real-IP gaming layers, and a system `pf` Kill Switch | Shared subscription node (checkers leak `DIRECT`) |
| **`AmneziaVPN` (Self-Hosted VPS · `AmneziaWG` / `Xray`)** | Connects directly to one personal VPS over 1-hop `AmneziaWG`/`Xray` with manual site/IP exception lists | **Direct VPS IP visible to home ISP; lacks anti-fraud isolation** — no 2-hop `VPN → VPS` detour, no 3-tier live `БС` failover pool, no `Forbid DIRECT` or isolated VoIP / Real-IP gaming / torrent layers | Personal VPS IP exposed directly to local ISP & DPI |
| **`Amnezia Premium`** *(paid subscription on shared Amnezia servers)* | Routes traffic through paid shared Amnezia servers inside its own closed app | **Single-provider lock-in & shared exit IPs** — no combining 2+ independent subs or 2-hop `VPN → VPS`, no split `RU/BY/AZ` `Forbid DIRECT`, no VoIP/gaming isolation, and no Mihomo/sing-box/OpenWrt exports | Shared commercial Amnezia server IPs |
| **`shytokryto` (Inverted Routing + `Forbid DIRECT` + `strictVpsIpLock`)** | All default traffic (`final`) routes via **`VPN Auto → VPS`**; simultaneous `RU`/`BY`/`AZ` pools hide `DIRECT` by default | **Zero** — VPS outages stop pinned categories rather than falling back to shared VPN/ISP IPs (protecting `Claude Code`, `ChatGPT`, `Antigravity` & banks from mid-session geo shifts); `pf` Strict Lockdown blocks VPN-off leaks | **Dedicated static IP of your personal VPS** hidden from your local ISP |

---

## 4. Clean Rule-Sets (`cli/rules_sync.py`) vs. Uncurated Public Blocklists

Raw community blocklists frequently contain traps that break diagnostics or domestic banking:

```mermaid
flowchart LR
    Raw["Upstream Sources<br/>Re-filter (domains + IP) · CitizenLab · sing-geoip/geosite (+ jsDelivr mirror)"] --> Filter["cli/rules_sync.py Sanitizer<br/>• Strips IP checkers (ipify, 2ip, ifconfig, browserleaks)<br/>• Strips domestic banks/ERIP (raschet.by, gov.by, belarusbank.by)<br/>• Merges expanded embedded offline baselines (RU/BY/AZ)"]:::accent
    Filter --> Out["Clean Desktop & VPS Rule-Sets<br/>Compiled .srs (sing-box) + .mrs/.yaml (mihomo)"]:::green
```

- **Why IP checkers (`ipify.org`, `2ip.ru`, `ifconfig.me`, `browserleaks.com`) are stripped:** some public `.ru` lists accidentally include `2ip.ru` or IP tools, causing leak tests to route differently from actual browsing. Stripping them guarantees IP checkers always measure your real active tunnel route.
- **Why domestic banks (`raschet.by`, `gov.by`, `nbrb.by`, `belarusbank.by`, `alfabank.by`, `priorbank.by`, `mtbank.by`) are stripped from `by-blocked`:** monitoring lists (`by.csv`) mix censorship probes with bank portals; separating `by-blocked` from `by-domains` prevents domestic payments from looping through foreign nodes.
- **IP blocklist (`ru-blocked-ip`), multi-source GeoIP & `cdn.jsdelivr.net` mirrors:** alongside domain lists, `cli/rules_sync.py` compiles `re-filter.{srs,mrs}` from `runetfreedom/russia-blocked-geoip` (placed above TCP `geoip-ru` to route blocked prefixes accurately without misrouting domestic services). Per-country `geoip-ru`, `geoip-by`, and `geoip-az` sets merge and collapse CIDRs **strictly per country** (never combining RU and BY) across `MaxMind GeoLite2`, `GeoFeed/Whois/ASN`, `DB-IP Lite`, and RU Yandex ASNs, falling back safely to official `SagerNet`/`MetaCubeX` binaries offline or when compilers are absent; when `raw.githubusercontent.com` is throttled, `_http_fetch` falls back automatically to `cdn.jsdelivr.net`.
- **Offline Baselines & Rule-Set Delivery Without a VPS (`vpn_only`):** expanded built-in baseline lists (`RU_BLOCKED_BASELINE`, `BY_DOMAINS_BASELINE`, `BY_BLOCKED_BASELINE`, `AZ_DOMAINS_BASELINE`, `AZ_BLOCKED_BASELINE`) ensure clean offline startups even without GitHub access (while user-selectable UI/CLI directions stay strictly `RU`, `BY`, `AZ`). **On Mac**, `cli/rules_sync.py` always runs 100% locally regardless of VPS presence (compiling full `.srs`/`.mrs`/`.yaml` lists). **On mobile/TV without a VPS (`vpn_only`)**, `Clash Mi .zip` (`--local-rules`) bundles all full compiled `.mrs`/`.yaml` lists directly under `rules/` inside the archive, whereas standalone `.yaml`/`.json` exports fetch `category-ru` and `geoip-ru/by/az` from GitHub via `VPN Auto` and embed built-in `DOMAIN-SUFFIX` baselines in place of VPS-hosted `/sub-<token>/rules/*` (without 3h QR auto-updates).

---

## 5. Security Architecture (`SecretsVault`, Bearer `9090`, `pf` Kill Switch, VPS No-Logs)

| Security Boundary | Chosen Architecture | Rejected Alternative | Rationale |
| --- | --- | --- | --- |
| **Secret Storage** | `SecretsVault` (`AES-256-GCM` `secrets.vault`, 256-bit `vault.key` `0600` in `~/.config/shytokryto/`, `secrets_runtime.json` `0600`) | macOS Keychain for ad-hoc binaries or plaintext `config_state.json` | Rebuilding ad-hoc signed `.app` bundles changes CDHash and triggers constant Keychain ACL popups; meanwhile `config_state.json` never stores plaintext secrets |
| **Local Clash API (`127.0.0.1:9090`) & Mobile `mixed-port` Closure** | 256-bit `Authorization: Bearer <clashApiSecret>` + strict CORS (`http://127.0.0.1`, `allow_private_network: false`) on desktop; unauthenticated `mixed-port: 7890` and Clash API omitted on mobile `mihomo` / `sing-box` profiles | Unauthenticated `127.0.0.1:9090` (`CORS: *`) or open `mixed-port: 7890` on mobile | On desktop, prevents web pages or CSRF/DNS-rebinding scripts from inspecting or switching routes; on phones, prevents third-party apps or WebViews from probing localhost SOCKS5 ports |
| **System Kill Switch** | Isolated `pfctl -a com.apple/shytokryto` anchor with `pfctl -E`/`-X` refcounting & Strict Lockdown | Global `pfctl -f` / `pfctl -d` or bash `sleep` polling | Never resets Apple's system firewall or breaks Docker/OrbStack/AirDrop; `0%` idle CPU (~50 ms `route -n monitor` response) and fail-closed `Blocked · Offline` when VPN is off |
| **VPS Logging Policy** | **No-Logs by default** (`Caddy output discard`, `Xray loglevel: none`, `journald volatile 1h`) + temporary `1/3/7/30d` toggle | Default disk access logs for Caddy & Xray | Eliminates client IP/domain trails on the rented server and prevents disk exhaustion |
| **Reality SNI Masquerading (`Self-SNI` & `8444/tcp`)** | Own `DNS Only` `A` domain + Caddy Let's Encrypt OR curated TLS 1.3 hosts (`www.microsoft.com`, `dl.google.com`) + optional ordered `8444/tcp` fallback | Using `*.vercel.app` / `*.netlify.app` PaaS subdomains or Cloudflare orange-cloud proxy | PaaS subdomains terminate TLS on shared CDN edges; dedicated Self-SNI or curated targets ensure clean TLS 1.3 handshakes and jitter-free ordered failover |
| **Mac-to-VPS SSH Control** | Serialized queue + OpenSSH `ControlMaster=auto` (`ControlPersist=45s`) + single `rc=255` retry | Uncoordinated concurrent SSH invocations or disabling `ufw limit 22/tcp` | Keeps brute-force protection armed on port 22 while eliminating connection-rate drops across rapid UI/CLI operations |
