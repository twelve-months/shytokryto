<div align="right">
  <strong>Русский</strong> · <a href="README.en.md">English</a>
</div>

<div align="center">
  <img src="site/assets/hero-sculpture-440.png" width="164" height="164" alt="shytokryto icon" />
  <h1>shytokryto</h1>
  <p><strong>Мультипрофильный контроллер раздельного туннелирования и антифрод-маршрутизации для macOS, личного VPS, телефонов, ТВ и роутеров</strong></p>
  <p>
    <sub>От русского идиоматического выражения <strong>«шито-крыто»</strong> — когда всё устроено чисто, аккуратно и без лишних следов: дома и сервисы открываются по своим прямым маршрутам, звонки не рвутся, а заграничные подписки и антифрод не видят прыжков IP.</sub>
  </p>
  <hr />
  <p>
    <a href="https://twelve-months.github.io/shytokryto/"><strong>Сайт проекта</strong></a> · <a href="https://github.com/twelve-months/shytokryto/releases">Релизы</a> · <a href="CONTRIBUTING.md">Правила разработки</a> · <a href="SECURITY.md">Безопасность</a> · <a href="AGENTS.md">Инструкция ИИ (AGENTS.md)</a>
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

## Что делает `shytokryto`

`shytokryto` объединяет ядра **`mihomo` 1.19+** и **`sing-box` 1.14+**, системный Kill Switch на `pf` и нативный интерфейс на SwiftUI — **от одной коммерческой подписки до 2-хоповой цепи `VPN → личный VPS`** (бесплатно для личного использования · код открыт для аудита под лицензией PolyForm Strict 1.0.0).

| Направление | Что умеет |
| :--- | :--- |
| **Режимы и профили** | `Двойной · VPN + VPS`, `Только мой VPS` и `Только VPN` (без личного сервера); независимые профили и multi-Mac изоляция на одном VPS |
| **Страны `RU / BY / AZ`** | Одновременные направления с тумблерами `Запретить DIRECT`, защита выходного IP VPS и чистые мульти-GeoIP базы без IP-чекеров |
| **Резерв БС, звонки и игры** | 10 протоколов (`VLESS/XHTTP`, `AnyTLS`, `WireGuard/AWG` и др.), 3-ярусный резерв `EU → Резерв → БС` (`WS 101` + `XHTTP`), `Звонки Авто`, Real-IP для игр |
| **Браузеры и тест утечек** | Политики приватности (`DoH`, геолокация, `WebRTC`), установка `Spoof Timezone` / `WebRTC Leak Prevent` / `uBlock` и локальный тест утечек |
| **Телефоны, ТВ и роутеры** | QR-подписки и офлайн-архивы `.zip`/`.yaml`/`.json` для **RabbitHole**, **Clash Mi**, **sing-box**, **OpenWrt** и **Keenetic** |
| **Приватность и защита** | Ноль телеметрии и облачных аккаунтов, `SecretsVault` (`AES-256-GCM` + **Touch ID**), `No-Logs` на VPS, `pf` Kill Switch и пауза для Captive Wi‑Fi |

<details>
<summary>Подробности архитектуры, пулов и защиты</summary>

- **Режимы и мультипрофили:** режим `Только VPN` полностью вырезает ключи и домены VPS; при синхронизации нескольких Mac на один VPS каждый компьютер пишет в свой `/etc/shytokryto/profiles/<instanceId>__<profileId>.json`, не затирая чужие профили.
- **Отказоустойчивость (`20` с guard):** 10 поддерживаемых протоколов (`VLESS` вкл. `XHTTP`, `Trojan`, `Hysteria2`, `TUIC`, `Shadowsocks`, `VMess`, `AnyTLS`, `WireGuard` / `AmneziaWG` в `mihomo`, `SOCKS5`, `HTTP`), пулы `VPN Быстрый Авто` (`DE > NL > CH`), `VPN Резерв Авто`, `VPN (БС) Авто` (выделение БС-узлов из подписок с живой L7-проверкой `TLS + WS 101` и поддержкой `VLESS + XHTTP`) и 4-ярусный fallback `VPS`, плюс `Жёсткая защита IP моего VPS · антифрод` (`strictVpsIpLock`).
- **Звонки и браузерный WebRTC:** отдельный 1-хоп пул **`Звонки Авто`** для Telegram, WhatsApp, FaceTime, Discord, Zoom, Google Meet, Slack/Chime, Figma, Miro, Teams и Webex; эфемерные WebRTC UDP-порты защищены от перехвата, а `UDP/443 QUIC` выборочно пропускается только для лёгкого control/Real-Time трафика.
- **Игры, торренты и DNS:** 8 пресетов игр (`Steam`, `Roblox`, `MLBB`, `Riot Games`, `Epic Games`, `Battle.net`, `EA`, `Supercell`) держатся в **Real-IP DNS** мимо `Fake-IP`, а боевые UDP/TCP-порты подняты выше `QUIC REJECT` и `STUN`; **`🧲 Торренты`** блокирует BitTorrent/DHT/eMule, DNS идёт по 3-ярусному pinned DoH (**Control D** → **RethinkDNS** → резерв **БС**, IPv6 отключён), а `ru-blocked-ip` (`runetfreedom`) + мульти-GeoIP тянутся с fallback через `cdn.jsdelivr.net`.
- **Клиенты и безопасность:** на мобильном Clash Mi отключён неаутентифицированный `mixed-port: 7890`, локальный Clash API защищён 256-битным Bearer-токеном и CORS, а Kill Switch `pf` (`com.apple/shytokryto`) полностью режет утечки при падении туннеля и оставляет 5-минутную паузу для Wi‑Fi в отелях.

