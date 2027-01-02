# Architecture, Operating Modes & DNS

`shytokryto` (Schema v2) runs completely headless without third-party GUI windows, combining a system TUN daemon, an isolated macOS `pf` firewall anchor, an encrypted secret vault, a hardened VPS stack, and per-profile outputs for mobile devices and routers.

## Packet Routing & Fake-IP Flow

```mermaid
flowchart TD
    Apps["macOS / iOS / Android / TV Apps<br/>Browsers · Terminal · Games · Banking (per-app find_process)"]:::accent --> TUN["Virtual TUN Interface · 172.19.0.1 · mixed (Mac) / mips (RabbitHole &amp; Clash Mi iOS, mtu 1280) / system (SFI) / gvisor (Android)<br/>• DNS Fake-IP (198.18.0.0/15): reverse_mapping + store_dns + IPv6 / 172.19.0.0/30 reject before ip_is_private<br/>• 3-tier DoH inside tunnel: Control D (VPN Auto) → RethinkDNS (VPS in dual) → dns-bs (VPN (БС) Авто in sing-box)<br/>• Real-IP (no Fake-IP): Push, VoIP, Games (MLBB/Steam + battle ports), Dzen, Magnit (+ Android exclude_package), MIIO, DIRECT, LAN"]
    TUN --> Custom["⭐ Other Rules<br/>Highest-priority user overrides"]
    TUN --> Torrents["🧲 Torrents<br/>Strictly VPN Торренты Авто / VPN Торренты (P2P), REJECT, or DIRECT (never VPS/VPN Auto)"]
    TUN --> Push["🔔 Push<br/>Apple APNs, Google FCM, OEM & WebPush (VPN Auto by default)"]
    TUN --> Games["🎮 Games<br/>Real-IP DNS + raw battle UDP/TCP ports (DIRECT for unblocked / 1-hop VPN Games for blocked)"]
    TUN --> Zone["🏛 VPS Country (e.g. DE)<br/>Domestic portals & banks → 1-hop VPS"]:::green
    TUN --> Split["🏠 Directions RU / BY / AZ<br/>Simultaneous split pools (Forbid DIRECT = ON)"]
    TUN --> World["🌍 World<br/>Default external traffic (final)"]:::accent
    World -->|"2-hop chain (Gemini Live & Meta API H3)"| Hop["Multi-Sub TCP Transit Pool (Anti-Correlated Round-Robin · No UDP Gaming)<br/>Fast EU (DE/NL/CH/FI/SE) → Reserve → Sleeping БС (XHTTP + Reality / WS)"]
    World -->|"1-hop HTTP/2 static CDN"| FastCDN["VPN Auto (1-hop)<br/>ytimg · ggpht · fbcdn static · Apple AASA · jtvnw · twimg · discord · scdn · redd · wikimedia · mzstatic"]
    Zone -->|"1-hop VPS (full media QUIC)"| VPS["Personal VPS · Vision 443 / XHTTP 8443 / Hysteria2 443/udp<br/>Clean static IP · RethinkDNS DoH (Meta/FB/IG → Control D) · No-Logs"]:::green
    Hop -->|detour| VPS
```

## Headless Routing Engines

