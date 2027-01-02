# Серверный стек VPS, 3x-ui Auto-SSO, No-Logs и CLI

## Схема серверного стека на VPS

```mermaid
flowchart TD
    subgraph Ext["Внешний интернет · открытые порты файрвола UFW"]
        P22["22/tcp · SSH<br/>Вход строго по ключу (00-shytokryto.conf)"]
        P80["80/tcp · ACME<br/>Продление Let's Encrypt"]
        P443["443/tcp · Vision (по умолч.)<br/>VLESS Reality (mihomo + sing-box)"]:::accent
        P8443["8443/tcp · XHTTP (опционально)<br/>VLESS Reality (mihomo)"]:::accent
        P8444["8444/tcp · Fallback SNI<br/>Опциональный Vision-резерв (по умолч. выкл)"]
        PU443["443/udp · Hysteria2<br/>Скоростной QUIC"]:::green
    end
    subgraph Int["Внутренний контур loopback 127.0.0.1 · закрыт снаружи"]
        Caddy["Caddy Self-SNI · 127.0.0.1:9443<br/>TLS 1.3 сайт без Server/Alt-Svc + No-Logs (output discard)"]:::green
        XUI["Панель 3x-ui · 127.0.0.1:33489<br/>1-клик Auto-SSO через SSH + RethinkDNS → Control D DoH"]:::amber
        Cert["sync-hy2-cert.path + .timer<br/>Автосинхронизация SSL → Hysteria2"]
        Subgen["shytokryto-subgen.timer (каждый час, суточные rules >= 72000s, порог 3h)<br/>Сборка /sub-TOKEN/ (mihomo.yaml / mihomo-ios.yaml / sing-box.json / sing-box-ios.json) + rules/"]:::accent
    end
    P443 -->|"Внутренняя маршрутизация на 127.0.0.1"| Caddy
```

> В панели Cloudflare для домена сервера (например, `edge.example.com`) всегда должен быть включён режим **DNS Only (серое облако)**. Проксирование Cloudflare несовместимо с Reality и Hysteria2. Используются строго официальные релизы `MHSanaei/3x-ui` и `apernet/hysteria`.

## Self-SNI, сторонние SNI-цели и резервный канал `8444/tcp`

- **Отключаемый `Self-SNI`:** если у тебя нет собственного домена или хочется временно отказаться от локального Caddy TLS, в разделе **«VPS»** переключатель **`Self-SNI`** можно выключить (приложение покажет подтверждение последствий). Тогда сервер и клиенты переключатся на надёжную публичную TLS 1.3 цель (`www.microsoft.com`, `dl.google.com`, `addons.mozilla.org`, `www.amd.com` или твой домен).
- **Почему `*.vercel.app` и `*.netlify.app` не подходят для `Self-SNI`:** эти поддомены терминируют TLS на общем облачном прокси Cloudflare / Fastly — ты не можешь привязать `A`-запись чужой платформы на IP своего VPS и получить локальный сертификат Let's Encrypt в Caddy. Для `Self-SNI` нужен собственный домен/поддомен с прямой `A`-записью на IP VPS (в Cloudflare — `DNS Only`), а без домена лучше использовать список проверенных зарубежных TLS 1.3 сайтов.
- **Готовый домен и своя статика:** покупать отдельный домен не обязательно — достаточно создать свободный поддомен на уже существующем своём домене (например, `edge.example.com` с прямой `A`-записью на IP VPS, Cloudflare `DNS Only`), не затрагивая основной сайт. Учитывай, что DNS и публичные CT-логи сертификатов показывают связь поддомена с IP сервера, поэтому для разделения личности лучше не использовать публичный рабочий/именной домен. Сайт на другом хостинге (Vercel/Netlify и т.п.) отдать напрямую под `Self-SNI` нельзя, а вот положить свой готовый статичный сайт прямо в `/var/www/shytokryto/` вместо заглушки `Personal notes` можно — `setup-vps.sh` не затирает существующий `index.html`.
- **Опциональный резервный SNI (`8444/tcp`, по умолчанию выключен):** при включении в разделе «VPS» (или через `shytokryto vps sni-fallback on`) сервер поднимает отдельный `VLESS + Reality + Vision` inbound на порту `8444/tcp` на **прямом 1-хоповом входе `VPS`** с независимым SNI-доменом (по умолчанию `dl.google.com`; при этом таблицы `clients` / `client_inbounds` `flow_override` в `3x-ui 3.12+` синхронизируются автоматически для портов `443`, `8443` XHTTP и `8444`, а 2-хоповые цепочки `VPN → VPS` всегда используют стандартный порт `443/tcp`, поскольку многие коммерческие VPN-провайдеры блокируют исходящий трафик на `8444`). Перед поездкой в регионы с жёсткой фильтрацией SNI включение `8444/tcp` и повторный `vps sync` дают телефону и Mac готовый белый SNI-резерв без необходимости перенастройки через SSH по прилёту. Внутри конфигурации прямой канал `VPS` работает в 4-ярусном строгом `type: fallback` (**`VPS · Основной (443/tcp)` → `VPS (Fallback SNI 8444/tcp)` → `VPN Авто → VPS` → `VPN (БС) Авто → VPS`**; в `sing-box` и при прямом выборе на Mac также доступен `Hysteria2 443/udp`) без ложных скачков из-за разницы пинга, с автоматическим возвратом на основной канал и защитой `strictVpsIpLock` на Mac.
- **Автономные базы правил на VPS (`/sub-<token>/rules/*.{srs,mrs}`):** мобильные профили загружают `.srs`/`.mrs` базы и саму подписку `vps_hosts` с VPS напрямую через `VPN Авто` (без `raw.githubusercontent.com` и без hairpin-петли), а домены коммерческих подписок при активном туннеле также идут через `🌍 Мир`.
- **Самолечение служб и сертификатов по SSH:** клиентский монитор запускает одиночные команды через единую очередь с **OpenSSH `ControlMaster=auto`** (`ControlPersist=45s`, чтобы `ufw limit 22/tcp` не обрывал частые вызовы, тогда как постоянный локальный туннель к `3x-ui` работает в изолированном `ControlMaster=no`), автоматически поднимает упавший `caddy` или `hysteria-server` и предупреждает заранее, если сертификату Let's Encrypt осталось мало дней.

