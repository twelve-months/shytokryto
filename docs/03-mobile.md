# Мобильные клиенты: RabbitHole, Clash Mi и sing-box

В разделе **«Установки»** каждого профиля `shytokryto.app` генерируются персональные QR-коды, HTTPS-ссылки (`/sub-<token>/mihomo-ios.yaml`, `/sub-<token>/mihomo.yaml`, `/sub-<token>/sing-box-ios.json` и `/sub-<token>/sing-box.json`) и автономные файлы сразу для трёх полностью поддерживаемых клиентов на настоящих ядрах **`Mihomo`** и **`sing-box`** — **`RabbitHole`**, **`Clash Mi`** и **`sing-box`**.

Если выбран профиль в режиме `Только VPN · подписки` (`vpn_only`), генератор **полностью вырезает все ключи, домены и IP твоего VPS**, поэтому такой QR/файл можно безопасно выдавать семье или друзьям.

### Как работают базы правил `RU` / `BY` / `AZ` без личного VPS (`vpn_only`)

- **На Mac** `cli/rules_sync.py` продолжает работать 100% локально — скачивает и компилирует те же полные базы `Re-filter` + `CitizenLab` + `geoip`/`geosite`.
- **На телефоне / ТВ через `Clash Mi .zip` (рекомендуется без VPS):** экспорт `.zip` (`--local-rules`) вшивает все полные `.mrs`/`.yaml` базы с Mac прямо внутрь папки `rules/` архива (обновляются при повторном экспорте).
- **На телефоне / роутере через отдельные `.yaml` (`RabbitHole`) и `.json` (`sing-box`):** без VPS нет 3-часовой QR-ссылки на сервере; вместо этого клиент скачивает `category-ru` и `geoip-ru/by/az` напрямую с GitHub через `VPN Авто`, а вместо серверных `ru-blocked`/`by-blocked`/`by-domains`/`az-blocked`/`az-domains` использует встроенные в файл списки `DOMAIN-SUFFIX` (с расширенными курируемыми доменами `RU_DOMAINS` / `AZ_DOMAINS` / `BY_DOMAINS`).

## Как обновляется и защищён мобильный профиль

```mermaid
flowchart TD
    Mac["Mac · shytokryto.app<br/>Профили, мультиподписки, правила, игры, Запретить DIRECT и provider_cache.json"]:::accent -->|"SSH-синхронизация (clientInstanceId)"| VPS["Личный VPS · shytokryto-subgen.timer (ежечасно OnCalendar=hourly, правила раз в ≥20 ч)<br/>• Изолирует профили нескольких Mac (/etc/shytokryto/profiles/instance__id.json)<br/>• Собирает sing-box-ios.json (system) и mihomo-ios.yaml (mips, mtu 1280, ≤14 коммерч. / 5 БС) + Android gvisor<br/>• Передаёт profile-title shytokryto-<имя>, profile-update-interval: 3, inline proxies, 3-ярусный DoH и Push/VoIP/Games Real-IP"]:::green
    VPS -->|"HTTPS · QR · Загрузка"| Mobile["iPhone · iPad · Android · Apple TV · Android TV<br/>RabbitHole (Mihomo 1.19+, авто-БС 25с/3с) · Clash Mi (.zip / авто-БС 25с) · sing-box MT / SFA"]:::accent
```

## Какой клиент выбрать по устройствам

| Устройство / ОС | Рекомендуемый клиент | Запасной / спец-вариант | Что выбрать в «Установках» |
| --- | --- | --- | --- |
| **iPhone / iPad** (`iOS / iPadOS 17+`) | **`RabbitHole`** *(настоящий `Mihomo 1.19+`, ноль настроек, авто-БС 25с)* | **`sing-box MT`** *(OSS, 1-тап БС)* · **`Clash Mi`** *(офлайн `.zip` без VPS)* | Вкладка **`iPhone / iPad (iOS)`** (`mihomo-ios.yaml` или `sing-box-ios.json`) |
| **Android** *(смартфоны и планшеты)* | **`RabbitHole`** или **`Clash Mi`** *(настоящий `Mihomo`, авто-БС 25с)* | **`sing-box SFA`** *(APK с GitHub — игры/`TorrServe` по `package_name` и Kill Switch)* | Вкладка **`Android / macOS`** (`mihomo.yaml` или `sing-box.json`) |
| **Apple TV** (`tvOS 17+`) | **`sing-box MT`** *(перенос с iPhone в 1 шаг `Import from Nearby Device`)* | **`Clash Mi`** *(если доступен на `tvOS`)* | Карточка **`sing-box`** (`iOS / Apple TV`) |
| **Android TV / Google TV** | **`sing-box SFA`** *(универсальный APK с GitHub для `TorrServe`/`AceStream`)* | **`Clash Mi`** *(удобный 25с авто-фоллбек `БС`)* | Вкладка **`Android / TV / Роутеры`** (`sing-box.json` или `mihomo.yaml`) |
| **Windows / Linux / 2-й Mac** | **`Clash Mi`** *(или **`RabbitHole`** / **`sing-box MT`** на macOS)* | **`FlClashX`** или **`Clash Verge Rev`** *(из списка `MetaCubeX`)* | Вкладка **`Android / TV / ПК`** (`mihomo.yaml`, `.zip` или `sing-box.json`) |
| **Роутеры** (`OpenWrt`, `Keenetic`, `Merlin`) | **`nikki`** / **`OpenClash`** (`mihomo`) или **`HomeProxy`** / **`podkop`** (`sing-box`) | **`ShellCrash`** / `Entware` | Автономный `.yaml` или `.json` (`gvisor`) |