- **Primary Engine (Default) — `mihomo` 1.19+:** runs under root daemon `local.shytokryto.core` (`/var/db/shytokryto/ctl/desired.json` and non-blocking FIFO `wakeup.pipe` with `0` idle forks; `cli/apply.py` skips reloads when generated configs are byte-identical).
  - **TUN Stacks & Caps:** desktop runs `stack: mixed` (`mtu: 1500`, `find-process-mode: always`), iOS `mihomo-ios.yaml` (`--mobile --ios`) runs `stack: mips` (`mtu: 1280`, `find-process-mode: off`, `geodata-loader: memconservative`, up to `14` commercial proxies incl. `5` `БС` slots), and Android/TV runs `stack: gvisor` (`mtu: 1400`, `find-process-mode: always`). All targets enforce `log-level: error` and `store-fake-ip: false`.
  - **12 Protocols & Inline Normalization:** parses `vless` (incl. `xudp` and `xhttp`/`splithttp`), `trojan`, `hysteria2`, `tuic`, `ss` (incl. `plugin: shadow-tls`), `vmess`, `anytls`, `wireguard` (`amnezia-wg-option` in `mihomo`, `endpoints[]` in `sing-box 1.14+`), `socks5`, `http`, `shadowtls` (`v1/v2/v3` wrapper for `ss`/`vmess`, skipping unwrapped relays as `shadowtls_no_inner`), and `mieru` (`TCP`/`UDP`, `port`/`port-range`; UDP Mieru skips via `mieru_udp` on Mihomo). All servers embed directly under `proxies:` (avoiding `User-Agent` node loss), track `skippedNodes`, `skippedReasons`, and `engineSkipped` without exposing URIs, and fail closed to `proxies: ["REJECT"]` at `0` nodes in `vpn_only`.
  - **Pools, Failover & L7 Sniffing:** `VPN Авто` uses strict 3-tier `type: fallback` (`Fast EU → Reserve → БС`, `25s`/`3000ms`), `VPS` uses 4-tier (`Primary → Fallback SNI 8444/tcp → VPN Авто → VPS → VPN (БС) Авто → VPS`), `VPN Авто → VPS` and `VPN (БС) Авто → VPS` run `url-test` (`30s`, `tolerance: 100`), `VPN (БС) Авто` enforces `type: fallback` (`30s` Mac / `45s` mobile, `XHTTP+Reality > alive WS > tls-fragment`), and `VPN Быстрый Авто` restricts to EU exits (`DE > NL > CH` + `BE/DK/NO/HU/ES/IE/SE`) while isolating `KZ`/`TR`/`AE`/`RO`/`BG` in `VPN Резерв Авто`. Enables `direct-nameserver-follow-policy: true`, stale `198.18.x.x` recovery (`parse-pure-ip: true`, `override-destination: true`), and `skip-domain` entries for Apple APNs (`+.push.apple.com`, `+.courier-push-apple.com.akadns.net`, `+.push-apple.com.akadns.net`), Google FCM (`mtalk.google.com`, `mtalk4.google.com`, `mtalk-staging.google.com`, `mtalk-dev.google.com`, `mobile-gtalk.l.google.com`, `mtalk.l.google.com`), `Mijia Cloud`, and `cloudflare-ech.com`.
- **Secondary Engine — `sing-box` 1.14+:** 1-click switch in Settings building `sing-box.json` and `sing-box-ios.json` (`--mobile --ios`, `stack: system`, `28`-node cap under iOS 50 MB RAM, pruning unused `shadowtls` helper outbounds).
  - **Isolation, DNS & Media:** enforces `log.level: "error"`, `cache_file.store_fakeip: false`, pre-sniff IPv6 reject `fdfe:dcba:9876::1/126`, 3-tier client DoH (`Control D → RethinkDNS → dns-bs`, `default_domain_resolver: dns-local`), and VPS Xray DoH (`Control D` scoped to Meta incl. `fb.watch`/`fb.gg`/`instagr.am`/`ig.me`/`m.me`/`meta.com`, `RethinkDNS → Control D` otherwise, `Control D` on Hysteria2). Static cookieless media CDNs (`STATIC_MEDIA_CDN_DOMAINS`: `ytimg`, `ggpht`, `fbcdn`, `jtvnw`, `twimg`, `discordapp`, `scdn`, `redd`, `wikimedia`, `mzstatic`) use 1-hop HTTP/2 via `VPN Auto`, while `Gemini Live` and `META_CONTROL_QUIC_DOMAINS` bypass `UDP/443 QUIC REJECT` (full `VPS_QUIC_EXEMPT_DOMAINS` unlocks on direct 1-hop `VPS`; `vpn_only` keeps `QUIC REJECT` highest). Runs both TCP and UDP `Mieru`.
