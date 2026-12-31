# Инструкции для macOS-приложения и служб (`macos/`)

Охватывает SwiftUI/AppKit-приложение в [Sources/](Sources), системные демоны в [daemons/](daemons) и ресурсы [Assets/](Assets). Общие правила онбординга, песочницы и релиза — в корневом [AGENTS.md](../AGENTS.md).

## 1. Структура, сборка и языки

- Код разделён на `20` сфокусированных файлов в [Sources/](Sources) (в т.ч. `VPSAndDiagViews.swift` для VPS/Настроек/Диагностики, `ControlCenterWindow.swift`, `AppModels.swift`, `AppDelegate.swift`, `AppState+BrowsersAndDaemons.swift`, `AppState+ClashAPIAndFallback.swift`, `UIComponents.swift`, `QRCodeViews.swift`, `RoutesAndRulesViews.swift`, `WindowModalHost.swift`, `DocsReader.swift` и др.).
- Сборка: `swiftc -O -warnings-as-errors` через [build.py](../scripts/build.py) (`python3 scripts/build.py --check`, для `--dmg` собирается Universal `arm64 + x86_64` через `lipo`). Локальный `python3` вызывается только через `resolvePython3Path()` / `hasUsablePython3()` (и мастер предлагает `xcode-select --install`, если живой Python 3.9+ отсутствует).
- Языки UI и [встроенной Справки](../docs/00-how-to-use.md): строго **RU (по умолчанию)** и **EN** (`L(lang, ru, en)` / `tr(ru, en)`). Переключатель `RU / EN` располагается только справа в шапке окна (Экран приветствия и Настройки).

## 2. Предохранители macOS 26 Tahoe, SwiftUI и AppKit

- **Без нативного `ProgressView()`:** на `mini`/`small` вызывает поток системных fault-логов в macOS 26 — используй только `SmallSpinnerView` (вкл. пошаговый `EngineLockOverlayContent`).
- **Анимации внутри `ToolbarItemGroup`:** фиксируй `Image(systemName:).frame(width: 16, height: 16)` и `.contentTransition(.identity)` без подмены view на спиннер.
- **Стабильность `NavigationSplitView`:** кастомные `Layout` (`AdaptiveDiagramGrid`, `ProportionalTableRowLayout`) обязаны возвращать `.zero` при `proposal.width <= 1`; минимальный размер окна — `960×820` (`FloorConstraints`, проверяется `--self-test-ui`).
- **Вкладки, тулбары, модальные окна и тумблеры:**
  - `Диагностика` рендерит нативный `TabView(selection:)` без лишних обёрток `Group`/`PrivacyLockGate` и с `titlebarSeparatorStyle = .none`.
  - В `Правилах` категории переключаются тулбарным `Picker(...).pickerStyle(.inline)`, а правки/тумблеры копятся до пакетного **Сохранить (`✓`)** / **Отменить (`↩`)**.
  - Не открывай `.sheet` поверх активного popover/таблицы — для редактирования подписок используй `WindowSubscriptionModalHost`.
  - `NativeTahoeSwitch` реализован через чистый SwiftUI `.switch` с явным `.controlSize(...)`; на `.glassEffect` обязательно ставь `.id(colorScheme)`.
  - Таймеры в нижних плитках («Доступ», «Гостевой Wi-Fi») — через `TimelineView(.periodic(from: .now, by: 1.0))`; отключение «Доступа» в Настройках требует Touch ID (`AuthLockManager.verifyOwnerOnce`).
- **Защита от крашей и `SIGPIPE`:** в [ShytokrytoApp.swift](Sources/ShytokrytoApp.swift) включён `signal(SIGPIPE, SIG_IGN)`, в [BrowserTestServer.swift](Sources/BrowserTestServer.swift) — `SO_NOSIGPIPE`; запись в `FileHandle` строго через `try fh.write(contentsOf:)`; нечитаемый вывод `Process()` направляй в `FileHandle.nullDevice`; очистку `tmpDir` в [AppUpdater.swift](Sources/AppUpdater.swift) делай в `defer`; вызовы `UNUserNotificationCenter.current()` защищай через `AppState.canUseUserNotificationCenter` (headless `--self-test-ui` падает без `Info.plist`).
- **Ресурсы и документация:** в бандле обязательны все 4 иконки (`.icns`), `singbox-logo.png`, `clashmi-logo.png`, `rabbithole-logo.png` и `ai-prompt-{ru,en}.md` (`> 2000` символов, без личных путей, проверяются в `--self-test-ui`). В `DocsReader.swift` не передавай `CGFloat.infinity` в `NSTextContainer` / `NSLayoutManager`.

