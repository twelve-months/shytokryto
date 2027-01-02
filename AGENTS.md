# Инструкции для ИИ-ассистента — `shytokryto` (`v0.1.5`)

> **Приватность и секреты (строго):** ключи (`uuid`, `publicKey`/`privateKey`, `shortId`, `hy2Password`, `vpnSubUrl`, `subUrlsById`, `panel3xuiPath`, `panel3xuiUsername`/`Password`, `clashApiSecret`, `githubUpdateToken`, `remoteSingBoxUrl`), реальные IP, домены и домашние пути **никогда** не коммитятся в git, не пишутся в `config_state.json` в открытом виде и не выводятся в ответы или логи.
> Секреты хранятся в `SecretsVault` (`~/Library/Application Support/shytokryto/secrets.vault`, `AES-256-GCM`, ключ `~/.config/shytokryto/vault.key` `0600`, зеркало `secrets_runtime.json` `0600`). В примерах используй только RFC 5737 (`198.51.100.0/24`, `203.0.113.0/24`), страну `DE` и `example.com`.

## Быстрые команды

- **Проверки:** `python3 scripts/build.py --check` (`mise run check`) и `python3 scripts/build.py --secrets-only` / `gitleaks detect --source . --no-git` (`mise run secrets-check`). `mise` опционален — хватает Python 3.9+.
- **Обновление Mac (VPN включён):** `bash scripts/install.sh --no-ks` (не трогает активные службы при совпадении скриптов).
- **Сайт и релиз:** `python3 scripts/build_site.py --out /tmp/shytokryto-site-check`, `python3 scripts/build.py --dmg` (`dist/shytokryto.dmg` + `SHA256SUMS`), `python3 scripts/build.py --screenshots`.

---

## 0. Развёртывание для нового пользователя с нуля

1. **Проверки (read-only):**
   - Подтверди **macOS 15+** (`sw_vers`, Universal `arm64`/`x86_64`), рабочий **Python 3.9+** (Homebrew, python.org или `xcode-select -p`; в чистой macOS `/usr/bin/python3` — заглушка), SSH (`~/.ssh/id_ed25519`), туннель (`shytokryto status --no-ip --json`) и сторонний VPN (`thirdPartyVpn` / `scutil --nc list`). **Чужой VPN не выключай до финала** (через него скачаются пакеты и базы).
2. **Короткий опрос (одним списком до правок и до `sudo`):**
   - **Режим:** **`Двойной · VPN + VPS`**, личный **`VPS`** или **`Только VPN`**?
   - **Подписки (`2+`):** есть ли ссылки? Секретные URL в чат не запрашивай — открой UI (`shytokryto ui open subscriptions` / `shytokryto_app_ui`) или локальный `shytokryto sub add`. Про выбор (`БС`, звонки, `P2P`) сверься с [docs/11-vpn-providers.md](docs/11-vpn-providers.md) (`shytokryto docs read 11` / `shytokryto_docs`).
   - **VPS (если нужен):** чистый **Ubuntu 22.04+** / **Debian 12+** (`IP`, SSH-порт, вход по ключу/паролю — **пароль `root` в чат не проси**)? Есть домен (`edge.example.com`, Cloudflare строго `DNS Only`) под `Self-SNI` (`Personal notes` / своя статика в `/var/www/shytokryto/`) или внешний TLS 1.3 SNI (`www.microsoft.com`, `dl.google.com`, `addons.mozilla.org`, `www.amd.com`; никогда `*.vercel.app` / `*.netlify.app`)?
   - **Направления и опции:** какие страны (**`RU`**, **`BY`**, **`AZ`**), оставить ли **`Запретить DIRECT = ON`**, `strictVpsIpLock = ON`, `Fallback SNI 8444/tcp`, настроить ли браузеры (`shytokryto browser`) и найти домены игр/сервисов (`shytokryto discover` / `shytokryto_discover`)? Нужны ли QR/архивы под **RabbitHole**, **Clash Mi**, **sing-box** или роутеры? Какие из 6 MCP-клиентов подключить (**Claude Code**, **Claude Desktop**, **Grok Build**, **Antigravity**, **Codex CLI**, **Qwen Code**)?
