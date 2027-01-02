<div align="right">
  <a href="README.md">Русский</a> · <strong>English</strong>
</div>

<div align="center">
  <img src="site/assets/hero-sculpture-440.png" width="164" height="164" alt="shytokryto icon" />
  <h1>shytokryto</h1>
  <p><strong>Multi-profile split-tunneling and anti-fraud routing controller for macOS, self-hosted VPS, mobile devices, TVs, and routers</strong></p>
  <p>
    <sub>Named after the Russian idiom <strong>«шито-крыто»</strong> — cleanly sealed with zero loose ends: regional apps take direct or clean local paths, real-time calls stay smooth, and region-sensitive accounts never see sudden IP jumps.</sub>
  </p>
  <hr />
  <p>
    <a href="https://twelve-months.github.io/shytokryto/"><strong>Website</strong></a> · <a href="https://github.com/twelve-months/shytokryto/releases">Releases</a> · <a href="CONTRIBUTING.md">Contributing</a> · <a href="SECURITY.md">Security</a> · <a href="AGENTS.md">AI Onboarding (AGENTS.md)</a>
  </p>
  <hr />

  <p>
    <a href="https://github.com/twelve-months/shytokryto/releases"><img src="https://img.shields.io/github/v/release/twelve-months/shytokryto?display_name=tag&style=flat-square&color=007AFF" alt="Version v0.1.4" /></a>
    <a href="https://github.com/twelve-months/shytokryto/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/twelve-months/shytokryto/ci.yml?branch=main&style=flat-square&label=CI" alt="CI Status" /></a>
    <img src="https://img.shields.io/badge/macOS-15%2B%20Sequoia%20%2F%20Tahoe-111827?style=flat-square&logo=apple&logoColor=white" alt="macOS 15+" />
    <img src="https://img.shields.io/badge/cores-mihomo%201.19%2B%20%7C%20sing--box%201.14%2B-18181B?style=flat-square" alt="Cores" />
    <img src="https://img.shields.io/badge/telemetry-none-16A34A?style=flat-square" alt="No Telemetry" />
    <img src="https://img.shields.io/badge/clients-iOS%20%7C%20Android%20%7C%20TV%20%7C%20Routers-0EA5E9?style=flat-square" alt="Mobile and Routers" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-PolyForm_Strict_1.0.0-16A34A?style=flat-square" alt="PolyForm Strict 1.0.0 License" /></a>
  </p>

  <br />
  <img src="macos/Assets/readme-screenshot.png" width="760" alt="shytokryto Control Center UI" />
</div>

## Key Capabilities

`shytokryto` combines **`mihomo` 1.19+** and **`sing-box` 1.14+** behind a system `pf` Kill Switch and a native SwiftUI controller — **scaling from a single commercial subscription to a 2-hop `VPN → personal VPS` chain** (free for personal noncommercial use · source-available under PolyForm Strict 1.0.0).

| Area | What you get |
| :--- | :--- |
| **Modes & Profiles** | `Dual · VPN + VPS`, `VPS Only`, and `VPN Only` (zero-server mode); independent profiles with multi-Mac VPS isolation |
| **Countries `RU / BY / AZ`** | Concurrent directions with `Forbid DIRECT` locks, `Strict VPS IP Lock`, and sanitized multi-source GeoIP without IP checkers |
| **Whitelist (БС), Calls & Games** | 10 protocols (`VLESS/XHTTP`, `AnyTLS`, `WireGuard/AWG`, etc.), `EU → Reserve → БС` (`WS 101` + `XHTTP`), 1-hop `Звонки Авто`, Real-IP gaming |
| **Browsers & Leak Test** | One-click privacy policies (`DoH`, geo, `WebRTC`), `Spoof Timezone` / `WebRTC Leak Prevent` / `uBlock` queue, built-in leak test |
| **Phones, TV & Routers** | QR subscriptions and offline `.zip`/`.yaml`/`.json` bundles for **RabbitHole**, **Clash Mi**, **sing-box**, **OpenWrt**, and **Keenetic** |
| **Zero Telemetry & Security** | Zero analytics or cloud accounts, `SecretsVault` (`AES-256-GCM` + **Touch ID**), `No-Logs` VPS, `pf` Kill Switch, Captive Wi‑Fi pause |

<details>
<summary>Technical details: pools, routing & security</summary>

