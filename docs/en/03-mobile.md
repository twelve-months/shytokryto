# Mobile Clients: RabbitHole, Clash Mi & sing-box

Each profile's **Client Setup** tab generates unique QR codes, HTTPS Remote Profiles (`/sub-<token>/mihomo-ios.yaml`, `/sub-<token>/mihomo.yaml`, `/sub-<token>/sing-box-ios.json`, and `/sub-<token>/sing-box.json`), and standalone offline exports for three fully supported clients running native **`Mihomo`** and **`sing-box`** cores — **`RabbitHole`**, **`Clash Mi`**, and **`sing-box`**.

For profiles set to `VPN Only · Subscriptions` (`vpn_only`), the generator **strictly strips every VPS IP, domain, and credential**, making it safe to share mobile profiles with family members.

### How `RU` / `BY` / `AZ` Rule-Sets Work Without a Personal VPS (`vpn_only`)

- **On Mac**, `cli/rules_sync.py` still runs 100% locally — fetching and compiling the exact same full `Re-filter` + `CitizenLab` + `geoip`/`geosite` rule-sets.
- **On Phone / TV via `Clash Mi .zip` (recommended without a VPS):** exporting `.zip` (`--local-rules`) bundles every full Mac-compiled `.mrs`/`.yaml` file directly inside `rules/` in the archive (refreshed whenever you re-export).
- **On Phone / Router via standalone `.yaml` (`RabbitHole`) & `.json` (`sing-box`):** without a VPS there is no 3h QR auto-update host; instead, the client downloads `category-ru` and `geoip-ru/by/az` directly from GitHub via `VPN Auto` and uses built-in `DOMAIN-SUFFIX` baselines (with curated `RU_DOMAINS` / `AZ_DOMAINS` / `BY_DOMAINS`) in place of VPS-hosted `*-blocked`/`*-domains` rule-sets.

## Mobile Profile Pipeline & Cache Resilience

```mermaid
flowchart TD
    Mac["Mac · shytokryto.app<br/>Profiles, multi-subs, rules, games, Forbid DIRECT & provider_cache.json"]:::accent -->|"SSH Sync (clientInstanceId)"| VPS["Personal VPS · shytokryto-subgen.timer (hourly OnCalendar=hourly, daily ≥20h rules gate)<br/>• Isolates multiple Macs (/etc/shytokryto/profiles/instance__id.json)<br/>• Emits sing-box-ios.json (system) & mihomo-ios.yaml (mips, mtu 1280, ≤14 comm. / 5 БС) + Android gvisor<br/>• Sends profile-title shytokryto-<slug>, profile-update-interval: 3, inline proxies, 3-tier DoH & Push/VoIP/Games Real-IP"]:::green
    VPS -->|"HTTPS · QR · Export"| Mobile["iPhone · iPad · Android · Apple TV · Android TV<br/>RabbitHole (Mihomo 1.19+, 25s/3s auto-BS) · Clash Mi (.zip / 25s auto-BS) · sing-box MT / SFA"]:::accent
```

## Recommended Client by Platform

| Device / OS | Primary Recommended Client | Backup / Specialized Option | Which Option in **Client Setup** |
| --- | --- | --- | --- |
| **iPhone / iPad** (`iOS / iPadOS 17+`) | **`RabbitHole`** *(native `Mihomo 1.19+`, zero setup, 25s auto-БС)* | **`sing-box MT`** *(OSS, 1-tap БС)* · **`Clash Mi`** *(offline `.zip` without VPS)* | **`iPhone / iPad (iOS)`** tab (`mihomo-ios.yaml` or `sing-box-ios.json`) |
| **Android** *(phones & tablets)* | **`RabbitHole`** or **`Clash Mi`** *(native `Mihomo`, 25s auto-БС)* | **`sing-box SFA`** *(GitHub APK — per-app games/`TorrServe` & strict Always-on Kill Switch)* | **`Android / macOS`** tab (`mihomo.yaml` or `sing-box.json`) |
| **Apple TV** (`tvOS 17+`) | **`sing-box MT`** *(1-step `Import from Nearby Device` from iPhone)* | **`Clash Mi`** *(where available on `tvOS`)* | **`sing-box`** card (`iOS / Apple TV`) |
| **Android TV / Google TV** | **`sing-box SFA`** *(universal GitHub APK for `TorrServe`/`AceStream`)* | **`Clash Mi`** *(convenient 25s auto-БС fallback)* | **`Android / TV / Routers`** tab (`sing-box.json` or `mihomo.yaml`) |
| **Windows / Linux / 2nd Mac** | **`Clash Mi`** *(or **`RabbitHole`** / **`sing-box MT`** on macOS)* | **`FlClashX`** or **`Clash Verge Rev`** *(from `MetaCubeX`)* | **`Android / TV / Desktop`** tab (`mihomo.yaml`, `.zip`, or `sing-box.json`) |
| **Routers** (`OpenWrt`, `Keenetic`, `Merlin`) | **`nikki`** / **`OpenClash`** (`mihomo`) or **`HomeProxy`** / **`podkop`** (`sing-box`) | **`ShellCrash`** / `Entware` | Standalone `.yaml` or `.json` (`gvisor`) |

