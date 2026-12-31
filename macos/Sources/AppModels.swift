// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import Combine
import Darwin
import Network
import QuartzCore
import ServiceManagement
import SwiftUI
import UserNotifications

let SUPPORT_DIR = SecretsVault.supportDirUrl

let WORK_DIR_PATH: String = {
    let fm = FileManager.default
    if let envDir = ProcessInfo.processInfo.environment["SHYTOKRYTO_REPO_DIR"],
       !envDir.isEmpty,
       fm.fileExists(atPath: envDir + "/scripts/build.py") {
        return envDir
    }
    let cwd = fm.currentDirectoryPath
    if fm.fileExists(atPath: cwd + "/scripts/build.py") {
        return cwd
    }
    let homeRepo = fm.homeDirectoryForCurrentUser.appendingPathComponent("shytokryto").path
    if fm.fileExists(atPath: homeRepo + "/scripts/build.py") {
        return homeRepo
    }
    return ""
}()

let APPLY_PY_PATH = SUPPORT_DIR.appendingPathComponent("apply.py").path
let CLASH_DIR = SUPPORT_DIR
let DIAG_PY_PATH = SUPPORT_DIR.appendingPathComponent("diag.py").path
let RULES_SYNC_PY_PATH = SUPPORT_DIR.appendingPathComponent("rules_sync.py").path

let CORE_PLIST = "/Library/LaunchDaemons/local.shytokryto.core.plist"
let CORE_SH = "/usr/local/bin/shytokryto-cored.sh"
let CORE_CTL_DIR = SecretsVault.ctlDirUrl.path
let CORE_DESIRED = SecretsVault.ctlDirUrl.appendingPathComponent("desired.json").path
let CORE_WAKE = SecretsVault.ctlDirUrl.appendingPathComponent("wakeup.pipe").path
let CORE_STATUS = (SecretsVault.sandboxRootUrl?.appendingPathComponent("status.json").path) ?? "/var/db/shytokryto/status.json"
let CORE_CHILD_PID = "/var/run/shytokryto-cored-child.pid"
let CAPTIVE_UNTIL_FILE = "/var/run/shytokryto-captive-until"

let KS_PLIST = "/Library/LaunchDaemons/local.shytokryto.killswitch.plist"
let KS_SH = "/usr/local/bin/shytokryto-killswitch.sh"
let KS_DIS = "/var/db/shytokryto-killswitch.disabled"
let KS_FRZ = "/var/run/shytokryto-killswitch.frozen"
let KS_ARM = "/var/run/shytokryto-killswitch.armed"
let KS_OLD_PLIST = "/Library/LaunchDaemons/local.clash.watchdog.plist"
let KS_OLD_DIS = "/var/db/clash-watchdog.disabled"
let KS_OLD_FRZ = "/var/run/clash-watchdog.frozen"
let KS_OLD_ARM = "/var/run/clash-watchdog.armed"

let CATEGORY_ORDER = ["🌍 Мир", "🇷🇺 РФ", "🇧🇾 РБ", "🇦🇿 АЗ", "🎮 Игры", "🔔 Push", "🧲 Торренты", "⭐ Исключения"]

struct EngineLockStep: Equatable {
    enum Status: Equatable {
        case pending
        case active
        case done
    }
    let title: String
    var status: Status
}

struct EngineLockState: Equatable {
    let id: UUID
    let title: String
    var stage: String
    let icon: String
    var steps: [EngineLockStep] = []
}

enum AppLang: String, CaseIterable {
    case ru = "ru"
    case en = "en"

    var displayName: String {
        switch self {
        case .ru: return "Русский"
        case .en: return "English"
        }
    }
}

enum AppAppearanceMode: String, CaseIterable {
    case system
    case light
    case dark

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    func title(_ lang: AppLang) -> String {
        switch self {
        case .system: return L(lang, "Система", "System")
        case .light: return L(lang, "Светлая", "Light")
        case .dark: return L(lang, "Тёмная", "Dark")
        }
    }
}

enum AppPresenceMode: String, CaseIterable {
    case both
    case menuBarOnly
    case dockOnly

    func title(_ lang: AppLang) -> String {
        switch self {
        case .both: return L(lang, "Менюбар и Dock", "Menu Bar & Dock")
        case .menuBarOnly: return L(lang, "Только менюбар", "Menu Bar Only")
        case .dockOnly: return L(lang, "Только Dock", "Dock Only")
        }
    }
}