- **Modes & Multi-Mac Sync:** `VPN Only` strips all VPS secrets and domains; multiple Macs sharing one VPS isolate configs under `/etc/shytokryto/profiles/<instanceId>__<profileId>.json` without overwriting each other.
- **Failover Guard (`20s`):** 10 supported protocols (`VLESS` incl. `XHTTP`, `Trojan`, `Hysteria2`, `TUIC`, `Shadowsocks`, `VMess`, `AnyTLS`, `WireGuard` / `AmneziaWG` in `mihomo`, `SOCKS5`, `HTTP`), `VPN Быстрый Авто` (`DE > NL > CH`), `VPN Резерв Авто`, `VPN (БС) Авто` (isolates subscription `БС` relays with live `TLS + WS 101` probes and `VLESS + XHTTP` support), and 4-tier `VPS` fallback while enforcing `Strict VPS IP Lock · Anti-Fraud`.
- **Voice & Video WebRTC:** Dedicated 1-hop **`Звонки Авто`** pool for Telegram, WhatsApp, FaceTime, Discord, Zoom, Google Meet, Slack/Chime, Figma, Miro, Teams, and Webex preserves ephemeral WebRTC UDP sockets while limiting browser `UDP/443 QUIC` to lightweight control/real-time traffic.
- **Gaming, Torrents & DNS:** 8 built-in game presets (`Steam`, `Roblox`, `MLBB`, `Riot Games`, `Epic Games`, `Battle.net`, `EA`, `Supercell`) bypass `Fake-IP` over **Real-IP DNS** with battle UDP/TCP ports placed above `QUIC REJECT` and `STUN`; **`🧲 Торренты`** covers 6 BitTorrent/DHT/eMule layers, pinned DoH runs **Control D** → **RethinkDNS** → **БС** (IPv6 off), and `ru-blocked-ip` (`runetfreedom`) + multi-source GeoIP fall back via `cdn.jsdelivr.net`.
- **Hardening:** Mobile Clash Mi omits unauthenticated `mixed-port: 7890` against local port probing, local Clash API requires a 256-bit Bearer token + CORS, and `pfctl` (`com.apple/shytokryto`) fails closed on drops with a 5-minute Captive Wi‑Fi pause.

</details>

## Traffic Architecture

```mermaid
flowchart LR
  App["Mac / iOS / Android / Router"] --> Core["mihomo 1.19+ / sing-box 1.14+ (TUN + Fake-IP)"]
  Core -->|"LAN / DHCP / AirDrop / SSH 22"| Direct["DIRECT"]
  Core -->|"RU · BY · AZ (or VPN Авто when Forbid DIRECT = ON)"| Regional["VPS / VPN РФ·РБ·АЗ / DIRECT"]
  Core -->|"Telegram · WhatsApp · Zoom · Meet · Slack"| Calls["Звонки Авто (1-hop fast pool)"]
  Core -->|"Steam · MLBB · Battle UDP/TCP (Real-IP)"| Games["🎮 Игры / VPN Игры Авто"]
  Core -->|"🌍 Global / Streaming / Banking / AI"| Chain["VPN Авто → VPS (2-hop) · 4-tier fallback"]
```

## Quick Start

### Option A · One-Line macOS Installer (Recommended)

```bash
curl -fsSL https://raw.githubusercontent.com/twelve-months/shytokryto/main/install.sh | sh
```

> [!NOTE]
> Universal `.dmg` (`arm64` + `x86_64`, macOS 15+) without `git`, `brew`, `mise`, or full Xcode: the installer checks macOS 15+ and a working Python 3.9+ (Homebrew or `xcode-select --install`, since `/usr/bin/python3` is an uninitialized shim on fresh macOS), fetches the latest `shytokryto.dmg`, verifies `SHA256SUMS`, clears quarantine (`xattr -cr`), sets up `/Applications/shytokryto.app`, the `~/.local/bin/shytokryto` wrapper, and `mihomo`, and launches the app.

### Option B · Homebrew Cask or Prebuilt `.dmg`

```bash
brew tap twelve-months/shytokryto https://github.com/twelve-months/shytokryto
brew trust twelve-months/shytokryto 2>/dev/null || true
brew install --cask shytokryto
```

> [!NOTE]
> `brew trust` is only needed on Homebrew 7+ (older versions ignore it cleanly). If you install from a release `shytokryto.dmg` without Homebrew or Terminal, the Welcome wizard and **Settings → Component Updates** download `mihomo` / `sing-box` / `LuLu` directly from GitHub Releases with SHA-256 verification and set up daemons in 1 click.
> Because release builds use ad-hoc signing without a paid Apple Developer ID, manual `.dmg` or Homebrew installs may require `xattr -cr /Applications/shytokryto.app` before first launch.