</details>

## Как устроен трафик

```mermaid
flowchart LR
  App["Mac / iOS / Android / Router"] --> Core["mihomo 1.19+ / sing-box 1.14+ (TUN + Fake-IP)"]
  Core -->|"LAN / DHCP / AirDrop / SSH 22"| Direct["DIRECT"]
  Core -->|"RU · BY · AZ (при DIRECT = OFF → VPN Авто)"| Regional["VPS / VPN РФ·РБ·АЗ / DIRECT"]
  Core -->|"Telegram · WhatsApp · Zoom · Meet · Slack"| Calls["Звонки Авто (1-hop fast pool)"]
  Core -->|"Steam · MLBB · боевые UDP/TCP (Real-IP)"| Games["🎮 Игры / VPN Игры Авто"]
  Core -->|"🌍 Мир / Стриминг / Банки / ИИ"| Chain["VPN Авто → VPS (2-hop) · 4-tier fallback"]
```

## Быстрый старт

### Вариант A · В одну команду на чистом Mac (рекомендуется)

```bash
curl -fsSL https://raw.githubusercontent.com/twelve-months/shytokryto/main/install.sh | sh
```

> [!NOTE]
> Universal `.dmg` (`arm64` + `x86_64`, macOS 15+) без `git`, `brew`, `mise` и полного Xcode: скрипт сам проверит macOS 15+ и рабочий Python 3.9+ (Homebrew или `xcode-select --install`, так как в чистой macOS `/usr/bin/python3` — заглушка), скачает последний `shytokryto.dmg`, сверит `SHA256SUMS`, снимет карантин `xattr -cr`, поставит `/Applications/shytokryto.app`, POSIX-обёртку `~/.local/bin/shytokryto`, ядро `mihomo` и запустит мастер настройки.

### Вариант B · Через Homebrew или готовый `.dmg`

```bash
brew tap twelve-months/shytokryto https://github.com/twelve-months/shytokryto
brew trust twelve-months/shytokryto 2>/dev/null || true
brew install --cask shytokryto
```

> [!NOTE]
> Команда `brew trust` нужна только в Homebrew 7+ (на старых версиях просто пропустится). Если устанавливать из готового `shytokryto.dmg` с релизов без Homebrew и терминала, мастер первого запуска и Настройки сами скачают `mihomo` / `sing-box` / `LuLu` напрямую с официальных GitHub Releases (с проверкой SHA-256) и установят системные службы в 1 клик.
> Поскольку релизные `.app` подписаны ad-hoc без Apple Developer ID, при ручной установке `.dmg` или через Homebrew Gatekeeper может попросить снять карантин: `xattr -cr /Applications/shytokryto.app`.

При первом запуске откройте приложение в менюбаре — мастер настроит недостающие компоненты и системные службы (`mihomo` / `sing-box` + `pf` Kill Switch).

### Вариант C · Из исходников на macOS 15+ (Sequoia / Tahoe)

```bash
git clone https://github.com/twelve-months/shytokryto.git
cd shytokryto
bash scripts/install.sh --with-deps
```

> [!NOTE]
> Полный Xcode, `mise` и сторонние PyPI-пакеты не требуются — достаточно `xcode-select --install` и стандартного Python `3.9+` (либо Homebrew `python`; при отсутствии Homebrew скрипт сам скачает `mihomo` и `sing-box` с GitHub Releases по SHA-256). При установленном `mise` также доступна команда `mise run bootstrap`.