## Сравнение мобильных и десктопных клиентов

| Клиент | Поддержка архитектуры `shytokryto` | Формат импорта из «Установок» | Особенности |
| --- | --- | --- | --- |
| **`RabbitHole`** *(бесплатно, настоящее ядро `Mihomo 1.19+`)* | **100% (`Рекомендуется · без настроек`)** | QR **HTTPS YAML** (`mihomo-ios.yaml` / `mihomo.yaml`), `rabbithole://add/...` или файл **`.yaml`** | Чистый нативный UI для iPhone, iPad, Mac и Android; не перезаписывает конфиг (работает сразу по скану QR, без `No Overwrite`); ~21 МБ ОЗУ (лимит 50 МБ на iOS/iPadOS держит с запасом); корректное переключение `LTE ↔ Wi‑Fi` и 3-ярусный авто-фоллбек `25 с`; в Настройках стоит переключить только **`Пинг → Apple`** (вместо `Gstatic`) |
| **`Clash Mi`** *(бесплатно, OSS UI + ядро `Mihomo`)* | **100% (`авто-БС 25с · офлайн .zip`)** | QR **HTTPS YAML**, `clashmi://` или архив **`.zip`** | Кроссплатформенный (iOS, Android, macOS, Windows, Linux); идеален без личного VPS через автономный **`.zip`** (сам ставит `Built-in - No Overwrite`, `DNS Overwrite = ВЫКЛ`, TUN `mips`/`1280` + исключения Wi‑Fi); при ручном QR на iOS требует применить эти 3 пункта |
| **`sing-box MT / SFA`** *(официальный `sing-box`, бесплатно)* | **100% (iOS, Android, ТВ и роутеры)** | QR `sing-box://`, `HTTPS JSON` или офлайн `.json` | Нативный эталонный клиент SagerNet; лучший выбор для **Apple TV**, **Android TV** (в APK с GitHub поддерживается `package_name` для игр/`TorrServe` + жёсткий `Always-on Kill Switch`) и **роутеров OpenWrt / Keenetic**; пресет `БС` на телефонах переключается вручную в 1 тап |
| **`Everywhere Proxy` / `FlClashX` / `Clash Verge Rev`** *(опционально по списку `MetaCubeX`)* | **100% (проверенные клиенты на родных ядрах)** | Прямые ссылки `HTTPS YAML` (`mihomo-ios.yaml`) / `HTTPS JSON` (`sing-box-ios.json`) | **`Everywhere Proxy`** (`iOS`/`iPadOS`/`macOS`, \$9.99) объединяет родные `mihomo`, `sing-box` и `Xray` без переписывания конфигов (копируй ссылки именно с вкладки `iOS` в «Установках»); **`FlClashX`** и **`Clash Verge Rev`** — популярные клиенты `Mihomo` для ПК/Android |
| **`Stash` / `Shadowrocket` / `Streisand` / `Karing` / `Amnezia` / `v2rayTun` / `Hiddify` / `Happ`** | **Нет или с рисками (не рекомендуется)** | Не рекомендуется | **`Stash`** (\$5.99) использует собственный Swift-движок вместо `Mihomo` (риск с синтаксисом `#VPN Авто` в DoH и диапазонами `DST-PORT`); остальные переписывают вложенные `detour`-цепочки, чистый `Fake-IP`/DoH, одновременные направления и запрет `DIRECT` под свои шаблоны |

## Где скачать официальные клиенты