3. **Установка на Mac (по согласию на `sudo`):**
   - 4 пути:
     - **в одну команду (`curl`):** `curl -fsSL https://raw.githubusercontent.com/twelve-months/shytokryto/main/install.sh | sh` (проверяет macOS 15+ и Python 3.9+, качает Universal DMG `arm64+x86_64`, сверяет `SHA256SUMS`, снимает карантин, ставит `.app`, обёртку `~/.local/bin/shytokryto` и `mihomo`);
     - **Homebrew Cask:** `brew tap twelve-months/shytokryto https://github.com/twelve-months/shytokryto && brew trust twelve-months/shytokryto 2>/dev/null || true && brew install --cask shytokryto` (для ad-hoc может понадобиться `xattr -cr /Applications/shytokryto.app`);
     - **из исходников:** `bash scripts/install.sh --with-deps --no-ks` (`mihomo`, `sing-box`, `LuLu` через `brew` или GitHub Releases SHA-256; опционально `mise run bootstrap`);
     - **Universal DMG вручную:** скачать [последний релиз](https://github.com/twelve-months/shytokryto/releases/latest) (`arm64 + x86_64`), сверить `SHA256SUMS`, перенести `.app` в `/Applications` и при необходимости снять карантин (`xattr -cr /Applications/shytokryto.app`).
4. **SSH, VPS, подписки, базы и переезд:**
   - При отсутствии ключа создай `ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519 && chmod 600 ~/.ssh/id_ed25519` (`-o BatchMode=yes -o IdentityAgent=none -o IdentitiesOnly=yes`). Если сервер ждёт пароль — дай команду `ssh-copy-id -i ~/.ssh/id_ed25519.pub [-p <PORT>] root@<VPS_IP>`.
   - Для `Self-SNI` проверь `dig +short A <DOMAIN>`, залей `vps/setup-vps.sh vps/shytokryto-subgen.py vps/vps_ops.py cli/_common.py cli/rules_sync.py` в `/root/` и запусти `/root/setup-vps.sh [--domain <DOMAIN>] [--ssh-port <PORT>]`.
   - Привяжи сервер (`shytokryto vps set ... --json`), добавь подписки локально, синхронизируй базы **до старта**: `shytokryto rules sync --force --json && shytokryto apply`.
   - **Переезд (`thirdPartyVpn.detected == true`):** попроси выключить старый VPN и снять с автозапуска до запуска `shytokryto on`, проверь `diag --json` и `ping --json`, затем `shytokryto ks on`.
5. **Финализация и MCP:**
   - Подтверди `shytokryto status --no-ip --json` и `shytokryto diag --json` (`issues == []`, `thirdPartyVpn.detected == false`).
   - Вызови `shytokryto mcp clients --json`, подключи **текущий ИИ-клиент** (`shytokryto mcp connect <client> --json`) и спроси пользователя, добавить ли остальные найденные клиенты (`claude-desktop`, `claude-code`, `grok-build`, `antigravity` в `~/.gemini/config/mcp_config.json` с очисткой устаревшего `~/.gemini/antigravity/mcp_config.json`, `codex`, `qwen-code`).
   - Открой QR в UI (`shytokryto ui open setup` — без вывода `/sub-<token>/` в чат), напомни про одобрение **LuLu** и советы из [docs/03-mobile.md](docs/03-mobile.md) и [docs/04-devices.md](docs/04-devices.md).
6. **Удаление с Mac (только по запросу пользователя):**
   - Предупреди об остановке туннеля и дождись подтверждения. Отключи MCP (`shytokryto mcp disconnect all --json`) и запусти `shytokryto uninstall --yes` (или **Настройки → Сброс и удаление**).
   - Убедись, что `pfctl -a com.apple/shytokryto -sr`, `local.shytokryto.*`, `/Applications/shytokryto.app` и `~/.local/bin/shytokryto` удалены. Уточни, что VPS не тронут.

---

## 1. Непрерывность живого VPN и песочница (КРИТИЧНО)

- Агент часто работает прямо поверх активного туннеля `shytokryto` пользователя — ошибка в живых конфигах или остановка туннеля мгновенно оборвёт сеть.
- **Изоляция тестов:** для всех тестов, прогонов миграций, `--self-test-ui` и `--mock-screenshots` всегда передавай `SHYTOKRYTO_SANDBOX_DIR=<tmp_dir>`. Никогда не трогай `/var/db/shytokryto/ctl`, `~/Library/Application Support/shytokryto` и не вызывай `shytokryto off` или экспериментальный `apply` посреди задачи.
- **Однократное живое применение:** сначала проверь конфиги в песочнице (`sing-box check -c ...`, `mihomo -t -f ...`), а `bash scripts/install.sh --no-ks` запускай один раз в самом конце.
- **Безопасная подмена `.app`:** [build.py](scripts/build.py) и [install.sh](scripts/install.sh) обязаны дождаться выхода старого `shytokryto` (`pgrep -x shytokryto`) до записи бинарника, чтобы старый процесс в памяти не затёр миграцию.

---

## 2. Карта модульных инструкций (Progressive Disclosure)

Перед работой в конкретной подсистеме **обязательно прочитай** соответствующий локальный `AGENTS.md` и релевантный гайд в [docs/](docs):

| Область | Файл инструкций | Что покрывает |
| :--- | :--- | :--- |
| **macOS App & Daemons** | [macos/AGENTS.md](macos/AGENTS.md) | 20 Swift-файлов, Tahoe UI-гарды (`SmallSpinnerView`, `Layout`, тумблеры), `SecretsVault`, `AppUpdater`, `#"""` Python в `VPSMonitor.swift`, демоны `cored`/`killswitch`, `reset`/`uninstall` |
| **Routing, Subgen & VPS** | [vps/AGENTS.md](vps/AGENTS.md) | `shytokryto-subgen.py`, логи `error` + RAM Fake-IP, `vpn_only`, DoH/пробы, iOS/Android лимиты и `БС`/`P2P`/VoIP инварианты, `setup-vps.sh`, `3x-ui 3.12+`, Caddy `route`, `rotate-keys` |
| **CLI, Diag & MCP** | [cli/AGENTS.md](cli/AGENTS.md) | Python 3.9 stdlib-only, изоляция `SHYTOKRYTO_SANDBOX_DIR`, 34 команды CLI, 31 инструмент MCP и 6 клиентов, SHA-256 проверка дрейфа демонов/VPS, `rules_sync.py` |
| **Site & GitHub Pages** | [site/AGENTS.md](site/AGENTS.md) | Resurf minimalism, сквирклы, сравнение `#compare`, `AVIF --yuv 444`, стерильные скрины, SEO/GEO/LLMO, запрет email на сайте, исключение `AGENTS.md` из деплоя |
| **Справка (13 RU + 13 EN)** | [docs/00-how-to-use.md](docs/00-how-to-use.md) | Архитектура (`01`), клиенты/роутеры (`03`, `04`), защита (`05`), VPS (`07`), выбор VPN-провайдера (`11`), полный справочник CLI/MCP ([docs/12-cli-mcp.md](docs/12-cli-mcp.md)) |
| **Встроенные промпты** | [macos/Assets/ai-prompt-ru.md](macos/Assets/ai-prompt-ru.md) | Сжатый контекст приложения (RU и [EN](macos/Assets/ai-prompt-en.md)), вшиваемый в Настройки `.app` |

---

## 3. Проверки, ветвление и релизы

- **Ветвление:** новые изменения — в ветках (`feat/<slug>`, `fix/<slug>`, `docs/<slug>`) с локальной изоляцией git-профиля; без экспериментальных коммитов прямо в `main`.
- **Чеклист перед merge / релизом:**
  1. `python3 scripts/build.py --check && python3 scripts/build.py --secrets-only` (`0` ошибок `swiftc`, `0` утечек, все гейты).
  2. `python3 scripts/build.py --dmg` (Universal `arm64 + x86_64`), перенести `sha256` из `dist/SHA256SUMS` в [Casks/shytokryto.rb](Casks/shytokryto.rb) и перепроверить `--check`.
  3. Обновить `/Applications/shytokryto.app` (`bash scripts/install.sh --no-ks`) и проверить `shytokryto status --no-ip --json` + `shytokryto diag --json`.
  4. Опубликовать коммит/тег/релиз (`dist/shytokryto.dmg`, `dist/SHA256SUMS`) и дождаться `success` у `CI` и `Deploy Site to GitHub Pages`.

## 4. Синхронизация и консультации

- UI и документация ведутся строго на **RU (по умолчанию)** и **EN**.
- При ответах про мобильных/роутерных клиентов, DNS/SNI, провайдеров, диагностику или CLI/MCP всегда сверяйся со «Справкой» ([docs/](docs)).
- Меняя поведение, CLI/MCP, UI или сайт, в том же коммите синхронизируй `docs/`, `docs/en/`, [README.md](README.md), [README.en.md](README.en.md), профильные `*/AGENTS.md`, `ai-prompt-{ru,en}.md` и `site/` (`python3 scripts/build_site.py --sync`).
- **Редактура пользовательских текстов:** прогоняй правки в `site/`, `README*.md` и `docs/` через три локальных скилла проекта в `.agents/skills/` (`humanizer-ru-en`, `stop-slop`, `antislop-copywriting`) без установки в глобальные каталоги — убирай канцелярит, AI-штампы и декоративные тире-паузы, сохраняя все факты без выдумок.