enum MenubarTintMode: String, CaseIterable {
    case alwaysColored
    case monochromeAlerts
    case alwaysColoredFull
    case monochromeAlertsFull

    func title(_ lang: AppLang) -> String {
        switch self {
        case .alwaysColored:
            return L(lang, "Центр катушки · всегда по статусу", "Spool Center · Always by Status")
        case .monochromeAlerts:
            return L(lang, "Центр катушки · только при сбоях", "Spool Center · Issues Only")
        case .alwaysColoredFull:
            return L(lang, "Вся иконка · всегда по статусу", "Full Icon · Always by Status")
        case .monochromeAlertsFull:
            return L(lang, "Вся иконка · только при сбоях", "Full Icon · Issues Only")
        }
    }
}

struct McpClientEntry: Identifiable, Equatable, Decodable {
    let id: String
    let name: String
    let configPath: String
    let detected: Bool
    let connected: Bool
}

struct CliInstallStatus: Equatable, Decodable {
    let cliInstalled: Bool
    let launcherExists: Bool
    let launcherPath: String
    let pathConfigured: Bool
    let clients: [McpClientEntry]
}

enum NotificationImportance {
    case critical
    case standard
    case verbose
}

enum NotificationAlertCategory: String {
    case routeFallback = "route_fallback"
    case killSwitchFreeze = "killswitch_freeze"
    case diagnostics = "diagnostics"
    case vps = "vps"
    case subscriptions = "subscriptions"
    case browsers = "browsers"
    case general = "general"
}

struct AppEventEntry: Identifiable, Equatable {
    let id: UUID
    let timestamp: Date
    let message: String
    let importance: NotificationImportance
    let targetSection: AppSection
    let category: NotificationAlertCategory
}

enum DesktopNotificationLevel: String, Codable, CaseIterable {
    case off
    case important
    case all

    func title(_ lang: AppLang) -> String {
        switch self {
        case .off: return L(lang, "Выключены", "Off")
        case .important: return L(lang, "Только важные", "Important Only")
        case .all: return L(lang, "Все события", "All Events")
        }
    }
}

enum InAppToastLevel: String, Codable, CaseIterable {
    case all
    case important
    case off

    func title(_ lang: AppLang) -> String {
        switch self {
        case .all: return L(lang, "Все подсказки", "All Prompts")
        case .important: return L(lang, "Только важные", "Important Only")
        case .off: return L(lang, "Выключены", "Off")
        }
    }
}

func L(_ lang: AppLang, _ ru: @autoclosure () -> String, _ en: @autoclosure () -> String) -> String {
    switch lang {
    case .ru: return ru()
    case .en: return en()
    }
}
let SERVER_ORDER = ["VPN Авто (VPS)", "VPN Ручной", "VPN Игры", "VPN Торренты", "VPN РФ", "VPN РБ", "VPN АЗ"]

let ROUTE_RIGHT_COL_WIDTH: CGFloat = 236

let EXT_TIMEZONE = "kcabmhnajflfolhelachlflngdbfhboe"
let EXT_UBLOCK_LITE = "ddkjiahejlhfcafbddmgiahcphecmpfh"
let EXT_WEBRTC = "eiadekoaikejlgdbkbdfeijglgfdalml"
let URL_EXT_TIMEZONE = "https://chromewebstore.google.com/detail/spoof-timezone/kcabmhnajflfolhelachlflngdbfhboe"
let URL_EXT_UBLOCK_LITE = "https://chromewebstore.google.com/detail/ublock-origin-lite/ddkjiahejlhfcafbddmgiahcphecmpfh"
let URL_EXT_WEBRTC = "https://chromewebstore.google.com/detail/webrtc-leak-prevent/eiadekoaikejlgdbkbdfeijglgfdalml"

// MARK: - Native Apple macOS Tahoe Palette
enum StatusPalette {
    static let greenNS = NSColor.systemGreen
    static let amberNS = NSColor.systemOrange
    static let redNS = NSColor.systemRed
    static let mutedNS = NSColor.tertiaryLabelColor

    static var green: Color { Color(nsColor: greenNS) }
    static var amber: Color { Color(nsColor: amberNS) }
    static var red: Color { Color(nsColor: redNS) }
    static var muted: Color { Color(nsColor: mutedNS) }
}

// MARK: - Models
enum BrowserEngine: String {
    case chromium = "Chromium"
    case gecko = "Gecko"
    case safari = "WebKit"
}

