# Apple TV, Android TV, Routers & Mac Migration

Streaming boxes, Smart TVs, and home routers consume the exact same per-profile outputs from **Client Setup** (`sing-box.json` and `mihomo.yaml`), keeping category ordering, anti-fraud VPS IP locking, and clean rule-sets in sync.

## Apple TV (tvOS 17+)

1. Install **`sing-box MT`** free from the Apple TV App Store (or **`Clash Mi`** if running `mihomo.yaml`).
2. Easiest transfer: open `sing-box` on Apple TV, select **Import from Nearby Device**, and bring your iPhone close with the profile already loaded (or paste the per-profile HTTPS `sing-box.json` / `mihomo.yaml` URL via the Apple TV Remote app).
3. Start the tunnel on the Apple TV Dashboard.

## Android TV & Google TV

1. Install official **`Clash Mi`** (great for `mihomo.yaml` with 25s auto-fallback) or **`sing-box`** (**prefer the official APK `SFA-*-universal.apk`** or `SFA-*-arm64-v8a.apk` / `armeabi-v7a.apk` from [GitHub Releases](https://github.com/SagerNet/sing-box/releases) — unlike Google Play, GitHub builds include `QUERY_ALL_PACKAGES` so `package_name` / `package_name_regex` rules capture `TorrServe`, `Flud`, `LibreTorrent`, `uTorrent`, `AceStream`, and encrypted MSE/PE peers completely without Shizuku or Root; ignore `sing-box_*_linux_*.apk` and `*_openwrt_*.apk` packages, which are for Linux/OpenWrt).
2. Import via per-profile HTTPS URL, QR code, or offline `.json` from **Client Setup** on Mac, then start the tunnel and enable launch on boot. If you run `TorrServe`, `Flud`, `LibreTorrent`, `uTorrent`, `AceStream`, or `Stremio` on Android or Android TV, keep the **`Торренты`** group on **`VPN Торренты Авто`** / **`VPN Торренты`** (P2P nodes) or switch it to **`DIRECT`** for direct home ISP playback (defaults safely to `REJECT` when 0 P2P nodes exist), and use the **GitHub Releases `SFA` APK** on Android/TV devices for complete leak-free package matching.

## Routers: Which Package & Profile Format to Use

Because `shytokryto` builds complete configs for both **`mihomo` (primary default on Mac · `.yaml` / HTTPS URL in Client Setup)** and **`sing-box` (`.json` / HTTPS URL)**, you can run either core on your router:

| Router Platform & Package | Which `shytokryto` Profile to Use | Double-Chain & Multi-Direction Support |
| --- | --- | --- |
| **OpenWrt / Padavan / Asuswrt-Merlin:** [`nikki`](https://github.com/nikkinikki-org/OpenWrt-nikki) (`MihomoTProxy`), [`OpenClash`](https://github.com/vernesong/OpenClash), or [`ShellCrash`](https://github.com/juewuy/ShellCrash) *(`mihomo` core)* | Remote URL `/sub-<token>/mihomo.yaml` or `mihomo.yaml` | **Full** (`Vision`, optional `XHTTP`, `Hysteria2`, 25s 3-tier auto-fallback) |
| **OpenWrt:** [`HomeProxy`](https://github.com/immortalwrt/homeproxy), [`PassWall2`](https://github.com/xiaorouji/openwrt-passwall2), or [`podkop`](https://github.com/itdoginfo/podkop) *(`sing-box` core)* | Remote URL `/sub-<token>/sing-box.json` or offline `.json` for Android/TV/Routers (`gvisor`) from the `sing-box` card | **Full** (`Vision`, `Hysteria2`, `Fake-IP`, simultaneous `RU`/`BY`/`AZ`, `Forbid DIRECT`) |
| **Keenetic ([Entware](https://help.keenetic.com/)):** [`sing-box`](https://github.com/SagerNet/sing-box) or `mihomo` / `ShellCrash` | `sing-box.json` or `mihomo.yaml` | **Full** + per-device policies in the Keenetic Web UI |
| **Linux Router / Raspberry Pi / x86 Gateway (`nftables` TProxy):** `sing-box` or `mihomo` | `sing-box.json` or `mihomo.yaml` | **Full** (subnet-wide `tproxy` / `tun`) |
| **Keenetic (Entware):** `XKeen` (`Xray-core`) | Manual `VLESS` keys from **VPS** tab only | **Partial:** `Xray` cannot parse `sing-box`/`mihomo` profiles or sync categories |
| **MikroTik / Low-RAM Routers (BGP `bird` + `antifilter`)** | Classic L3 prefix tunnel | **Limited:** IP-only routing without SNI/`Fake-IP`; cannot bypass DPI throttling or AI geo-blocks |

> **Avoid Double Tunneling & Optional Router Kill Switch:**
> - When running a VPN on your home router for Smart TVs and consoles, assign your **Mac, iPhone, and Android** MAC addresses to the router's **Direct (No VPN)** policy so their built-in `shytokryto` / `sing-box` tunnels preserve full MTU and single-hop latency.
> - **Router Kill Switch (optional):** if you want zero leaks for LAN devices behind the router when the VPN drops, block `LAN → WAN` forwarding outside `tun` in **OpenWrt** (`HomeProxy` / `PassWall2` / `nikki`) and disable fallback-to-WAN on your **Keenetic** VPN policy. If strict lockdown is not required on that router, simply skip this step.

## Recommended Routers (512 MB – 1 GB+ RAM)

### GL.iNet Flint 2 (GL-MT6000)

![GL.iNet Flint 2 (GL-MT6000)](../images/gl-flint2.jpg)

Quad-core 2.0 GHz ARM, 1 GB RAM, dual 2.5G ports, and OpenWrt Wi‑Fi 6. Sustains `350–500+ Mbps` on `VLESS Reality` and `Hysteria2` with `HomeProxy` (`sing-box`) or `nikki` (`mihomo`).

### Keenetic Hopper & Ultra (KN-3810 / KN-1811)

![Keenetic Hopper](../images/keenetic-hopper.png)

Runs `sing-box` and `mihomo` via Entware on USB storage with intuitive per-device routing policies in the Keenetic web UI.

### Cudy WR3000S & Travel Cudy TR3000

![Cudy WR3000S](../images/cudy-wr3000s.jpg)

Clean OpenWrt 24.10+ (ARM64). The compact USB‑C powered Cudy TR3000 is ideal for hotels and travel.

## Connecting Another Computer (macOS, Windows, Linux) Without `shytokryto.app`

To run a full profile on a second computer or a family member's laptop without installing `shytokryto.app`, use any supported client from **Client Setup**:

- **`Clash Mi`** (free · **Windows, Linux, macOS**) — import the HTTPS `/sub-<token>/mihomo.yaml` URL (auto-updates every `3h`; hourly VPS rebuild) or a standalone `.zip` archive (works even without a personal VPS).
- **`RabbitHole`** (free · **macOS** via App Store & **Android** via Google Play) — clean native `Mihomo 1.19+` client importing via `rabbithole://add/...`, `HTTPS YAML`, or `.yaml`.
- **`sing-box MT`** (free · **macOS** via App Store) — import via QR, `sing-box://` / `HTTPS JSON` URL, or standalone `.json`.
- **`FlClashX` / `Clash Verge Rev`** (free `MetaCubeX` OSS clients · **Windows, Linux, macOS**) — import via `HTTPS YAML` or `.yaml`.

Configs from **Client Setup** already bundle `TUN` (`mixed` `mtu: 1500` on Mac, `mips` `mtu: 1280` in `mihomo-ios.yaml` for `RabbitHole` / `Clash Mi` iOS, `system` `mtu: 1400` in `sing-box-ios.json` for `SFI` under 50 MB RAM, and `gvisor` + `mtu: 1400` with `find_process: true`/`find-process-mode: always` in Android/TV/Router exports), TUN loopback reject (`172.19.0.0/30` and IPv6 `reject` before `ip_is_private`), `Fake-IP` (`reverse_mapping` + `store_dns`), 3-tier DoH (`Control D` via `VPN Auto` → `RethinkDNS` directly via `VPS` in `dual` → `dns-bs` via `VPN (БС) Авто` in `sing-box`) + `direct-nameserver-follow-policy: true` in `mihomo`, local `.srs`/`.mrs` rule-sets, Real-IP DNS for custom `DIRECT` rules, all gaming domains (plus carved battle ports `7000–7881`, `7883–8010` & unmatched `1–49151` `NETWORK,udp → 🎮 Игры` before `MATCH` below `49152–65535/udp → Звонки Авто`), `DZEN_DOMAINS`, `MAGNIT_REAL_IP_DOMAINS`, non-foreign Self-SNI VPS & subscription hosts, resilient Push (`🔔 Push → VPN Auto` by default), 1-hop static CDN `STATIC_MEDIA_CDN_DOMAINS` (`ytimg.com`, `ggpht.com`, `static.xx.fbcdn.net`, Twitch `static-cdn.jtvnw.net`, X `pbs.twimg.com`, Discord `cdn.discordapp.com`, Spotify `i.scdn.co`, Reddit `i.redd.it`, GitHub/Wikimedia/Apple static → `VPN Auto`, while keeping Instagram/Meta (`facebook.net`, `fb.com`, `fb.me`), Google Photos, LinkedIn, and video streams on `VPS`), Real-IP STUN messenger & work call rules (`WhatsApp 5222` + non-443 UDP `WHATSAPP_VOIP_CIDRS`, `Slack Huddles` + `99.77.128.0/18` + `22466/udp`, `Google Meet`, `Yandex Telemost`, `SaluteJazz`, `Telegram` + macOS `CallsMediaHelper`, `FaceTime` incl. `16393–16402`, `Discord 66.22.192.0/18` voice CIDRs, `Figma Audio`/`Miro`/`Teams`/`Webex` UDP, `LiveKit` `7881–7882`/`Agora`/`Whereby`, plus TCP-only `geoip-ru/by/az`), browser HTTP/3 `UDP/443` QUIC suppression (allowing `Gemini Live` over 2-hop chains and full media QUIC — Google Photos, Instagram, Maps, Drive — on direct 1-hop `VPS`), isolated BitTorrent routing (**`🧲 Torrents`** → `VPN Torrents Auto` / `VPN Torrents` / `REJECT` / `DIRECT`), split categories, and `Forbid DIRECT` locks. Keep three important points in mind:

1. **Leak Defense / Kill Switch (Full Path or Optional Skip):**
   - *If you do not need strict leak blocking* on the second desktop — simply flip the tunnel switch inside `Clash Mi` / `RabbitHole` / `sing-box` and use the app normally (`TUN` captures traffic while active).
   - *If you want complete zero-leak protection* (even when the client is off or restarting): on a **second Mac**, add **LuLu Firewall** + launch at login; on **Windows**, enable `TUN` and configure **Windows Firewall / Simplewall** to allow outbound traffic only via the tunnel adapter; on **Linux**, enforce equivalent `nftables` / `ufw` rules around `tun` — and manually install the 3 browser extensions (`Spoof Timezone`, `WebRTC Leak Prevent`, `uBlock Origin Lite`).
2. **Isolating your personal VPS:** when sharing with acquaintances, create a separate profile in **`VPN Only · Subscriptions` (`vpn_only`)** mode so all personal VPS IPs, domains, and keys are stripped; when sharing VPS access with family, create a dedicated profile so deleting it revokes `/sub-<token>/` immediately.
3. **Multiple Owner Macs Sharing One VPS & Backup Portability:** `root` SSH access in the **VPS** tab is strictly intended for the server owner's own Macs. Each Mac generates a local `instance.id` (never exported into backups) and isolates VPS files under `/etc/shytokryto/profiles/<instanceId>__<profileId>.json`. Backup restore normalizes home-relative `sshKeyPath` (`~/...`) and adapts `~/.ssh/config` aliases automatically. Retired Macs can be pruned from the server via **VPS → Clean Other Macs' Profiles on VPS**, and resetting/uninstalling a Mac revokes only that Mac's synced profiles while leaving the VPS untouched.

## Honest Cross-Platform Kill Switch Comparison

| Platform | Protection Level | Behavior When VPN Drops or Is Turned Off | Caveats / OS Exemptions |
| --- | --- | --- | --- |
| **macOS + `shytokryto.app`** | **100% Kernel Strict Lockdown (`pf`)** | Isolated anchor `com.apple/shytokryto` blocks all external traffic whenever `utun` is absent (even when VPN is turned off manually) | Only `lo0`, LAN/AirDrop, and DHCP pass; pure `DIRECT` requires **Turn Off All** |
| **Routers (`OpenWrt` / `Keenetic` / `Linux`)** | **100% Gateway Firewall (`nftables` / `iptables`)** | Blocks `LAN → WAN` forwarding outside `tun` and disables WAN fallback | Protects every LAN device (including unsupervised iPhones & Apple TVs) from ISP leaks |
| **Android (`Always-on + Block without VPN`)** | **OS-Level (`netd` UID Lockdown)** | Android blocks all user apps and browsers even when `RabbitHole` / `sing-box` / `Clash Mi` is toggled off or crashes | Only narrow AOSP OS probes (captive/connectivity, NTP) and carrier `IMS/VoWiFi` bypass at OS level |
| **iOS / iPadOS / tvOS *(Unsupervised)*** | **Reconnect Only (`Connect On Demand`), NOT Hard Kill Switch** | Auto-restarts tunnel across network changes; turning VPN off manually restores direct ISP traffic | Apple `APNs`/signaling and `50 MB` Network Extension restarts bypass packet blocking; true kernel `Always-On` requires **Supervised / MDM** |
| **Android TV / Google TV** | **App TUN + ADB** *(hidden in TV UI)* | Android TV Settings hide lockdown switches; strict lockdown requires ADB (`always_on_vpn_app` + `always_on_vpn_lockdown`) | Running behind a Kill-Switch router is strongly preferred for TVs and consoles |
| **Windows / Linux / 2nd Mac *(without `shytokryto.app`)*** | **OS Firewall Dependent** | `Clash Mi` / `sing-box` captures `TUN` traffic only while active | Strict drop/boot lockdown requires OS firewall rules (`Simplewall` / `Windows Firewall`, `nftables` / `ufw`, or installing `shytokryto.app` / `LuLu` on a 2nd Mac) |

## Full Backup, Mac Reset & Clean Uninstall

Backup export and restore live as two dedicated rows in global **Settings** (and in the CLI):

1. **Export (`Settings → Export` or `shytokryto backup export <path> [--password <pw>]`, Touch ID-guarded in GUI):**
   - Bundles all Schema v2 profiles, subscriptions, all `SecretsVault` credentials, VPS config, rules, games, and global app settings (theme, language, launch-window behavior, notification levels) into `.shytokryto.json`.
   - Supports optional **password encryption** via `AES-256-GCM` + `PBKDF2-HMAC-SHA256` (`210,000` iterations) in both the GUI and CLI for safe transfer over cloud storage or messengers.
2. **Import (`Settings → Import`, Welcome Wizard, or `shytokryto backup import <path> [--password <pw>]`):**
   - Automatically detects encrypted envelopes, prompts for the password, seals secrets back into `secrets.vault` + `secrets_runtime.json` (`0600`), restores UI preferences, marks onboarding complete, and runs forward Schema v1 → v2 migration (`shytokryto migrate`).
3. **Reset This Mac (`Settings → Reset This Mac` or `shytokryto reset`):**
   - Stops the tunnel and disarms `Kill Switch` (`DIRECT` restored), removes **only this Mac's** synced profiles from VPS, wipes `SecretsVault` and managed SSH alias, and returns cleanly to Welcome onboarding (keeping daemons and your VPS untouched).
4. **Clean Uninstall (`Settings → Uninstall shytokryto from Mac` or `shytokryto uninstall`):**
   - Uses a native multi-step progress overlay to revoke this Mac's profiles from VPS (**leaving the VPS server and other Macs 100% intact**), remove `LaunchDaemons`, `pf` anchor, `LaunchAgent`, browser policies/extensions, **clear all software update locks (`brew unpin sing-box mihomo` and `HOMEBREW_FORBIDDEN_*` in `~/.zshrc`)**, wipe keys, and delete `shytokryto.app`.
