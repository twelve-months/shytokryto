# CLI, локальный MCP и ИИ-ассистенты

`shytokryto` полностью управляется не только из окна `shytokryto.app`, но и через консольную утилиту `~/.local/bin/shytokryto` (**34 команды** с флагом `--json` и `--lang ru|en`), а также через встроенный локальный `stdio` MCP-сервер (**31 безопасный инструмент** с нулевой нагрузкой в простое).

> Лаунчер-обёртка устанавливается в `~/.local/bin/shytokryto` (с записью в `~/.zshrc` и автоматическим поиском живого Python `3.9+` из Homebrew / python.org / Apple CLT — надёжно работает даже при урезанном `PATH` в GUI-клиентах MCP) в 1 клик через **Настройки → CLI, MCP и ИИ-ассистенты** или при установке приложения. Для полной справки любой команды в терминале используй `shytokryto <команда> --help`.

---

## Полный справочник CLI (`34` команды)

### Туннель, ядро и защита (`11` команд)

| Команда | Синтаксис и назначение |
| :--- | :--- |
| `status` | `shytokryto status [--no-ip] [--json]` — состояние ядра, `utun`, Kill Switch, `LuLu Firewall`, стороннего VPN (`thirdPartyVpn`), счётчиков пропущенных узлов (`skippedNodes` / `engineSkipped`), активного профиля, категорий и настроек |
| `on` | `shytokryto on` — запустить туннель и защиту `pf` (при выключенном стороннем VPN) |
| `off` | `shytokryto off [--all]` — выключить туннель (`--all` также снимает Kill Switch для чистого `DIRECT`) |
| `reconnect` | `shytokryto reconnect` — переподключить активное ядро со сбросом зависших соединений |
| `apply` | `shytokryto apply` — пересобрать конфиги `mihomo`/`sing-box` и применить к демону (для обновления подписок используй `shytokryto sub refresh`) |
| `engine` | `shytokryto engine [mihomo\|sing-box] [--json]` — показать или переключить ядро на macOS в 1 команду |
| `ks` | `shytokryto ks <on\|off\|status>` — включить, выключить или проверить строгий `pf` Kill Switch |
| `captive` | `shytokryto captive <on\|off\|status> [--json]` — 5-минутная пауза для входа в гостевой Wi‑Fi отеля |
| `dns-flush` | `shytokryto dns-flush` — сбросить системный DNS-кэш macOS без запроса пароля |
| `fix-core` | `shytokryto fix-core` — принудительно перезапустить и восстановить системный демон ядра |
| `bg-check` | `shytokryto bg-check [--json]` — фоновая проверка свежести подписок, `rules sync` и состояния VPS |

### Маршруты, правила, игры и поиск доменов (`7` команд)

| Команда | Синтаксис и назначение |
| :--- | :--- |
| `route` | `shytokryto route <list\|set\|save> [группа] [цель] [--json]` — просмотр и переключение маршрутов (`world`, `ru`, `by`, `az`, `games`, `push`, `torrents`, `exc`, `manual`, `vpn-games`, `vpn-torrents`, `vpn-ru`, `vpn-by`, `vpn-az`) |
| `rule` | `shytokryto rule <list\|add\|edit\|enable\|disable\|remove>` — управление пользовательскими правилами (`DOMAIN-SUFFIX`, `DOMAIN`, `DOMAIN-KEYWORD`, `DOMAIN-REGEX`, `IP-CIDR`, `PROCESS-NAME`) |
| `game` | `shytokryto game <list\|add\|edit\|enable\|disable\|remove>` — управление Real-IP пресетами игр (`Steam`, `MLBB` и пользовательскими) |
| `ping` | `shytokryto ping [--json]` — живой замер задержек (мс) по активным цепочкам и группам ядра |
| `fix` | `shytokryto fix [--json]` — диагностика задержек и автоматический перевод сбойного канала на резерв |
| `rules` | `shytokryto rules <status\|sync> [--force\|--offline] [--json]` — статус и обновление чистых баз `RU`/`BY`/`AZ` |
| `discover` | `shytokryto discover <connections\|lookup\|search> [запрос] [--offline] [--watch N] [--json]` — поиск доменов, портов и процессов игр/приложений по живому трафику и базе `v2fly/domain-list-community` (фильтруя общие CDN) |

### Профили, подписки и параметры (`5` команд)