### Вариант D · Настройка через ИИ-ассистента (рекомендуется)

Скопируйте этот промпт вашему ИИ-агенту (Antigravity, Claude Code, Codex, Grok Build, Qwen Code) — клонировать репозиторий заранее не обязательно:

> [!TIP]
> *«Прочитай Раздел 0 в `https://github.com/twelve-months/shytokryto/blob/main/AGENTS.md`: установи `shytokryto` (через `install.sh`, Homebrew Cask, `scripts/install.sh` или `mise`), проверь активный сторонний VPN, спроси режим (`VPN + VPS` / `VPS` / `Только VPN`), направления (`RU`/`BY`/`AZ`) и параметры VPS (без паролей и ссылок подписок в чат), подключи `shytokryto mcp` в текущий клиент, спроси нужно ли добавить остальные найденные клиенты и проверь через `shytokryto diag --json`. Если позже попрошу удалить — выполни чек-лист удаления оттуда же.»*

Ассистент сам проверит окружение (macOS 15+, Python 3.9+ и сторонний VPN), установит приложение на Mac, при наличии сервера настроит VPS, подключит подписки, синхронизирует базы `RU / BY / AZ`, подключит MCP и проверит работу диагностикой `diag --json`.

## Развёртывание личного VPS (опционально)

> [!NOTE]
> Если у вас нет собственного VPS, пропустите этот шаг — используйте режим **`Только VPN`** на Mac и офлайн-экспорты (`.zip` / `.yaml` / `.json`) в разделе **«Установки»**.

На чистом сервере **Ubuntu 22.04+** или **Debian 12+** (рекомендуются Ubuntu 24.04 / Debian 12):

```bash
scp vps/setup-vps.sh vps/shytokryto-subgen.py vps/vps_ops.py cli/_common.py cli/rules_sync.py root@203.0.113.10:/root/
ssh root@203.0.113.10 'chmod +x /root/setup-vps.sh && /root/setup-vps.sh'
```

Поднимаются `3x-ui 3.12+` (`VLESS + Reality + Vision` на `443/tcp` и опциональный `XHTTP` на `8443/tcp`), `Hysteria2` (`443/udp`), `Caddy` (Self-SNI маскировка + TLS + выдача подписок по профилям), `BBR`, `No-Logs` и автообновление правил `shytokryto-subgen.timer`. Полная пошаговая инструкция — в [Справке · Архитектура](docs/01-architecture.md) и [Настройке VPS](docs/07-vps-troubleshooting.md).

## Шпаргалка по CLI (`shytokryto`)

| Команда | Назначение |
| :--- | :--- |
| `shytokryto status --no-ip` | Статус ядра, Kill Switch, `LuLu`, профилей и маршрутов |
| `shytokryto diag --json` | Полная диагностика утечек DoH, Fake-IP, VoIP STUN, VPS и профилей |
| `shytokryto ping --json` / `fix --json` | Замер задержек цепочек и точечное автолечение сбойных групп |
| `shytokryto on` / `off --all` / `reconnect` | Включить туннель, полностью снять защиту или переподключить ядро |
| `shytokryto ks on\|off` / `captive on\|off` | Управление Kill Switch `pf` и 5-минутной паузой для Wi‑Fi в отеле |
| `shytokryto engine <mihomo\|sing-box>` | Переключение активного ядра на macOS в 1 команду |
| `shytokryto profile list\|use\|create\|rename\|subs\|delete` | Управление независимыми профилями и привязанными подписками |
| `shytokryto sub list\|add\|refresh` | Добавление и обновление коммерческих подписок |
| `shytokryto browser list\|policy\|webrtc\|ext` | Политики приватности браузеров, строгий WebRTC и расширения |
| `shytokryto rules sync --force --json` | Принудительная синхронизация чистых баз `RU / BY / AZ` (+ `cdn.jsdelivr.net` fallback) |
| `shytokryto vps status\|check\|update\|sync\|clean-logs` | Статус VPS, безопасное обновление стека (`3x-ui`/`Hysteria2`/`apt`), синк профилей и сброс логов |
| `shytokryto backup export\|import <путь>` | Зашифрованная `AES-256-GCM` резервная копия всех профилей и секретов |
| `shytokryto mcp [clients\|connect\|disconnect]` | Локальный stdio MCP-сервер (31 безопасный инструмент) и подключение к клиентам в 1 команду |
| `shytokryto docs list\|read\|search` | Чтение и поиск по встроенной «Справке» (вкл. рекомендации по VPN-подпискам) |
| `shytokryto ui state\|open [раздел]` | Текущая вкладка в `shytokryto.app` и переключение на нужный раздел / QR |
| `shytokryto discover connections\|lookup\|search` | Поиск доменов, портов и процессов игр/приложений по живому трафику и базе `v2fly` |