## Приватность No-Logs, 1-клик Auto-SSO `3x-ui` и токены профилей

- **Режим No-Logs на VPS (активен по умолчанию):**
  - `Caddy` пишет логи в `output discard`;
  - `Xray` внутри `3x-ui` работает с `loglevel: none`, `access: none`, `error: none`;
  - `hysteria-server` перенаправлен systemd drop-in (`StandardOutput=null`, `StandardError=null`) в режиме No-Logs;
  - `systemd-journald` настроен в режиме `Storage=volatile` с хранением не дольше `1h` (`RuntimeMaxUse=16M`) и очисткой старых журналов.
  - При необходимости отладки во вкладке «VPS» можно временно включить хранение логов на `1`, `3`, `7` или `30` дней, а затем одним кликом вернуть No-Logs; кнопка **«Очистить логи»** (`shytokryto vps clean-logs`) в любой момент сбрасывает `journald` в ноль, обнуляет файлы логов Xray/Caddy/системы и кэш `apt` без перезапуска туннеля.
- **Панель `3x-ui` с 1-клик Auto-SSO через самовосстанавливающийся SSH-туннель:** порт `33489/tcp` полностью закрыт в UFW снаружи. По нажатию на кнопку открытия панели в разделе «VPS» приложение поднимает изолированный (`ControlMaster=no`) локальный SSH-туннель `127.0.0.1:<port> → 127.0.0.1:33489` строго по локальному файлу ключа (`-o IdentityAgent=none -o IdentitiesOnly=yes`, по умолчанию `~/.ssh/id_ed25519` или `IdentityFile` из `~/.ssh/config`, без SSH-агентов) и автоматически переподнимает его на том же локальном порту при перезагрузке `sing-box` или кратковременном обрыве Wi‑Fi. Надпись `Security warnings: Panel is served over plain HTTP — set up TLS for production` внутри веб-интерфейса `3x-ui 3.12+` на адресе `127.0.0.1` — это чисто косметическая клиентская проверка (`window.location.protocol !== 'https:'`): на самом деле трафик панели полностью зашифрован OpenSSH-туннелем от твоего Mac до VPS, поэтому **включать TLS в настройках самой 3x-ui нельзя** (это сломает локальный проброс и Auto-SSO).
- **Пер-профильные токены, Caddy `route { ... }` и отзыв ключей (`clean-other-macs`, `rotate-keys`):** каждый профиль `RoutingProfile` получает собственный 256-битный `remoteSubToken` (`/var/www/shytokryto/sub-<token>/{sing-box.json,sing-box-ios.json,mihomo.yaml,mihomo-ios.yaml}`), а генератор дедуплицирует узлы подписок по полному 12-кортежу и пишет `/etc/caddy/shytokryto-titles.caddy` с заголовками `profile-title: "shytokryto-<slug>"` (`>` defer-перезапись в Caddy), выставляя `profile-update-interval: "3"` (3 часа на телефоне при ежечасном таймере `OnCalendar=hourly` на VPS с суточным гейтом `72000s` на `rules_sync.py` и порогом свежести `10800s`). В Caddy директивы `@sb_ios` (`try_files` для `SFI` на iOS), `@mh_ios` (`try_files` для iOS `RabbitHole` / `Clash Mi` / `Everywhere` → `mihomo-ios.yaml`) и UA-гарды `@sb_ua_wrong` / `@mh_ua_wrong` обёрнуты в единый блок `route { ... }`, чтобы точный заголовок `Content-Type` (`application/json; charset=utf-8` или `text/yaml; charset=utf-8`) выставлялся **после** перезаписи пути. В разделе «VPS» доступны очистка профилей других Mac (`shytokryto vps clean-other-macs` с регистронезависимым сравнением UUID и удалением legacy-ключа `subToken` из `/etc/shytokryto/subgen.json`) и атомарный перевыпуск ключей VPS (`UUID`, `Short ID`, пароль `Hysteria2` с pre-check и одновременной сменой всех профильных `/sub-<token>/` и удалением старых каталогов `sub-*` — `shytokryto vps rotate-keys`), мгновенно отзывающий ранее выданные конфиги и QR-ссылки.
- **Таймер сертификата Hysteria2, BBR, лимиты дескрипторов и Xray Keep-Alive:** кроме path-unit `sync-hy2-cert.path`, работает страховочный `sync-hy2-cert.timer` (`cmp -s`, рестарт `hysteria-server` только при смене сертификата); модуль ядра `tcp_bbr` закреплён в `/etc/modules-load.d/99-shytokryto-bbr.conf`; для служб `caddy` (`LimitNOFILE=65536`), `x-ui` (`LimitNOFILE=524288`) и `hysteria-server` (`LimitNOFILE=524288`) настроены systemd drop-ins против нехватки сокетов под пиковой нагрузкой; в Xray включены `sniffing.routeOnly: true`, `sockopt` (`tcpKeepAliveIdle: 60`) и `ForceIPv4` на `freedom`, а перевыпуск ключей (`rotate-keys`) сохраняет права `root:hysteria` (`0640`) на `/etc/hysteria/config.yaml`.
- **Внутренний DoH и SNI в Xray / Hysteria2 (`setup-vps.sh` и `vps sync`):** внутренний `dns`-блок шаблона Xray в `3x-ui` направляет домены Meta/Facebook/Instagram (вкл. диплинки `fb.watch`, `fb.gg`, `instagr.am`, `ig.me`, `m.me`, `meta.com` — подробнее в [Архитектуре](01-architecture.md)) в **`Control D (76.76.2.11:443)`**, а для остальных доменов приоритизирует **`RethinkDNS (172.67.70.254:443)` → `Control D (76.76.2.11:443)`** (явный `hosts` для `sky.rethinkdns.com` и `p0.freedns.controld.com`), что снижает RTT без ошибок рукопожатия; при этом Hysteria2 сохраняет **`Control D`**. Существующие VPS обновляются автоматически при `shytokryto vps sync`.
- **Первый вход по SSH-ключу:** если сервер пока пускает только по паролю, заранее скопируй ключ командой `ssh-copy-id -i ~/.ssh/id_ed25519.pub -o IdentityAgent=none -o IdentitiesOnly=yes [-p <PORT>] root@203.0.113.10`, затем привязывай VPS в приложении или через `shytokryto vps set`.