enum BrowserExtInstallState: String, Equatable {
    case installed
    case queued
    case missing
}

struct DetectedBrowser: Identifiable, Equatable {
    let id: String
    let name: String
    let appPath: String
    let engine: BrowserEngine
    let supportPath: String?
    let tip: String
    let configured: Bool
    var isDefault: Bool = false
    var extStates: [String: BrowserExtInstallState] = [:]
}

struct ExtensionStatus: Equatable {
    var installedIn: [String] = []
    var queuedIn: [String] = []
    var missingIn: [String] = []
    var eligibleCount: Int = 0

    var isCoveredEverywhere: Bool { eligibleCount > 0 && (installedIn.count + queuedIn.count) >= eligibleCount }

    private static func shortBrowserName(_ name: String) -> String {
        let map: [String: String] = [
            "Google Chrome": "Chrome",
            "Brave Browser": "Brave",
            "Microsoft Edge": "Edge",
            "Mozilla Firefox": "Firefox",
            "Zen Browser": "Zen",
            "Vivaldi Browser": "Vivaldi"
        ]
        if let short = map[name] { return short }
        return name.replacingOccurrences(of: " Browser", with: "")
    }

    private static func compactList(_ names: [String], maxShown: Int = 2) -> String {
        let shorts = names.map { shortBrowserName($0) }
        if shorts.count <= maxShown { return shorts.joined(separator: ", ") }
        return shorts.prefix(maxShown).joined(separator: ", ") + " +\(shorts.count - maxShown)"
    }

    func summaryText(lang: AppLang) -> String {
        if eligibleCount == 0 {
            return L(lang, "Подходящие браузеры не найдены", "No supported browsers found")
        }
        if installedIn.count == eligibleCount && queuedIn.isEmpty {
            if eligibleCount <= 2 {
                return L(lang, "Установлено: ", "Installed: ") + Self.compactList(installedIn, maxShown: 2)
            }
            return L(lang, "Установлено везде (\(eligibleCount))", "Installed everywhere (\(eligibleCount))")
        }
        var parts: [String] = []
        if !installedIn.isEmpty {
            if installedIn.count <= 2 && queuedIn.isEmpty {
                parts.append(L(lang, "Установлено: ", "Installed: ") + Self.compactList(installedIn, maxShown: 2))
            } else {
                parts.append(L(lang, "Установлено: \(installedIn.count) из \(eligibleCount)", "Installed: \(installedIn.count)/\(eligibleCount)"))
            }
        }
        if !queuedIn.isEmpty {
            parts.append(L(lang, "Ожидает Cmd+Q: ", "Pending Cmd+Q: ") + Self.compactList(queuedIn, maxShown: 2))
        }
        if parts.isEmpty {
            return L(lang, "Не установлено · доступно для \(eligibleCount) брауз.", "Not installed · \(eligibleCount) eligible")
        }
        return parts.joined(separator: " · ")
    }

