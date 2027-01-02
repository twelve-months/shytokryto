# CLI, Local MCP & AI Assistants

Beyond `shytokryto.app`, you can inspect, configure, diagnose, and automate every layer from the terminal via `~/.local/bin/shytokryto` (**34 commands** with `--json` and `--lang ru|en`) or over the built-in zero-overhead local `stdio` MCP server (**31 safe tools**).

> Install the POSIX CLI wrapper `~/.local/bin/shytokryto` and `~/.zshrc` PATH in 1 click under **Settings → CLI, MCP & AI Assistants** or during app setup (it automatically resolves a working Python `3.9+` across Homebrew, python.org, and Apple CLT even under stripped GUI MCP `PATH`). Run `shytokryto <command> --help` anytime for complete flags.

---

## Complete CLI Reference (`34` Commands)

### Tunnel, Core & Protection (`11` commands)

| Command | Usage & Purpose |
| :--- | :--- |
| `status` | `shytokryto status [--no-ip] [--json]` — inspect active core, `utun`, Kill Switch, `LuLu Firewall`, `thirdPartyVpn`, skipped-node counters (`skippedNodes` / `engineSkipped`), active profile, routes & settings |
| `on` | `shytokryto on` — start the local routing core and arm `pf` Kill Switch |
| `off` | `shytokryto off [--all]` — stop tunnel (`--all` also disarms Kill Switch for pure `DIRECT`) |
| `reconnect` | `shytokryto reconnect` — restart active core and clear stale sockets |
| `apply` | `shytokryto apply` — rebuild `mihomo`/`sing-box` configs and apply (use `shytokryto sub refresh` to refresh subscriptions) |
| `engine` | `shytokryto engine [mihomo\|sing-box] [--json]` — inspect or switch macOS routing core in one command |
| `ks` | `shytokryto ks <on\|off\|status>` — arm, disarm, or inspect strict `pf` Kill Switch |
| `captive` | `shytokryto captive <on\|off\|status> [--json]` — 5-minute pause for hotel/airport captive Wi‑Fi portals |
| `dns-flush` | `shytokryto dns-flush` — passwordless macOS DNS cache flush via root daemon |
| `fix-core` | `shytokryto fix-core` — restart and repair the background core LaunchDaemon |
| `bg-check` | `shytokryto bg-check [--json]` — background check for subscription freshness, rule updates & VPS health |

### Routes, Rules, Games & Domain Discovery (`7` commands)

| Command | Usage & Purpose |
| :--- | :--- |
| `route` | `shytokryto route <list\|set\|save> [group] [target] [--json]` — inspect or switch categories and manual presets (`world`, `ru`, `by`, `az`, `games`, `push`, `torrents`, `exc`, `manual`, `vpn-games`, `vpn-torrents`, `vpn-ru`, `vpn-by`, `vpn-az`) |
| `rule` | `shytokryto rule <list\|add\|edit\|enable\|disable\|remove>` — manage custom rules (`DOMAIN-SUFFIX`, `DOMAIN`, `DOMAIN-KEYWORD`, `DOMAIN-REGEX`, `IP-CIDR`, `PROCESS-NAME`) |
| `game` | `shytokryto game <list\|add\|edit\|enable\|disable\|remove>` — manage Real-IP game presets (`Steam`, `MLBB`, custom) |
| `ping` | `shytokryto ping [--json]` — measure live end-to-end latencies (ms) for active route groups and chains |
| `fix` | `shytokryto fix [--json]` — probe active channels and auto-heal degraded transit routes |
| `rules` | `shytokryto rules <status\|sync> [--force\|--offline] [--json]` — inspect and sync sanitized `RU`/`BY`/`AZ` databases |
| `discover` | `shytokryto discover <connections\|lookup\|search> [query] [--offline] [--watch N] [--json]` — discover app, website, and game domains, ports & processes via live core connections and `v2fly/domain-list-community` (shared CDNs filtered) |

### Profiles, Subscriptions & Settings (`5` commands)