## Client Compatibility Matrix

| Client | `shytokryto` Parity | Import Format in **Client Setup** | Notes |
| --- | --- | --- | --- |
| **`RabbitHole`** *(free, native `Mihomo 1.19+` core)* | **100% (`Recommended · Zero Setup`)** | **HTTPS YAML** QR (`mihomo-ios.yaml` / `mihomo.yaml`), `rabbithole://add/...`, or **`.yaml` file** | Clean native UI across iPhone, iPad, Mac & Android; never overrides our YAML (works straight from QR scan with zero `No Overwrite` setup); ~21 MB RAM footprint on iOS/iPadOS (well under Apple's 50 MB limit), smooth `LTE ↔ Wi‑Fi` handover, and 25s/3s 3-tier auto-fallback; only switch **`Ping → Apple`** instead of `Gstatic` in App Settings |
| **`Clash Mi`** *(free, OSS UI + `Mihomo` core)* | **100% (`25s Auto-БС · Offline .zip`)** | **HTTPS YAML** QR, `clashmi://`, or **`.zip` archive** | Cross-platform (iOS, Android, macOS, Windows, Linux); ideal when running without a VPS via standalone **`.zip`** (pre-sets `Built-in - No Overwrite`, `DNS Overwrite = OFF`, iOS `mips`/`1280` + Wi‑Fi exclusions); manual QR import on iOS requires setting those 3 options |
| **`sing-box MT` / `SFA`** *(official `sing-box`, free)* | **100% (iOS, Android, TV & Routers)** | `sing-box://` QR, `HTTPS JSON`, or offline `.json` | Reference open-source SagerNet client; top pick for **Apple TV**, **Android TV** (GitHub APK enables per-app `package_name` rules + strict `Always-on Kill Switch`), and **OpenWrt / Keenetic routers**; `БС` presets switch in 1 manual tap on phones |
| **`Everywhere Proxy` / `FlClashX` / `Clash Verge Rev`** *(optional `MetaCubeX` clients)* | **100% (verified native-core apps)** | Direct `HTTPS YAML` (`mihomo-ios.yaml`) / `HTTPS JSON` (`sing-box-ios.json`) | **`Everywhere Proxy`** (`iOS`/`iPadOS`/`macOS`, \$9.99) bundles native `mihomo`, `sing-box`, and `Xray` without rewriting configs (copy URLs from the `iOS` tab in **Client Setup**); **`FlClashX`** and **`Clash Verge Rev`** are verified `Mihomo` desktop/Android clients |
| **`Stash` / `Shadowrocket` / `Streisand` / `Karing` / `Amnezia` / `v2rayTun` / `Hiddify` / `Happ`** | **No / Risky (Not Recommended)** | Not recommended | **`Stash`** (\$5.99) uses a proprietary Swift engine instead of `Mihomo` (risking incompatibilities with `#VPN Авто` DoH syntax and `DST-PORT` port ranges); the others rewrite/strip nested `detour` chains, pinned DoH/`Fake-IP`, simultaneous direction groups, or `Forbid DIRECT` locks |

## Official Client Download Links

Verified official download links (matching the upstream [MetaCubeX Mihomo Client List](https://wiki.metacubex.one/en/startup/client/client/)):

- **`RabbitHole` (`Recommended` · Free Native UI + `Mihomo 1.19+`):**
  - iPhone, iPad & Mac: [RabbitHole on App Store](https://apps.apple.com/app/id6683309629) *(iOS / iPadOS 17+, macOS)*
  - Android (phones & tablets): [RabbitHole on Google Play](https://play.google.com/store/apps/details?id=com.rabbithole.RabbitHole)
- **`Clash Mi` (Free Cross-Platform `Mihomo` + Offline `.zip` Without VPS):**
  - Official Website: [clashmi.app](https://clashmi.app/)
  - Releases for all OS (`iOS`, `Android`, `macOS`, `Windows`, `Linux`): [KaringX/clashmi Releases](https://github.com/KaringX/clashmi/releases)
- **`sing-box` (Official SagerNet — Phones, Apple TV, Android TV & Routers):**
  - iPhone, iPad, Mac & Apple TV: [sing-box MT on App Store](https://apps.apple.com/app/id6785326793)
  - Android & Android TV: [sing-box on Google Play](https://play.google.com/store/apps/details?id=io.nekohasekai.sfa) and universal APKs on [GitHub Releases](https://github.com/SagerNet/sing-box/releases) *(prefer GitHub APK for `package_name` game/`TorrServe` isolation)*
  - macOS / Routers (`OpenWrt` `HomeProxy`, `Keenetic` Entware): [official SagerNet/sing-box Releases](https://github.com/SagerNet/sing-box/releases)
- **Additional Verified `MetaCubeX` Clients:**
  - `Everywhere Proxy` *(paid multi-core `mihomo` + `sing-box` + `Xray` on iPhone/iPad/Mac)*: [Everywhere Proxy on App Store](https://apps.apple.com/app/id6766003090) *(on iOS/iPadOS always copy direct `mihomo-ios.yaml` / `sing-box-ios.json` URLs from the `iOS` tab)*
  - `FlClashX` *(Windows / macOS / Linux / Android)*: [pluralplay/FlClashX Releases](https://github.com/pluralplay/FlClashX/releases)
  - `Clash Verge Rev` *(Windows / macOS / Linux)*: [clash-verge-rev/clash-verge-rev Releases](https://github.com/clash-verge-rev/clash-verge-rev/releases)

## Step-by-Step Setup on iPhone & iPad

Open the desired profile on Mac, open **Client Setup**, and unlock **Access** via Touch ID if locked:

### Option 1: `RabbitHole` (Recommended · iPhone, iPad, Android, macOS · 25s Auto-БС)
1. Install **`RabbitHole`** (App Store on iPhone/iPad/Mac, or Google Play on Android phones & tablets).
2. In **Client Setup → RabbitHole**, **always pick the `iPhone / iPad (iOS)` tab** (for the direct `/sub-<token>/mihomo-ios.yaml` URL tailored to Apple's `30 MB` Go / `50 MB` Jetsam memory limit — importing the full ~100-node `mihomo.yaml` on iOS can trigger **`NEVPNConnectionErrorDomain Code=12`** tunnel kills; pick **`Android / macOS`** for Android/Mac) and scan the QR code inside **`RabbitHole` → `+` → Scan QR Code** *(or open **`Link`** / import `.yaml` when running without a VPS)*. Server-side Caddy (`@mh_ios`) also matches `RabbitHole` / `ClashMi` / `Everywhere` iOS User-Agents and serves **`mihomo-ios.yaml`** (`stack: mips`, `mtu: 1280`, ≤ `14` commercial proxies incl. `5` `БС` slots, `log-level: error`, `find-process-mode: off`, `store-fake-ip: false`, `support-x25519mlkem768: true`, and 25s/3s 3-tier fallback `Fast EU → Reserve → БС`). *(If you scanned from the desktop tab before, delete that profile and re-scan the **`iPhone / iPad (iOS)`** QR.)*
3. **One quick setting check inside RabbitHole:**
   - **Settings → Ping:** switch from `Gstatic` to **`Apple`** *(or `http://captive.apple.com/hotspot-detect.html`)* so manual latency tests do not stall on throttled `gstatic.com` in RU.
   - **Settings → Auto-switch:** keep **OFF** *(so it never overrides our built-in 25s 3-tier fallback in YAML)*.
   - **Settings → Routing & Logs:** keep **Default**.
4. Toggle the profile ON under **Configs** and verify **Client Setup → Recommended Clients · Calls & Background** (keep **Connect on Demand** enabled on iOS/iPadOS; on Android set `Battery: Unrestricted` and OS `Private DNS: Off/Auto`).

### Option 2: `Clash Mi` (OSS · Offline `.zip` Without VPS, iOS, Android, TV & Desktop)
1. Install **`Clash Mi`** from the official links above (App Store / TestFlight on iOS or official Android APK).
2. **Required iPhone / iPad Settings (fixes YouTube/Instagram loading & iOS Wi‑Fi toggling while VPN is ON):**
   - **Easiest path (pre-configured `.zip`):** in **Client Setup → Clash Mi**, click **Export .zip → `iPhone / iPad (iOS · mips)`** (or `Android / TV (gvisor)`), AirDrop the `.zip` to your phone, and import via **Backup and Sync → Import** in `Clash Mi`. It creates `shytokryto-<slug>` in `Built-in - No Overwrite` mode, disables GUI DNS Overwrite (`dns.overwrite = false`), sets `Delay Test URL → captive.apple.com`, and configures `TUN` (`stack: mips`, `MTU 1280`, carving out `172.19.0.0/16`, **`excludeLocalNetworks`**, **`excludeDeviceCommunication`**, **`excludeCellularServices`**, **`excludeAPNs`**) so both DoH/YouTube and Wi‑Fi work smoothly.
   - **Manual QR / link path:**
     1. Select **`iPhone / iPad (iOS)`** (or `Android / TV / Desktop`) in the **Clash Mi** card, open **`Clash Mi` → `+` → Scan QR Code** — Caddy sets `profile-title: shytokryto-<slug>` automatically, and you select **`Core Overwrite → Built-in - No Overwrite`** when saving.
     2. Open **`Clash Mi` → Core Settings → Overwrite** and choose **`Built-in - No Overwrite`** *(critical: `Built-in Overwrite` overrides our DoH and moves Fake-IP to `172.19.0.1/16`, breaking traffic when LAN exclusions are enabled)*; check **`Core Settings → DNS → Overwrite = OFF`**; set **`App Settings → Delay Test URL`** to **`http://captive.apple.com/hotspot-detect.html`**.
     3. Open **`Clash Mi` → Core Settings → TUN**: keep **Overwrite = ON**, on **iOS** set **`Network stack → mips`**, **`MTU → 1280`**, and enable **`excludeLocalNetworks`**, **`excludeDeviceCommunication`**, **`excludeCellularServices`**, and **`excludeAPNs`** (without `excludeLocalNetworks`, iOS cannot finish Wi‑Fi DHCP while VPN is ON); on **Android** set **`gvisor`** and **`MTU 1400`**.
3. Top-down group order puts `БС` alternatives right near the top on both mobile and Mac: `VPN Авто → VPS` → `VPN (БС) Авто → VPS` → `VPN Авто` → `VPN (БС) Авто` → `VPS` → manual presets → `DIRECT`.
4. **Phone Settings (background & calls):** follow **Client Setup → Recommended Clients · Calls & Background**: keep **Connect on Demand** enabled on **iOS/iPadOS**; on **Android / HyperOS**, set `RabbitHole` / `Clash Mi` (and WhatsApp/Telegram) to **Battery: Unrestricted**, **Autostart**, lock 🔒 in recents, and keep OS `Private DNS` and `Wi‑Fi Assistant` **Off**.

### Option 3: `sing-box MT` (Alternative for iPhone, iPad, Android, Apple TV & Routers)
1. Install **`sing-box MT`** free from the App Store.
2. Before scanning a fresh QR code, **delete any stale/revoked profiles** (`Profiles` → swipe left) so old `/sub-.../` URLs do not linger.
3. Select **`iOS / Apple TV`** in **Client Setup → sing-box**, scan the QR code with the iOS Camera (or open **Export .json → `iPhone / iPad / Apple TV (iOS · SFI)`**, which builds lightweight `sing-box-ios.json` via `--mobile --ios` with `stack: system` and the ≤ 28 node cap, and send it to iPhone **Files** via AirDrop as an offline backup; for Android / TV / Routers use **`Android / TV / Routers (gvisor)`**). Supports all `12` protocols: `ShadowTLS` runs via `plugin: shadow-tls` in `RabbitHole`/`Clash Mi` and a detached `detour` helper in `sing-box`, while **UDP `Mieru`** runs natively on **`sing-box`** (Mihomo skips it via `mieru_udp` in skipped-node telemetry). When `БС` nodes exist, an extra **`Звонки (БС)`** (`Calls (WL)`) selector lets you switch **`Весь мир`**, **`Push`**, and **`Звонки (БС)`** to **`VPN (БС) Авто`** in 1 tap during carrier whitelists.
4. **First start before traveling:** tap `▶` on **Dashboard** once on Wi‑Fi and once on cellular LTE, test YouTube video playback, and tap `↻` once on the profile card. Every clean rule-set (`/sub-<token>/rules/*.srs`, hosted directly on your VPS with zero `raw.githubusercontent.com` dependency) caches locally on the phone, while TUN DNS `172.19.0.2`, DoH `Control D`/`RethinkDNS` (direct via `VPS` in `dual`), and `googlevideo.com` stay inside the encrypted tunnel.
5. **Tip when flying into Russia:** if **Diagnostics → «🇷🇺 RU» Node Redundancy** shows `0` or only `1` Russian node in your commercial subscription and that single Moscow node stalls inside RU networks (or triggers captchas in Russian banking/taxi apps), turning off `Forbid DIRECT` on `🇷🇺 RU` lets you switch `Россия → DIRECT` for Russian services while keeping `🌍 World` completely tunneled.
6. **iOS Leak Behavior (Honest Apple Platform Limits):** enabling **Settings → VPN → `(i)` next to `RabbitHole` / `sing-box` → Connect On Demand** tells iOS to auto-start the tunnel across Wi‑Fi/LTE changes. On standard (unsupervised) iOS/iPadOS devices, however, `Connect On Demand` is **not** a kernel Kill Switch:
   - manually switching the VPN off lets traffic exit via your ISP;
   - Apple system daemons (`APNs`, `iMessage`/`FaceTime` signaling, captive probes, carrier services) bypass user-space `NEPacketTunnelProvider` extensions by design;
   - extension restarts (under iOS's 50 MB memory cap) have no OS-level `pf` packet block.
   True kernel-enforced `Always-On` on iOS/iPadOS is only available in **Supervised Mode** (Apple Configurator / MDM), or when sitting behind a home router enforcing a gateway Kill Switch.

## Step-by-Step Setup on Android (Phones & Tablets · `Always-on VPN` + OS Kill Switch)

1. Install **`RabbitHole`** (from Google Play), **`Clash Mi`** (25s auto-`БС` or `.zip`), or official **`sing-box`** (`SFA-*-universal.apk` from `SagerNet/sing-box` — best if you need per-app `package_name` routing for games/`TorrServe` on Android phones or tablets).
2. Scan the QR code, paste the remote link, or import `.yaml` / `.json` / `.zip`, then start the tunnel (for `RabbitHole`, switch `Ping → Apple` in App Settings).
3. **True Android System Kill Switch (optional):** unlike standard iOS, Android ships real OS-level UID blocking (`netd`). Open **Android Settings → Network & internet → VPN → gear icon next to `RabbitHole` / `sing-box` / `Clash Mi`** and enable **Always-on VPN** + **Block connections without VPN**.
   - While enabled, Android blocks every app and browser completely even if the client is manually turned off or crashes.
   - Only narrow AOSP system probes (connectivity check, NTP, captive login, carrier `IMS/VoWiFi`) are exempt at OS level. Skip this step if strict lockdown is not required on that device.

## Calls Reliability (Telegram, WhatsApp, FaceTime, Discord, Zoom, Meet)

For instant incoming calls and reliable background push notifications across **both iOS and Android**, one unified mobile profile (`RabbitHole`, `Clash Mi`, `sing-box MT` / `SFA`) handles both platforms automatically — no per-OS rule splitting is needed:

- **Resilient Push Channel (`🔔 Push → VPN Auto` by default):** Apple APNs (`5223` plus subnets incl. EU `17.242.216.0/21`), Google FCM (`5228–5230`), Xiaomi/Huawei/Samsung/OPPO/Vivo Push, and WebPush, as well as Russian VK/RuStore push gateways (`vkpns.vk.com`, `vkpns.vk.ru`, `vkpns.rustore.ru`) and MAX (`oneme.ru`), receive real DNS answers (`reverse_mapping: true`, no Fake-IP), while Apple APNs CNAMEs (`*.courier-push-apple.com.akadns.net`, `*.push-apple.com.akadns.net`) and Google FCM hosts (`mtalk.google.com`, `mobile-gtalk.l.google.com` on `5228–5230`) are excluded from destination override in `Mihomo` `sniffer.skip-domain` and default to 1-hop `VPN Auto` so domestic ISP DPI never drops idle push sockets (still switchable to `DIRECT` in **Routes** anytime without rebuilding rules). In `sing-box`, whenever `БС` nodes exist, **`Звонки (БС)`** lets users switch messengers and push decryption onto **`VPN (БС) Авто`** in 1 tap.
- **Hidden 1-Hop TCP-First `Calls Auto` (`Звонки Авто`) & WebRTC Protection:**
  - Messenger & work call media (`WhatsApp` `:5222` + non-443 UDP `WHATSAPP_VOIP_CIDRS` leaving Instagram/Facebook `443` in `World`/`VPS`, `Telegram` `91.105.192.0/23`, `FaceTime`, `Slack Huddles` + `Chime`, `Meet`, `Zoom`, `Discord` media CIDRs, `Teams`, `Webex`, `Figma Audio`/`Miro`, `LiveKit 7881–7882`, `Signal`, `Viber`, `STUN/DTLS/TURNS`) use **`Звонки Авто`** (`VPN Быстрый Авто → direct VPS · Vision → VPN Авто` without UDP `Hysteria2`) placed above Gaming and `UDP/443 REJECT` — exact port & process rules live in [Architecture](01-architecture.md).
  - Ephemeral WebRTC UDP `49152–65535` binds to **`Звонки Авто`** above residual `1–49151` `NETWORK,udp → 🎮 Игры`, keeping domestic calls (`Yandex Telemost`, `SaluteJazz`, `VK`) on `Russia`. `RabbitHole` and `Clash Mi` enforce `udp: true`, `packet-encoding: xudp`, and `endpoint-independent-nat: true`.
  - In **Client Setup**, `164pt` QR matrices blur until hovering over the card with cursor auto-hiding (or stay always sharp via Settings).
- **IPv6 Defense, Split TUN Stacks (`system` / `gvisor`) & Torrents:** `TUN` rejects literal IPv6 call reflectors (`fdfe:dcba:9876::1/126` + `ip_version: 6 → reject`) pre-sniff, serves `system` (`sing-box-ios.json`) to iPhone `SFI` and `gvisor` (`mtu: 1400`) to Android `SFA`, and keeps your VPS host in `Real-IP DNS`. P2P/BitTorrent (`TorrServe`) binds exclusively to **`Торренты`** (`VPN Торренты Авто` / `VPN Торренты` / `REJECT` / `DIRECT`) — use **`SFA` APK from GitHub Releases** on Android/TV for full `package_name` capture.
- **Online Gaming (`MLBB`, `PUBG`, `Brawl Stars`, `Wild Rift`, `CoD Mobile`, `Roblox`, `Steam`):** game domains (excluding `byteoversea.com` TikTok CDN overlap) and battle ports (`4001–4009`, `5000–5700`, `7000–7881`, `7883–8010`, `9000–9010`, `27000–27250`, `30000–31000` — excluding LiveKit `7882` and VoIP/Push ports) use **Real-IP DNS** so lobby and match share one IP. Pick **`DIRECT`** for unblocked games or static 1-hop **`VPN Games`** (never 2-hop `VPN Auto → VPS`) for blocked titles. On Android when `RU = DIRECT`, `MAGNIT_REAL_IP_DOMAINS` + `exclude_package: ru.tander.magnit` apply automatically.
- **Required In-App & Phone Settings (Critical for Lock-Screen Ringing!):**
  1. **WhatsApp → Settings → Privacy → Advanced → Protect IP address in calls (`ON`):** enable on both iPhone and Android so incoming calls relay through the tunnel instead of timing out over P2P.
  2. **Telegram (Mobile & Mac):** across all devices set **Settings → Privacy and Security → Calls → Peer-to-Peer → Never** (on Russian cellular networks, TSPU frequently drops direct P2P UDP to peers; setting **Never** forces calls through Telegram reflectors over `Звонки Авто` + `xudp`), keep built-in `Data and Storage → Proxy` **OFF**, and allow **Local Network** on iOS for Telegram; on mobile (if **Use Less Data for Calls** appears near the bottom of **Data and Storage** in your app version), set it to **Never**. *(Work calls in `Slack Huddles`, `Google Meet`, `Zoom`, `Teams`, `Webex`, `Figma Audio`, and `Miro` work out of the box: boards stay on your VPS IP in World while WebRTC media uses 1-hop `Звонки Авто`.)*
  3. **Android Only (Prevents Background Push/Call Sleep):**
     - Set **Android Settings → Apps → `RabbitHole` / `Clash Mi` / `sing-box`, `WhatsApp`, `Telegram` → Battery** to **Unrestricted** (bypass Doze sleep).
     - Set **Android Settings → Network & internet → Private DNS** to **Off** or **Automatic** (running OS DoT alongside VPN breaks Real-IP Push and captive portal detection).
     - Verify **`Push Notifications (APNs / FCM)`** shows green in **Diagnostics** when running `Always-on VPN + Block connections without VPN`.
  4. **Poco / Xiaomi HyperOS — if incoming calls ring or arrive only when opening WhatsApp/Telegram without a heads-up banner:**
     - **Other Permissions (Critical on HyperOS):** open `Settings → Apps → Manage apps → [WhatsApp / Telegram] → Other permissions` and set **Always allow** for **Display pop-up windows while running in the background**, **Display pop-up window**, and **Show on Lock screen**.
     - **Floating & Call Notification Channels:** open `Settings → Notifications & status bar → Floating notifications` (enable for `WhatsApp` & `Telegram`), then inside `App info → Notifications` open the **Call notifications / Incoming calls** categories (High importance, **Floating notifications ON**, not Silent). Prefer **Notification style → Android** and turn **Notification cooldown** **Off**.
     - **Android 14/15 `USE_FULL_SCREEN_INTENT`:** under `Settings → Apps → Special app access → Full-screen notifications`, allow `WhatsApp` and `Telegram` (often reset after non-Play Store APK updates).
     - **Autostart, RAM Lock & Cleanup:** enable **Autostart**, **No restrictions** battery mode, and the **Recents padlock (🔒)** for `RabbitHole` / `Clash Mi` / `sing-box`, `WhatsApp`, and `Telegram`, and set `Security app → Boost speed → ⚙ → Lock device cache clearing` to **Never**.
     - **Conflicting Overlays & Wi‑Fi:** ensure `WhatsApp` / `Telegram` are not gated by **App Lock** or **Game Turbo**, check DND / smartwatch companion muting (Mi Fitness / Zepp), and turn **OFF** HyperOS **Wi-Fi Assistant / Dual-channel acceleration**.
     - **In-App & FCM Check:** enable **High priority notifications** in WhatsApp and **Keep-Alive Service / Background Connection** in Telegram; dial **`*#*#426#*#*`** in the Phone app to verify FCM push connection state.

## Preventing Network Drops on Wi-Fi ↔ Cellular, Sleep & Battery Limits

Unified mobile profiles keep long Push/VoIP sockets alive inside Apple's tight NetworkExtension memory cap (`30 MB` Go limit / `50 MB` Jetsam OOM, preventing **`NEVPNConnectionErrorDomain Code=12`**):

- **Tailored Memory & 3-Hour Updates:** iPhone `SFI` uses `stack: system` (`mtu: 1400`, ≤ `28` nodes), while `RabbitHole` / `Clash Mi` iOS uses `mips` (`mtu: 1280`, `find-process-mode: off`, `geodata-loader: memconservative`, up to `14` commercial proxies incl. `5` `БС` slots). Remote profiles refresh every `3` hours (`profile-update-interval: 3` backed by hourly VPS rebuilds), saving battery and avoiding unnecessary cellular socket drops.
- **Stable Timings & Real-IP Exceptions:** uses `tcp_keep_alive: 30s/10s`, 3-tier DoH (`Control D → RethinkDNS → dns-bs`), top-level 1-tap `БС` presets, and `interrupt_exist_connections: false` on auto-pools. `Dzen` and `Magnit` (incl. Android `exclude_package: ru.tander.magnit` when `RU = DIRECT`) use Real-IP without triggering VPN reconnects.

**Additional steps on iPhone:**
1. Tap **`↻`** inside `RabbitHole` / `Clash Mi` / `sing-box` to pull the latest profile, then toggle VPN Off → On once. In `sing-box`, open **Edit Profile → Auto Update** and turn **`Auto Update` Off** (or set **`180`** min = 3h instead of `60`m) to reduce `(packet-tunnel) reloading service` drops.
2. Open **iOS Settings → General → VPN & Device Management → VPN → ⓘ** next to the active profile and turn **Connect on Demand** ON.
3. In iOS **`sing-box`** app settings, keep **Ignore Memory Limit** **OFF**; if iPhone stays stuck on `LTE` instead of switching to `Wi‑Fi`, tap **`sing-box → Settings → Packet Tunnel → Reset`** and turn **Wi‑Fi Assist** OFF.

## Multiple Owner Macs on One VPS & Key Revocation

Several Macs belonging to the VPS owner (e.g., work + personal Macs) can safely share one VPS. Each Mac maintains its own `clientInstanceId` (excluded from backups) and isolates `/etc/shytokryto/profiles/<instanceId>__<profileId>.json` and `/var/www/shytokryto/sub-<token>/` folders (`root` SSH access in the **VPS** tab is strictly for the server owner's Macs).

- To sweep stale profiles left by a retired Mac, open **VPS → Clean Other Macs' Profiles on VPS** (`shytokryto vps clean-other-macs`).
- If a phone is lost or previously shared VPS configs must be invalidated immediately, click **VPS → Rotate VPS Access Keys** (`shytokryto vps rotate-keys`) to generate a new `VLESS UUID`, `Short ID`, and `Hysteria2` password across the VPS and this Mac.

## Gemini Live, YouTube Thumbnails, Instagram, Google Photos & Xiaomi Mi Home Reliability

- **Fast Static Thumbnails (`VPN Auto`) & Tiered HTTP/3 (`Gemini Live` / Meta / Media):** cookieless public image/cover/Universal Links CDNs (`ytimg.com`, `ggpht.com`, `app-site-association.cdn-apple.com`, `static.xx.fbcdn.net`, `jtvnw.net`, `pbs.twimg.com`, `cdn.discordapp.com`, `i.scdn.co`, `i.redd.it`, `githubassets.com`, `upload.wikimedia.org`, `mzstatic.com`) take 1-hop `VPN Auto` over HTTP/2 TCP; **Instagram**, **Meta/Facebook**, **Google Photos**, **LinkedIn**, and video streams stay on your dedicated **`VPS`** IP. On 2-hop chains, `UDP/443` stays open for **`Gemini Live`** and lightweight **`META_CONTROL_QUIC_DOMAINS`** (fixing 5s deep-link stalls while leaving heavy media on TCP), whereas direct 1-hop `VPS` unlocks full `HTTP/3` for Google Photos, Instagram, Maps & Drive (full list in [Architecture](01-architecture.md)). VPS Xray routes Meta DNS through **`Control D`** and all other upstream queries through **`RethinkDNS → Control D`**.
- **Xiaomi Mi Home:** LAN broadcast/multicast (`255.255.255.255/32`, `224.0.0.0/4`) goes `DIRECT`, `ot.io.mi.com` / `ott.io.mi.com` resolve via **Real-IP**, and cloud endpoints (`io.mi.com`, `mi-img.com`, `miot-spec.org`, `account.xiaomi.com`) use 1-hop `VPN Auto` anywhere.
- **1-Tap & Automatic Carrier `БС` Failover:** hard L3 IP-whitelists require `БС` relay nodes inside allowed networks/CDNs from your subscription (`VLESS + XHTTP + Reality` or `WebSocket + TLS` Domain Fronting, including hidden Xray/v2rayNG JSON-array payloads). The generator probes WS backends via TLS + WebSocket `101` (demoting `502`), ranks `XHTTP + Reality` first inside strict **`type: fallback`** **`VPN (БС) Авто`** (Tier 3 in Mihomo `VPN Авто`; isolated in `sing-box` with `dns-bs` fallback), and places **`VPN (БС) Авто → VPS`** and **`VPN (БС) Авто`** near the top of selectors.
- **After syncing VPS profiles:** turn VPN Off → tap **`↻`** → turn VPN On on mobile; on Android keep **`Google`** and **`Gemini`** battery at **`No restrictions`** (+ **`Background autostart`** on HyperOS), clear their **cache**, and disable **`Wi‑Fi Assistant`**.
