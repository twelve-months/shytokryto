# Трёхслойная защита на Mac, Strict Lockdown Kill Switch и обновления

Защита на macOS разделена на три независимых системных уровня, усилена локальным шифрованием секретов (`SecretsVault`), авторизацией API `127.0.0.1:9090` и автоматическим самообновлением приложения без разрыва активного туннеля.

## Схема трёхслойной защиты и состояний Kill Switch

```mermaid
flowchart TD
    L3["Слой 3 · Сетевой экран LuLu Firewall<br/>Контроль исходящих сокетов каждого приложения и фонового процесса macOS"]:::green --> L2["Слой 2 · Строгий pf Kill Switch (Strict Lockdown · якорь com.apple/shytokryto)<br/>• Событийный route -n monitor (~50 мс, 0 фоновых fork, счётчик pfctl -E / -X)<br/>• VPN Вкл + KS Вкл → активный туннель (работают правила + DIRECT; не-root LAN DNS 53/853 закрыт)<br/>• VPN Выкл + KS Вкл или обрыв → Заблокировано · Офлайн (полная блокировка; открыты lo0, LAN/AirDrop, DHCP)<br/>• VPN Выкл + KS Выкл (или Пауза 5 мин) → чистый DIRECT через провайдера + сброс Fake-IP DNS"]:::amber
    L2 --> L1["Слой 1 · Системный демон ядра (local.shytokryto.core · mihomo / sing-box)<br/>• Управление и сброс кэша DNS без пароля через desired.json (flushDnsNonce) и FIFO wakeup.pipe + ротация лога ≤ 5 МБ<br/>• Защита API 127.0.0.1:9090: Bearer-токен 256 бит + CORS строго http://127.0.0.1<br/>• В режиме «Только VPN» при 0 доступных узлов — жёсткий reject вместо утечки в DIRECT"]:::accent
```

## Три состояния Strict Lockdown Kill Switch

Якорь `pfctl -a com.apple/shytokryto` полностью изолирован от системного фаервола macOS, Docker и AirDrop (глобальный `pfctl -d` никогда не вызывается):

| Состояние | Индикатор и сеть на Mac | Что пропускает `pf` / система | Как переключиться |
| --- | --- | --- | --- |
| **VPN Вкл + Kill Switch Вкл** | Туннель поднят (`utun` активен) | Всё идёт через правила ядра, включая явные правила `DIRECT` (если разрешены в профиле); прямой не-root DNS (`{ 53, 853 }`) к LAN/ULA режется | Штатная кнопка `VPN` и `Kill Switch` в статусе Вкл |
| **VPN Выкл + Kill Switch Вкл** *(или обрыв ядра)* | `Заблокировано · Офлайн` (красный) | `block return out quick all` режет любой внешний трафик и сбрасывает внешние состояния (`-k`); открыты только `lo0`, LAN/AirDrop (`10/8`, `172.16/12`, `192.168/16`, `169.254/16`, `224/4` без DNS `{ 53, 853 }`) и DHCP (`67/68`, `546/547`) | Включи `VPN` обратно (`shytokryto on`) или отключи защиту полностью (`shytokryto off --all`) |
| **VPN Выкл + Kill Switch Выкл** *(или Гостевой Wi‑Fi 5 мин)* | Чистый `DIRECT` через провайдера | Якорь `com.apple/shytokryto` снят через `pfctl -X`, кэш DNS Fake-IP автоматически сброшен | Кнопка **«Выключить всё»**, тумблер `Kill Switch` Выкл или `shytokryto captive on` |

## Хранилище секретов (`SecretsVault`) и защита API `127.0.0.1:9090`