### Локальный MCP-сервер (`shytokryto mcp`)

Для **Claude Desktop**, **Claude Code**, **Grok Build**, **Antigravity**, **Codex CLI** и **Qwen Code** встроен лёгкий локальный `stdio` MCP-сервер на чистом Python (запускается самим ИИ-клиентом по требованию с нулевой нагрузкой в простое, без доступа к секретам `SecretsVault` и деструктивным командам). Открывает **31 инструмент** — управление маршрутами, правилами, играми, профилями, браузерами, диагностикой, обновлением стека VPS, чтением встроенной «Справки» (`shytokryto_docs`), просмотром активной вкладки и открытием нужного экрана UI (`shytokryto_app_ui`), а также поиском доменов/процессов приложений и игр (`shytokryto_discover`). Подключается в 1 клик в **Настройки → CLI, MCP и ИИ-ассистенты** или командой `shytokryto mcp connect <client>` (см. также Раздел 0 [AGENTS.md](AGENTS.md) и полный справочник по всем **34** командам CLI и **31** инструменту MCP в [docs/12-cli-mcp.md](docs/12-cli-mcp.md) или через `shytokryto --help`):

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

## Структура репозитория

| Путь | Назначение |
| :--- | :--- |
| `macos/Sources/` (`20` файлов) | Нативное приложение SwiftUI (`AppDelegate`, `ConfigStore`, `SecretsVault`, `VPSMonitor`, `QRCodeViews`, `RoutesAndRulesViews`, `UIComponents` и др.) |
| `macos/Assets/` | Иконки статуса, флаги, логотипы клиентов, превью и встроенные промпты `ai-prompt-{ru,en}.md` |
| `*/AGENTS.md` | Модульные инструкции ИИ-ассистентов (`AGENTS.md`, `CLAUDE.md` и `macos/` / `vps/` / `cli/` / `site/`) |
| `macos/daemons/` | Системные службы `LaunchDaemon` (`shytokryto-cored.sh`, `shytokryto-killswitch.sh`, правила `pf`) |
| `cli/` | Управляющий CLI `shytokryto.py`, локальный MCP-сервер `shytokryto_mcp.py`, движок `apply.py`, диагностика `diag.py`, синхронизатор баз `rules_sync.py` и `_common.py` |
| `vps/` | Установщик `setup-vps.sh`, генератор клиентских конфигов `shytokryto-subgen.py`, общие хелперы `vps_ops.py` |
| `tests/` (`8` наборов) | Статические и док-гейты, матрица маршрутизации 3×3×3, парсеры 10 протоколов (вкл. `AnyTLS`, `WireGuard`/`AWG`, `SOCKS5`, `HTTP`), sandbox CLI/демонов, тесты онбординга/поиска и хаос-тест фейловера |
| `docs/` и `docs/en/` (`00..12.md`) | Двуязычная встроенная «Справка» (сценарии, телефоны, роутеры, DNS/антифрод, CLI/MCP и сравнение решений) |
| `scripts/` | `install.sh`, `doctor.sh`, `build.py` (сборка, `--secrets-only`, `--check`, `--screenshots`, `--dmg`), `build_site.py` |
| `Casks/shytokryto.rb`, `.github/workflows/ci.yml` | Формула Homebrew Cask и автопроверки GitHub Actions (Linux + macOS) |

## Проверки и разработка

```bash
python3 scripts/build.py --check          # Секреты, Python, shellcheck, docs/проза ИИ, 8 наборов тестов, swiftc -O и --self-test-ui
python3 scripts/build.py --secrets-only   # Сканирование утечек секретов и личных данных (+ gitleaks)
python3 scripts/build.py --dmg            # Сборка подписанного установочного образа dist/shytokryto.dmg и SHA256SUMS
```

*(Опционально для разработчиков в `mise.toml` настроены короткие алиасы `mise run check`, `mise run secrets-check`, `mise run dmg` и `mise run deps`.)*

## Документация