Open **shytokryto** from your menu bar on first launch — the onboarding assistant installs missing components and system daemons (`mihomo` / `sing-box` + `pf` Kill Switch).

### Option C · From Source on macOS 15+ (Sequoia / Tahoe)

```bash
git clone https://github.com/twelve-months/shytokryto.git
cd shytokryto
bash scripts/install.sh --with-deps
```

> [!NOTE]
> Full Xcode, `mise`, and third-party PyPI packages are not required — `xcode-select --install` and standard Python `3.9+` (or Homebrew `python`) suffice, and when Homebrew is absent, `mihomo` and `sing-box` download directly from GitHub Releases with SHA-256 verification. If `mise` is installed, `mise run bootstrap` is also available.

### Option D · Turnkey Setup via an AI Agent (Recommended)

Give your AI coding agent (Antigravity, Claude Code, Codex, Grok Build, Qwen Code) this prompt directly — no need to clone the repo beforehand:

> [!TIP]
> *"Read Section 0 in `https://github.com/twelve-months/shytokryto/blob/main/AGENTS.md`: install `shytokryto` (via `install.sh`, Homebrew Cask, `scripts/install.sh`, or `mise`), check for an active third-party VPN, ask for my mode (`VPN + VPS` / `VPS` / `VPN Only`), directions (`RU`/`BY`/`AZ`), and optional VPS details (never asking for passwords or subscription URLs in chat), connect `shytokryto mcp` to the current client, ask whether to add other detected clients, and verify with `shytokryto diag --json`. If I ask to uninstall later, follow the uninstall checklist from the same section."*

The agent validates dependencies (macOS 15+, Python 3.9+, third-party VPN), installs the macOS app and daemons, provisions your VPS if provided, imports subscriptions, syncs clean `RU / BY / AZ` rule sets, connects MCP, and runs `diag --json` end-to-end.

## Optional Self-Hosted VPS Deployment

> [!NOTE]
> No personal VPS? Skip this step and run **`VPN Only`** mode on Mac plus offline exports (`.zip` / `.yaml` / `.json`) in **Setup**.

On a clean **Ubuntu 22.04+** or **Debian 12+** server (Ubuntu 24.04 / Debian 12 recommended):

```bash
scp vps/setup-vps.sh vps/shytokryto-subgen.py vps/vps_ops.py cli/_common.py cli/rules_sync.py root@203.0.113.10:/root/
ssh root@203.0.113.10 'chmod +x /root/setup-vps.sh && /root/setup-vps.sh'
```

Installs `3x-ui 3.12+` (`VLESS + Reality + Vision` on `443/tcp` + optional `XHTTP` on `8443/tcp`), `Hysteria2` (`443/udp`), `Caddy` (Self-SNI camouflage + TLS + per-profile subscription routes), `BBR`, `No-Logs`, and hourly `shytokryto-subgen.timer` updates. See [Architecture & DNS](docs/en/01-architecture.md) and [VPS Operations](docs/en/07-vps-troubleshooting.md).

## CLI Cheat Sheet (`shytokryto`)

| Command | Purpose |
| :--- | :--- |
| `shytokryto status --no-ip` | Core status (`mihomo`/`sing-box`), Kill Switch, `LuLu`, profiles & routes |
| `shytokryto diag --json` | Full audit of DoH, Fake-IP, VoIP STUN, VPS, browsers & profiles |
| `shytokryto ping --json` / `fix --json` | Measure latencies and auto-heal degraded route groups |
| `shytokryto on` / `off --all` / `reconnect` | Enable tunnel, disarm tunnel + Kill Switch, or reload core |
| `shytokryto ks on\|off` / `captive on\|off` | Toggle `pf` Kill Switch or 5-minute hotel captive Wi‑Fi pause |
| `shytokryto engine <mihomo\|sing-box>` | Switch active macOS routing core in one command |
| `shytokryto profile list\|use\|create\|rename\|subs\|delete` | Manage independent routing profiles and linked subscriptions |
| `shytokryto sub list\|add\|refresh` | Manage and refresh commercial VPN subscriptions |
| `shytokryto browser list\|policy\|webrtc\|ext` | Manage browser privacy policies, WebRTC protection & extensions |
| `shytokryto rules sync --force --json` | Sync clean `RU / BY / AZ` rule sets (+ `cdn.jsdelivr.net` mirror fallback) |
| `shytokryto vps status\|check\|update\|sync\|clean-logs` | Check VPS health, safely update VPS stack (`3x-ui`/`Hysteria2`/`apt`), sync profiles, or purge logs |
| `shytokryto backup export\|import <path>` | Encrypted `AES-256-GCM` backup of all profiles and `SecretsVault` |
| `shytokryto mcp [clients\|connect\|disconnect]` | Built-in stdio MCP server (31 safe tools) and 1-command client setup |
| `shytokryto docs list\|read\|search` | Browse and search built-in guides (incl. VPN provider recommendations) |
| `shytokryto ui state\|open [section]` | Inspect active `shytokryto.app` tab or jump directly to a section / QR view |
| `shytokryto discover connections\|lookup\|search` | Find app/website/game domains, ports & processes via live traffic and `v2fly` |