Актуальные проверенные ссылки (включая официальный каталог клиентов [MetaCubeX Wiki](https://wiki.metacubex.one/en/startup/client/client/)):

- **`RabbitHole` (`Рекомендуется` · бесплатный нативный UI + ядро `Mihomo 1.19+`):**
  - iPhone, iPad и Mac: [RabbitHole в App Store](https://apps.apple.com/app/id6683309629) *(iOS / iPadOS 17+, macOS)*
  - Android (смартфоны и планшеты): [RabbitHole в Google Play](https://play.google.com/store/apps/details?id=com.rabbithole.RabbitHole)
- **`Clash Mi` (бесплатный кроссплатформенный `Mihomo` + офлайн `.zip` без VPS):**
  - Официальный сайт: [clashmi.app](https://clashmi.app/)
  - Релизы для всех ОС (`iOS`, `Android`, `macOS`, `Windows`, `Linux`): [KaringX/clashmi Releases](https://github.com/KaringX/clashmi/releases)
- **`sing-box` (официальный SagerNet — телефоны, Apple TV, Android TV и роутеры):**
  - iPhone, iPad, Mac и Apple TV: [sing-box MT в App Store](https://apps.apple.com/app/id6785326793)
  - Android и Android TV: [sing-box в Google Play](https://play.google.com/store/apps/details?id=io.nekohasekai.sfa) и универсальные APK на [GitHub Releases](https://github.com/SagerNet/sing-box/releases) *(для `TorrServe`/игр по `package_name` бери APK с GitHub)*
  - macOS / роутеры (`OpenWrt` `HomeProxy`, `Keenetic` Entware): [официальные релизы SagerNet/sing-box](https://github.com/SagerNet/sing-box/releases)
- **Дополнительные проверенные клиенты из списка `MetaCubeX`:**
  - `Everywhere Proxy` *(платный мульти-движковый `mihomo` + `sing-box` + `Xray` для iPhone/iPad/Mac)*: [Everywhere Proxy в App Store](https://apps.apple.com/app/id6766003090) *(на iOS/iPadOS обязательно копируй прямые ссылки `mihomo-ios.yaml` / `sing-box-ios.json` из вкладки `iOS`)*
  - `FlClashX` *(Windows / macOS / Linux / Android)*: [pluralplay/FlClashX Releases](https://github.com/pluralplay/FlClashX/releases)
  - `Clash Verge Rev` *(Windows / macOS / Linux)*: [clash-verge-rev/clash-verge-rev Releases](https://github.com/clash-verge-rev/clash-verge-rev/releases)

## Пошаговая настройка на iPhone и iPad

Открой нужный профиль на Mac, перейди в **«Установки»** и при активной блокировке разблокируй «Доступ» по Touch ID:

### Вариант 1: `RabbitHole` (Рекомендуется · iPhone, iPad, Android, macOS, 25с авто-БС)
1. Установи **`RabbitHole`** (в App Store для iPhone/iPad/Mac или в Google Play для Android-смартфонов и планшетов).
2. В разделе **«Установки → RabbitHole»** **обязательно выбери вкладку `iPhone / iPad (iOS)`** (она формирует прямой URL `/sub-<token>/mihomo-ios.yaml`, облегчённый под лимит памяти iOS — при добавлении полной ссылки `mihomo.yaml` iOS может завершать туннель с **`NEVPNConnectionErrorDomain Code=12`**; для Android/macOS бери **`Android / macOS`**) и отсканируй QR в **`RabbitHole` → `+` → Сканировать QR** *(или открой **`Ссылка`** / `.yaml` без VPS)*. Caddy (`@mh_ios`) также распознаёт User-Agent `RabbitHole` / `ClashMi` / `Everywhere` на iOS и отдаёт **`mihomo-ios.yaml`** (`mips`, `mtu: 1280`, ≤ `14` коммерческих прокси вкл. `5` БС, `log-level: error`, `find-process-mode: off`, `store-fake-ip: false` и 25с авто-фоллбек `Быстрый EU → Резерв → БС`). *(Если ранее сканировал обычную вкладку, удали профиль и отсканируй QR с **`iPhone / iPad (iOS)`**.)*
3. **Быстрая проверка настроек приложения RabbitHole (достаточно сделать 1 раз):**
   - **`Настройки → Пинг`:** переключи с `Gstatic` на **`Apple`** *(или `http://captive.apple.com/hotspot-detect.html`)* — иначе в РФ ручные замеры пинга упираются в замедленный `gstatic.com`.
   - **`Настройки → Автопереключение`:** оставь **`Выкл`** *(иначе приложение будет перебивать встроенный 25-секундный фоллбек из нашего YAML)*.
   - **`Настройки → Маршрутизация` и `Логи`:** оставь **`По умолчанию`**.
4. Включи туннель на вкладке **«Конфиги»** и проверь **«Установки → Какой клиент выбрать · звонки и фон»** (`Connect on Demand` на iOS/iPadOS; на Android — `Батарея: Без ограничений`, `Private DNS: Отключено/Авто`).

### Вариант 2: `Clash Mi` (OSS · офлайн-архив `.zip` без VPS, iOS, Android, ТВ и ПК)
1. Установи **`Clash Mi`** по ссылкам выше (App Store / TestFlight на iOS либо APK из официального релиза на Android).
2. **Обязательные настройки на iPhone/iPad (иначе не откроются YouTube/Instagram или не будет включаться Wi‑Fi при активном VPN):**
   - **Быстрый способ (все настройки сами):** в разделе «Установки → Clash Mi» нажми **«Экспорт .zip» → `iPhone / iPad (iOS · mips)`** (либо `Android / TV (gvisor)`), отправь архив по AirDrop на телефон и импортируй его в **`Clash Mi` → Настройки → Backup and Sync → Import**. Архив создаёт профиль `shytokryto-<профиль>` с `Built-in - No Overwrite`, отключает перезапись DNS в GUI (`dns.overwrite = false`), задаёт `Delay Test URL → captive.apple.com`, выставляет для TUN стек **`mips`**, **`MTU 1280`** с вырезанной подсетью `172.19.0.0/16` и включает **`excludeLocalNetworks`**, **`excludeDeviceCommunication`**, **`excludeCellularServices`** и **`excludeAPNs`** — поэтому работают и DoH/YouTube, и переключение Wi‑Fi.
   - **Если добавляешь вручную по QR / ссылке:**
     1. В «Установки → Clash Mi» выбери **`iPhone / iPad (iOS)`** (или `Android / TV / ПК`), открой **`Clash Mi` → `+` → «Сканировать QR»** — профиль подтянет имя `shytokryto-<профиль>` с Caddy, а в **`Core Overwrite`** выбери **`Built-in - No Overwrite`**.
     2. Зайди в **`Clash Mi` → Core Settings → Overwrite** и выбери **`Built-in - No Overwrite`** *(критично: при `Built-in Overwrite` Clash Mi перезаписывает наш DoH и меняет Fake-IP на `172.19.0.1/16`, который при исключении локальных сетей полностью блокирует трафик)*; в **`Core Settings → DNS`** проверь **`Overwrite = ВЫКЛ`**; в **`App Settings → Delay Test URL`** поставь **`http://captive.apple.com/hotspot-detect.html`**.
     3. Зайди в **`Clash Mi` → Core Settings → TUN**: оставь **`Overwrite = ВКЛ`**, на **iOS** выбери **`Network stack → mips`**, **`MTU → 1280`** и включи **`excludeLocalNetworks`**, **`excludeDeviceCommunication`**, **`excludeCellularServices`**, **`excludeAPNs`** (без `excludeLocalNetworks` iOS не может получить DHCP по Wi‑Fi, пока туннель включён); на **Android** выбери **`gvisor`** и **`MTU 1400`**.
3. Верхние пресеты идут в едином порядке (и на телефоне, и на Mac): `VPN Авто → VPS` → `VPN (БС) Авто → VPS` → `VPN Авто` → `VPN (БС) Авто` → `VPS` → ручные пресеты → `DIRECT`.
4. **Настройки на телефоне (для 25-секундного фоллбека, фона и звонков):** проверь карточку **Установки → «Какой клиент выбрать · звонки и фон»**: на **iOS/iPadOS** включи `Connect on Demand`; на **Android / HyperOS** задай для `RabbitHole` / `Clash Mi` (и WhatsApp/Telegram) батарею **`Без ограничений`**, **`Автозапуск`** и замок 🔒 в недавних, отключи системный `Private DNS` и **`Помощник Wi‑Fi`**.

### Вариант 3: `sing-box MT` (альтернатива для iPhone, iPad, Android, Apple TV и роутеров)
1. Установи бесплатное приложение **`sing-box MT`** из App Store.
2. Перед сканированием свежего QR-кода **удали устаревшие профили** (`Profiles` → свайп влево/удалить), чтобы в клиенте не оставались отозванные `/sub-.../` ссылки.
3. В разделе **«Установки → sing-box»** выбери **`iOS / Apple TV`**, наведи штатную Камеру iOS/iPadOS на QR-код и подтверди импорт профиля (либо нажми **«Экспорт .json» → `iPhone / iPad / Apple TV (iOS · SFI)`**, который через `--mobile --ios` формирует облегчённый `sing-box-ios.json` со стеком `system` и лимитом ≤ 28 узлов, и отправь файл по AirDrop в «Файлы» как автономный резерв; для Android / ТВ / роутеров используй **`Android / TV / Роутеры (gvisor)`**). Поддержка `12` протоколов: `ShadowTLS` собирается как `plugin: shadow-tls` в `RabbitHole`/`Clash Mi` и через helper `detour` в `sing-box`, а `UDP`-вариант **`Mieru`** работает только в **`sing-box`** (в `mihomo` пропускается с отметкой в счётчике пропусков). При наличии в подписке `БС`-узлов рядом появляется переключатель **`Звонки (БС)`**: при жёстком белом списке достаточно в 1 тап перевести **`Весь мир`**, **`Push`** и **`Звонки (БС)`** на **`VPN (БС) Авто`**, чтобы в фоне продолжали работать Telegram, WhatsApp, Signal, Discord и расшифровка входящих push-уведомлений.
4. **Первый запуск перед поездкой / вылетом:** включи туннель `▶` на вкладке «Панель» один раз по Wi‑Fi и один раз по сотовой связи, проверь видео в YouTube и нажми `↻` на карточке профиля. Все базы правил (`/sub-<token>/rules/*.srs` без зависимости от GitHub) сразу сохранятся в локальный кэш iPhone, а DNS `172.19.0.2`, DoH `Control D`/`RethinkDNS` (в `dual` напрямую через `VPS`) и `googlevideo.com` пойдут строго внутри туннеля.
5. **Если в подписке мало RU-узлов (или `1` узел):** в поездке по РФ при сбое российского VPN-сервера можно выключить `Запретить DIRECT` для `🇷🇺 РФ` и выбрать `DIRECT` напротив `RabbitHole` / `sing-box` для отечественных банков и такси (оставив `🌍 Мир` в VPN). *(Подписки и нативные клиенты `RabbitHole` / `sing-box` обновляют список категорий по `↻`.)*
6. **Опции защиты от утечек на iOS (честное ограничение Apple):** открой **«Настройки iOS → VPN → `(i)` напротив `RabbitHole` / `sing-box` → Подключение по запросу (`Connect on Demand`)»** — iOS сама поднимет туннель при смене Wi‑Fi/LTE. На неуправляемом iPhone/iPad это **не** строгий Kill Switch:
   - при ручном выключении тумблера трафик уйдёт напрямую через провайдера;
   - системные службы Apple (`APNs`, сигналинг `iMessage`/`FaceTime`, captive-проверки) обходят `NEPacketTunnelProvider` по архитектуре iOS;
   - во время перезапуска расширения (`50 МБ` лимит iOS) нет пакетного `pf`-блока, как на macOS.
   Настоящий `Always-On` уровня ядра работает на **Supervised-устройствах (MDM)** либо за домашним роутером с Kill Switch.

## Пошаговая настройка на Android (смартфоны и планшеты · `Always-on VPN` + системный Kill Switch)

1. Установи **`RabbitHole`** (из Google Play), **`Clash Mi`** (для 25с авто-фоллбека `БС` или `.zip`), либо официальный **`sing-box`** (`SFA-*-universal.apk` с `GitHub Releases` — оптимально, если на смартфоне или Android-планшете нужна маршрутизация игр и `TorrServe` по `package_name`).
2. Отсканируй QR-код с экрана Mac, вставь ссылку либо импортируй файл `.yaml` / `.json` / архив `.zip` и запусти туннель (для `RabbitHole` сразу поставь `Пинг → Apple`).
3. **Настоящий системный Kill Switch Android (опционально):** в отличие от обычного iOS, на Android вшита полноценная блокировка уровня ОС (`netd` по `UID` приложений). Открой **«Настройки Android → Сеть и интернет → VPN → значок ⚙ напротив `RabbitHole` / `sing-box` / `Clash Mi`»** и включи **«Постоянный VPN» (`Always-on VPN`)** + **«Блокировать подключения без VPN» (`Block connections without VPN`)**.
   - Пока обе галки включены, ОС полностью режет выход в сеть всем приложениям и браузерам, даже если клиент остановлен вручную, выгружен или перезапускается.
   - Технические исключения со стороны самого AOSP — только системные probes/DNS/NTP самой ОС, captive portal и операторский `IMS/VoWiFi`. Чтобы просто пользоваться без жёсткой блокировки — пропусти этот шаг.

## Звонки (Telegram, WhatsApp, FaceTime, Discord, Zoom, Meet)

Для стабильных уведомлений и мгновенных входящих звонков на **iOS и Android** используется один единый мобильный профиль (`RabbitHole`, `Clash Mi`, `sing-box MT` / `SFA`), без ручного разделения правил по ОС:

- **Надёжные Push-уведомления (`🔔 Push → VPN Авто` по умолчанию):** Apple APNs (`5223` и подсети включая `17.242.216.0/21`), Google FCM (`5228–5230`), Xiaomi/Huawei/Samsung/OPPO/Vivo Push и WebPush, а также российские пуш-шлюзы VK/RuStore (`vkpns.vk.com`, `vkpns.vk.ru`, `vkpns.rustore.ru`) и MAX (`oneme.ru`) получают настоящие DNS-ответы (без Fake-IP, `reverse_mapping: true`), а CNAME-хосты APNs (`*.courier-push-apple.com.akadns.net`, `*.push-apple.com.akadns.net`) и Google FCM (`mtalk.google.com`, `mobile-gtalk.l.google.com` на `5228–5230`) защищены от перехвата в `sniffer.skip-domain` (`Mihomo`) и по умолчанию идут через 1-хоповый `VPN Авто`, чтобы провайдер/ТСПУ не «подвешивал» спящие сокеты уведомлений; при желании маршрут `🔔 Push` можно переключить в **Маршрутах** на `DIRECT` (без пересборки правил). В `sing-box` при наличии `БС`-узлов появляется селектор **`Звонки (БС)`** для 1-тап перевода мессенджеров и расшифровки пушей на **`VPN (БС) Авто`**.
- **Скрытый 1-хоп пул `Звонки Авто` и защита WebRTC:**
  - Медиапотоки мессенджеров и рабочих созвонов (`WhatsApp` `:5222` и не-`443` UDP для `WHATSAPP_VOIP_CIDRS` без перехвата HTTPS/QUIC Instagram/Facebook, `Telegram` `91.105.192.0/23`, `FaceTime`, `Slack Huddles` + `Chime`, `Meet`, `Zoom`, медиа `Discord`, `Teams`, `Webex`, `Figma Audio`/`Miro`, `LiveKit 7881–7882`, `Signal`, `Viber`, `STUN/DTLS/TURNS`) идут через **`Звонки Авто`** (`VPN Быстрый Авто → прямой VPS Vision → VPN Авто` без UDP `Hysteria2`) выше игр и `UDP/443 REJECT` — подробные порты и процессы перечислены в [Архитектуре](01-architecture.md).
  - Эфемерный WebRTC `49152–65535/udp` закреплён за **`Звонки Авто`** выше остаточного `1–49151` `NETWORK,udp → 🎮 Игры`, а российские звонки (`Яндекс Телемост`, `SaluteJazz`, `VK`) идут через `Россия`. В `RabbitHole` / `Clash Mi` принудительно включены `udp: true`, `packet-encoding: xudp` и `endpoint-independent-nat: true`.
  - В «Установках» QR `164pt` размыты по умолчанию и раскрываются при наведении на карточку с автоскрытием курсора (либо всегда без размытия — в Настройках).
- **IPv6, стеки TUN (`system` / `gvisor`) и торренты:** TUN отклоняет прямые IPv6-рефлекторы (`fdfe:dcba:9876::1/126` + `ip_version: 6 → reject`) до `sniff`, iPhone `SFI` получает `system` (`sing-box-ios.json`), Android `SFA` — `gvisor` (`mtu: 1400`), а домен VPS всегда исключён из Fake-IP. Весь P2P/BitTorrent (`TorrServe`) идёт строго через **`Торренты`** (`VPN Торренты Авто` / `VPN Торренты` / `REJECT` / `DIRECT`) — на Android/ТВ ставь **`SFA` APK с GitHub Releases** ради `package_name`.
- **Онлайн-игры (`MLBB`, `PUBG`, `Brawl Stars`, `Wild Rift`, `CoD Mobile`, `Roblox`, `Steam`):** домены игр (без пересечения с `byteoversea.com`) и боевые порты (`4001–4009`, `5000–5700`, `7000–7881`, `7883–8010`, `9000–9010`, `27000–27250`, `30000–31000` — без `7882` и VoIP/Push портов) идут по **Real-IP DNS** и держат единый IP для лобби и матча. Для обычных игр выбирай **`DIRECT`**, для заблокированных (`Roblox`, `Brawl Stars`) — 1-хоповый статичный **`VPN Игры`** (не `VPN Авто → VPS`). Для «Магнит» в РФ (`RU = DIRECT`) на Android автоматически работает `exclude_package: ru.tander.magnit`.
- **Обязательные настройки на телефоне (важно для входящих звонков на заблокированном экране!):**
  1. **WhatsApp → Настройки → Конфиденциальность → Расширенные → «Защитить IP-адрес во время звонков» (`ВКЛ`):** обязательно включи на iPhone и Android, иначе входящий вызов часто обрывается на P2P NAT и становится виден только после открытия приложения.
  2. **Telegram (телефон и Mac):** на всех устройствах установи `Настройки → Конфиденциальность → Звонки → Peer-to-Peer → Никто` (на мобильном интернете РФ ТСПУ часто режет прямой P2P UDP к собеседнику, а при «Никто» звонок идёт через рефлекторы Telegram внутри `Звонки Авто` + `xudp`), убедись, что встроенный `Данные и память → Прокси` **выключен**, а на iOS включено системное разрешение **«Локальная сеть»** для Telegram; на телефоне (если в нижней части меню `Данные и память` твоей версии есть пункт `Меньше трафика для звонков`) выставь `Никогда`. *(Рабочие звонки в `Slack Huddles`, `Google Meet`, `Zoom`, `Teams`, `Webex`, `Figma Audio` и `Miro` уже работают «из коробки»: интерфейсы и доски идут через VPS, а WebRTC-медиа — по 1-хопу `Звонки Авто`.)*
  3. **Только для Android (чтобы уведомления и звонки не «засыпали» в фоне):**
     - В **«Настройки Android → Приложения → `RabbitHole` / `Clash Mi` / `sing-box`, `WhatsApp`, `Telegram` → Батарея»** выбери **«Без ограничений»** (`Unrestricted`, отключает сон Doze).
     - В **«Настройки Android → Сеть и интернет → Частный DNS (`Private DNS`)»** оставь **«Отключено»** или **«Авто»** (сторонний системный DoT поверх VPN ломает Real-IP Push и Captive-порталы).
     - При использовании **Always-on VPN + «Блокировать подключения без VPN»** проверь в «Диагностике» на Mac строку **`Push-уведомления (APNs / FCM)`**.
  4. **Poco / Xiaomi HyperOS — если звонок идёт, но нет всплывающего окна сверху (`Heads-up` / экран звонка) пока не откроешь приложение:**
     - **Другие разрешения (ключевое в HyperOS):** `Настройки → Приложения → Все приложения → [WhatsApp / Telegram] → Другие разрешения` → включи **`Всегда разрешать`** для **«Отображение всплывающих окон, когда приложение запущено в фоновом режиме»**, **«Всплывающие окна»** и **«Экран блокировки»**.
     - **Каналы уведомлений и шторка:** `Настройки → Уведомления и строка состояния → Всплывающие уведомления` (вкл для `WhatsApp` и `Telegram`), затем внутри `Приложения → [WhatsApp / Telegram] → Уведомления` проверь категории **«Уведомления о звонках» / «Входящие звонки»** (важность высокая, **`Всплывающие уведомления` = ВКЛ**, не «Без звука»). В настройках шторки поставь `Стиль уведомлений → Android` и отключи `Затухание уведомлений` (`Notification cooldown`).
     - **Android 14/15 `USE_FULL_SCREEN_INTENT`:** `Настройки → Приложения → Особые разрешения (Специальный доступ) → Отправка полноэкранных уведомлений` → включи для `WhatsApp` и `Telegram` (полезно при обновлении из APK/RuStore/AppGallery).
     - **Автозапуск, RAM и фон:** для `RabbitHole` / `Clash Mi` / `sing-box`, `WhatsApp` и `Telegram` включи **`Автозапуск в фоне`**, контроль активности **`Нет ограничений`**, поставь **замок (🔒)** в меню недавних приложений, а в `Безопасность → Ускорение → ⚙ → Очищать память при блокировке устройства` поставь **`Никогда`**.
     - **Конфликтующие модули и Wi‑Fi:** проверь, что `WhatsApp` / `Telegram` не добавлены в **Блокировку приложений (`App Lock`)** (скрытие содержимого блокирует звонковый баннер) и в **Game Turbo**, не активен режим «Не беспокоить» / перехват звонков на умных часах (Mi Fitness / Zepp), а в `Wi-Fi → Помощник Wi-Fi` выключены ускорение сети и двойной Wi‑Fi.
     - **Внутри мессенджеров и диагностика FCM:** в `WhatsApp → Настройки → Уведомления` включи **`Высокий приоритет уведомлений`**; в `Telegram → Уведомления и звуки` включи **`Keep-Alive Service`** и **`Background Connection`**. Статус сокета Google Push проверяется набором **`*#*#426#*#*`** в приложении «Телефон».

## Если на телефоне пропадает сеть или задерживаются пуши (Wi-Fi ↔ 4G, сон, батарея)

Мобильные профили настроены на удержание длинных Push/VoIP-сокетов в рамках лимита памяти iOS (`30 МБ` Go-лимит / `50 МБ` Jetsam OOM, против ошибок **`NEVPNConnectionErrorDomain Code=12`**):

- **Облегчённые профили и 3-часовое обновление:** `SFI` получает `system` (`mtu: 1400`, ≤ `28` прокси), `RabbitHole` / `Clash Mi` iOS — `mips` (`mtu: 1280`, `find-process-mode: off`, `geodata-loader: memconservative`, до `14` прокси вкл. `5` БС-слотов). Удалённый QR обновляется раз в `3` часа (`profile-update-interval: 3` при ежечасной пересборке на VPS), снижая расход батареи и число обрывов при переключении соты.
- **Чистые тайминги и Real-IP исключения:** на фоне `tcp_keep_alive: 30s/10s`, 3-ярусный DoH (`Control D → RethinkDNS → dns-bs`), единый порядок пресетов с верхними 1-тап кнопками `БС` и без агрессивного `interrupt_exist_connections` на автопулах. `Дзен` и `Магнит` (`exclude_package: ru.tander.magnit` на Android при `Россия = DIRECT`) работают напрямую без рестарта VPN.

**Что сделать на iPhone:**
1. Нажми **`↻`** в `RabbitHole` / `Clash Mi` / `sing-box` после обновления настроек, затем выключи и включи туннель 1 раз. В `sing-box` открой **`Edit Profile → Auto Update`** и выключи **`Auto Update`** (или поставь **`180`** мин = 3 ч вместо `60` мин), чтобы убрать частые `(packet-tunnel) reloading service`.
2. В **`Настройки iOS → Основные → VPN → значок ⓘ`** включи **`Подключение по требованию` (`Connect on Demand`)**.
3. В **`sing-box`** оставь **`Ignore Memory Limit`** выключенным (иначе iOS убьёт процесс без перезапуска); при залипании на `LTE` нажми **`sing-box → Settings → Packet Tunnel → Reset`** и выключи `Помощь с Wi‑Fi`.

## Несколько личных Mac на одном VPS и отзыв выданных конфигов

К одному VPS можно подключить несколько собственных компьютеров Mac владельца сервера (например, рабочий и домашний). При синхронизации каждый Mac автоматически изолирует свои файлы в `/etc/shytokryto/profiles/<instanceId>__<profileId>.json` и свои папки `/var/www/shytokryto/sub-<token>/`, поэтому разные компьютеры не перезаписывают и не удаляют профили друг друга (`root` SSH используется только на твоих личных Mac).

- Если нужно очистить профили старого/списанного Mac с сервера — открой **«VPS → Очистить профили других Mac на VPS»** (или `shytokryto vps clean-other-macs`).
- Если телефон потерялся или ранее выданный конфиг/QR больше не должен подключаться к VPS — нажми **«VPS → Перевыпустить ключи доступа VPS»** (`shytokryto vps rotate-keys`): сменятся `UUID`, `Short ID` и пароль `Hysteria2`, а все старые доступы мгновенно отключатся.

## Стабильность Gemini Live, обложек YouTube, Instagram, Google Фото и Xiaomi Mi Home

- **Быстрые обложки (`VPN Авто`) и двухуровневый HTTP/3 (`Gemini Live` / Meta / медиа):** публичная статика CDN без кук (`ytimg.com`, `ggpht.com`, `app-site-association.cdn-apple.com`, `static.xx.fbcdn.net`, `jtvnw.net`, `pbs.twimg.com`, `cdn.discordapp.com`, `i.scdn.co`, `i.redd.it`, `githubassets.com`, `upload.wikimedia.org`, `mzstatic.com`) идёт в 1 хоп через `VPN Авто` по HTTP/2 TCP; при этом **Instagram**, **Meta/Facebook**, **Google Фото**, **LinkedIn** и видеопотоки остаются строго на постоянном IP **`VPS`**. На 2-хоп цепочке разрешён `UDP/443` для **`Gemini Live`** и лёгких управляющих хостов **`META_CONTROL_QUIC_DOMAINS`** (устраняя 5-секундный сброс диплинков без перевода тяжёлого медиа на UDP), а на прямом 1-хоповом `VPS` открывается полный `HTTP/3` для `Google Фото`, `Instagram`, `Maps` и `Drive` (полный список в [Архитектуре](01-architecture.md)). На VPS Xray направляет DNS Meta в **`Control D`**, а остальные домены в **`RethinkDNS → Control D`**.
- **Умный дом `Xiaomi Mi Home`:** LAN broadcast (`255.255.255.255/32`, `224.0.0.0/4`) всегда идёт **`DIRECT`**, `ot.io.mi.com` / `ott.io.mi.com` резолвятся по **Real-IP**, а облако (`io.mi.com`, `mi-img.com`, `miot-spec.org`, `account.xiaomi.com`) работает в 1 хоп через `VPN Авто` и в РФ, и за рубежом.
- **Резерв для белых списков (`БС`) в 1 тап и авто-фоллбеком:** L3 IP-белые списки оператора не обходятся протоколом до зарубежного VPS — нужны `БС`-релеи в разрешённых сетях/CDN подписки (`VLESS + XHTTP + Reality` либо `WS + TLS` Domain Fronting, включая узлы Xray/v2rayNG JSON-массивов). Генератор проверяет WS пробой `TLS + WS 101` (понижая `502`), ставит `XHTTP + Reality` вперёд в строгом **`type: fallback`** **`VPN (БС) Авто`** (3-й резерв в `VPN Авто` в Mihomo; в `sing-box` работает отдельно с резервным `dns-bs`) и выводит **`VPN (БС) Авто → VPS`** и **`VPN (БС) Авто`** прямо вверху списка.
- **После обновления профиля на VPS:** выключи VPN → нажми **`↻`** → включи VPN обратно; на Android для `Google` и `Gemini` поставь батарею **`Нет ограничений`** (+ автозапуск на HyperOS), очисти их кэш и выключи **`Помощник Wi‑Fi`**.
