# How to Use shytokryto

A practical guide to `shytokryto.app` on Mac and compatible **`RabbitHole`**, **`Clash Mi`**, and **`sing-box`** clients on iPhone, iPad, Android, Apple TV, Android TV, and home routers. The interface and CLI strictly support two languages — **Russian** (`RU`, default) and **English** (`EN`), switchable directly from the top-right window header.

## First Launch & Welcome Setup

On first launch, `shytokryto.app` opens an instant, optional two-step setup wizard (with a quick `RU / EN` language switch in the top-right corner and automatic offline rule-set initialization):

1. **Restore from Backup** — import a `.shytokryto.json` backup (plain or password-encrypted with `AES-256-GCM`) from another Mac to restore all profiles, subscriptions, VPS keys, rules, and preferences in one step.
2. **Component Setup, macOS Permissions, VPN Subscriptions & SSH VPS** — on a clean Mac after dragging the Universal `.dmg` (`arm64 + x86_64`) or running `install.sh` (even without Homebrew, `mise`, or Terminal; if working Python `3.9+` is missing on a fresh Mac, the wizard offers 1-click Apple Command Line Tools setup), the wizard installs missing `mihomo` in 1 click directly from GitHub Releases (with SHA-256 verification), then **Allow All** sequentially enables Launch at Login, requests macOS notifications, and prompts Touch ID once for background tunnel, Kill Switch, and passwordless DNS flush daemons before adding VPN subscriptions and optional VPS SSH (`vps-de` alias in `~/.ssh/config`). *(By macOS security rules, `LuLu` Network Extension approval lives in macOS System Settings, and Touch ID in Access guards secrets per 30-minute session.)*

## Mac Interface Overview

### Profile Switcher & Active vs. Editing Context

At the top of the sidebar sits the routing profile switcher (`Vega`, `Sirius`, `Altair` — each profile receives a deterministic geometric identicon avatar and a short auto-generated star/cosmos name by default; auto-naming can be turned off under **Settings**):

- **Active Profile (`activeProfileId`)** drives your Mac's live background tunnel (`sing-box` or `mihomo`) and carries the green active indicator dot. Right next to the selector sits a `+` (**New Profile**) glass button.
- **Editing Profile (`selectedProfileId`)** lets you inspect, edit rules, toggle directions / `Forbid DIRECT`, selectively import sections in **Parameters**, or generate QR codes for another device **without interrupting** your live Mac connection — when viewing an inactive profile, a quick **Activate** button appears right beside the switcher.

### Five Quick-Control Cards (Bottom-Left Sidebar)

1. `VPN · mihomo` (or `sing-box`) — toggles the headless system tunnel without popups or password prompts.
2. `Kill Switch` — manages the isolated `pf` anchor (`com.apple/shytokryto`) in **Strict Lockdown** mode:
   - **VPN On + Kill Switch On:** tunnel active; all configured routes work, including explicit `DIRECT` rules.
   - **VPN Off + Kill Switch On** *(or unexpected tunnel drop)*: `Blocked · Offline` — `pf` strictly blocks all external traffic while leaving `localhost`, LAN/AirDrop, and DHCP open.
   - **VPN Off + Kill Switch Off** *(or 5-min Captive Wi‑Fi pause)*: pure `DIRECT` via your ISP with the Fake-IP DNS cache flushed automatically.
3. `LuLu Firewall` — opens the macOS per-app firewall and reports its system extension status.
4. `Network` — displays your live external IPv4 (`VPS`, `VPN`, `Offline`, or `Direct`; click to copy), plus quick `IP` re-verify and `DNS` flush buttons (`DNS` flushes macOS caches passwordlessly through `local.shytokryto.core`).
5. `Access` — unlocks VPS keys, subscription URLs, rule editing, profile exports, and server management via Touch ID (or Mac password) with a live `TimelineView` auto-lock countdown. Touch ID protection can optionally be turned off in **Settings** after a one-time Touch ID check.

### Split Sidebar Navigation (Non-Collapsible Profile & System Sections)

Navigation rows display concentric status dots with zero layout shift, swapping the leading icon for a compact spinner during background checks. Ongoing issues (unreachable VPS, expired subscription, full disk, pending Linux kernel reboot) surface a non-dismissible issue banner with a fix button and clear fallback guidance.

#### Profile