## Мониторинг ресурсов и обновление стека VPS

Во вкладке **«VPS»** расположены разделы **«Состояние и службы VPS»** и **«Обновления стека VPS»**:

- **Ресурсы и службы VPS:** живой контроль `CPU` по ядрам, `RAM` / `Swap`, свободного диска, всех 4 служб (`x-ui`, `caddy`, `hysteria-server`, `shytokryto-subgen.timer`), времени последней проверки и автосборки `subgen`.
- **Аптайм и ядро Linux:** отображает время непрерывной работы и системный флаг `/var/run/reboot-required`.
- **Обновление стека VPS (`Проверить` / `Обновить` и `shytokryto vps update`):** кнопка **«Проверить»** запускает живую проверку `apt-get update` и последних релизов `3x-ui` / `Hysteria2` без установки; кнопка **«Обновить»** также перепроверяет актуальность перед стартом (если уже обновлено через SSH вручную — перезапуск пропускается), а при наличии обновлений удерживает `EngineLock` + `Kill Switch` на Mac (0 утечек IP), сохраняет бэкап, обновляет пакеты безопасности Ubuntu/Debian, `Caddy`, `3x-ui` и `Hysteria2` с автооткатом при сбое старта.

## Справочник терминального CLI (`shytokryto`)

```bash
shytokryto status [--no-ip | --json]           # Статус ядра, Kill Switch, LuLu, профиля и категорий
shytokryto on | off [--all] | reconnect | apply | fix-core # Вкл/выкл (--all снимает KS), сборка и перезапуск ядра
shytokryto engine [mihomo | sing-box]           # Показать или переключить активное ядро маршрутизации
shytokryto dns-flush                            # Сброс кэша DNS macOS (беспарольно через службу ядра)
shytokryto ks <on|off|status>                  # Управление Strict Lockdown pf Kill Switch
shytokryto captive <on|off|status>             # Пауза 5 минут для гостевого Wi-Fi со сбросом Fake-IP
shytokryto profile list | use | create [имя] | rename | subs | import | delete
shytokryto sub list | add | remove | enable | disable | refresh
shytokryto browser list | policy | webrtc | ext # Политики приватности браузеров, строгий WebRTC и расширения
shytokryto rules sync [--force|--offline] | status
shytokryto route list | set "<группа>" "<цель>" | save  # напр. world|ru|by|az|games|push|torrents|vpn-torrents|manual
shytokryto get [ключ] | set <ключ> <значение>  # Настройки (appearance, presence, rules-sync-hours, transport, forbid-direct-<ru|by|az>, menubar-tint-mode <always-colored|monochrome|always-colored-full|monochrome-full>, always-show-qr, auto-generate-profile-name)
shytokryto rule list | add | edit | enable | disable | remove
shytokryto game list | add | edit | enable | disable | remove
shytokryto vps status | set root@203.0.113.10 | check | update | clean-logs | sync | sni-fallback <on|off|status> | clean-other-macs | rotate-keys | clear
shytokryto diag [--fix [id]] [--json]          # 5-групповая диагностика и автоисправление (вкл. fix_cli_mcp)
shytokryto ping [--json] | fix [--json]        # Замер задержки captive.apple.com и автолечение транзитов
shytokryto updates | update <app|sing-box|mihomo|lulu|rules_sync|deps|all>
shytokryto migrate [--json]                    # Миграция Schema v1 -> v2 (без вывода секретов)
shytokryto bg-check [--json]                   # Фоновая проверка LaunchAgent (базы, подписки, VPS, app)
shytokryto mcp [clients|connect|disconnect]    # Локальный stdio MCP-сервер (31 безопасный инструмент) и управление клиентами
shytokryto docs list | read <стр.> | search    # Чтение и поиск по встроенной «Справке» (вкл. рекомендации провайдеров)
shytokryto ui state | open [раздел]            # Текущая вкладка в приложении и переход на нужный экран / QR
shytokryto discover connections|lookup|search  # Поиск доменов/портов/процессов по /connections и базе v2fly
shytokryto backup export | import <путь> [--password <пароль>]  # Экспорт / импорт полной резервной копии (plain / AES-256-GCM)
shytokryto reset [--yes]                       # Сбросить только этот Mac и его профили на VPS (VPS не пострадает)
shytokryto uninstall [--yes]                   # Полностью удалить shytokryto с Mac (службы, pf, brew pin, .app; VPS цел)
```

