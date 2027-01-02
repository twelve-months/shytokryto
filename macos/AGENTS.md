# Инструкции для macOS-приложения и служб (`macos/`)

Охватывает SwiftUI/AppKit-приложение в [Sources/](Sources), демоны в [daemons/](daemons) и ресурсы [Assets/](Assets). Общие правила — в корневом [AGENTS.md](../AGENTS.md).

## 1. Структура, сборка и языки

- Код разбит на `20` файлов в [Sources/](Sources) (`VPSAndDiagViews.swift`, `ControlCenterWindow.swift`, `AppModels.swift`, `AppDelegate.swift`, `AppState+*.swift`, `UIComponents.swift`, `QRCodeViews.swift`, `RoutesAndRulesViews.swift`, `WindowModalHost.swift`, `DocsReader.swift` и др.); неиспользуемый dead code и лишние импорты удалены.
- Сборка: `swiftc -O -warnings-as-errors` через [build.py](../scripts/build.py) (`--check`, `--dmg` собирает Universal `arm64 + x86_64`). Локальный `python3` ищи только через `resolvePython3Path()` / `hasUsablePython3()` (при отсутствии мастер предлагает `xcode-select --install`).
- Языки UI и [Справки](../docs/00-how-to-use.md): **RU (по умолчанию)** и **EN** (`L(lang, ru, en)` / `tr(ru, en)`). Переключатель `RU / EN` стоит только справа в шапке (приветствие и Настройки).

## 2. Предохранители macOS 26 Tahoe, SwiftUI и AppKit

- **Без нативного `ProgressView()`:** на `mini`/`small` вызывает fault-логи macOS 26 — используй только `SmallSpinnerView` (вкл. `EngineLockOverlayContent`).
- **Анимации в `ToolbarItemGroup`:** фиксируй `Image(systemName:).frame(width: 16, height: 16)` и `.contentTransition(.identity)` без подмены на спиннер.
- **Стабильность `NavigationSplitView`:** кастомные `Layout` (`AdaptiveDiagramGrid`, `ProportionalTableRowLayout`) возвращают `.zero` при `proposal.width <= 1`; минимум окна — `960×820` (`FloorConstraints`, проверяется `--self-test-ui`).
- **Вкладки, модальные окна и тумблеры:**
  - `Диагностика` рендерит `TabView(selection:)` без обёрток `Group`/`PrivacyLockGate` и с `titlebarSeparatorStyle = .none`.
  - В `Правилах` категории переключаются тулбарным `Picker(...).pickerStyle(.inline)`, а правки копятся до пакетного **Сохранить (`✓`)** / **Отменить (`↩`)**.
  - Для редактирования подписок вместо `.sheet` поверх popover/таблицы используй `WindowSubscriptionModalHost`.
  - `NativeTahoeSwitch` использует чистый `.switch` + `.controlSize(...)`; на `.glassEffect` ставь `.id(colorScheme)`.
  - Таймеры нижних плит («Доступ», «Гостевой Wi-Fi») — через `TimelineView(.periodic(from: .now, by: 1.0))`; отключение «Доступа» в Настройках требует Touch ID (`AuthLockManager.verifyOwnerOnce`).
- **Краши и `SIGPIPE`:** в [ShytokrytoApp.swift](Sources/ShytokrytoApp.swift) включён `signal(SIGPIPE, SIG_IGN)`, в [BrowserTestServer.swift](Sources/BrowserTestServer.swift) — `SO_NOSIGPIPE`; пиши в `FileHandle` через `try fh.write(contentsOf:)`; нечитаемый вывод `Process()` отводи в `FileHandle.nullDevice`; `tmpDir` в [AppUpdater.swift](Sources/AppUpdater.swift) удаляй в `defer`; `UNUserNotificationCenter.current()` закрывай флагом `AppState.canUseUserNotificationCenter` (`--self-test-ui` работает без `Info.plist`).
- **Ресурсы:** в бандле обязательны 4 `.icns`, `singbox-logo.png`, `clashmi-logo.png`, `rabbithole-logo.png` и `ai-prompt-{ru,en}.md` (`> 2000` символов, без личных путей, проверяются в `--self-test-ui`). В `DocsReader.swift` не передавай `CGFloat.infinity` в `NSTextContainer` / `NSLayoutManager`.