- **Routes** — category routing (`🌍 World`, enabled `🇷🇺 RU` / `🇧🇾 BY` / `🇦🇿 AZ`, VPS country, `🎮 Games`, `🔔 Push`, **`🧲 Torrents`**, `⭐ Other Rules`) in one menu order: `Auto Select` (`VPN Auto`, **`VPN (БС) Auto`**, `VPN Auto (VPS DE)`, `VPN Games Auto`, `VPN Torrents Auto`, `VPN RU/BY/AZ Auto`) → `System Presets` (incl. **`VPN (БС) Auto → VPS`**) → static `Configurable Presets` (`VPN Manual`, `VPN Games`, `VPN Torrents`, `VPN RU/BY/AZ` with an `Auto` badge) → `Block` → `Direct`. With P2P nodes in your subscription, `🧲 Torrents` unlocks `VPN Torrents Auto` and `VPN Torrents` (otherwise it defaults to `REJECT` or manual `DIRECT`). On fallback, the `i` popover shows which node is active and when it restores. Calls run over the hidden 1-hop `Calls Auto` pool (and `sing-box` adds a 1-tap **`Звонки (БС)`** selector whenever `БС` nodes exist).
- **Rules** — split in the toolbar between **Configurable Rules** (`Games`, `Other Rules`, `Countries`, `Direct`, `Block` with **`+`** and per-row **ON/OFF** switches) and **System Rules** (`System` read-only overview plus `Push`). Changes accumulate in a draft and apply together via **`✓` (Save)** or revert via **`↩` (Revert)** without restarting the core per click; phones pull updates on `↻` or every 3h. Lists support `Cmd`/`Shift` multi-select and `Delete`.
- **Client Setup** — three dedicated cards with branded centered QR codes (`164pt`, blurred by default until seamlessly hovering anywhere on the card, with native cursor hiding over QR and an Always Show toggle in Settings), HTTPS remote URLs, and offline exports plus a platform picker:
  - **`RabbitHole` (`Recommended`)** — native `Mihomo 1.19+` engine with clean UI and **zero manual config tweaks**: `HTTPS YAML` QR (`/sub-<token>/mihomo-ios.yaml` for iPhone/iPad or `mihomo.yaml` for Android/Mac), copyable **`Link`** (`rabbithole://add/...`), and standalone `.yaml` export for RabbitHole, OpenWrt/Keenetic routers, and FlClashX (only switch `Ping → Apple` and keep `Auto-switch = OFF`);
  - **`Clash Mi`** — free cross-platform open-source UI `Mihomo` client (iOS, Android, TV, Windows, Linux): `HTTPS YAML` QR, copyable **`Link`** (`clashmi://install-config?url=...&overwrite=false`), 3-item required settings checklist, and exact-schema split `.zip` backups (`iOS · mips` / `Android & TV · gvisor`, works without a VPS);
  - **`sing-box`** — official client for iPhone/iPad (`sing-box-ios.json`), Apple TV (`Import from Nearby Device`), Android/Android TV (`SFA` GitHub APK), and OpenWrt / Keenetic routers (`HomeProxy` / `podkop`), with an `iOS / Apple TV` ↔ `Android / TV / Routers` picker, copyable `HTTPS JSON` / **`Link`** buttons, and standalone `.json` exports;
  - **Recommended Clients · Calls & Background** — concise guide for choosing clients on iPhone, iPad, Android (phones & tablets), Apple TV, Android TV, routers & desktop, plus WhatsApp/Telegram call and battery checklists.
  (Official download links for all clients and router packages live in **Guides** → `iPhone, iPad & Android` and `Apple TV, Android TV & Routers`.)
- **Parameters** — per-profile mode (`Dual · VPN + VPS`, `VPS Only · Self-Hosted`, `VPN Only · Subscriptions`), subscription selection for this profile, simultaneous `RU` / `BY` / `AZ` directions with per-direction **`Forbid DIRECT`** locks (ON by default), resilience toggles (`autoFallback`, `vpnFallbackToVps`, **`strictVpsIpLock`** — ON by default to protect region-sensitive services, streaming, banking, cloud and AI accounts against mid-session IP/country jumps, `lanBypass`), selective section import, and profile deletion with remote VPS token revocation.

#### System

