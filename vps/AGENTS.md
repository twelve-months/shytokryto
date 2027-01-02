# Инструкции для маршрутизации, `subgen` и VPS (`vps/`)

Охватывает единый генератор [shytokryto-subgen.py](shytokryto-subgen.py), установщик [setup-vps.sh](setup-vps.sh) и общие хелперы [vps_ops.py](vps_ops.py). Общие правила онбординга, песочницы и релиза — в [AGENTS.md](../AGENTS.md).

## 1. Единый генератор (`vps/shytokryto-subgen.py`)

- Десктопные (`mihomo.yaml`, `sing-box.json`), серверные (по профильным токенам `/sub-<token>/`) и мобильные оффлайн-экспорты (`--mobile`, `--mobile --ios`, `--local-rules`) формируются **только** из [shytokryto-subgen.py](shytokryto-subgen.py). При генерации на Mac передаётся `--mihomo-rules-prefix ./ctl/rules`.
- **Логи и приватность (обязательно на десктопе и мобильных):** `log-level: error` (`mihomo`), `"level": "error"` (`sing-box`), хранение Fake-IP строго в RAM (`store-fake-ip: false` / `"store_fakeip": False`). На мобильных профилях Android/iOS неавторизованный `mixed-port: 7890` и Clash API отключены; на Mac порт `9090` требует 256-бит Bearer-токен + CORS `127.0.0.1`.
- **Стерильность `vpn_only`:** при режиме без сервера полностью вырезаются все VPS IP, домены, UUID, ключи, SNI-поля (`selfSniEnabled`, `foreignSniDomain`, `sniFallback*` и др.); при `0` живых узлах в `mihomo.yaml` подставляется fail-closed сентинел `proxies: ["REJECT"]`.
- **Жёсткие правила DNS и проб:**
  - Допустимы только pinned DoH Control D (`76.76.2.11:443`) → RethinkDNS (`172.67.70.254:443`) → `dns-bs` (в `sing-box`) + `Fake-IP` (`198.18.0.0/15`), IPv6 отключён. Запрещены `1.1.1.1`, `8.8.8.8`, `9.9.9.9`, AdGuard, Mullvad и DoT `853/tcp`.
  - Health-пробы используют `http://captive.apple.com/hotspot-detect.html` и `https://ya.ru` (для `VPN РФ`) — никогда незащищённый 80-й порт `ya.ru`, `gstatic.com` или `hicloud.com`.

## 2. Критичные инварианты маршрутизации (проверяются в `tests/test_routing_gates.py` B2..B26)

- **Каноническое именование:** только `VPS`, `VPS (Hysteria2)`, `Звонки Авто`, `VPN Авто → VPS`, `VPN (БС) Авто → VPS`, `VPN Ручной → VPS`, `VPN Авто (VPS)`, `США` (`USA`). Без устаревшего `Proxy AZ`. Настройки UI `Strict VPS IP Lock` и `Запретить DIRECT` по умолчанию `ON`.
- **Защита от петель TUN:** исключения `LAN_CIDRS` обязаны оставлять свободным `172.19.0.0/16` (не использовать `172.16.0.0/12`, чтобы TUN-DNS `172.19.0.2` на Mac/iOS не уходил в `en0`) и **никогда** не содержать loopback (`127.0.0.0/8`, `::1/128`, который ломает Android `VpnService`). Порт `53` → `hijack-dns` ставится до `ip_is_private`.
- **Лимиты и стеки iOS / Android:**
  - **iOS (`--mobile --ios`):** `mihomo-ios.yaml` (`stack: mips`, `mtu: 1280`, `<= 14` коммерческих прокси с `5` БС-слотами, `geodata-loader: memconservative`, без `PROCESS-NAME` и с сохранением `255.255.255.255/32`, `override-destination: true` без `198.18.0.0/15` в `skip-dst-address`); `sing-box-ios.json` (`stack: system`, `mtu: 1400`, `<= 28` прокси). Всё укладывается в жёсткий лимит `30–50 МБ` Jetsam iOS.
  - **Android:** `stack: gvisor` (`mtu: 1400`, `find_process: true` / `find-process-mode: always`, без `255.255.255.255/32` и loopback). Схемы импорта: `rabbithole://add/...` и `clashmi://install-config?url=...&name=...&overwrite=false`.