| Русский | English |
| :--- | :--- |
| [Как пользоваться: профили и маршруты](docs/00-how-to-use.md) | [How to Use](docs/en/00-how-to-use.md) |
| [Архитектура, ядра и DNS](docs/01-architecture.md) | [Architecture & DNS](docs/en/01-architecture.md) |
| [Сценарии работы: Двойной, VPS, Только VPN](docs/02-scenarios.md) | [Operating Modes](docs/en/02-scenarios.md) |
| [Телефоны и планшеты](docs/03-mobile.md) | [Phones & Tablets](docs/en/03-mobile.md) |
| [Роутеры OpenWrt / Keenetic, ТВ и ПК](docs/04-devices.md) | [Routers, TV & PCs](docs/en/04-devices.md) |
| [Защита от утечек и Kill Switch](docs/05-protection.md) | [Protection & Kill Switch](docs/en/05-protection.md) |
| [Браузеры, DoH и разработка](docs/06-browsers-dev.md) | [Browsers & Development](docs/en/06-browsers-dev.md) |
| [Обслуживание VPS и Self-SNI](docs/07-vps-troubleshooting.md) | [VPS Troubleshooting](docs/en/07-vps-troubleshooting.md) |
| [Тесты на утечки IP, DNS и WebRTC](docs/08-leak-tests.md) | [Leak Tests](docs/en/08-leak-tests.md) |
| [Словарь терминов](docs/09-glossary.md) | [Glossary](docs/en/09-glossary.md) |
| [Почему сделано именно так](docs/10-decisions.md) | [Architecture Decisions](docs/en/10-decisions.md) |
| [Выбор VPN-провайдера](docs/11-vpn-providers.md) | [Choosing a VPN Provider](docs/en/11-vpn-providers.md) |
| [CLI, локальный MCP и ИИ-ассистенты](docs/12-cli-mcp.md) | [CLI, Local MCP & AI Assistants](docs/en/12-cli-mcp.md) |

## Дорожная карта (Roadmap · v0.2.0 → v0.3.0)

Планируемые направления развития (подробный чеклист — в [TODO.md](TODO.md)):

### v0.2.0 · Кроссплатформенный порт (Flutter + поэтапная унификация на Go)

- **Десктоп Windows 10/11 и Linux на Flutter** *(нативное Swift-приложение на macOS сохраняется; сам Flutter UI разрабатывается и проверяется локально на macOS, Windows и Linux)*: готовые сборки **Windows** (`.exe`, `.msi`, `portable.zip`), **Ubuntu / Debian / Mint** (`.deb` `amd64`/`arm64`), **Fedora / openSUSE** (`.rpm` `x86_64`/`aarch64`) и **Any Linux** (`.AppImage` `amd64`/`arm64`), системный сервис на **Go** (`WFP` / `nftables` Kill Switch, автозапуск, политики браузеров) поверх существующего Python-бэкенда на старте.
- **Унификация бэкенда на Go + собственный Android-клиент** *(этап 2 после десктопа)*: перенос `subgen`/`rules_sync`/`CLI`/`diag`/`MCP` в единый бинарник **Go** (без зависимости от Python на ПК и VPS) и в общий `.aar` (`gomobile` вместе с ядрами `mihomo`/`sing-box`) + Kotlin `VpnService` на той же Flutter-базе (1-тап `БС`, маршруты и автономная работа).

### v0.3.0 · Новые возможности

- **Несколько личных VPS (`Multi-VPS`):** глобальный список серверов в разных странах, выбор выходного VPS на уровне каждого профиля, раздельные SSH-алиасы и `3x-ui` Auto-SSO без потери `strictVpsIpLock`.
- **Больше стран и региональных направлений:** независимые направления (`KZ`, `TR`, `UZ`, `GE` и др.) с раздельными очищенными базами `GeoIP`/`Geosite` и предохранителем `Запретить DIRECT`.
- **Гостевые приглашения к VPS без SSH:** персональные клиентские ключи и `/sub-<token>/` для друзей с отзывом в 1 клик без выдачи `root` SSH и доступа к панели `3x-ui`.
- **Просмотр серверов внутри подписок:** раскрываемый список узлов (страна, протокол, порт, тег, фильтр) прямо в карточках **«Подписки VPN»**.
- **Экран «Что нового»:** краткая сводка изменений при обновлении приложения.

## Лицензия и контакты

Исходный код открыт для аудита и бесплатного некоммерческого использования под лицензией [PolyForm Strict 1.0.0](LICENSE). Модификация, ребрендинг, распространение и коммерческое использование запрещены без отдельной лицензии автора. По вопросам лицензирования и обратной связи: [twelve.months.one.year@gmail.com](mailto:twelve.months.one.year@gmail.com).