| Command | Usage & Purpose |
| :--- | :--- |
| `profile` | `shytokryto profile <list\|use\|create\|rename\|subs\|import\|delete> [--json]` — manage independent profiles and subscription links |
| `sub` | `shytokryto sub <list\|add\|enable\|disable\|remove\|refresh> [--json]` — manage commercial VPN subscriptions and inspect `skippedNodes` / `skippedReasons` telemetry (never prints secret URLs) |
| `get` | `shytokryto get [key] [--json]` — read non-secret profile and app settings |
| `set` | `shytokryto set <key> <value> [--json]` — update settings (`mode`, `directions`, `forbid-direct-ru\|by\|az`, `transport`, `lan-bypass`, `auto-fallback`, `vpn-fallback-vps`, `strict-vps-ip-lock`, `auto-refresh-sub`, `live-ping`, `tab-ping`, `open-on-launch`, `auto-generate-profile-name`, `always-show-qr`, `desktop-notifications`, `in-app-notifications`, `live-ping-interval`, `lang`, `menubar-tint-mode`, `appearance`, `presence`, `rules-sync-hours`) |
| `migrate` | `shytokryto migrate [--json]` — upgrade config to Schema v2 and seal keys into `SecretsVault` |

### Personal VPS (`1` command, `10` subcommands)

| Command | Usage & Purpose |
| :--- | :--- |
| `vps` | `shytokryto vps <status\|check\|set\|update\|clean-logs\|sync\|sni-fallback\|clean-other-macs\|rotate-keys\|clear> [--json]` — link (`root@203.0.113.10:2222 --key ~/.ssh/id_ed25519`), monitor, safely update (`apt`/`3x-ui`/`Hysteria2` with backup & rollback), toggle `8444/tcp`, purge logs, sync profiles, rotate keys + `/sub-<token>/`, or unlink |

### Browsers, Diagnostics, Updates & Backups (`7` commands)

| Command | Usage & Purpose |
| :--- | :--- |
| `browser` | `shytokryto browser <list\|policy\|webrtc\|ext> [...] [--json]` — configure Chromium/Gecko privacy policies, WebRTC protection & extensions (`tz`, `ub`, `rtc`, `all`) |
| `diag` | `shytokryto diag [--json] [--fix <id\|all>]` — run full infrastructure diagnostics (incl. SHA-256 daemon/VPS script drift checks & `sub_<id>` / `subs_engine_skipped` skipped-node telemetry) and auto-remediate issues |
| `updates` | `shytokryto updates [--json]` — check available versions for app, `mihomo`, `sing-box`, and `LuLu` |
| `update` | `shytokryto update <app\|sing-box\|mihomo\|lulu\|rules_sync\|deps\|all>` — safely upgrade managed components |
| `backup` | `shytokryto backup <export\|import> <path> [--password <pass>]` — password-protected `AES-256-GCM` full system backup |
| `reset` | `shytokryto reset [--yes]` — reset local Mac configuration and revoke only this Mac's profiles on VPS |
| `uninstall` | `shytokryto uninstall [--yes]` — remove `shytokryto`, daemons, `pf` anchor, and `brew pin` locks from Mac (leaves VPS intact) |

### AI Agents, Docs & App UI (`3` commands)

| Command | Usage & Purpose |
| :--- | :--- |
| `mcp` | `shytokryto mcp [clients\|connect\|disconnect] [client\|all] [--json]` — run local stdio MCP server or register/disconnect AI clients (`agy`/`gemini` → `antigravity`, `disconnect all` removes all) |
| `docs` | `shytokryto docs <list\|read\|search> [page\|query] [--lang ru\|en] [--json]` — browse, read, and search built-in guides (incl. VPN providers in `11`) |
| `ui` | `shytokryto ui <state\|open> [section] [--rules-tab ...] [--doc ...] [--json]` — inspect active `shytokryto.app` tab or jump directly to a section / QR card |

---

## Local `stdio` MCP Server (`31` Safe Tools)

Spawned on demand by your AI client over `stdio` JSON-RPC 2.0 and stopped when the session ends (zero idle CPU/RAM). All inputs are validated and any accidental URI/token patterns (across all 12 schemes) are redacted automatically.

### Safety Boundaries & Zero-Drop Continuity