## Частые ситуации и быстрые решения

1. **Провайдер подписки блокирует IP дата-центра VPS (предупреждение `subgen`).** Сохрани правило на Mac или нажми обновление в «Подписки VPN» (`shytokryto sub refresh`) — резервный кэш `provider_cache.json` передастся на VPS, и мобильный профиль сразу пересоберётся.
2. **Не открываются сайты через Reality после долгого сна ноутбука.** Проверь пункт «Точность часов macOS» в «Диагностике» (допустимое расхождение — до 45–60 секунд).
3. **Перестала отвечать цепочка `VPN Авто → VPS`, хотя прямой `VPS` работает.** Нажми кнопку автолечения вверху «Маршрутов» или выполни `shytokryto fix` — сработает ротация транзитного узла подписки без смены выходного IP твоего VPS (звонки всегда идут в 1 хоп через скрытый пул **`Звонки Авто`**).
4. **Не приходят Push-уведомления, входящие звонки WhatsApp/Telegram видны только после открытия приложения или падает видео на Mac:**
   - Запусти `shytokryto diag` и проверь **`Push-уведомления (APNs / FCM)`** (`APNs 5223` / `FCM 5228`, Real-IP, `🔔 Push → VPN Авто`) и **`Звонки · Мир`**.
   - В **Telegram** (Mac и телефон) выставь `Конфиденциальность → Звонки → Peer-to-Peer → Никто` и выключи встроенный `Прокси`; на Android включи `Keep-Alive Service / Фоновое подключение` (прямой APK с сайта Telegram без Google FCM целиком зависит от него, поэтому надёжнее сборка Google Play) и при наличии опции `Меньше трафика для звонков → Никогда`.
   - В **WhatsApp** включи `Конфиденциальность → Расширенные → Защитить IP-адрес во время звонков`.
   - На **Android / HyperOS** для обоих мессенджеров задай батарею **`Без ограничений`**, **`Автозапуск`**, разрешения на всплывающие/полноэкранные окна и замок 🔒 в недавних, выключи `Private DNS` и нажми **`↻`** в VPN-клиенте.