- **VPN Subscriptions** — per-provider sections (`+` in toolbar, masked domain, `Subscription-Userinfo` quota/expiry, parsed server count, and skipped-node telemetry `· N skipped` when unsupported or stub lines are skipped without leaking URIs). With 2+ subscriptions, **Routes** groups servers by provider with `[Provider]` badges. Deduplication checks the full 12-tuple; 6h auto-sync lives in **Settings**, and provider guidance is in [Choosing a VPN Provider](11-vpn-providers.md).
- **VPS** — inspect/copy keys and SSH (`~/.ssh/id_ed25519` / `IdentityFile` with SSH agents off), live `CPU`/`RAM`/`Disk`/uptime/`subgen` status, **VPS Stack Updates** (`Check` / `Update`), **No-Logs mode** (ON by default; temporary `1/3/7/30d` toggle plus **Clean Logs**), **`Self-SNI`** toggle (confirms before switching to curated TLS 1.3 targets) + **`Fallback SNI (8444/tcp)`**, clean retired Macs, **`Rotate VPS Access Keys`** (revokes server keys and all `/sub-<token>/` URLs), and 1-click **`3x-ui` Auto-SSO** over loopback SSH.
- **Diagnostics** — 5 groups with filters (`All`, `Passed`, `Issues`), **Recent Events** log, `RFC 8484` DoH probes, VoIP STUN checks, `Push`, `CLI/MCP`, `ru-blocked-ip`, `skippedNodes` counters, and daemon/VPS SHA-256 drift checks, with inline 1-click fixes and **Fix All**.
- **Browsers** — default browser pinned first; DoH, HTTP/3 QUIC, and WebRTC policies, 3 extensions, and the built-in `127.0.0.1` leak test lab.
- **Settings** — organized into focused sections (`RU / EN` language switch sits in the top-right header):
  - *Appearance & Interface* — theme, 4-mode menu bar icon tint (`alwaysColored` default), short profile auto-naming, and unblurred QR toggle for **Client Setup**.
  - *Access Protection* — Touch ID lock for secrets, profile edits, backups, and update repository/token settings.
  - *Startup & Notifications* — silent menu-bar launch by default (optional launch-window switch) plus separate system and in-app notification levels.
  - *Core, Wi‑Fi & Sync Schedule* — `mihomo` / `sing-box`, `Vision` / `XHTTP` VPS transport, 5-min Captive Wi‑Fi pause, 6h subscription auto-sync, and **Clean Rule-Sets & GeoIP** sync.
  - *Background Daemons* — LaunchDaemon status and **Local Mac Logs** (Finder reveal and passwordless clear).
  - *App & Component Updates* — `AppUpdater` (`SHA256SUMS` verification) plus 1-click install/update of `mihomo`, `sing-box`, and `LuLu` via Homebrew or GitHub Releases by SHA-256.
  - *Backup & Transfer* — Touch ID-protected Export / Import rows (plain or password-encrypted `AES-256-GCM`) carrying profiles, rules, secrets, and UI settings.
  - *CLI, MCP & AI Assistants* — 1-click `~/.local/bin/shytokryto` (`PATH`), prompt/JSON copy, and connect/disconnect for the 31-tool stdio MCP server across **Claude Desktop**, **Claude Code**, **Grok Build**, **Antigravity**, **Codex CLI**, and **Qwen Code**.
  - *Reset & Uninstall* — **Reset This Mac** and **Uninstall shytokryto from Mac** (clears `brew pin` / `HOMEBREW_FORBIDDEN_*`, wipes local logs/caches, and disconnects MCP clients while keeping VPS intact).
- **Guides** — built-in 13-chapter handbook with interactive diagrams and tables.

### Reading Latency Numbers in Routes

The routing core (`mihomo` / `sing-box`) measures end-to-end latency using a live HTTP `GET` probe inside the encrypted TLS 1.3 tunnel (`TCP + TLS 1.3 tunnel + HTTP` against `http://captive.apple.com/hotspot-detect.html`; only the `VPN RU` check against `https://ya.ru` uses inner HTTPS), spanning multiple RTT handshakes. A physical `50–60 ms` hop typically reports `140–260 ms` (green for single hop), while the double chain `VPN Auto → VPS` (two sequential TLS handshakes) normally sits around `180–460 ms` (green) and up to `780 ms` (amber).

---

## Quick Daily Controls on iPhone, iPad, Android & TV

1. **Start & Stop (`Dashboard`)** — toggle the connection switch in `RabbitHole` / `Clash Mi`, or tap `▶` / `■` in `sing-box`.
2. **Remote Profile Refresh (`↻`)** — QR profiles refresh every `3` hours (`profile-update-interval: 3`, synced against hourly VPS subgen rebuilds) from your profile's `/sub-<token>/` URL; tap `↻` anytime to pull updates immediately.
3. **Category Parity (`Groups`)** — every mobile and TV client mirrors your Mac's exact category order, `VPS` tags, enabled directions, and `Forbid DIRECT` locks.

---

## License & Terms of Use

- **`PolyForm Strict 1.0.0` License:** `shytokryto` is source-available for security audit and free **personal noncommercial use** (full text bundled in `LICENSE` inside the app bundle and repository). Modification, rebranding, redistribution, and any commercial use require a separate license from the author (`twelve.months.one.year@gmail.com`).
- **Compliance Notice:** `shytokryto` is a local network routing, DNS, and privacy controller for your own devices and servers with zero telemetry and no built-in VPN service. You are solely responsible for complying with local laws when operating the software and third-party servers.