| Команда | Синтаксис и назначение |
| :--- | :--- |
| `profile` | `shytokryto profile <list\|use\|create\|rename\|subs\|import\|delete> [--json]` — управление независимыми профилями и привязками подписок |
| `sub` | `shytokryto sub <list\|add\|enable\|disable\|remove\|refresh> [--json]` — управление коммерческими подписками и просмотр телеметрии `skippedNodes` / `skippedReasons` без вывода секретных URL |
| `get` | `shytokryto get [ключ] [--json]` — чтение несекретных параметров профиля и интерфейса |
| `set` | `shytokryto set <ключ> <значение> [--json]` — изменение настроек (`mode`, `directions`, `forbid-direct-ru\|by\|az`, `transport`, `lan-bypass`, `auto-fallback`, `vpn-fallback-vps`, `strict-vps-ip-lock`, `auto-refresh-sub`, `live-ping`, `tab-ping`, `open-on-launch`, `auto-generate-profile-name`, `always-show-qr`, `desktop-notifications`, `in-app-notifications`, `live-ping-interval`, `lang`, `menubar-tint-mode`, `appearance`, `presence`, `rules-sync-hours`) |
| `migrate` | `shytokryto migrate [--json]` — миграция конфигурации в Schema v2 и перенос ключей в `SecretsVault` |

### Личный VPS (`1` команда, `10` подкоманд)

| Команда | Синтаксис и назначение |
| :--- | :--- |
| `vps` | `shytokryto vps <status\|check\|set\|update\|clean-logs\|sync\|sni-fallback\|clean-other-macs\|rotate-keys\|clear> [--json]` — подключение (`root@203.0.113.10:2222 --key ~/.ssh/id_ed25519`), мониторинг, безопасное обновление стека (`apt`/`3x-ui`/`Hysteria2` с автобэкапом и откатом), переключение `8444/tcp`, сброс логов, синхронизация профилей, отзыв ключей и `/sub-<token>/` и отвязка |

### Браузеры, диагностика, обновления и перенос (`7` команд)

| Команда | Синтаксис и назначение |
| :--- | :--- |
| `browser` | `shytokryto browser <list\|policy\|webrtc\|ext> [...] [--json]` — политики приватности Chromium/Gecko, защита WebRTC и расширения (`tz`, `ub`, `rtc`, `all`) |
| `diag` | `shytokryto diag [--json] [--fix <id\|all>]` — полная инфраструктурная диагностика (вкл. SHA-256 дрейф демонов/VPS и телеметрию пропущенных узлов `sub_<id>` / `subs_engine_skipped`) и авторемонт проблемных пунктов |
| `updates` | `shytokryto updates [--json]` — проверка доступных версий приложения, `mihomo`, `sing-box` и `LuLu` |
| `update` | `shytokryto update <app\|sing-box\|mihomo\|lulu\|rules_sync\|deps\|all>` — безопасное обновление компонентов со снятием/возвратом блокировок |
| `backup` | `shytokryto backup <export\|import> <путь> [--password <пароль>]` — зашифрованная (`AES-256-GCM`) полная резервная копия |
| `reset` | `shytokryto reset [--yes]` — сброс настроек и ключей на этом Mac с отзывом профилей этого Mac на VPS |
| `uninstall` | `shytokryto uninstall [--yes]` — полное удаление `shytokryto` с Mac, снятие `pf`, служб и `brew pin` (сам VPS не трогается) |

### ИИ-ассистенты, Справка и UI (`3` команды)

| Команда | Синтаксис и назначение |
| :--- | :--- |
| `mcp` | `shytokryto mcp [clients\|connect\|disconnect] [клиент\|all] [--json]` — запуск `stdio` MCP-сервера (`shytokryto mcp`) и подключение/отключение ИИ-клиентов (алиасы `agy`/`gemini` → `antigravity`, `disconnect all` отключает всех) |
| `docs` | `shytokryto docs <list\|read\|search> [страница\|запрос] [--lang ru\|en] [--json]` — чтение и поиск по встроенной «Справке» (вкл. рекомендации провайдеров в `11`) |
| `ui` | `shytokryto ui <state\|open> [раздел] [--rules-tab ...] [--doc ...] [--json]` — просмотр открытой вкладки `shytokryto.app` и прямое открытие нужного экрана / QR |

---

## Локальный `stdio` MCP-сервер (`31` инструмент)