5. **На Android/iPhone обрывается `Gemini Live`, в логах `(packet-tunnel) reloading service`, залипает LTE или тормозят YouTube/Instagram:**
   1. При блокировке/торможении прямого VPS на мобильном LTE переключи `🌍 Мир` на **`VPN Авто → VPS`** (чистый 2-хоп `443/tcp` со статичным IP VPS), иначе оставь прямой **`VPS`**.
   2. Выполни `shytokryto vps sync` (обновляет Xray DoH, SSH-конфиг `00-shytokryto.conf`, ежечасный таймер `subgen` и 3-часовой интервал `profile-update-interval: "3"`).
   3. На телефоне: выключи VPN → нажми **`↻`** → включи VPN обратно (подтягиваются лёгкие `sing-box-ios.json` / `mihomo-ios.yaml`, Real-IP для `Дзен`/`Магнит`/`Игр`, 1-хоп статика CDN, 3-ярусный DoH, HTTP/3-исключения `Gemini Live` / Meta и 25с авто-фоллбек `БС`).
   4. На **iOS** включи `Connect on Demand` и выключи `Auto Update` (или поставь `180` мин) в профиле `sing-box`; на **Android** очисти кэш **`Google`** и **`Gemini`**, задай батарею **`Нет ограничений`** (+ `Автозапуск` в HyperOS) и выключи **`Помощник Wi‑Fi`**.