## 3. UX-контракты («Установки», «Диагностика», логи, уведомления)

- **Реактивность, уведомления и тихий старт:** мастер первого запуска и Настройки ставят отсутствующие `mihomo`/`sing-box`/`LuLu` в 1 клик (GitHub Releases + SHA-256 без `mise` и Homebrew); `markChecksOk` сразу обновляет индикаторы; `openWindowOnLaunch = false`, диагностика `silent: true` без баннеров; `didWakeNotification` ставит 20с grace-окно (`armWakeGraceWindow`), клик в `didReceive` открывает целевой раздел, устаревшие баннеры чистятся (`clearDeliveredDesktopNotifications`), а события видны в **Диагностика → Недавние события**.
- **Порядок и QR в «Установках»:** `RabbitHole` (`Рекомендуется`) → `Clash Mi` → `sing-box`, сверху в каждой карточке выбор `iOS` ↔ `Android / TV / ПК`. Под `164pt` QR заранее рендерится статичная размытая/чёткая пара (cross-fade при наведении + `NSCursor.hide()` + тумблер `alwaysShowQrCodes`).
- **Опасные действия и логи:** отключение `Self-SNI` требует явного подтверждающего диалога с предупреждением о последствиях; в **Настройки → Фоновые службы** доступна строка **«Локальные логи на Mac»** (`Показать` / беспарольно `Очистить` через `clearLogNonce`). При удалении подписки удаляется её `provider_cache_<uuid>.json`.

## 4. Встроенный Python по SSH (`VPSMonitor.swift`)

- Многострочные Python-скрипты в [VPSMonitor.swift](Sources/VPSMonitor.swift) оформляй **только** сырыми строками `#""" ... """#` с разделителем `"\n"`.
- **Никогда не добавляй новые `__PLACEHOLDER__` токены** в `#""" ... """#` — статический гейт в [test_static_gates.py](../tests/test_static_gates.py) прогоняет `ast.parse` по фиксированному списку подстановок. Передавай динамические данные JSON-ом через `stdinData`.
- Одиночные SSH-команды сериализуются через `sshSerialQueue` с `-o IdentityAgent=none -o IdentitiesOnly=yes` и `ControlMaster=auto`; постоянный туннель к `3x-ui 3.12+` (`127.0.0.1:33489`) обязан использовать `-o ControlMaster=no -o ControlPath=none` (CSRF Auto-SSO, никогда не сбрасывать пароль при HTTP `403`, TLS в самой `3x-ui` не включать).

## 5. Системные демоны, `SecretsVault`, `AppUpdater` и удаление

- **Демоны (`macos/daemons/`):** [shytokryto-cored.sh](daemons/shytokryto-cored.sh) читает `/var/db/shytokryto/ctl/desired.json` через `wakeup.pipe` (`0` фоновых `fork`), применяет `umask 077`, `chmod 600 /var/db/shytokryto/cache.db`, беспарольно сбрасывает DNS (`flushDnsNonce`) и логи (`clearLogNonce`). [shytokryto-killswitch.sh](daemons/shytokryto-killswitch.sh) держит изолированный якорь `pfctl -a com.apple/shytokryto` (`pfctl -E`/`-X`, никогда `pfctl -d`), режет прямой не-root LAN/ULA DNS (`{ 53, 853 }`) и закрывает внешний трафик без `user root` при выключении или обрыве.
- **Секреты и обновления:** чувствительные поля хранятся только в `SecretsVault` (`AES-256-GCM`, `flock`, зеркало `secrets_runtime.json` `0600`), Clash API `127.0.0.1:9090` требует 256-битный Bearer + CORS. [AppUpdater.swift](Sources/AppUpdater.swift) проверяет `SHA256SUMS` (fail-closed), синхронизирует `10` файлов обвязки (включая копию `cli.py` из `cli/shytokryto.py`), пишет POSIX-обёртку `~/.local/bin/shytokryto` (с живым резолвером Python 3.9+) и запускает `cli.py migrate` без обрыва туннеля.
- **Подмена `.app` и сброс:** `quit_running_app()` в [build.py](../scripts/build.py) и [install.sh](../scripts/install.sh) ждут полного выхода процесса перед заменой `.app`. При `reset` / `uninstall` удаляются локальные логи, кэши и все MCP-подключения (при `uninstall` также снимаются `brew pin` и `HOMEBREW_FORBIDDEN_*` из `~/.zshrc`; сам VPS не трогается).