- **Шифрованное хранилище `SecretsVault`:** все чувствительные данные (`uuid`, `publicKey`, `shortId`, `hy2Password`, URL подписок `subUrlsById`, удалённые токены профилей `remoteSubTokensByProfileId`, путь и логин/пароль `3x-ui`, `clashApiSecret`, `githubUpdateToken`, `remoteSingBoxUrl`) хранятся в `~/Library/Application Support/shytokryto/secrets.vault` (`AES-256-GCM`, межагентная блокировка `flock` через `secrets.lock`), ключ лежит в `~/.config/shytokryto/vault.key` (`0600` в каталоге `0700`), а для root-демона и CLI поддерживается строго закрытое зеркало `secrets_runtime.json` (`0600`).
- **Чистый `config_state.json`:** в основном JSON-конфиге секреты в открытом виде не сохраняются — пересобранные локальные бинарники никогда не вызывают навязчивых системных окон Keychain ACL.
- **Защита Clash API:** локальный порт `127.0.0.1:9090` требует заголовок `Authorization: Bearer <clashApiSecret>` и ограничивает CORS (`access_control_allow_origin: ["http://127.0.0.1"]`, `allow_private_network: false`).
- **Защита доступа Touch ID («Доступ»):** по умолчанию защищает секреты, правила, VPS, экспорт/импорт резервных копий и настройки репозитория/токена обновлений приложения, а при желании отключается в «Настройках» после подтверждения Touch ID.
- **Локальные логи без утечек и дрейф-контроль (`diag`):** десктопные и мобильные ядра (`mihomo` и `sing-box`) пишут только ошибки (`log-level: error`), держат Fake-IP строго в RAM без сохранения доменов на диск (`store-fake-ip: false` / `store_fakeip: false`), `shytokryto-cored.sh` устанавливает `umask 077` и права `0600` на `/var/db/shytokryto/cache.db`, а очистка логов доступна без судо по кнопке **«Очистить»** в **Настройки → Фоновые службы → Локальные логи на Mac** (и автоматически при сбросе/удалении вместе с отключением всех MCP-интеграций). Диагностика проверяет SHA-256 дрейф 5 root-демонов, LaunchAgent `healthcheck` и удалённых скриптов на VPS, а при автообновлении приложения синхронизируются все 10 файлов обвязки CLI, POSIX-обёртка `~/.local/bin/shytokryto` (с живым резолвером Python `3.9+`) и миграция `cli.py migrate`.

## Устойчивость подписок и чистых баз правил

- **Мультиподписки и резервный кэш:** при блокировке домена провайдера подписка автоматически загружается через локальный туннель `127.0.0.1:7890`, а при временном сбое провайдера сохраняется последний рабочий кэш `provider_cache.json` с контролем срока и квоты (`Subscription-Userinfo`).
- **Чистые базы правил (`cli/rules_sync.py`):** локально и на VPS обновляются и компилируются наборы `.mrs` / `.srs` / `.yaml` со встроенным оффлайн-базисом для `ru-blocked`, `by-blocked`, `by-domains`, `az-blocked`, `az-domains` (без IP-чекеров и белорусских банков). Фоновый агент `local.shytokryto.healthcheck` (`shytokryto bg-check`) каждые 30 минут тихо проверяет свежесть баз правил, подписок, телеметрию VPS и обновления.

## Самообновление приложения (`AppUpdater`), Homebrew Cask и защита пакетов

- **Встроенный апдейтер из GitHub Releases и подпись macOS TCC:** `AppUpdater` в разделе «Настройки» проверяет свежие релизы как в публичных, так и в приватных репозиториях (через `gh auth login` или Read-Only PAT из `SecretsVault`), в режиме **fail-closed** сверяет контрольную сумму `SHA256SUMS` (обновление прерывается, если манифест отсутствует или хеш не сходится; плюс опциональная цифровая подпись `Ed25519` и `codesign --verify`), создаёт предрелизный снимок настроек, прогоняет миграцию `shytokryto migrate` и атомарно подменяет `shytokryto.app` **без остановки активного туннеля и Kill Switch**. При сборке через `scripts/build.py` бандл получает `NSLocalNetworkUsageDescription` (`en.lproj` / `ru.lproj`) и поддерживает стабильный сертификат через `SHYTOKRYTO_CODESIGN_ID`, чтобы разрешения macOS (уведомления, локальная сеть) сохранялись между пересборками; сетевое расширение `LuLu` по правилам безопасности macOS по-прежнему одобряется пользователем в Системных настройках.
- **Homebrew Cask и заморозка формул:** поддерживается установка через Universal `.dmg` (`arm64` + `x86_64`) и `Casks/shytokryto.rb`, а пакеты `sing-box`, `mihomo` и `lulu` зафиксированы через `brew pin` и `HOMEBREW_FORBIDDEN_FORMULAE` / `HOMEBREW_FORBIDDEN_CASKS`, чтобы случайный `brew upgrade` не оборвал сеть. Безопасная установка недостающих компонентов (в т.ч. напрямую с GitHub Releases по SHA-256 без Homebrew/`mise`) и обновление всех компонентов доступны в UI и через `shytokryto updates` / `shytokryto update <app|sing-box|mihomo|lulu|rules_sync|deps|all>`. При полном удалении приложения (**«Настройки → Полностью удалить shytokryto с Mac»** или `shytokryto uninstall`) эти блокировки автоматически снимаются (`brew unpin sing-box mihomo` и очистка `HOMEBREW_FORBIDDEN_*` из `~/.zshrc`), а сам VPS остаётся нетронутым.