    func tooltipWithBreakdown(_ baseTip: String, lang: AppLang) -> String {
        guard eligibleCount > 0 else { return baseTip }
        var lines: [String] = [baseTip]
        if !installedIn.isEmpty {
            lines.append(L(lang, "Установлено: ", "Installed: ") + installedIn.joined(separator: ", "))
        }
        if !queuedIn.isEmpty {
            lines.append(L(lang, "Ожидает Cmd+Q: ", "Pending Cmd+Q: ") + queuedIn.joined(separator: ", "))
        }
        if !missingIn.isEmpty {
            lines.append(L(lang, "Не установлено: ", "Not installed: ") + missingIn.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }
}

struct ProxyGroupItem: Identifiable, Equatable {
    let id: String
    let name: String
    let now: String
    let all: [String]
}

enum BadgeTone: Equatable {
    case autoDelay
    case green
    case amber
    case blue
    case red
    case muted
    case neutral
}

struct PingDisplay: Equatable {
    let text: String
    let colorDelay: Int
    var tone: BadgeTone = .autoDelay
    var isChain: Bool = false
}

struct RouteBannerAction: Identifiable, Equatable {
    let id: String
    let label: String
}

struct RouteBannerIssue: Identifiable, Equatable {
    let id: String
    let severity: String
    let icon: String
    let title: String
    let subtitle: String
    let actions: [RouteBannerAction]
}

enum RouteBannerState: Equatable {
    case hidden
    case issues([RouteBannerIssue])
    case resolved(String)
}

struct SubscriptionTestResult: Equatable {
    var running: Bool = false
    var ok: Bool? = nil
    var warn: Bool = false
    var status: String = ""
    var nodeCount: Int = 0
    var expireAt: TimeInterval? = nil
    var usedBytes: Int64? = nil
    var totalBytes: Int64? = nil
}

struct ProviderSubStatus: Equatable {
    var name: String = ""
    var ok: Bool = false
    var usedCacheFallback: Bool = false
    var nodeCount: Int = 0
    var lastLiveSuccessAt: TimeInterval = 0
    var expireAt: TimeInterval = 0
    var usedBytes: Int64 = 0
    var totalBytes: Int64 = 0
    var error: String = ""
}

struct MenuOption: Equatable {
    let rawValue: String
    let displayTitle: String
    var flagCode: String? = nil
    var detailTitle: String? = nil
    var pingDisplay: PingDisplay? = nil
    var secondaryBadges: [PingDisplay] = []
}

struct MenuSection: Equatable {
    let header: String?
    let items: [MenuOption]
}

enum YamlSyncState: Equatable {
    case missing
    case upToDate
    case needsApply
}

enum OverallHealth {
    case ok
    case warning
    case frozen
    case off
}

// MARK: - Shell & System Helpers
func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

@discardableResult
func runExec(
    _ executable: String,
    _ args: [String],
    env: [String: String]? = nil,
    timeout: TimeInterval = 30,
    mergeStderr: Bool = true
) -> (Int32, String) {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: executable)
    task.arguments = args
    if let env = env {
        var merged = ProcessInfo.processInfo.environment
        for (k, v) in env { merged[k] = v }
        task.environment = merged
    }
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = mergeStderr ? pipe : FileHandle.nullDevice
    let outLock = NSLock()
    var data = Data()
    let readDone = DispatchSemaphore(value: 0)
    let exitSem = DispatchSemaphore(value: 0)
    task.terminationHandler = { _ in exitSem.signal() }
    do {
        try task.run()
        DispatchQueue.global(qos: .utility).async {
            let d = pipe.fileHandleForReading.readDataToEndOfFile()
            outLock.lock()
            data = d
            outLock.unlock()
            readDone.signal()
        }
        if timeout > 0 {
            if exitSem.wait(timeout: .now() + timeout) == .timedOut {
                task.terminate()
                if exitSem.wait(timeout: .now() + 1.0) == .timedOut {
                    kill(task.processIdentifier, SIGKILL)
                    _ = exitSem.wait(timeout: .now() + 1.0)
                }
                _ = readDone.wait(timeout: .now() + 1.0)
                return (124, "Timed out after \(Int(timeout))s")
            }
        } else {
            exitSem.wait()
        }
        _ = readDone.wait(timeout: .now() + 2.0)
        outLock.lock()
        let out = String(data: data, encoding: .utf8) ?? ""
        outLock.unlock()
        return (task.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines))
    } catch {
        try? pipe.fileHandleForWriting.close()
        return (1, error.localizedDescription)
    }
}

@discardableResult
func runShell(_ cmd: String, timeout: TimeInterval = 30) -> (Int32, String) {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/bin/bash")
    task.arguments = ["-c", cmd]
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = pipe
    let outLock = NSLock()
    var data = Data()
    let readDone = DispatchSemaphore(value: 0)
    let exitSem = DispatchSemaphore(value: 0)
    task.terminationHandler = { _ in exitSem.signal() }
    do {
        try task.run()
        DispatchQueue.global(qos: .utility).async {
            let d = pipe.fileHandleForReading.readDataToEndOfFile()
            outLock.lock()
            data = d
            outLock.unlock()
            readDone.signal()
        }
        if timeout > 0 {
            if exitSem.wait(timeout: .now() + timeout) == .timedOut {
                task.terminate()
                if exitSem.wait(timeout: .now() + 1.0) == .timedOut {
                    kill(task.processIdentifier, SIGKILL)
                    _ = exitSem.wait(timeout: .now() + 1.0)
                }
                _ = readDone.wait(timeout: .now() + 1.0)
                return (124, "Timed out after \(Int(timeout))s")
            }
        } else {
            exitSem.wait()
        }
        _ = readDone.wait(timeout: .now() + 2.0)
        outLock.lock()
        let out = String(data: data, encoding: .utf8) ?? ""
        outLock.unlock()
        return (task.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines))
    } catch {
        try? pipe.fileHandleForWriting.close()
        return (1, error.localizedDescription)
    }
}

