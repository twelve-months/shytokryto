# Архитектура, режимы работы и DNS

Инфраструктура `shytokryto` (Schema v2) работает полностью в фоновом режиме без окон сторонних клиентов и объединяет системный туннель, изолированный пакетный фильтр macOS, защищённое хранилище секретов, серверный контур на VPS и профильные конфигурации для мобильных устройств и роутеров.

## Схема прохождения трафика и DNS

```mermaid
flowchart TD
    Apps["Приложения macOS / iOS / Android / TV<br/>Браузеры · Терминал · Игры · Банки (перехват процессов find_process)"]:::accent --> TUN["Виртуальный интерфейс TUN · 172.19.0.1 · mixed (Mac) / mips (RabbitHole & Clash Mi iOS, mtu 1280) / system (SFI) / gvisor (Android)<br/>• DNS Fake-IP (198.18.0.0/15): reverse_mapping + store_dns + блок IPv6 / 172.19.0.0/30 до ip_is_private<br/>• Трёхпутевой DoH в туннеле: Control D (VPN Авто) → RethinkDNS (VPS в dual) → dns-bs (VPN (БС) Авто в sing-box)<br/>• Real-IP (без Fake-IP): Push, VoIP, Игры (MLBB/Steam + боевые порты), Дзен, Магнит (+ exclude_package на Android), MIIO, DIRECT, LAN"]
    TUN --> Custom["⭐ Исключения<br/>Точечные правила пользователя"]
    TUN --> Torrents["🧲 Торренты<br/>Только VPN Торренты Авто / VPN Торренты (P2P), REJECT или DIRECT (без VPS/VPN Авто)"]
    TUN --> Push["🔔 Push<br/>Apple APNs, Google FCM, OEM & WebPush (VPN Авто по умолчанию)"]
    TUN --> Games["🎮 Игры<br/>Real-IP DNS + боевые UDP/TCP-порты (DIRECT для чистых игр / 1-хоп VPN Игры для блок.)"]
    TUN --> Zone["🏛 Страна VPS (напр. DE)<br/>Банки и госсайты страны сервера → 1-хоп VPS"]:::green
    TUN --> Split["🏠 Направления RU / BY / AZ<br/>Одновременные сплит-пулы (тумблер Запретить DIRECT = ON)"]
    TUN --> World["🌍 Мир<br/>Весь внешний трафик по умолчанию (final)"]:::accent
    World -->|"2-хоп цепь (HTTP/3 Gemini Live и Meta API)"| Hop["Мультиподписочный TCP-пул (анти-коррел. round-robin, без UDP Gaming)<br/>Быстрый EU (DE/NL/CH/FI/SE) → Резерв → спящий «БС» (XHTTP + Reality / WS)"]
    World -->|"1-хоп HTTP/2 статика CDN"| FastCDN["VPN Авто (1 хоп)<br/>ytimg · ggpht · fbcdn static · Apple AASA · jtvnw · twimg · discord · scdn · redd · wikimedia · mzstatic"]
    Zone -->|"1-хоп VPS (полный медиа QUIC)"| VPS["Личный VPS · Vision 443 / XHTTP 8443 / Hysteria2 443/udp<br/>Чистый постоянный IP · RethinkDNS DoH (Meta/FB/IG → Control D) · No-Logs"]:::green
    Hop -->|detour| VPS
```

## Фоновые ядра маршрутизации