- **Отказоустойчивость `БС`, изоляция `P2P`, звонки и игры:**
  - Парсер 10 протоколов (`vless`/`xhttp`, `trojan`, `hysteria2`, `tuic`, `ss`, `vmess`, `anytls`, `wireguard` [`amnezia-wg-option` в Mihomo, `endpoints[]` в `sing-box 1.14+`], `socks5`, `http`) фильтрует заглушки (и в кэше), проверяет WS `БС` через `probe_wl_ws_liveness` (TLS + WS `101`) и держит `VPN (БС) Авто` в `type: fallback` с 1-тап пресетами.
  - Все `Torrent`/`P2P`-узлы изолированы исключительно в `🧲 Торренты` (`VPN Торренты Авто` / `VPN Торренты` скрываются при 0 P2P-узлов с откатом в `REJECT`), не попадая ни в какие другие пулы.
  - Голос/видео идут через 1-хоп пул `Звонки Авто` (`49152–65535/udp` + релеи выше игр и `UDP/443 REJECT`; в `sing-box` при наличии `БС`-узлов поверх него ставится 1-тап селектор `Звонки (БС)` `[Звонки Авто / VPN Авто, VPN (БС) Авто]`).
  - Игры (`MLBB`, `Steam` и др.), `Push` (вкл. EU APNs `17.242.216.0/21`, `vkpns.*`, `oneme.ru`), `VoIP`, `Дзен` и `Магнит` держат Real-IP DNS вне `Fake-IP`, а `sniffer.skip-domain` в `Mihomo` защищает реальные CNAME APNs (`akadns.net`) и Google FCM (`mtalk.*` / `mobile-gtalk.l.google.com`). Полные матрицы — в [test_routing_gates.py](../tests/test_routing_gates.py) и [docs/01-architecture.md](../docs/01-architecture.md).

## 3. Сервер VPS (`vps/setup-vps.sh`) и Caddy

- **Платформы и фаервол:** Ubuntu `22.04+` / Debian `12+`; UFW `22/tcp`, `80/tcp`, `443/tcp` (Vision), `8443/tcp` (XHTTP), `443/udp` (Hysteria2), опциональный `8444/tcp` (`sniFallbackEnabled`, SNI `dl.google.com`). SSH-конфиг пишется в `/etc/ssh/sshd_config.d/00-shytokryto.conf` (выше `50-cloud-init.conf`).
- **Панель `3x-ui 3.12+`, Xray DoH и BBR:** `3x-ui` слушает только `127.0.0.1:33489`; установка, `8444/tcp` и `rotate-keys` синхронизируют `clients` (`flow = ''`) и `client_inbounds` (`flow_override`). В Xray домены Meta/Instagram используют `Control D`, остальные — `RethinkDNS → Control D`; Hysteria2 использует `Control D` (против `403` на Cloudflare). Включены `No-Logs` по умолчанию, `tcp_bbr`, `LimitNOFILE` и `sync-hy2-cert.{path,timer}`.
- **Заглушка `Self-SNI` и Caddy `route { ... }`:** при `--domain` [setup-vps.sh](setup-vps.sh) создаёт нейтральную заглушку `Personal notes` (`Fragments, reflections, and passing thoughts. Still taking shape.`), не перезатирая уже существующий `index.html`. В Caddy `@sb_ios`, `@mh_ios` (`try_files`) и `@sb_ua_wrong`/`@mh_ua_wrong` обёрнуты в единый блок `route { ... }`, чтобы `Content-Type` выставлялся после перезаписи пути; добавлен заголовок `profile-update-interval: "3"` и `/etc/caddy/shytokryto-titles.caddy`.
- **Multi-Mac и отзыв доступов:** профили изолированы как `/etc/shytokryto/profiles/<instanceId>__<profileId>.json`; `clean-other-macs` сравнивает UUID регистронезависимо и чистит legacy-ключ `subToken` в `/etc/shytokryto/subgen.json`. `rotate-keys` заранее валидирует пароль `Hysteria2` до `commit` SQLite и атомарно перевыпускает ключи VPS вместе со всеми `/sub-<token>/`. Таймер `shytokryto-subgen.timer` работает раз в час с суточным гейтом `>= 72000s` для `rules_sync.py`. Подробности — в [docs/07-vps-troubleshooting.md](../docs/07-vps-troubleshooting.md).
