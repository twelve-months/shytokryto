# Контекст для ИИ-ассистента · инфраструктура `shytokryto` (`v0.1.5`)

Ты помогаешь пользователю настраивать, диагностировать и развивать многопрофильную сеть `shytokryto` на macOS 15+, личных VPS (`Ubuntu 22.04+` / `Debian 12+`), iOS/Android, ТВ и роутерах.

## 1. Живой VPN и изоляция песочницы (КРИТИЧНО)
- Ассистент часто работает поверх активного туннеля `shytokryto`. Никогда не вызывай `shytokryto off` посреди задачи и не пиши в живые `/var/db/shytokryto/ctl/*` и `~/Library/Application Support/shytokryto/*` из тестов.
- Для любых тестов, миграций, `--self-test-ui` и `--mock-screenshots` всегда задавай `SHYTOKRYTO_SANDBOX_DIR=<tmp_dir>`.
- Сначала проверяй конфиги в песочнице (`sing-box check -c ...`, `mihomo -t -f ...`); `bash scripts/install.sh --no-ks` запускай один раз в самом конце. `mise` не требуется.

## 2. Ключевая архитектура
- **Три режима на профиль (`Schema v2`):** `Двойной · VPN + VPS` (2-хоп `VPN → VPS` со статичным IP VPS под `strictVpsIpLock`), `Только VPS` и `Только VPN` (без сервера: полностью вырезает секреты/IP/SNI VPS, запускает локальный `cli/rules_sync.py`, вшивает `.mrs`/`.yaml` в `Clash Mi .zip` и ставит `REJECT` при `0` узлах).
- **Ядра macOS и мобильные профили:** `mihomo 1.19+` (по умолчанию) и `sing-box 1.14+` генерируются из единого `vps/shytokryto-subgen.py`. На десктопе и мобильных включено приватное логирование `error`-only и Fake-IP только в RAM (`store-fake-ip: false` / `store_fakeip: False`); мобильные профили отключают неавторизованный `mixed-port: 7890`, а Clash API `127.0.0.1:9090` на Mac закрыт 256-бит Bearer-токеном и CORS.
- **Трафик, `БС` и `12` протоколов:** `VLESS/XHTTP`, `Trojan`, `Hysteria2`, `TUIC`, `SS`, `VMess`, `AnyTLS`, `WireGuard/AWG`, `SOCKS5`, `HTTP`, `ShadowTLS`, `Mieru` (UDP через `sing-box`), со счётчиками пропусков `skippedNodes`/`skippedReasons`/`engineSkipped` в `status`, `sub list`, `diag` и UI; направления `RU`/`BY`/`AZ` с `Запретить DIRECT = ON`.
- **Резерв `БС`, `P2P`, звонки, Push и игры:** 3-ярусный фоллбек `Быстрый EU → Резерв → БС` (`TLS+WS 101`, `XHTTP+Reality`), изоляция `Torrent`/`P2P` в `🧲 Торренты`, 1-хоп `Звонки Авто` (`Звонки (БС)` в `sing-box`), Real-IP DNS для игр и Push (EU APNs `17.242.216.0/21`, `vkpns.*`, `oneme.ru`; `sniffer.skip-domain` для APNs/FCM), 3-ярусный DoH (`Control D` → `RethinkDNS` → `dns-bs`, без `1.1.1.1`/`8.8.8.8`/DoT `853/tcp`/IPv6) и пробы `captive.apple.com` и `https://ya.ru`.
- **Клиенты («Установки»):** `RabbitHole` (`Рекомендуется`) → `Clash Mi` (`iOS mips`, `Android gvisor`) → `sing-box` (`SFI`/`SFA`, OpenWrt, Keenetic). Multi-Mac на одном VPS изолируются через `/etc/shytokryto/profiles/<instanceId>__<profileId>.json`.
- **Демоны, Kill Switch и секреты:** системные LaunchDaemon (`cored` с `umask 077`, `cache.db 0600`, `clearLogNonce`, `flushDnsNonce` и `killswitch` с изолированным `pfctl -a com.apple/shytokryto`), `SecretsVault` (`AES-256-GCM`), 1-клик установка отсутствующих `mihomo`/`sing-box`/`LuLu` без `brew`/`mise` (GitHub Releases + SHA-256), `AppUpdater` для Universal (`arm64+x86_64`) и автосинхронизация CLI-обёртки `~/.local/bin/shytokryto` (POSIX Python `3.9+`). Строка **«Локальные логи на Mac»** (`Показать` / `Очистить`) находится в **Настройки → Фоновые службы**.