- **Modular Helpers & Chaos Validation (`tests/`):** shared sandbox/IO/SSH utilities live in `cli/_common.py` and `vps/vps_ops.py`; `build.py --check` validates 12-protocol parsers, desktop/Android/iOS configs under `sing-box check` and `mihomo -t`, sandboxed CLI/MCP gates, and unprivileged userspace `mihomo` failover stress tests.
- **Local Proxy & Locked Controller API:** desktop runs `127.0.0.1:7890` and Clash API `127.0.0.1:9090` (256-bit Bearer + `http://127.0.0.1` CORS). All mobile Android/iOS profiles disable `mixed-port: 7890` and Clash API completely.
- **Push, Calls & Unified Mobile Profile (iOS + Android):**
  - **Push (`🔔 Push → VPN Auto`):** Apple APNs (`5223`, incl. EU `17.242.216.0/21` & `akadns.net` CNAMEs), Google FCM (`5228–5230`, `mtalk.*`), VK/RuStore (`vkpns.*`), MAX (`oneme.ru`), OEM Push, and WebPush use Real-IP DNS and bypass `mihomo` destination sniffing.
  - **VoIP & WebRTC (`Звонки Авто` & `Звонки (БС)`):** international calls (`WhatsApp` :5222 + non-443 UDP `WHATSAPP_VOIP_CIDRS`, `Telegram` `91.105.192.0/23`, `FaceTime`, `Slack Huddles` + `Chime`, `Meet`, `Zoom`, `Discord` media CIDRs, `Teams`, `Webex`, `Figma Audio`/`Miro`, `LiveKit 7881–7882`, `Signal`, `Viber`, `STUN/DTLS/TURNS`) use the hidden 1-hop TCP-first pool `Звонки Авто` above gaming and `UDP/443 REJECT`. In `sing-box`, whenever `БС` nodes exist, the 1-tap **`Звонки (БС)`** selector (`[Звонки Авто / VPN Авто, VPN (БС) Авто]`) lets callers switch immediately. Ephemeral WebRTC `49152–65535/udp` binds to `Звонки Авто` above residual `1–49151` `NETWORK,udp → 🎮 Игры`; domestic calls (`Yandex Telemost`, `SaluteJazz`, `VK`) use `Russia`.
  - **Anti-Correlation, Games & iOS Limits:** `VPN Быстрый Авто`, `VPN Авто → VPS`, and `Звонки Авто` diversify entry IPs and countries; `Hysteria2`/`TUIC` stay outside TCP auto-pools in `VPN Games`/`VPN Manual`, `P2P` stays inside `🧲 Torrents`, and game domains (`MLBB`, `Steam`, etc.) + battle ports (`4001–4009`, `5000–5700`, `7000–7881`, `7883–8010`, `9000–9010`, `27000–27250`, `30000–31000`) use Real-IP DNS without `Fake-IP`. **Diagnostics** verifies `RFC 8484` DoH, `UDP STUN`, `Push (APNs / FCM)`, and `skippedNodes`.

## Three Operating Modes (Per Profile)

Each `RoutingProfile` independently sets its operating mode in **Parameters**:

| Mode | Path | Purpose & Zero-Leak Guarantee |
| --- | --- | --- |
| `Dual · VPN + VPS` (`dual`) | Multi-Sub VPN + Personal VPS | ISP never sees your VPS IP, while AI/banking/SaaS platforms always see your dedicated static VPS IP |
| `VPS Only · Self-Hosted` (`vps_only`) | Personal VPS | Direct encrypted connection to your own server without commercial VPN subscriptions |
| `VPN Only · Subscriptions` (`vpn_only`) | VPN Subscriptions Only | Strictly **strips all VPS IPs, domains, and credentials** from desktop & mobile configs; enforces fail-closed `reject` if 0 nodes load |

## Multi-Profile, Multi-Subscription & Simultaneous Directions (Schema v2)

1. **Independent Profiles (`profiles`):** stored in `config_state.json` (at least 1 profile is always preserved). `activeProfileId` controls your live Mac tunnel while `selectedProfileId` lets you edit or export another profile without disrupting traffic. Deleting a profile immediately revokes its `/var/www/shytokryto/sub-<token>` directory on VPS over SSH; when multiple Macs share one VPS, each Mac namespaces its configs under `/etc/shytokryto/profiles/<clientInstanceId>__<profileId>.json` so Macs never overwrite or delete one another's tokens.
2. **Combined Subscriptions (`subscriptions`):** maintain multiple commercial providers globally and select which ones feed each profile. `subgen` deduplicates overlapping servers by full **12-tuple** `(type, server, port, uuid/password, flow, servername, sni, public-key, short-id, network, path/serviceName, ws-host)`, balances mobile pools across active providers, and tracks quota/expiry via `Subscription-Userinfo`.
3. **Simultaneous Directions (`RU`, `BY`, `AZ`) & `Forbid DIRECT`:**
   - Enable any combination of country directions (`🇷🇺 RU`, `🇧🇾 BY`, `🇦🇿 AZ`) concurrently inside the same profile.
   - Each enabled direction has a **`Forbid DIRECT`** toggle (**ON by default**), removing `DIRECT` from route selectors, desktop configs, and mobile profiles to prevent accidental ISP leaks (disabling it requires explicit confirmation).