@discardableResult
func runAdminShell(_ script: String) -> (Int32, String) {
    let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("shytokryto_admin_\(UUID().uuidString).sh")
    do {
        try ("#!/bin/bash\n" + script + "\n").write(to: tmp, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tmp.path)
    } catch {
        return (1, error.localizedDescription)
    }
    defer { try? FileManager.default.removeItem(at: tmp) }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    task.arguments = ["-e", "do shell script \"/bin/bash '\(tmp.path)'\" with administrator privileges"]
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = pipe
    do {
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let out = String(data: data, encoding: .utf8) ?? ""
        return (task.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines))
    } catch {
        return (1, error.localizedDescription)
    }
}

func confirmDialog(title: String, message: String, confirmTitle: String, cancelTitle: String, destructive: Bool = false) -> Bool {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.alertStyle = destructive ? .critical : .warning
    alert.addButton(withTitle: confirmTitle)
    alert.addButton(withTitle: cancelTitle)
    if destructive, let first = alert.buttons.first {
        first.hasDestructiveAction = true
    }
    return alert.runModal() == .alertFirstButtonReturn
}

/// Resolves a working Python 3 interpreter path without triggering macOS's `/usr/bin/python3` CLT shim
/// when Homebrew or python.org Python is already installed.
func resolvePython3Path() -> String {
    let fm = FileManager.default
    var candidates = [
        "/opt/homebrew/bin/python3",
        "/usr/local/bin/python3",
        "/Library/Frameworks/Python.framework/Versions/Current/bin/python3",
    ]
    let fwVersions = "/Library/Frameworks/Python.framework/Versions"
    if let entries = try? fm.contentsOfDirectory(atPath: fwVersions) {
        let sorted3 = entries
            .filter { $0.hasPrefix("3.") }
            .sorted { a, b in a.compare(b, options: .numeric) == .orderedDescending }
        for ver in sorted3 {
            candidates.append("\(fwVersions)/\(ver)/bin/python3")
        }
    }
    if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
        for dir in pathEnv.split(separator: ":") {
            let p = String(dir) + "/python3"
            if p != "/usr/bin/python3" && !candidates.contains(p) {
                candidates.append(p)
            }
        }
    }
    for cand in candidates where fm.isExecutableFile(atPath: cand) {
        return cand
    }
    return "/usr/bin/python3"
}

/// Returns `true` when Python 3 is usable without triggering an Apple Command Line Tools popup.
func hasUsablePython3() -> Bool {
    if resolvePython3Path() != "/usr/bin/python3" {
        return true
    }
    let fm = FileManager.default
    if fm.isExecutableFile(atPath: "/Library/Developer/CommandLineTools/usr/bin/python3")
        || fm.isExecutableFile(atPath: "/Applications/Xcode.app/Contents/Developer/usr/bin/python3") {
        return true
    }
    let (rc, _) = runExec("/usr/bin/xcode-select", ["-p"], timeout: 3)
    return rc == 0
}

func buildCliLauncherWrapperScript(cliTarget: String) -> String {
    let quotedCli = "'" + cliTarget.replacingOccurrences(of: "'", with: "'\\''") + "'"
    return """
#!/bin/sh
CLI_PY=\(quotedCli)
for _py in \\
  /opt/homebrew/bin/python3 \\
  /usr/local/bin/python3 \\
  /Library/Frameworks/Python.framework/Versions/Current/bin/python3 \\
  /Library/Frameworks/Python.framework/Versions/3.*/bin/python3
do
  if [ -x "$_py" ]; then
    exec "$_py" "$CLI_PY" "$@"
  fi
done
if [ -x /usr/bin/python3 ] && { [ "$(uname -s)" != "Darwin" ] || [ -d /Library/Developer/CommandLineTools/usr/bin ] || xcode-select -p >/dev/null 2>&1; }; then
  exec /usr/bin/python3 "$CLI_PY" "$@"
fi
_py="$(command -v python3 2>/dev/null || true)"
if [ -n "$_py" ] && { [ "$_py" != "/usr/bin/python3" ] || [ "$(uname -s)" != "Darwin" ]; } && [ -x "$_py" ]; then
  exec "$_py" "$CLI_PY" "$@"
fi
printf 'Error: Python 3.9+ not found (install Apple Command Line Tools: xcode-select --install, or brew install python).\\n' >&2
exit 127

"""
}


// MARK: - lightweight
// MARK: - Lightweight Status Menu Bar Icon & Unified Tahoe AppDelegate

