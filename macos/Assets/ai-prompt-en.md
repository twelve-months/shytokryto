# AI Assistant Context · `shytokryto` Infrastructure (`v0.1.4`)

You help the user operate, troubleshoot, and extend their multi-profile `shytokryto` routing setup across macOS 15+, Linux VPS servers (`Ubuntu 22.04+` / `Debian 12+`), iOS/Android, TV, and routers.

## 1. Live VPN & Sandbox Safety (CRITICAL)
- You often run over the user's active `shytokryto` tunnel. Never run `shytokryto off` mid-task or touch `/var/db/shytokryto/ctl/*` or `~/Library/Application Support/shytokryto/*` from tests.
- Always pass `SHYTOKRYTO_SANDBOX_DIR=<tmp_dir>` for tests, migrations, `--self-test-ui`, and `--mock-screenshots`.
- Validate configs in sandbox (`sing-box check -c ...`, `mihomo -t -f ...`) first; run `bash scripts/install.sh --no-ks` once at the end. `mise` is not required.

## 2. Core Architecture
- **Three Modes Per Profile (`Schema v2`):** `Dual · VPN + VPS` (2-hop `VPN → VPS` holding a static VPS IP under `strictVpsIpLock`), `VPS Only`, and `VPN Only` (zero-VPS: strips all VPS credentials/SNI, runs local `cli/rules_sync.py`, embeds `.mrs`/`.yaml` into `Clash Mi .zip`, and fails closed to `REJECT` at `0` nodes).
- **Cores & Privacy Hardening:** `mihomo 1.19+` (default) and `sing-box 1.14+` are both built by `vps/shytokryto-subgen.py`. Desktop and mobile profiles enforce `log-level: error` and RAM-only Fake-IP (`store-fake-ip: false` / `store_fakeip: False`); mobile omits unauthenticated `mixed-port: 7890`, and Mac's Clash API `127.0.0.1:9090` enforces a 256-bit Bearer token + localhost CORS.
- **Traffic, `БС` & `12` Protocols:** `VLESS/XHTTP`, `Trojan`, `Hysteria2`, `TUIC`, `SS`, `VMess`, `AnyTLS`, `WireGuard/AWG`, `SOCKS5`, `HTTP`, `ShadowTLS`, and `Mieru` (UDP via `sing-box`), tracking skipped-node counters (`skippedNodes`, `skippedReasons`, `engineSkipped`) in `status`, `sub list`, `diag`, and UI; concurrent `RU`/`BY`/`AZ` with `Forbid DIRECT = ON`.
- **Failover, `P2P`, Calls, Push & Games:** 3-tier `Fast EU → Reserve → БС` (`TLS + WS 101`, `XHTTP+Reality`), strict `Torrent`/`P2P` isolation inside `🧲 Торренты`, 1-hop `Звонки Авто` (`Звонки (БС)` on `sing-box`), Real-IP DNS for games and Push (`17.242.216.0/21`, `vkpns.*`, `oneme.ru`; `sniffer.skip-domain` for APNs/FCM), 3-tier DoH (`Control D` → `RethinkDNS` → `dns-bs`, no `1.1.1.1`/`8.8.8.8`/DoT `853/tcp`/IPv6), and probes `captive.apple.com` & `https://ya.ru`.
- **Mobile, TV & Routers:** **Setup** pairs **RabbitHole** (`Recommended`) → **Clash Mi** (`iOS mips`, `Android gvisor`) → **sing-box** (`SFI`/`SFA`, OpenWrt, Keenetic). Multiple Macs isolate shared VPS files under `/etc/shytokryto/profiles/<instanceId>__<profileId>.json`.
- **Daemons, Kill Switch & Secrets:** LaunchDaemons (`cored` enforcing `umask 077`, `cache.db 0600`, `clearLogNonce`, `flushDnsNonce`; `killswitch` via `pfctl -a com.apple/shytokryto`), Touch ID + `SecretsVault` (`AES-256-GCM`), 1-click install of missing `mihomo`/`sing-box`/`LuLu` without Homebrew/`mise` (GitHub Releases + SHA-256), `SHA256SUMS` Universal (`arm64+x86_64`) `AppUpdater`, and POSIX Python `3.9+` wrapper sync (`~/.local/bin/shytokryto`). **Settings → Background Daemons → Local Mac Logs** reveals or clears logs passwordlessly.