6. **Медленно работает Xiaomi Mi Home или отваливается локальный поиск устройств в Wi‑Fi:** актуальный профиль автоматически направляет локальный broadcast/multicast (`255.255.255.255/32`, `224.0.0.0/4`) в `DIRECT`, `ot.io.mi.com` / `ott.io.mi.com` в `Real-IP DNS`, а облако Mi Home (`io.mi.com`, `mi-img.com`, `miot-spec.org`, `account.xiaomi.com`) — в 1 хоп через `VPN Авто` (работает одинаково стабильно и в РФ, и за пределами РФ). Достаточно нажать **`↻`** в клиенте на телефоне.
7. **На Android при нажатии `↻` возникает ошибка `dial tcp 198.18.x.x:443: connect: connection refused` или пропадает TCP-интернет.** Если активен старый профиль со `stack: mixed` или домен VPS попал в кэш Fake-IP (`198.18.x.x`): **выключи VPN** в `sing-box` на телефоне, очисти кэш приложения `sing-box`, нажми **`↻`** (подтянет `stack: gvisor` и `Real-IP DNS` для домена VPS), затем **включи VPN** обратно.
8. **Мобильный интернет блокирует VPN («белые списки» LTE) или российские сайты вроде `cian.ru` не открываются под WAF/ServicePipe.**
   - Для `БС` (белых списков) включи обходные узлы у своего провайдера подписки (например, `Extra settings` + `Whitelist bypass` у BlancVPN или подписку с RU-SNI / `XHTTP + Reality` / `WS`-фронтингом), затем выполни `shytokryto sub refresh && shytokryto apply && shytokryto vps sync` и нажми **`↻`** на телефоне: генератор проверит WS-бэкенды живой пробой `TLS + WS 101` (отсеивая упавшие `502`), расставит в Mihomo `XHTTP + Reality` впереди `tls-fragment` WS и до 5 БС-узлов на iOS в строгом **`type: fallback`** **`VPN (БС) Авто`**, а наверху списков появятся **`VPN (БС) Авто → VPS`** и **`VPN (БС) Авто`** (в мобильном `sing-box` `VPN (БС) Авто` использует `urltest` и выведен из автопула `VPN Авто` с 3-м DoH фоллбеком **`dns-bs`**, чтобы не ловить `HTTP 502` на обычном Wi‑Fi/LTE), а разные подписки равномерно сбалансируются.
   - При лагах или петле переподключения «матч ↔ лобби» в онлайн-играх (`Mobile Legends`, `PUBG Mobile`, `Steam`, `Roblox`): поставь **`🎮 Игры → DIRECT`** для неблокированных игр (или статичный 1-хоп **`VPN Игры`** для заблокированных) и нажми `↻` на телефоне — все игровые домены (`MLBB` без пересечения с `byteoversea.com`) всегда используют **Real-IP DNS**, а вырезанные боевые порты (`4001–4009`, `5000–5700`, `7000–7881`, `7883–8010`, `9000–9010`, `9443`, `9992`, `10003`, `20000–20002`, `27000–27250`, `30000–31000` — без `5060–5061`, `5222–5223`, `5228–5230`, `5242–5243`, `5349`, `5432`, `6881–6999`, `7882`) и Android `package_name` держат один IP с лобби поверх `STUN/DTLS` и `UDP/443 REJECT`, а любой остаточный не-443 UDP `1–49151` перед `MATCH` (ниже `49152–65535/udp → Звонки Авто`) универсально уходит в **`🎮 Игры`** (держи Telegram `Peer-to-Peer → Никто` и WhatsApp `Защитить IP во время звонков → ВКЛ`; `sniff` `50ms`, `tolerance: 150`).
   - Для сайтов РФ с агрессивным WAF (ServicePipe на `cian.ru` и `cian.site`/`servicepipe.tech`, где IP дата-центра одного провайдера могут сбрасываться) пул `VPN РФ Авто` (`tolerance: 50`) автоматически выбирает самый быстрый и чистый российский узел из всех включённых подписок, а `ru-blocked-ip` (`re-filter`) отфильтровывает заблокированные IP-префиксы выше общего TCP `geoip-ru`. При блокировке `raw.githubusercontent.com` на сервере или на Mac `shytokryto rules sync` автоматически переключается на зеркало `cdn.jsdelivr.net`.
9. **Торрент-клиент (`qBittorrent`, `Transmission`, `TorrServe`, `Flud`, `Ace Link`) не качает, показывает `REJECT`, либо провайдер предупреждает о перевыпуске ключей:**
   - Чтобы не словить бан подписки или DMCA на личном VPS, `Torrent`/`P2P`-узлы полностью вынесены из всех обычных групп, а трафик ловится по 6 слоям (`protocol: bittorrent`, DHT/трекеры, порты `6881–6999`/`8621`/`51413`, процессы Mac и `package_name` для P2P-приложений на Android/ТВ в `sing-box` и `mihomo`) и уходит исключительно через **`🧲 Торренты`**, где недоступны обычные `VPN Авто` и `VPS` — разрешены только **`VPN Торренты Авто`**, ручной P2P-пресет **`VPN Торренты`**, **`REJECT`** (ставится по умолчанию при `0` P2P-узлов) или осознанный **`DIRECT`**.
   - На **Android и Android TV** для 100% перехвата шифрованных MSE/PE-пиров ставь **`sing-box` (`SFA`) APK с GitHub Releases** (версия из Google Play не видит `package_name` без Shizuku/Root) и обязательно нажми **Выкл VPN → `↻` → Вкл VPN** после обновления правил или ротации ключа.
   - Если у провайдера есть P2P-локации (метка `Torrent` / `P2P`), обнови подписку (`shytokryto sub refresh`) и проверь **Маршруты → `🧲 Торренты` → `VPN Торренты Авто`** (или выбери нужную P2P-страну в **`VPN Торренты`**); если P2P-узлов нет и нужно скачать напрямую без VPN, осознанно переключи `🧲 Торренты` на **`DIRECT`** (`shytokryto route set torrents direct && shytokryto route save`).