## 3. UX-контракты («Установки», «Подписки», «Диагностика», логи, уведомления)

- **Старт, установки и уведомления:** мастер и Настройки ставят `mihomo`/`sing-box`/`LuLu` по SHA-256 без `brew`/`mise`; `markChecksOk` сразу обновляет индикаторы; `openWindowOnLaunch = false`, фоновая диагностика `silent: true`; `didWakeNotification` ставит 20с grace (`armWakeGraceWindow`), `didReceive` открывает нужный экран, устаревшие баннеры чистятся (`clearDeliveredDesktopNotifications`), события видны в **Диагностика → Недавние события**.
- **Подписки и Установки:** `ProviderSubStatus` и `ProfileAndSubViews.swift` показывают `skippedNodes` / `skippedReasons` из кэша прямо в подзаголовке подписки (`· пропущено N`) без вывода URI; удаление подписки удаляет `provider_cache_<uuid>.json`. В «Установках» порядок `RabbitHole` → `Clash Mi` → `sing-box`, переключатель `iOS` ↔ `Android / TV / ПК`, под `164pt` QR предрендерена пара blur/sharp (`NSCursor.hide()`, `alwaysShowQrCodes`).
- **Опасные действия и логи:** отключение `Self-SNI` требует подтверждающего диалога с предупреждением о последствиях; в **Настройки → Фоновые службы** есть **«Локальные логи на Mac»** (`Показать` / беспарольно `Очистить` через `clearLogNonce`).

## 4. Встроенный Python по SSH (`VPSMonitor.swift`)

- Многострочный Python в [VPSMonitor.swift](Sources/VPSMonitor.swift) оформляй сырыми строками `#""" ... """#` с `"\n"`.
- **Не добавляй новые `__PLACEHOLDER__` токены** — [test_static_gates.py](../tests/test_static_gates.py) прогоняет `ast.parse` по фиксированному списку; данные передавай JSON-ом в `stdinData`.
- Одиночный SSH идёт через `sshSerialQueue` (`-o IdentityAgent=none -o IdentitiesOnly=yes`, `ControlMaster=auto`); постоянный туннель к `3x-ui 3.12+` (`127.0.0.1:33489`) — строго `-o ControlMaster=no -o ControlPath=none` (Auto-SSO, не сбрасывать пароль при `403`, без TLS внутри `3x-ui`).

## 5. Системные демоны, `SecretsVault`, `AppUpdater` и удаление

- **Демоны (`daemons/`):** [shytokryto-cored.sh](daemons/shytokryto-cored.sh) читает `desired.json` через `wakeup.pipe` (`0` фоновых `fork`), ставит `umask 077`, `chmod 600 /var/db/shytokryto/cache.db`, сбрасывает DNS (`flushDnsNonce`) и логи (`clearLogNonce`). [shytokryto-killswitch.sh](daemons/shytokryto-killswitch.sh) держит якорь `pfctl -a com.apple/shytokryto` (`pfctl -E`/`-X`, никогда `pfctl -d`), режет не-root LAN/ULA DNS (`{ 53, 853 }`) и закрывает сеть без `user root` при обрыве.
- **Секреты и обновления:** ключи живут в `SecretsVault` (`AES-256-GCM`, `flock`, зеркало `secrets_runtime.json` `0600`), Clash API `127.0.0.1:9090` требует 256-бит Bearer + CORS. [AppUpdater.swift](Sources/AppUpdater.swift) проверяет `SHA256SUMS`, обновляет `10` файлов обвязки, `~/.local/bin/shytokryto` и прогоняет `cli.py migrate` без разрыва туннеля.
- **Подмена `.app` и сброс:** `quit_running_app()` в [build.py](../scripts/build.py) и [install.sh](../scripts/install.sh) ждут выхода процесса до перезаписи `.app`. При `reset` / `uninstall` чистятся логи, кэши и все MCP (плюс `brew unpin` и `HOMEBREW_FORBIDDEN_*` при `uninstall`; VPS не тронут).