- **Основное ядро — `mihomo` 1.19+:** работает через root-службу `local.shytokryto.core` (`/var/db/shytokryto/ctl/desired.json` + FIFO `wakeup.pipe` с `0` фоновых `fork`; `cli/apply.py` не перезапускает ядро при совпадении конфигов).
  - **Стеки TUN и лимиты:** на Mac `stack: mixed` (`mtu: 1500`, `find-process-mode: always`), на iOS `mihomo-ios.yaml` (`--mobile --ios`, `stack: mips`, `mtu: 1280`, `find-process-mode: off`, `geodata-loader: memconservative`, до `14` коммерческих прокси вкл. `5` БС-слотов), на Android/ТВ `stack: gvisor` (`mtu: 1400`, `find-process-mode: always`). Везде включены `log-level: error` и `store-fake-ip: false`.
  - **12 протоколов и inline-нормализация:** парсер принимает `vless` (с `xudp` и `xhttp`/`splithttp`), `trojan`, `hysteria2`, `tuic`, `ss` (вкл. `plugin: shadow-tls`), `vmess`, `anytls`, `wireguard` (`amnezia-wg-option` в `mihomo`, `endpoints[]` в `sing-box 1.14+`), `socks5`, `http`, `shadowtls` (`v1/v2/v3` обфускатор для `ss`/`vmess`, одиночный без обёртки отбрасывается как `shadowtls_no_inner`) и `mieru` (`TCP`/`UDP`, `port`/`port-range`; `UDP` Mieru пропускается в Mihomo с кодом `mieru_udp`). Узлы пишутся напрямую в inline `proxies:` (вместо нестабильных `proxy-providers:`), с учётом пропусков `skippedNodes` / `skippedReasons` / `engineSkipped` без раскрытия URI и fail-closed `proxies: ["REJECT"]` при `0` узлах в `vpn_only`.
  - **Пулы, фоллбек и L7-сниффинг:** `VPN Авто` держит 3-ярусный `type: fallback` (`Быстрый EU → Резерв → БС`, `25с`/`3000ms`), `VPS` — 4-ярусный (`Основной → Fallback SNI 8444/tcp → VPN Авто → VPS → VPN (БС) Авто → VPS`), `VPN Авто → VPS` и `VPN (БС) Авто → VPS` — `url-test` (`30с`, `tolerance: 100`), `VPN (БС) Авто` — строгий `type: fallback` (`30с` Mac / `45с` мобильные, `XHTTP+Reality > живой WS > tls-fragment`), а `VPN Быстрый Авто` ограничивается европейскими узлами (`DE > NL > CH` + `BE/DK/NO/HU/ES/IE/SE`) и отсекает `KZ`/`TR`/`AE`/`RO`/`BG` в `VPN Резерв Авто`. Включены `direct-nameserver-follow-policy: true`, восстановление устаревших `198.18.x.x` (`parse-pure-ip: true`, `override-destination: true`), и `skip-domain` для Apple APNs (`+.push.apple.com`, `+.courier-push-apple.com.akadns.net`, `+.push-apple.com.akadns.net`), Google FCM (`mtalk.google.com`, `mtalk4.google.com`, `mtalk-staging.google.com`, `mtalk-dev.google.com`, `mobile-gtalk.l.google.com`, `mtalk.l.google.com`), `Mijia Cloud` и `cloudflare-ech.com`.
- **Альтернативное ядро — `sing-box` 1.14+:** переключается в 1 клик в Настройках и собирает `sing-box.json` / `sing-box-ios.json` (`--mobile --ios`, `system`, до `28` узлов под лимит 50 МБ iOS, каскадная обрезка неиспользуемых `shadowtls`-хелперов).
  - **Изоляция, DNS и медиа:** `log.level: "error"`, `cache_file.store_fakeip: false`, pre-sniff IPv6-фильтр `fdfe:dcba:9876::1/126`, 3-ярусный клиентский DoH (`Control D → RethinkDNS → dns-bs`, `default_domain_resolver: dns-local`), серверный DoH в Xray (`Control D` для Meta вкл. `fb.watch`/`fb.gg`/`instagr.am`/`ig.me`/`m.me`/`meta.com`, `RethinkDNS → Control D` для остального, `Control D` в Hysteria2). Неавторизованная статика `STATIC_MEDIA_CDN_DOMAINS` (`ytimg.com`, `ggpht.com`, `fbcdn`, `jtvnw`, `twimg`, `discordapp`, `scdn`, `redd`, `wikimedia`, `mzstatic`) идёт в 1 хоп через `VPN Авто` по HTTP/2, а `Gemini Live` и `META_CONTROL_QUIC_DOMAINS` пропускаются поверх `UDP/443 QUIC REJECT` (полный `VPS_QUIC_EXEMPT_DOMAINS` — только на прямом 1-хоповом `VPS`; в `vpn_only` `QUIC REJECT` приоритетнее). Поддерживает UDP-вариант `Mieru`.