- **Zero secret exposure:** `UUID`, `Public Key`, `Short ID`, `Hysteria2` / `3x-ui` passwords, `vpnSubUrl`, `/sub-<token>/`, and `~/.config/shytokryto/vault.key` are never exposed through MCP.
- **Destructive lifecycle actions blocked:** `off`, `ks off`, `reset`, `uninstall`, `backup`, `profile delete`, `sub add|remove`, and `vps set|rotate-keys|clear|clean-other-macs` are blocked in MCP so an agent cannot cut off your network or revoke keys.
- **No mid-session reconnect drops:** After `shytokryto_tunnel` (`on`/`reconnect`/`apply`), `shytokryto_engine` switches, `shytokryto_profile_use`, or `shytokryto_vps_status(update)`, the MCP server waits up to `6s` for `utun` and local API `127.0.0.1:9090` readiness before replying, preventing your agent's next LLM request from hitting a brief restart gap.

### Full MCP Tool Inventory (`31`)

| Group | MCP Tools |
| :--- | :--- |
| **Status & Diagnostics (`7`)** | `shytokryto_status`, `shytokryto_diag`, `shytokryto_diag_fix`, `shytokryto_ping`, `shytokryto_fix`, `shytokryto_updates`, `shytokryto_update` |
| **Routes, Rules, Games & Discovery (`8`)** | `shytokryto_route_list`, `shytokryto_route_set`, `shytokryto_rule_list`, `shytokryto_rule_manage`, `shytokryto_game_list`, `shytokryto_game_manage`, `shytokryto_rules_sync`, `shytokryto_discover` |
| **Profiles, Subs, Core & Settings (`8`)** | `shytokryto_profile_list`, `shytokryto_profile_use`, `shytokryto_profile_create`, `shytokryto_profile_edit`, `shytokryto_sub_manage`, `shytokryto_engine`, `shytokryto_settings_get`, `shytokryto_settings_set` |
| **Tunnel, Browsers, VPS, Docs & UI (`8`)** | `shytokryto_tunnel` (`on`\|`reconnect`\|`apply`\|`dns-flush`), `shytokryto_killswitch` (`status`\|`on`), `shytokryto_captive`, `shytokryto_browser`, `shytokryto_vps_status` (`status`\|`check`\|`update`\|`sync`\|`clean-logs`), `shytokryto_vps_sni_fallback`, `shytokryto_docs`, `shytokryto_app_ui` |

---

## Top 6 1-Click AI Clients & Other Model Runners

Register `~/.local/bin/shytokryto` (preserving sibling entries) in **Settings → CLI, MCP & AI Assistants** or via `shytokryto mcp connect <id>` (aliases `agy` / `gemini` / `gemini-cli` map to `antigravity`, and legacy entries in `~/.gemini/antigravity/mcp_config.json` are pruned automatically):

| AI Client | CLI ID | Configuration File |
| :--- | :--- | :--- |
| **Claude Desktop** | `claude-desktop` | `~/Library/Application Support/Claude/claude_desktop_config.json` |
| **Claude Code** | `claude-code` | `~/.claude.json` |
| **Grok Build** | `grok-build` | `~/.cursor/mcp.json` |
| **Antigravity** | `antigravity` | `~/.gemini/config/mcp_config.json` |
| **Codex CLI** | `codex` | `~/.codex/config.toml` |
| **Qwen Code** | `qwen-code` | `~/.qwen/settings.json` |

### Using DeepSeek, Kimi, GLM, OpenCode, Cline (VS Code) or Trae

Models such as **DeepSeek**, **Kimi**, and **GLM** run inside local MCP coding runtimes including **Qwen Code** (1-click in Settings above), **Cline / VS Code**, **Trae**, or **OpenCode**. For any `mcpServers`-compatible client, click **Copy JSON** in Settings or paste:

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

For **OpenCode** (`~/.config/opencode/opencode.json`):

```json
{
  "mcp": {
    "servers": {
      "shytokryto": {
        "type": "local",
        "command": ["shytokryto", "mcp"],
        "enabled": true
      }
    }
  }
}
```