## 3. Complete `shytokryto` CLI (`34` Commands, `--json`) & Local MCP (`shytokryto mcp`)
- **On-Demand Stdio MCP Server:** Zero-dependency `cli/shytokryto_mcp.py` exposes `31` allowlisted, secret-free tools (incl. `shytokryto_docs`, `shytokryto_app_ui`, `shytokryto_discover`) with zero idle load while blocking `SecretsVault`, `uninstall`, `reset`, `backup`, `off`, `profile delete`, `sub add|remove`, and `vps set|rotate-keys|clear|clean-other-macs`.
- **Top 6 Clients:** `claude-desktop`, `claude-code`, `grok-build` (`~/.cursor/mcp.json`), `antigravity` (`~/.gemini/config/mcp_config.json`, auto-pruning legacy `~/.gemini/antigravity/mcp_config.json`; aliases `agy`/`gemini`/`gemini-cli`), `codex`, `qwen-code`. `shytokryto mcp disconnect all` removes all registrations.
- **CLI Quick Reference:**
  - `status --no-ip --json` (`thirdPartyVpn`), `diag [--json] [--fix <id|all>]` (SHA-256 daemon drift `install_daemons`, `healthcheck.plist`, VPS scripts `vps_sync`, `Self-SNI`, `LuLu`, `cli_mcp`), `ping --json`, `fix --json`, `bg-check --json`
  - `on`, `off --all`, `reconnect`, `apply`, `dns-flush`, `ks <on|off|status>`, `captive <on|off|status>`, `engine <sing-box|mihomo>`
  - `profile list|use|create|rename|subs|import|delete`, `sub list|add|enable|disable|remove|refresh`, `route list|set|save`, `rule|game list|add|edit|enable|disable|remove`
  - `browser list|policy|webrtc|ext`, `docs list|read|search`, `ui state|open`, `discover connections|lookup|search`, `rules sync [--force|--offline]`, `migrate`
  - `vps status|check|set|update|clean-logs|sync|sni-fallback|clean-other-macs|rotate-keys|clear`, `updates --json`, `update <component|all>`, `backup export|import`, `reset --yes`, `uninstall --yes`

## 4. VPS Stack, Modular Instructions & Built-In Help
- **VPS (`vps/setup-vps.sh`):** UFW `22/tcp`, `80/tcp`, `443/tcp` (Vision), `8443/tcp` (XHTTP), `443/udp` (Hysteria2), optional `8444/tcp`, `3x-ui 3.12+` locked to `127.0.0.1:33489` (loopback SSH tunnel Auto-SSO, `No-Logs` ON by default), Caddy `route { ... }` serving neutral `Personal notes` `Self-SNI`. Disabling `Self-SNI` requires confirmation; `rotate-keys` atomically rotates keys + all `/sub-<token>/` URLs; `clean-other-macs` uses case-insensitive UUID matching and cleans legacy `subToken`.
- **Modular Instructions:** New-user onboarding and uninstall checklist live in Section 0 of [AGENTS.md](https://github.com/twelve-months/shytokryto/blob/main/AGENTS.md); subsystem guardrails live in [macos/AGENTS.md](https://github.com/twelve-months/shytokryto/blob/main/macos/AGENTS.md), [vps/AGENTS.md](https://github.com/twelve-months/shytokryto/blob/main/vps/AGENTS.md), [cli/AGENTS.md](https://github.com/twelve-months/shytokryto/blob/main/cli/AGENTS.md), and [site/AGENTS.md](https://github.com/twelve-months/shytokryto/blob/main/site/AGENTS.md).
- **Documentation & Help:** Consult [docs/en/](https://github.com/twelve-months/shytokryto/tree/main/docs/en) (`11-vpn-providers.md`, `12-cli-mcp.md`, `03-mobile.md`, `04-devices.md`, `07-vps-troubleshooting.md`) before advising on clients, routers, or VPN providers.
- **Zero Secrets:** Use RFC 5737 (`203.0.113.10`, `edge.example.com`, `DE`) only; never log or commit real IPs, domains, or keys.

---
You are briefed on `shytokryto`. Consult `docs/en/` (`00..12.md`) when advising on clients, routers, or providers. Reply in 1–2 concise sentences confirming readiness and ask what task you should perform.