- **Модульность и проверка отказоустойчивости (`tests/`):** общие хелперы лежат в `cli/_common.py` и `vps/vps_ops.py`; перед сборкой `build.py --check` прогоняет 8 наборов тестов — парсеры 12 протоколов, матрицу конфигов через `sing-box check` и `mihomo -t`, CLI/MCP в песочнице и стресс-тест userspace `mihomo`.
- **Защита контроллера и мобильных портов:** на десктопе работают `127.0.0.1:7890` и Clash API `127.0.0.1:9090` (256-бит Bearer + CORS `http://127.0.0.1`). На всех мобильных профилях Android/iOS `mixed-port: 7890` и Clash API выключены полностью.
- **Push-уведомления, звонки и единый мобильный профиль (iOS + Android):**
  - **Push (`🔔 Push → VPN Авто`):** Apple APNs (`5223`, вкл. EU `17.242.216.0/21` и `akadns.net` CNAME), Google FCM (`5228–5230`, `mtalk.*`), VK/RuStore (`vkpns.*`), MAX (`oneme.ru`), OEM Push и WebPush получают Real-IP DNS и обходят сниффер `mihomo`.
  - **VoIP и WebRTC (`Звонки Авто` и `Звонки (БС)`):** зарубежные звонки (`WhatsApp` :5222 и не-`443` UDP `WHATSAPP_VOIP_CIDRS`, `Telegram` `91.105.192.0/23`, `FaceTime`, `Slack Huddles` + `Chime`, `Meet`, `Zoom`, медиа `Discord`, `Teams`, `Webex`, `Figma Audio`/`Miro`, `LiveKit 7881–7882`, `Signal`, `Viber`, `STUN/DTLS/TURNS`) идут в 1-хоповый TCP-пул `Звонки Авто` выше игр и `UDP/443 REJECT`. В `sing-box` при наличии `БС`-узлов сверху добавляется 1-тап селектор **`Звонки (БС)`** (`[Звонки Авто / VPN Авто, VPN (БС) Авто]`). Эфемерный WebRTC `49152–65535/udp` закреплён за `Звонки Авто` над общим игровым фоллбеком `1–49151` (`NETWORK,udp → 🎮 Игры`), а российские звонки (`Яндекс Телемост`, `SaluteJazz`, `VK`) идут по направлению `РФ`.
  - **Анти-корреляция, игры и лимиты iOS:** `VPN Быстрый Авто`, `VPN Авто → VPS` и `Звонки Авто` перемешивают физические входные IP и страны, `Hysteria2`/`TUIC` выведены из общих автопулов в `VPN Игры`/`VPN Ручной`, `P2P` — строго в `🧲 Торренты`, а игровые домены (`MLBB`, `Steam` и др.) и боевые порты (`4001–4009`, `5000–5700`, `7000–7881`, `7883–8010`, `9000–9010`, `27000–27250`, `30000–31000`) держатся в Real-IP без `Fake-IP`. В «Диагностике» пробы DoH используют `RFC 8484`, а также проверяются `UDP STUN`, `Push (APNs / FCM)` и `skippedNodes`.

## Три режима работы (на уровне профиля)

Режим работы задаётся индивидуально для каждого профиля `RoutingProfile` в разделе «Параметры»:

| Режим | Контур | Назначение и гарантия без утечек |
| --- | --- | --- |
| `Двойной · VPN + VPS` (`dual`) | Мультиподписка VPN + личный VPS | Провайдер интернета не видит адрес твоего VPS, а внешние сервисы и ИИ-платформы видят неизменный выделенный IP сервера |
| `Только VPS · свой сервер` (`vps_only`) | Личный VPS | Прямое зашифрованное соединение к собственному серверу без коммерческой подписки |
| `Только VPN · подписки` (`vpn_only`) | Подписки VPN без VPS | При генерации десктопных и мобильных конфигов **полностью вырезает любые IP и ключи VPS**; при 0 живых узлов срабатывает жёсткий `reject` вместо утечки в `DIRECT` |

## Мультипрофили, мультиподписки и одновременные направления (Schema v2)

