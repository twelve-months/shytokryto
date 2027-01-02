# Инструкции для CLI, диагностики и MCP (`cli/`)

Охватывает модули [shytokryto.py](shytokryto.py), [shytokryto_mcp.py](shytokryto_mcp.py), [diag.py](diag.py), [apply.py](apply.py), [rules_sync.py](rules_sync.py) и [_common.py](_common.py). Общие правила онбординга, песочницы и релиза — в корневом [AGENTS.md](../AGENTS.md).

## 1. Совместимость и изоляция песочницы

- Весь код в `cli/` должен запускаться любым Python `3.9+` (`sys.executable` или `/usr/bin/python3`) **без сторонних PyPI-пакетов** (проверяется в [test_cli_and_docs_gates.py](../tests/test_cli_and_docs_gates.py)).
- Все пути состояния (`SUPPORT_DIR`, `CONFIG_DIR`, `CTL_DIR`) вычисляются в [_common.py](_common.py) с учётом `SHYTOKRYTO_SANDBOX_DIR` или подменённого `HOME`: тесты никогда не должны затрагивать живые `/var/db/shytokryto/ctl`, `~/Library/Application Support/shytokryto` или хостовый `defaults`.
- Одиночные вызовы SSH в [shytokryto.py](shytokryto.py) и [diag.py](diag.py) используют `_ssh_mux_opts()` (`ControlMaster=auto`) и ключи строго по файлу (`IdentityAgent=none`, `IdentitiesOnly=yes`).
- При установке и обновлении (`install_cli_launcher_and_path`, `_update_app`, `migrate`) генерируется POSIX-обёртка `~/.local/bin/shytokryto` (сама находит живой `python3` из Homebrew / python.org / Apple CLT без ложного срабатывания заглушки при урезанном `PATH` в GUI MCP-клиентах), синхронизируются права `SecretsVault` / `0700`, а `backup import` переносит `openWindowOnLaunch`.
- `shytokryto update <mihomo|sing-box|lulu|deps>` поддерживает как Homebrew, так и первичную установку/обновление напрямую с GitHub Releases по SHA-256 (в `/usr/local/bin/` и `/Applications/LuLu.app`, без `brew`/`mise`); `diag` пропускает предупреждение `brew lock`, если Homebrew не установлен.

## 2. Локальный `stdio` MCP-сервер (`shytokryto mcp`)

- Сервер [shytokryto_mcp.py](shytokryto_mcp.py) запускается ИИ-клиентом по требованию с нулевой нагрузкой в простое, поддерживает JSONL и LSP `Content-Length` фрейминг и открывает ровно **`31` безопасный инструмент** (полный список — в [docs/12-cli-mcp.md](../docs/12-cli-mcp.md)).
- **Жёсткая граница безопасности:** из MCP запрещены чтение секретов (`SecretsVault`, URIs, `/sub-<token>/`, пароли `3x-ui`/`Hysteria2`; `_SECRET_PATTERNS` редактирует все 12 схем, вкл. `anytls`, `socks`, `shadowtls`, `mieru`) и деструктивные действия (`off`, `ks off`, `reset`, `uninstall`, `backup`, `profile delete`, `sub add|remove`, `vps set|rotate-keys|clear|clean-other-macs`). После переключений туннеля/ядра/профиля сохраняй ожидание готовности `utun` и `127.0.0.1:9090` (до `6` с), чтобы следующий запрос агента не оборвался.
- **Топ-6 автоподключаемых ИИ-клиентов:** `claude-desktop`, `claude-code`, `grok-build` (`~/.cursor/mcp.json`), `antigravity` (канонический конфиг `~/.gemini/config/mcp_config.json`; алиасы `agy`/`gemini`/`gemini-cli` → `antigravity`, а устаревшая запись в `~/.gemini/antigravity/mcp_config.json` удаляется автоматически без потери соседних серверов), `codex`, `qwen-code`. Команда `shytokryto mcp disconnect all` отключает сразу всех клиентов (также вызывается из `uninstall`).

## 3. Диагностика (`cli/diag.py`), применение (`cli/apply.py`) и базы (`cli/rules_sync.py`)

- **`diag.py`:** `fixActions` сериализуется строго как `[{"id": ..., "label": ...}]`; `Self-SNI` проверяется напрямую `HEAD / HTTP/1.1` поверх открытого TLS 1.3 сокета; `diag` отслеживает `cli_mcp`, `third_party_vpn`, непустой `ru-blocked-ip`, права `0700` на `~/.config/shytokryto`, HTTP 204 пинг `8444/tcp`, телеметрию пропущенных узлов (`skippedNodes` / `skippedReasons` по подпискам и инфо-строку `subs_engine_skipped`, которые также отдаются в `status --no-ip --json` и `sub list --json`), плюс SHA-256 дрейф:
  - `5` root-демонов (`action="install_daemons"`);
  - `local.shytokryto.healthcheck.plist` (`action="fix_guard_agent"`);
  - удалённых скриптов на VPS в рамках того же единого SSH-вызова (`action="vps_sync"`).
- **`apply.py`:** при запуске ядра передаёт корректные пути и пропускает лишний рестарт, если сгенерированные конфиги не изменились (байт-в-байт), чтобы не рвать активную сеть.
- **`rules_sync.py`:** `--offline` сохраняет `lastCheckedAt: 0` и `offlineBootstrapOnly: true`; при сбое `raw.githubusercontent.com` использует зеркало `cdn.jsdelivr.net`; валидирует `.srs`/`.mrs` (`_is_valid_ruleset_binary`); очищает CitizenLab `by-blocked`/`az-blocked` от `.ru`/`.su`/`.xn--p1ai`, IP-чекеров и белорусских банков.
- Все изменения CLI и MCP проверяются в [test_daemons_and_cli.py](../tests/test_daemons_and_cli.py) и [test_cli_and_docs_gates.py](../tests/test_cli_and_docs_gates.py).
