# Apple TV, Android TV, роутеры и перенос на другой Mac

Домашние приставки, телевизоры и роутеры подключаются к тем же пер-профильным ссылкам и файлам из раздела **«Установки»** (`sing-box.json` и `mihomo.yaml`), сохраняя точный порядок категорий, антифрод-блокировку IP VPS и чистые базы правил.

## Apple TV (tvOS 17 и новее)

1. Установи бесплатное приложение **`sing-box MT`** из App Store на Apple TV (либо **`Clash Mi`**, если хочешь `mihomo.yaml`).
2. Проще всего передать профиль с iPhone: открой `sing-box` на Apple TV, выбери **Import from Nearby Device** и поднеси iPhone с уже добавленным профилем (либо импортируй HTTPS-ссылку `sing-box.json` / `mihomo.yaml` из раздела «Установки» через приложение Apple TV Remote).
3. Запусти туннель на главной панели Apple TV.

## Android TV и Google TV

1. Установи официальный **`Clash Mi`** (удобно с `mihomo.yaml` и 25-секундным авто-фоллбеком) либо **`sing-box`** (**предпочтительно универсальный APK `SFA-*-universal.apk`** либо `SFA-*-armeabi-v7a.apk` / `SFA-*-arm64-v8a.apk` с [GitHub Releases](https://github.com/SagerNet/sing-box/releases) — сборка с GitHub включает `QUERY_ALL_PACKAGES` и позволяет маршрутизировать `TorrServe`/`Flud`/`LibreTorrent`/`uTorrent`/`AceStream` целиком по `package_name` без утечек шифрованных MSE/PE-пиров; версия из Google Play работает, но без Shizuku/Root не видит `package_name`; файлы `sing-box_*_linux_*.apk` и `*_openwrt_*.apk` не для Android).
2. Импортируй профиль по пер-профильной HTTPS-ссылке, QR-коду с экрана телефона или передай офлайн-файл `.json` из раздела «Установки» на Mac.
3. Запусти туннель и включи автозапуск в настройках приложения. Если на Android / Android TV используется `TorrServe`, `Flud`, `LibreTorrent`, `uTorrent`, `AceStream` или `Stremio`, проверь в клиенте (или заранее на Mac в **Маршрутах → `🧲 Торренты`**), что маршрут **`Торренты`** стоит на **`VPN Торренты Авто`** / **`VPN Торренты`** (P2P-узлы) либо на **`DIRECT`** для локальной отдачи без VPN — при 0 P2P-узлах по умолчанию стоит безопасный `REJECT`. Для 100% изоляции шифрованного BitTorrent/DHT-трафика на Android-смартфоне и ТВ также ставь **`SFA` с GitHub Releases**.

## Роутеры: какой пакет и формат профиля выбрать

Поскольку `shytokryto` генерирует полноценные конфигурации сразу для обоих ядер — **`mihomo` (основное по умолчанию на Mac · `.yaml` / удалённая ссылка в разделе «Установки»)** и **`sing-box` (`.json` / удалённая ссылка)**, — на роутере можно использовать любое из двух ядер:

| Платформа и пакет на роутере | Какой профиль `shytokryto` использовать | Поддержка двойной цепочки и всех категорий |
| --- | --- | --- |
| **OpenWrt / Padavan / Asuswrt-Merlin:** [`nikki`](https://github.com/nikkinikki-org/OpenWrt-nikki) (`MihomoTProxy`), [`OpenClash`](https://github.com/vernesong/OpenClash) или [`ShellCrash`](https://github.com/juewuy/ShellCrash) *(ядро `mihomo`)* | Удалённая ссылка `/sub-<token>/mihomo.yaml` или файл `mihomo.yaml` | **Полная** (`Vision`, опционально `XHTTP`, `Hysteria2`, 25с 3-ярусный фоллбек) |
| **OpenWrt:** [`HomeProxy`](https://github.com/immortalwrt/homeproxy), [`PassWall2`](https://github.com/xiaorouji/openwrt-passwall2) или [`podkop`](https://github.com/itdoginfo/podkop) *(ядро `sing-box`)* | Удалённая ссылка `/sub-<token>/sing-box.json` или офлайн `.json` для Android/ТВ/роутеров (`gvisor`) из блока `sing-box` | **Полная** (`Vision`, `Hysteria2`, `Fake-IP`, одновременные `RU`/`BY`/`AZ`, `Запретить DIRECT`) |
| **Keenetic ([Entware](https://help.keenetic.com/)):** пакет [`sing-box`](https://github.com/SagerNet/sing-box) или `mihomo` / `ShellCrash` | Соответственно `sing-box.json` или `mihomo.yaml` | **Полная** + распределение устройств по политикам в веб-панели Keenetic |
| **Linux-роутер / Raspberry Pi / x86 шлюз (`nftables` TProxy):** `sing-box` или `mihomo` | `sing-box.json` или `mihomo.yaml` | **Полная** (`tproxy` / `tun` на всю подсеть) |
| **Keenetic (Entware):** `XKeen` (ядро `Xray-core`) | Только ручные ключи `VLESS` из вкладки `VPS` | **Частичная:** `Xray` не читает профили `sing-box`/`mihomo` и не синхронизирует категории с Mac |
| **MikroTik / слабые роутеры (BGP `bird` + `antifilter`)** | Классический L3-туннель по спискам IP | **Ограниченная:** нет SNI/`Fake-IP`, не решает геоблок ИИ-сервисов и замедление по DPI |

> **Важно (исключение двойного туннелирования и защита от утечек на роутере):**
> - Если роутер раздаёт VPN на домашнюю сеть (для Smart TV, консолей PlayStation/Xbox и умного дома), обязательно выдели свои **Mac, iPhone и Android** по MAC-адресу в политику **прямого выхода без VPN (`Direct`)**, чтобы не резать `MTU` двойным туннелем.
> - **Kill Switch на роутере (опционально):** если нужно полностью исключить утечки трафика на устройствах за роутером при падении туннеля, в `OpenWrt` (`HomeProxy` / `PassWall2` / `nikki`) заблокируй прямой форвардинг `LAN → WAN` без интерфейса `tun` (либо выбери `Strict / Block` для не-VPN политики), а в `Keenetic` отключи автоматический откат политики VPN в прямой канал провайдера. Если жёсткая блокировка при обрыве на роутере не нужна — просто пропусти этот шаг.

## Рекомендуемые модели роутеров (от 512 МБ – 1 ГБ ОЗУ)

### GL.iNet Flint 2 (GL-MT6000)

![GL.iNet Flint 2 (GL-MT6000)](images/gl-flint2.jpg)

Четырёхъядерный ARM 2.0 ГГц, 1 ГБ ОЗУ, два порта 2.5G и Wi‑Fi 6 на базе OpenWrt. Свободно держит `350–500+ Мбит/с` на протоколах `VLESS Reality` и `Hysteria2` с пакетами `HomeProxy` (`sing-box`) или `nikki` (`mihomo`).

### Keenetic Hopper и Ultra (KN-3810 / KN-1811)

![Keenetic Hopper](images/keenetic-hopper.png)

Поддерживает установку `sing-box` и `mihomo` через Entware (на USB-накопитель) и позволяет в пару кликов в штатном веб-интерфейсе Keenetic направить приставки и ТВ в туннель, а Mac и смартфоны — в прямой канал провайдера.

### Cudy WR3000S и дорожный Cudy TR3000

![Cudy WR3000S](images/cudy-wr3000s.jpg)

Работают на чистой OpenWrt 24.10+ (ARM64). Компактный Cudy TR3000 с питанием по USB‑C удобен для поездок и отелей.

## Подключение другого компьютера (macOS, Windows, Linux) без `shytokryto.app`

Чтобы дать готовый VPN-профиль близким или на второй компьютер без установки `shytokryto.app`, используй любого клиента из раздела **«Установки»**:

- **`Clash Mi`** (бесплатный · **Windows, Linux, macOS**) — импорт HTTPS-ссылки `/sub-<token>/mihomo.yaml` (автообновление каждые `3` часа; сборка на VPS ежечасная) либо автономного архива `.zip` (работает даже без личного VPS).
- **`RabbitHole`** (бесплатный · **macOS** из App Store и **Android** из Google Play) — нативный минималистичный клиент на `Mihomo 1.19+`, импорт по ссылке `rabbithole://add/...`, `HTTPS YAML` или `.yaml`.
- **`sing-box MT`** (бесплатный · **macOS** из App Store) — импорт по QR, ссылке `sing-box://` / `HTTPS JSON` или офлайн-файлу `.json`.
- **`FlClashX` / `Clash Verge Rev`** (бесплатные, каталог `MetaCubeX` · **Windows, Linux, macOS**) — импорт `HTTPS YAML` / `.yaml`.

В конфигах из «Установок» уже включены `TUN` (`mixed` `mtu: 1500` на Mac, `mips` `mtu: 1280` в `mihomo-ios.yaml` для `RabbitHole` / `Clash Mi` iOS, `system` `mtu: 1400` в `sing-box-ios.json` для `SFI` под 50 МБ RAM, и `gvisor`, `mtu: 1400` с `find_process: true`/`find-process-mode: always` в отдельном `.json`/`.yaml` для Android/ТВ/роутеров), защита от петли TUN (`172.19.0.0/30` и IPv6 `reject` выше `ip_is_private`), `Fake-IP` (`reverse_mapping` + `store_dns`), трёхпутевой DoH (`Control D` через `VPN Авто` → `RethinkDNS` напрямую через `VPS` в `dual` → `dns-bs` через `VPN (БС) Авто` в `sing-box`) + `direct-nameserver-follow-policy: true` в `mihomo`, локальные `.srs`/`.mrs` базы правил, Real-IP DNS для пользовательских `DIRECT`-правил, всех игровых доменов (плюс боевые порты `7000–7881`, `7883–8010` и универсальный `1–49151` `NETWORK,udp → 🎮 Игры` перед `MATCH` ниже `49152–65535/udp → Звонки Авто`), `DZEN_DOMAINS`, `MAGNIT_REAL_IP_DOMAINS`, не-зарубежных Self-SNI доменов VPS и подписок, надёжные Push (`🔔 Push → VPN Авто` по умолчанию), 1-хоповая статика CDN `STATIC_MEDIA_CDN_DOMAINS` (`ytimg.com`, `ggpht.com`, `static.xx.fbcdn.net`, Twitch `static-cdn.jtvnw.net`, X `pbs.twimg.com`, Discord `cdn.discordapp.com`, Spotify `i.scdn.co`, Reddit `i.redd.it`, GitHub/Wikimedia/Apple static → `VPN Авто`, оставляя Instagram/Meta (`facebook.net`, `fb.com`, `fb.me`), Google Фото, LinkedIn и видеопотоки на `VPS`), звонки мессенджеров и рабочих приложений по `Real-IP` + STUN (`WhatsApp 5222` и не-`443` UDP `WHATSAPP_VOIP_CIDRS`, `Slack Huddles` + `99.77.128.0/18` + `22466/udp`, `Google Meet`, `Яндекс Телемост`, `SaluteJazz`, `Telegram` + `CallsMediaHelper` на macOS, `FaceTime` вкл. `16393–16402`, медиа-CIDR `Discord 66.22.192.0/18`, `Figma Audio`/`Miro`/`Teams`/`Webex` UDP, `LiveKit` `7881–7882`/`Agora`/`Whereby`, с `geoip-ru/by/az` только на `TCP`), отсев браузерного HTTP/3 `UDP/443` (с пропуском `Gemini Live` на 2-хоповых цепочках и полного медиа QUIC — Google Фото, Instagram, Maps, Drive — при прямом 1-хоповом выходе через `VPS`), изолированный P2P-маршрут **`🧲 Торренты`** (`VPN Торренты Авто` / `VPN Торренты` / `REJECT` / `DIRECT`), категории и защита `Запретить DIRECT`. Учитывай три важных момента:

1. **Защита от утечек / Kill Switch (полный путь или упрощённый запуск):**
   - *Если строгий Kill Switch на втором компьютере не нужен* — просто включи профиль в `Clash Mi` / `RabbitHole` / `sing-box` и пользуйся приложением (`TUN` сам заворачивает весь трафик, пока клиент активен).
   - *Если нужно полностью исключить любые утечки* (при обрыве или до старта клиента): на **втором Mac** поставь **LuLu Firewall** + автозапуск клиента; на **Windows** включи `TUN` (`strict_route` при необходимости) и добавь правило в **Брандмауэр Windows / Simplewall**, разрешающее внешний выход только через туннель; на **Linux** задай аналогичные правила `nftables` / `ufw` для `tun` и защити DNS от обхода — плюс вручную поставь 3 расширения в браузер (`Spoof Timezone`, `WebRTC Leak Prevent`, `uBlock Origin Lite`).
2. **Изоляция твоего VPS:** если делишься доступом не со своими устройствами, создай отдельный профиль в режиме **`Только VPN · подписки` (`vpn_only`)** — генератор полностью вырежет IP, домен и ключи твоего VPS. Если даёшь доступ с VPS близким, заведи им отдельный профиль: при его удалении ссылка `/sub-<token>/` на сервере отзывается мгновенно.
3. **Несколько Mac владельца с одним VPS:** `root` SSH-доступ во вкладке «VPS» предназначен только для собственных компьютеров владельца сервера. Каждый Mac хранит свой локальный идентификатор (`instance.id`, в бэкап не копируется) и пишет профили раздельно (`/etc/shytokryto/profiles/<instanceId>__<profileId>.json`), а при импорте бэкапа автоматически нормализует `sshKeyPath` (`~/` вместо чужой домашней папки). Лишние профили списанных Mac очищаются кнопкой **«VPS → Очистить профили других Mac на VPS»**, а сброс на самом Mac (`Настройки → Сбросить настройки этого Mac` или `Полностью удалить shytokryto`) отзывает с VPS только профили этого Mac, оставляя сервер нетронутым.

## Честное сравнение Kill Switch на всех платформах

| Платформа | Уровень Kill Switch | Как работает при выключении или обрыве VPN | Что может обойти туннель / нюансы |
| --- | --- | --- | --- |
| **macOS + `shytokryto.app`** | **100% Strict Lockdown (`pf`)** | Root-якорь `com.apple/shytokryto` мгновенно блокирует весь внешний трафик при любом отсутствии `utun` (даже если VPN выключен вручную) | Исключены только `lo0`, LAN/AirDrop, DHCP и root-демон ядра; снимается кнопкой **«Выключить всё»** |
| **Роутер (`OpenWrt` / `Keenetic` / `Linux`)** | **100% на уровне шлюза (`nftables` / `iptables`)** | Блокирует форвардинг `LAN → WAN` без интерфейса `tun` (и отключает fallback в WAN) | Ни один гаджет в домашней сети (включая обычные iPhone и Apple TV) не выйдет мимо VPN при падении канала |
| **Android (`Always-on + Block without VPN`)** | **Уровень ОС (`netd` UID)** | Ядро Android блокирует сеть всем приложениям, если `RabbitHole` / `sing-box` / `Clash Mi` выключен, остановлен или упал | Пропускает только служебные OS probes / NTP / captive-check самой AOSP и операторский `IMS/VoWiFi` |
| **iOS / iPadOS / tvOS *(обычный режим)*** | **Авто-переподключение (`Connect On Demand`), НЕ строгий Kill Switch** | Поднимает туннель при смене сети; если пользователь выключил тумблер — работает прямой интернет | `APNs` / сигналинг Apple и перезапуск `50 МБ` Network Extension не блокируются пакетно; строгий `Always-On` требует **Supervised / MDM** |
| **Android TV / Google TV** | **Уровень клиента + ADB** *(нет в UI ТВ)* | В графических настройках ТВ нет пункта «Блокировать без VPN»; можно задать через ADB (`always_on_vpn_app` + `always_on_vpn_lockdown`) | Самый надёжный вариант для Smart TV и приставок — подключить за роутером с Kill Switch |
| **Windows / Linux / 2-й Mac *(без `shytokryto.app`)*** | **Зависит от фаервола ОС** | Сам клиент `Clash Mi` / `sing-box` перехватывает трафик в `TUN`, только пока процесс активен | Для блокировки при вылете или до старта клиента нужны правила фаервола ОС (`Simplewall` / `Windows Firewall`, `nftables` / `ufw`, или `shytokryto.app` / `LuLu` на 2-м Mac) |

## Полная резервная копия, сброс и удаление Mac

Блок резервного копирования вынесен двумя отдельными строками (**Экспорт** и **Импорт**) в глобальный раздел **«Настройки»** (и доступен в CLI):

1. **Экспорт (`Настройки → Экспорт` или `shytokryto backup export <путь> [--password <пароль>]`, в приложении подтверждается Touch ID):**
   - Сохраняет все профили (Schema v2), подписки, все секреты из `SecretsVault`, параметры VPS, правила, игры и глобальные настройки (тему, язык, открытие окна при запуске, уровни уведомлений) в файл `.shytokryto.json`.
   - Поддерживается **шифрование паролем** на базе `AES-256-GCM` и `PBKDF2-HMAC-SHA256` (`210 000` итераций) как в окне приложения, так и в CLI — такой файл безопасно переносить даже через облако или мессенджер.
2. **Импорт (`Настройки → Импорт`, экран приветствия или `shytokryto backup import <путь> [--password <пароль>]`):**
   - Автоматически распознаёт зашифрованный конверт, запрашивает пароль, переносит секреты в `secrets.vault` + `secrets_runtime.json` (`0600`), восстанавливает настройки интерфейса, отмечает мастер приветствия пройденным и запускает миграцию Schema v1 → v2 (`shytokryto migrate`).
3. **Сброс этого Mac (`Настройки → Сбросить настройки этого Mac` или `shytokryto reset`):**
   - Останавливает туннель, снимает `Kill Switch` (`DIRECT` восстановлен), удаляет с VPS **только профили этого Mac**, стирает `SecretsVault` и управляемый SSH-алиас, и возвращает приложение к начальному экрану приветствия (системные службы и VPS не затрагиваются).
4. **Полное удаление с Mac (`Настройки → Полностью удалить shytokryto с Mac` или `shytokryto uninstall`):**
   - Под нативной пошаговой плашкой прогресса отзывает профили этого Mac с VPS (**сам VPS и другие Mac остаются в целости**), удаляет `LaunchDaemons`, якорь `pf`, `LaunchAgent`, политики и расширения браузеров, **снимает все запреты обновлений ПО (`brew unpin sing-box mihomo` и строки `HOMEBREW_FORBIDDEN_*` в `~/.zshrc`)**, стирает ключи и удаляет `shytokryto.app`.
