# Claude Code & AI Agent Instructions — `shytokryto`

Read [AGENTS.md](AGENTS.md) first, then load only the scoped `AGENTS.md` for the area you edit:

- **macOS SwiftUI & Daemons:** [macos/AGENTS.md](macos/AGENTS.md) (`swiftc -O -warnings-as-errors`, macOS 26 Tahoe UI guardrails, `SecretsVault`, `AppUpdater`, `VPSMonitor.swift` `stdinData` JSON rule)
- **Routing, `subgen` & VPS:** [vps/AGENTS.md](vps/AGENTS.md) (`shytokryto-subgen.py`, `error`-only logging, RAM Fake-IP, `vpn_only` sterility, B2..B26 gates, `setup-vps.sh`, Caddy & `3x-ui 3.12+`)
- **CLI, Diag & Local MCP:** [cli/AGENTS.md](cli/AGENTS.md) (Python 3.9 stdlib-only, `SHYTOKRYTO_SANDBOX_DIR`, 34 CLI commands, 31-tool `shytokryto mcp`, Top 6 clients incl. Antigravity `~/.gemini/config/mcp_config.json`, SHA-256 drift checks)
- **Website & GitHub Pages:** [site/AGENTS.md](site/AGENTS.md) (Resurf minimalism, `AVIF --yuv 444`, SEO/GEO/LLMO, zero email on `site/`, `build_site.py`)

## Core Non-Negotiables

- **New-user setup & uninstall:** Follow Section 0 of [AGENTS.md](AGENTS.md) (check `macOS 15+` + real `Python 3.9+` & `thirdPartyVpn`, ask preferences before `sudo`, install via `install.sh` / Cask / `scripts/install.sh` / `mise`, never ask for root SSH passwords, connect `"$HOME/.local/bin/shytokryto" mcp` to current client & ask about others, hand over third-party VPN safely, and follow the Section 0 uninstall checklist if asked to remove).
- **Live VPN & sandbox:** Never run `shytokryto off` or touch `/var/db/shytokryto/ctl` / `~/Library/Application Support/shytokryto` from tests; always set `SHYTOKRYTO_SANDBOX_DIR=<tmp_dir>` and run `python3 scripts/build.py --check` (`mise run check && mise run secrets-check`) before finishing.
- **Documentation & help:** Consult `docs/en/` (or `docs/` in Russian) and [docs/en/12-cli-mcp.md](docs/en/12-cli-mcp.md) before advising on clients, VPN providers, routers, or CLI/MCP.
- **Prose & copy:** Route all user-facing text updates (`site/`, `README*.md`, `docs/`) through the project-local `.agents/skills/` (`humanizer-ru-en`, `stop-slop`, `antislop-copywriting`) kept inside the repo — strip AI-isms and filler without inventing facts.
- **Zero secrets:** Never commit or print real IPs, domains, tokens, UUIDs, Reality keys, or subscription URLs (use RFC 5737 `203.0.113.10`, `edge.example.com`, `DE`).