4. **Clean Rule-Sets (`cli/rules_sync.py`) & Curated Domains (`vps/shytokryto-subgen.py`):**
   - `cli/rules_sync.py` compiles `.mrs`, `.srs`, and `.yaml` lists for `ru-blocked`, `ru-blocked-ip` (`runetfreedom/russia-blocked-geoip` `re-filter.{srs,mrs}` above TCP `geoip-ru`, with automatic `cdn.jsdelivr.net` mirror fallback when `raw.githubusercontent.com` is throttled), `by-blocked`, `by-domains`, `az-blocked`, `az-domains`, `geoip-*`, `geosite-ru`, and mirrored `category-ru`, while `vps/shytokryto-subgen.py` maintains curated `RU_DOMAINS` (domestic e-commerce CDNs `dns-shop.com`, `diginetica.net`, `retailrocket.net` and non-`.ru` RF banking/delivery/cloud domains `vtbglobalperspectives.com`, `sber.world`, `tilda.cc`, `kinescope.io`, `samokat.tech`, `dodopizza.info`, `maxim.taxi`, `drivee.com`, `whoosh.bike`, `taxsee.com`, `taxsee.pro`, `wheely.com`, `taxovichkoff.com`, `magnit.tech`, `magnit.com`, `magnit.app`, `magnit.delivery`, `yandexcloud.net`, `terratraf.io`, `mradx.net`, full VK ecosystem domains `vk-apps.com`, `mvk.com`, `vkpay.com`, `vkuserlive.net`, `vkuserphoto.net`, `vk.audio`, `my.com`), expanded `BY_DOMAINS`/`BY_DOMAINS_BASELINE` (~65 BY banking, ERIP, gov & telecom domains), and expanded `AZ_DOMAINS`/`AZ_DOMAINS_BASELINE` (~80 AZ banking, fintech, telecom, retail & media domains such as `birmarket.az`, `ozio.az`, `arazmarket.az`, `umico.az`, `m10.az`, `baku.ws`, etc.) with `VK_AD_BLOCK_DOMAINS = []` (no partial VK `REJECT`). User-selectable directions remain strictly `RU`, `BY`, and `AZ`.
   - `cli/rules_sync.py` strips IP checkers (`ipify.org`, `2ip.ru`, `browserleaks.com`) and domestic Belarusian banking/ERIP sites (`raschet.by`, `gov.by`, `belarusbank.by`) from blocklists, isolates `.ru`/`.su`/`.xn--p1ai` and local TLDs/country-safe exclusions in CitizenLab (`by-blocked` / `az-blocked`), and ships embedded offline baselines so booting without network never fails.
   - **How `RU` / `BY` / `AZ` Rule-Sets Work With vs. Without a VPS (`vpn_only`):**
     - **Mac (with or without VPS):** `cli/rules_sync.py` runs 100% locally, compiling full sanitized `Re-filter` + `CitizenLab` + `geoip`/`geosite` `.srs`/`.mrs`/`.yaml` lists into `~/Library/Application Support/shytokryto/rules/` (and syncing them to `/var/db/shytokryto/ctl/rules/`).
     - **Mobile / TV / Routers with a VPS:** the VPS runs `shytokryto-rules-sync.py` daily (inside the hourly timer via `>=72000s` gate) and serves all compiled `.srs`/`.mrs`/`.yaml` lists from `/sub-<token>/rules/*` alongside 3h auto-updating QR subscriptions.
     - **Mobile / TV / Routers without a VPS (`vpn_only`):** without a VPS QR host, two offline options apply:
       - **`Clash Mi .zip` archive (`--local-rules`, recommended without VPS):** bundles every full Mac-compiled `.mrs`/`.yaml` list inside `rules/` in the `.zip` (full `Re-filter` + `CitizenLab` + `geoip`, refreshed whenever you re-export the archive).
       - **Standalone `.yaml` (`RabbitHole`, `Clash Mi`, routers) & `.json` (`sing-box`):** fetch `category-ru` and `geoip-ru/by/az` directly from GitHub (`MetaCubeX/meta-rules-dat` / `SagerNet/sing-geosite` + `sing-geoip`) via `VPN Auto`, while substituting embedded inline `DOMAIN-SUFFIX` baselines (`RU_BLOCKED_DOMAINS`/`BY_BLOCKED_DOMAINS`/`AZ_BLOCKED_DOMAINS` + full `RU_DOMAINS`/`BY_DOMAINS`/`AZ_DOMAINS`) for custom server-hosted `*-blocked`/`*-domains` rule-sets.