### Local MCP Server (`shytokryto mcp`)

For **Claude Desktop**, **Claude Code**, **Grok Build**, **Antigravity**, **Codex CLI**, and **Qwen Code**, `shytokryto` ships a zero-dependency Python `stdio` MCP server launched on demand with zero idle load over safe `--json` CLI commands (no `SecretsVault`, `uninstall`, `reset`, `off`, `backup`, or `sub add` exposure). It exposes **31 safe tools** — covering routes, rules, games, profiles, browsers, diagnostics, VPS stack updates, reading built-in guides (`shytokryto_docs`), live UI tab awareness & navigation (`shytokryto_app_ui`), and app/game/domain discovery (`shytokryto_discover`). Connect any client in 1 click under **Settings → CLI, MCP & AI Assistants** or via `shytokryto mcp connect <client>` — see Section 0 of [AGENTS.md](AGENTS.md) / [CLAUDE.md](CLAUDE.md) and the full **34**-command CLI & **31**-tool MCP reference in [docs/en/12-cli-mcp.md](docs/en/12-cli-mcp.md) (or `shytokryto --help`):

```json
{
  "mcpServers": {
    "shytokryto": {
      "command": "shytokryto",
      "args": ["mcp"]
    }
  }
}
```

## Repository Structure

| Path | Role |
| :--- | :--- |
| `macos/Sources/` (`20` files) | Native SwiftUI app (`AppDelegate`, `ConfigStore`, `SecretsVault`, `VPSMonitor`, `QRCodeViews`, `RoutesAndRulesViews`, `UIComponents`, etc.) |
| `macos/Assets/` | Status icons, country flags, client logos, previews & `ai-prompt-{ru,en}.md` |
| `*/AGENTS.md` | Modular AI assistant rules (`AGENTS.md`, `CLAUDE.md` & `macos/` / `vps/` / `cli/` / `site/`) |
| `macos/daemons/` | Root `LaunchDaemon` scripts (`shytokryto-cored.sh`, `shytokryto-killswitch.sh`, `pf` anchor) |
| `cli/` | CLI controller (`shytokryto.py`), local MCP server (`shytokryto_mcp.py`), config generator (`apply.py`), diagnostics (`diag.py`), `rules_sync.py`, `_common.py` |
| `vps/` | Provisioner (`setup-vps.sh`), subscription & mobile config generator (`shytokryto-subgen.py`), `vps_ops.py` |
| `tests/` (`8` suites) | Static/doc gates, 3×3×3 routing matrix, 10-protocol parser tests (incl. `AnyTLS`, `WireGuard`/`AWG`, `SOCKS5`, `HTTP`), sandbox CLI/daemon gates, onboarding/discovery tests & failover chaos stress tests |
| `docs/` & `docs/en/` (`00..12.md`) | Bilingual built-in guides covering scenarios, mobile clients, routers, DoH/anti-fraud, CLI/MCP & comparisons |
| `scripts/` | `install.sh`, `doctor.sh`, `build.py` (compile, `--secrets-only`, `--check`, `--screenshots`, `--dmg`), `build_site.py` |
| `Casks/shytokryto.rb`, `.github/workflows/ci.yml` | Homebrew Cask formula and GitHub Actions CI workflows (Linux + macOS) |

## Verification & Development

```bash
python3 scripts/build.py --check          # Secrets scan, Python, shellcheck, docs/agent prose, 8 test suites, swiftc -O & --self-test-ui
python3 scripts/build.py --secrets-only   # Repo leak audit (+ gitleaks)
python3 scripts/build.py --dmg            # Build signed dist/shytokryto.dmg + SHA256SUMS
```

*(Optional contributor shortcuts `mise run check`, `mise run secrets-check`, `mise run dmg`, and `mise run deps` are defined in `mise.toml`.)*