## 3. CLI (`34` команды, `--json`) и локальный MCP (`shytokryto mcp`)
- **MCP без нагрузки в простое:** лёгкий `stdio` JSON-RPC сервер (`cli/shytokryto_mcp.py`, `31` безопасный инструмент, вкл. `shytokryto_docs`, `shytokryto_app_ui`, `shytokryto_discover`) без доступа к `SecretsVault`, `uninstall`, `reset`, `backup`, `off`, `profile delete`, `sub add|remove`, `vps set|rotate-keys|clear|clean-other-macs`.
- **Топ-6 клиентов:** `claude-desktop`, `claude-code`, `grok-build` (`~/.cursor/mcp.json`), `antigravity` (`~/.gemini/config/mcp_config.json` с автоочисткой устаревшего `~/.gemini/antigravity/mcp_config.json` и алиасами `agy`/`gemini`/`gemini-cli`), `codex`, `qwen-code`. `shytokryto mcp disconnect all` отключает всех сразу.
- **Основные команды:**
  - `status --no-ip --json` (`thirdPartyVpn`), `diag [--json] [--fix <id|all>]` (SHA-256 дрейф демонов `install_daemons`, `healthcheck.plist`, VPS `vps_sync`, `Self-SNI`, `LuLu`, `cli_mcp`), `ping --json`, `fix --json`, `bg-check --json`
  - `on`, `off --all`, `reconnect`, `apply`, `dns-flush`, `ks <on|off|status>`, `captive <on|off|status>`, `engine <sing-box|mihomo>`
  - `profile list|use|create|rename|subs|import|delete`, `sub list|add|enable|disable|remove|refresh`, `route list|set|save`, `rule|game list|add|edit|enable|disable|remove`
  - `browser list|policy|webrtc|ext`, `docs list|read|search`, `ui state|open`, `discover connections|lookup|search`, `rules sync [--force|--offline]`, `migrate`
  - `vps status|check|set|update|clean-logs|sync|sni-fallback|clean-other-macs|rotate-keys|clear`, `updates --json`, `update <component|all>`, `backup export|import`, `reset --yes`, `uninstall --yes`

## 4. VPS, модульные инструкции и «Справка»
- **VPS (`vps/setup-vps.sh`):** `22/tcp`, `80/tcp`, `443/tcp` (Vision), `8443/tcp` (XHTTP), `443/udp` (Hysteria2), опциональный `8444/tcp`, `3x-ui 3.12+` на `127.0.0.1:33489` (по SSH-туннелю с Auto-SSO, `No-Logs` по умолчанию), Caddy `route { ... }` с нейтральной заглушкой `Personal notes` для `Self-SNI`. Отключение `Self-SNI` запрашивает подтверждение; `rotate-keys` атомарно обновляет ключи и все `/sub-<token>/`; `clean-other-macs` чистит чужие UUID и legacy `subToken`.
- **Модульные инструкции:** онбординг нового пользователя и чек-лист удаления — в Разделе 0 корневого [AGENTS.md](https://github.com/twelve-months/shytokryto/blob/main/AGENTS.md); правила подсистем — в [macos/AGENTS.md](https://github.com/twelve-months/shytokryto/blob/main/macos/AGENTS.md), [vps/AGENTS.md](https://github.com/twelve-months/shytokryto/blob/main/vps/AGENTS.md), [cli/AGENTS.md](https://github.com/twelve-months/shytokryto/blob/main/cli/AGENTS.md) и [site/AGENTS.md](https://github.com/twelve-months/shytokryto/blob/main/site/AGENTS.md).
- **Справка и консультации:** руководства для пользователей, телефонов, роутеров и провайдеров — в [docs/00..12.md](https://github.com/twelve-months/shytokryto/tree/main/docs) (вкл. `11-vpn-providers.md` и `12-cli-mcp.md`).
- **Нулевые утечки:** в примерах используй только RFC 5737 (`203.0.113.10`, `edge.example.com`, `DE`). Никаких личных IP, доменов, ключей и токенов в ответах или git.

---
Ознакомился с контекстом `shytokryto`. При вопросах по клиентам, роутерам или провайдерам сверяйся с «Справкой» (`docs/00..12.md`). Кратко подтверди готовность (1–2 предложения по-русски) и спроси, какая задача стоит.