## Canonical Categories & Route Tags

- **Categories:** `🌍 World` (`final`, including blocked `.ru`/`.su` sites and Telegram MTProto CIDRs), enabled directions (`🇷🇺 RU`, `🇧🇾 BY`, `🇦🇿 AZ`), active VPS country (e.g. `🇩🇪 DE`), `🎮 Games`, `🔔 Push` (APNs/FCM), `🧲 Torrents` (`VPN Torrents Auto` / `VPN Torrents` / `REJECT` / `DIRECT`), and `⭐ Other Rules`.
- **Canonical Route Tags:** internal tags `VPS`, `VPS (Hysteria2)`, `Звонки Авто`, `VPN Авто → VPS`, `VPN (БС) Авто → VPS`, `VPN Ручной → VPS`, `VPN Авто (VPS)`, `VPN (БС) Авто`, `VPN Игры Авто`, `VPN Торренты Авто`, `VPN РФ Авто`, `VPN РБ Авто`, `VPN АЗ Авто` map to clean UI labels `VPS DE · Vision`, `VPS DE · Hysteria2`, `VPN Auto → VPS DE · Vision`, `VPN (БС) Auto → VPS DE · Vision`, `VPN Manual → VPS DE · Vision`, `VPN Auto (VPS DE)`, `VPN Auto`, `VPN (БС) Auto`, `VPN Games Auto`, `VPN Torrents Auto`, `VPN Manual`, `VPN Games`, `VPN Torrents`, `VPN Russia Auto` / `VPN Russia`, `VPN Belarus Auto` / `VPN Belarus`, `VPN Azerbaijan Auto` / `VPN Azerbaijan`, `Block (REJECT)`, and `DIRECT` (US servers display concisely as `🇺🇸 USA`; on mobile/iOS `VPN Games Auto` is omitted to stay inside the 50 MB RAM budget and `Games` uses `VPN Auto`).

## Resilience & Strict VPS IP Anti-Fraud Decision Tree

```mermaid
flowchart TD
    Fail{"Failure on VPN Auto → VPS Chain"} -->|"Personal VPS Unreachable"| Lock["Strict Anti-Fraud Stop · IP Lock<br/>Traffic NEVER leaks to shared VPN IP and NEVER falls back to DIRECT"]:::red
    Fail -->|"Personal VPS Reachable"| Check{"Any Healthy Transit Node in Subscriptions?"}:::accent
    Check -->|"Yes"| Swap["Seamless Transit Hop Swap (Fast EU → Reserve → БС)<br/>Your exit VPS IP stays 100% identical"]:::green
    Check -->|"All Transits Down"| DirectProxy["Direct Fallback via Your VPS (or Hysteria2)<br/>Automatically restores double chain once subscriptions recover"]:::accent
```

## Traffic Visibility Matrix

| Route | Local ISP | Subscription Provider | Target Service |
| --- | --- | --- | --- |
| `VPN Auto → VPS` (Chain) | Encrypted stream to transit VPN | Sees your ISP IP, NOT target sites | Sees your dedicated VPS IP |
| `VPS` / `VPS (Hysteria2)` | Encrypted TLS 1.3 / QUIC to your domain | Not involved | Sees your dedicated VPS IP |
| Subscription Node (`VPN Auto`, `VPN RU`) | Encrypted stream to VPN node | Sees your ISP IP and target domains | Sees shared VPN IP (`USA`, `Germany`, etc.) |
| `DIRECT` | Unencrypted tunnel bypass | Not involved | Sees your real ISP IP |