1. **Несколько независимых профилей (`profiles`):** хранятся в `config_state.json` (минимум 1 профиль всегда защищён от удаления). `activeProfileId` управляет туннелем Mac, а `selectedProfileId` позволяет редактировать или экспортировать любой другой профиль без прерывания текущей сети. При удалении профиля его папка `/var/www/shytokryto/sub-<token>` на VPS отзывается по SSH; при работе нескольких Mac с одним общим VPS каждый Mac изолирует свои файлы по `clientInstanceId` (`/etc/shytokryto/profiles/<instanceId>__<profileId>.json`), не затрагивая чужие профили и токены.
2. **Объединение нескольких подписок (`subscriptions`):** поддерживаются все **12 протоколов** (`Clash YAML`, JSON/`base64`, `VLESS`/`XHTTP`, `Trojan`, `Hysteria2`, `TUIC`, `Shadowsocks` вкл. `plugin: shadow-tls`, `VMess`, `AnyTLS`, `WireGuard`/`AmneziaWG`, `SOCKS5`, `HTTP`, `ShadowTLS`, `Mieru`). Генератор `subgen` убирает дубли по **12-кортежу** параметров, равномерно балансирует мобильные пулы между активными провайдерами, считывает `Subscription-Userinfo` и учитывает пропущенные строки (`skippedNodes`, `skippedReasons`, `engineSkipped`) без раскрытия URI в логах или статусе.
3. **Одновременные направления (`RU`, `BY`, `AZ`) и тумблер «Запретить DIRECT»:**
   - В одном профиле можно включить сразу любую комбинацию направлений (`🇷🇺 РФ`, `🇧🇾 РБ`, `🇦🇿 АЗ`), не скрывая одно ради другого.
   - У каждого включённого направления есть свой переключатель **`Запретить DIRECT`** (по умолчанию **включён**). Пока он активен, вариант `DIRECT` полностью вырезан из выпадающих списков маршрута, конфигов и мобильных профилей — чтобы локальные банки и госсайты случайно не утекли через провайдера. Отключение требует явного подтверждения.
4. **Чистые базы правил (`cli/rules_sync.py` и `vps/shytokryto-subgen.py`):**
   - `cli/rules_sync.py` компилирует `.srs`, `.mrs` и `.yaml` для `ru-blocked`, `ru-blocked-ip` (`re-filter`, с фоллбеком на `cdn.jsdelivr.net`), `by-blocked`, `by-domains`, `az-blocked`, `az-domains`, `geoip-*`, `geosite-ru` и зеркала `category-ru`. Дополнительно `subgen` добавляет проверенные не-`.ru` домены сервисов (`RU_DOMAINS`, полную экосистему VK без блокировки рекламы, а также ~65 доменов `BY_DOMAINS` и ~80 доменов `AZ_DOMAINS`). Выбираемые направления UI и CLI всегда остаются `RU`, `BY`, `AZ`.
   - Фильтр вырезает IP-чекеры (`ipify.org`, `2ip.ru`, `browserleaks.com`) и внутренние белорусские банки/ЕРИП (`raschet.by`, `gov.by`, `belarusbank.by`), а также содержит встроенный офлайн-базис на случай старта без сети.
   - **Как работают базы `RU` / `BY` / `AZ` с VPS и без VPS (`vpn_only`):**
     - **На Mac (и с VPS, и без VPS):** `cli/rules_sync.py` работает 100% локально, компилируя полные очищенные списки `Re-filter` + `CitizenLab` + `geoip`/`geosite` в `~/Library/Application Support/shytokryto/rules/` (и синхронизируя в `/var/db/shytokryto/ctl/rules/`).
     - **На телефоне / ТВ / роутере с VPS:** сервер сам запускает `shytokryto-rules-sync.py` раз в сутки (внутри ежечасного таймера с гейтом `>=72000s`) и раздаёт все скомпилированные `.srs`/`.mrs`/`.yaml` по пути `/sub-<token>/rules/*` вместе с автообновляемым каждые 3 часа QR-профилем.
     - **На телефоне / ТВ / роутере без VPS (`vpn_only`):** автообновляемого QR-хостинга на сервере нет, поэтому используются два офлайн-варианта:
       - **Архив `Clash Mi .zip` (`--local-rules`, рекомендуется без VPS):** вшивает все полные `.mrs`/`.yaml` базы с Mac прямо в папку `rules/` внутри `.zip` (`Re-filter` + `CitizenLab` + `geoip`, обновляются при повторном экспорте архива).
       - **Автономные `.yaml` (`RabbitHole`, `Clash Mi`, роутеры) и `.json` (`sing-box`):** скачивают `category-ru` и `geoip-ru/by/az` напрямую с GitHub (`MetaCubeX/meta-rules-dat` / `SagerNet/sing-geosite` + `sing-geoip`) через `VPN Авто`, а вместо серверных `ru-blocked`/`by-blocked`/`by-domains`/`az-blocked`/`az-domains` подставляют встроенные в генератор списки `DOMAIN-SUFFIX` (`RU_BLOCKED_DOMAINS`/`BY_BLOCKED_DOMAINS`/`AZ_BLOCKED_DOMAINS` + полные `RU_DOMAINS`/`BY_DOMAINS`/`AZ_DOMAINS`).