## Documentation

| English | Русский |
| :--- | :--- |
| [How to Use: Profiles & Routes](docs/en/00-how-to-use.md) | [Как пользоваться](docs/00-how-to-use.md) |
| [Architecture, mihomo/sing-box & DNS](docs/en/01-architecture.md) | [Архитектура и DNS](docs/01-architecture.md) |
| [Operating Modes: Dual, VPS Only, VPN Only](docs/en/02-scenarios.md) | [Сценарии работы](docs/02-scenarios.md) |
| [Phones & Tablets](docs/en/03-mobile.md) | [Телефоны и планшеты](docs/03-mobile.md) |
| [OpenWrt / Keenetic Routers, TV & PCs](docs/en/04-devices.md) | [Роутеры, ТВ и ПК](docs/04-devices.md) |
| [Leak Protection & Kill Switch](docs/en/05-protection.md) | [Защита и Kill Switch](docs/05-protection.md) |
| [Browsers & Development Setup](docs/en/06-browsers-dev.md) | [Браузеры и разработка](docs/06-browsers-dev.md) |
| [VPS Operations & Self-SNI](docs/en/07-vps-troubleshooting.md) | [Обслуживание VPS](docs/07-vps-troubleshooting.md) |
| [IP, DNS & WebRTC Leak Tests](docs/en/08-leak-tests.md) | [Тесты на утечки](docs/08-leak-tests.md) |
| [Glossary of Terms](docs/en/09-glossary.md) | [Словарь терминов](docs/09-glossary.md) |
| [Architecture Decisions & Comparisons](docs/en/10-decisions.md) | [Почему сделано так](docs/10-decisions.md) |
| [Choosing a VPN Provider](docs/en/11-vpn-providers.md) | [Выбор VPN-провайдера](docs/11-vpn-providers.md) |
| [CLI, Local MCP & AI Assistants](docs/en/12-cli-mcp.md) | [CLI, локальный MCP и ИИ-ассистенты](docs/12-cli-mcp.md) |

## Roadmap (`v0.2.0 → v0.3.0`)

Planned upcoming milestones (full checklist in [TODO.md](TODO.md)):

### v0.2.0 · Cross-Platform Port (Flutter + Staged Go Unification)

- **Windows 10/11 & Linux Desktop on Flutter** *(native Swift app stays on macOS; Flutter UI itself is also testable natively on macOS alongside Windows/Linux)*: ready-to-run **Windows** (`.exe`, `.msi`, `portable.zip`), **Ubuntu / Debian / Mint** (`.deb` `amd64`/`arm64`), **Fedora / openSUSE** (`.rpm` `x86_64`/`aarch64`), and **Any Linux** (`.AppImage` `amd64`/`arm64`) builds with a native **Go** system daemon (`WFP` / `nftables` Kill Switch, autostart, browser policies) launching initially on the shared Python engine.
- **Go Backend Unification & Dedicated Android Client** *(Phase 2 right after desktop)*: port `subgen`/`rules_sync`/`CLI`/`diag`/`MCP` into a single zero-dependency **Go** binary across desktop & VPS and a unified `gomobile` `.aar` (alongside `mihomo`/`sing-box` cores) + Kotlin `VpnService` sharing the Flutter UI (1-tap `БС`, routes, offline config generation).

### v0.3.0 · Feature Expansion

- **Multi-VPS Support:** Global pool of personal servers across multiple countries, per-profile VPS selection, separate SSH aliases, and `3x-ui` Auto-SSO while preserving `strictVpsIpLock`.
- **More Regional Directions & Countries:** Additional concurrent country directions (`KZ`, `TR`, `UZ`, `GE`, etc.) backed by separate sanitized `GeoIP`/`Geosite` sets and per-country `Forbid DIRECT` locks.
- **Guest VPS Invites Without SSH:** Per-guest `VLESS` / `Hysteria2` keys and `/sub-<token>/` links with 1-click revocation and zero `root` SSH or `3x-ui` access.
- **In-Card Subscription Node Inspector:** Expandable node list (country, protocol, port, tag, quick filter) directly inside **VPN Subscriptions**.
- **"What's New" Screen:** In-app release changelog summary on app upgrades.

## License & Contact

Source-available for audit and free noncommercial use under the [PolyForm Strict License 1.0.0](LICENSE). Modification, rebranding, redistribution, and commercial use require a separate license from the author. For licensing inquiries and feedback: [twelve.months.one.year@gmail.com](mailto:twelve.months.one.year@gmail.com).