Запускается самим ИИ-клиентом по требованию и завершается вместе с ним (нагрузка в простое — `0%`). Работает поверх `--json` CLI с жесткой фильтрацией аргументов и автоматическим редактированием любых секретных URI/токенов.

### Безопасность MCP (что разрешено и что заблокировано)

- **Никогда не выдаются агенту:** секретные ключи `VPS` (`UUID`, `Public Key`, `Short ID`, пароли `Hysteria2` / `3x-ui`), URL подписок (`vpnSubUrl`), токены `sub-<token>`, содержимое `~/.config/shytokryto/vault.key`.
- **Заблокированы в MCP:** `off`, `ks off`, `reset`, `uninstall`, `backup export|import`, `profile delete`, `sub add|remove`, `vps set|rotate-keys|clear|clean-other-macs`. ИИ-агент не сможет случайно отключить ваш интернет или удалить ключи.
- **Без обрыва связи:** после успешных вызовов смены конфигурации (`shytokryto_tunnel`, смена `engine`, переключение профиля `shytokryto_profile_use`, обновление `shytokryto_vps_status(update)`) MCP автоматически ждёт поднятия `utun` и ответа `127.0.0.1:9090` (до `6` с), чтобы следующий запрос агента не попал в секундную паузу перезапуска ядра.

### Полный список инструментов MCP (`31`)

| Группа | Инструменты MCP |
| :--- | :--- |
| **Статус и диагностика (`7`)** | `shytokryto_status`, `shytokryto_diag`, `shytokryto_diag_fix`, `shytokryto_ping`, `shytokryto_fix`, `shytokryto_updates`, `shytokryto_update` |
| **Маршруты, правила, игры и поиск (`8`)** | `shytokryto_route_list`, `shytokryto_route_set`, `shytokryto_rule_list`, `shytokryto_rule_manage`, `shytokryto_game_list`, `shytokryto_game_manage`, `shytokryto_rules_sync`, `shytokryto_discover` |
| **Профили, подписки, ядро и параметры (`8`)** | `shytokryto_profile_list`, `shytokryto_profile_use`, `shytokryto_profile_create`, `shytokryto_profile_edit`, `shytokryto_sub_manage`, `shytokryto_engine`, `shytokryto_settings_get`, `shytokryto_settings_set` |
| **Туннель, браузеры, VPS, Справка и UI (`8`)** | `shytokryto_tunnel` (`on`\|`reconnect`\|`apply`\|`dns-flush`), `shytokryto_killswitch` (`status`\|`on`), `shytokryto_captive`, `shytokryto_browser`, `shytokryto_vps_status` (`status`\|`check`\|`update`\|`sync`\|`clean-logs`), `shytokryto_vps_sni_fallback`, `shytokryto_docs`, `shytokryto_app_ui` |

---

## Топ-6 ИИ-клиентов с автоподключением и сторонние агенты

В **Настройки → CLI, MCP и ИИ-ассистенты** и через `shytokryto mcp connect <id>` поддерживается 1-клик регистрация пути `~/.local/bin/shytokryto` без перезаписи соседних серверов (для `antigravity` поддерживаются алиасы `agy` / `gemini` / `gemini-cli`, а устаревшая запись в `~/.gemini/antigravity/mcp_config.json` очищается автоматически):

| ИИ-клиент | ID в CLI | Конфигурационный файл |
| :--- | :--- | :--- |
| **Claude Desktop** | `claude-desktop` | `~/Library/Application Support/Claude/claude_desktop_config.json` |
| **Claude Code** | `claude-code` | `~/.claude.json` |
| **Grok Build** | `grok-build` | `~/.cursor/mcp.json` |
| **Antigravity** | `antigravity` | `~/.gemini/config/mcp_config.json` |
| **Codex CLI** | `codex` | `~/.codex/config.toml` |
| **Qwen Code** | `qwen-code` | `~/.qwen/settings.json` |

### Подключение через DeepSeek, Kimi, GLM, OpenCode, Cline (VS Code) и Trae

Модели **DeepSeek**, **Kimi** и **GLM** запускаются через локальные MCP-агенты — **Qwen Code** (`~/.qwen/settings.json`, автоподключается в 1 клик), **Cline / VS Code**, **Trae** или **OpenCode**. Для ручного добавления в стандартный `mcpServers` используй единый сниппет (кнопка **«Копировать JSON»** в Настройках подставляет полный путь автоматически):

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

Для **OpenCode** (`~/.config/opencode/opencode.json`):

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