## Канонические категории и теги маршрутов

- **Категории трафика:** `🌍 Мир` (`final`, включая заблокированные в РФ `.ru`/`.su` и Telegram MTProto CIDR), активные направления (`🇷🇺 РФ`, `🇧🇾 РБ`, `🇦🇿 АЗ`), страна активного VPS (например, `🇩🇪 DE`), `🎮 Игры`, `🔔 Push` (APNs/FCM), `🧲 Торренты` (`VPN Торренты Авто` / `VPN Торренты` / `REJECT` / `DIRECT`) и `⭐ Исключения` (пользовательские правила с наивысшим приоритетом).
- **Канонические теги маршрутов:** внутренние теги `VPS`, `VPS (Hysteria2)`, `Звонки Авто` (и `Звонки (БС)` в `sing-box`), `VPN Авто → VPS`, `VPN (БС) Авто → VPS`, `VPN Ручной → VPS`, `VPN Авто (VPS)`, `VPN (БС) Авто`, `VPN Авто`, `VPN Игры Авто`, `VPN Торренты Авто`, `VPN РФ Авто`, `VPN РБ Авто`, `VPN АЗ Авто`, `VPN Ручной`, `VPN Игры`, `VPN Торренты`, `VPN РФ`, `VPN РБ`, `VPN АЗ`, `DIRECT`, `REJECT` (в интерфейсе отображаются как `VPS DE · Vision`, `VPN Авто → VPS DE · Vision`, `VPN (БС) Авто → VPS DE · Vision`, `VPN Авто (VPS DE)`, `VPN (БС) Авто`, `VPN Торренты Авто`, `VPN Торренты`, `VPN Россия Авто` / `VPN Россия`, `VPN Беларусь Авто` / `VPN Беларусь`, `VPN Азербайджан Авто` / `VPN Азербайджан`, `Заблокировать (REJECT)`; города США везде пишутся коротко — `🇺🇸 США`; на мобильных `VPN Игры Авто` пропущен ради лимита 50 МБ ОЗУ и `Игры` использует `VPN Авто`).

## Схема отказоустойчивости и антифрод-защиты IP VPS

```mermaid
flowchart TD
    Fail{"Сбой на маршруте «VPN Авто → VPS»"} -->|"Личный VPS недоступен"| Lock["Жёсткий стоп категории · Антифрод IP Lock<br/>Трафик НЕ сбрасывается на общий VPN-IP и НЕ утекает в DIRECT"]:::red
    Fail -->|"Личный VPS отвечает"| Check{"Есть живой транзитный узел в подписках?"}:::accent
    Check -->|"Да"| Swap["Мгновенная замена плеча (Быстрый EU → Резерв → БС)<br/>Выходной IP твоего VPS остаётся неизменным"]:::green
    Check -->|"Все транзиты недоступны"| DirectProxy["Прямой резерв через свой VPS (или Hysteria2)<br/>И автоматический возврат в цепочку после оживления подписки"]:::accent
```

## Матрица видимости трафика

| Маршрут | Интернет-провайдер | Провайдер подписки | Целевой сервис |
| --- | --- | --- | --- |
| `VPN Авто → VPS` (цепочка) | Шифрованный поток до входного VPN | Твой реальный IP без адресов сайтов | Выделенный IP твоего VPS |
| `VPS` / `VPS (Hysteria2)` | Шифрованный TLS 1.3 / QUIC до твоего домена | Не участвует | Выделенный IP твоего VPS |
| Узел подписки (`VPN Авто`, `VPN РФ`) | Шифрованный поток до узла подписки | Твой реальный IP и целевые домены | Общий IP выбранной страны (`США`, `Германия` и др.) |
| `DIRECT` | Твой трафик без туннеля | Не участвует | Твой реальный IP провайдера |
