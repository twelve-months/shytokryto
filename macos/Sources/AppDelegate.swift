// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import Combine
import ServiceManagement
import SwiftUI
import UserNotifications

func makeShytokrytoAppIcon() -> NSImage {
    let size: CGFloat = 256
    return NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
        let rect = NSRect(x: 16, y: 16, width: size - 32, height: size - 32)
        let bg = NSBezierPath(roundedRect: rect, xRadius: 52, yRadius: 52)
        let grad = NSGradient(starting: NSColor(srgbRed: 0.16, green: 0.17, blue: 0.21, alpha: 1.0),
                              ending: NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1.0))
        grad?.draw(in: bg, angle: 90)

        let iconSize: CGFloat = 136
        let off = (size - iconSize) / 2.0
        let s = iconSize / 24.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: off + x * s, y: off + y * s) }

        let person = NSBezierPath()
        person.lineWidth = 2.0 * s
        person.lineCapStyle = .square
        person.lineJoinStyle = .miter
        person.miterLimit = 3.5
        person.move(to: pt(12.172, 20.5))
        person.line(to: pt(4.0, 20.5))
        person.curve(to: pt(3.0, 19.5), controlPoint1: pt(3.4, 20.5), controlPoint2: pt(3.0, 20.1))
        person.curve(to: pt(10.5, 14.0), controlPoint1: pt(3.0, 16.25), controlPoint2: pt(6.25, 14.0))
        person.curve(to: pt(12.844, 14.245), controlPoint1: pt(11.324, 14.0), controlPoint2: pt(12.111, 14.085))
        person.appendOval(in: NSRect(x: off + 6.5 * s, y: off + 3.0 * s, width: 8.0 * s, height: 8.0 * s))
        NSColor.white.setStroke()
        person.stroke()

        let shackle = NSBezierPath()
        shackle.lineWidth = 1.8 * s
        shackle.lineCapStyle = .round
        let k: CGFloat = 0.55228475 * 1.75
        shackle.move(to: pt(16.25, 17.0))
        shackle.line(to: pt(16.25, 16.0))
        shackle.curve(to: pt(18.0, 14.25), controlPoint1: pt(16.25, 16.0 - k), controlPoint2: pt(18.0 - k, 14.25))
        shackle.curve(to: pt(19.75, 16.0), controlPoint1: pt(18.0 + k, 14.25), controlPoint2: pt(19.75, 16.0 - k))
        shackle.line(to: pt(19.75, 17.0))
        NSColor(srgbRed: 1.0, green: 0.867, blue: 0.176, alpha: 1.0).setStroke()
        shackle.stroke()

        let lockBody = NSBezierPath(roundedRect: NSRect(x: off + 14.5 * s, y: off + 16.5 * s, width: 7.0 * s, height: 5.0 * s), xRadius: 0.8 * s, yRadius: 0.8 * s)
        NSColor(srgbRed: 1.0, green: 0.867, blue: 0.176, alpha: 1.0).setFill()
        lockBody.fill()
        return true
    }
}

private func drawMenubarSpoolGlyph(in dstRect: NSRect, chromeColor: NSColor, centerColor: NSColor) {
    let s = min(dstRect.width, dstRect.height) / 100.0
    let ox = dstRect.minX + (dstRect.width - 100.0 * s) / 2.0
    let oy = dstRect.minY + (dstRect.height - 100.0 * s) / 2.0
    @inline(__always)
    func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        NSPoint(x: ox + x * s, y: oy + y * s)
    }

    // Outer dome arc + upper/lower spool flanges stay native menu-bar monochrome
    chromeColor.setStroke()

    // SVG: M 20.5 28 Q 50 0 79.5 28 (exact degree-elevation to cubic Bezier)
    let p0 = pt(20.5, 28.0)
    let q = pt(50.0, 0.0)
    let p1 = pt(79.5, 28.0)
    let cp1 = NSPoint(x: p0.x + (q.x - p0.x) * (2.0 / 3.0), y: p0.y + (q.y - p0.y) * (2.0 / 3.0))
    let cp2 = NSPoint(x: p1.x + (q.x - p1.x) * (2.0 / 3.0), y: p1.y + (q.y - p1.y) * (2.0 / 3.0))
    let dome = NSBezierPath()
    dome.lineWidth = 11.0 * s
    dome.lineCapStyle = .round
    dome.move(to: p0)
    dome.curve(to: p1, controlPoint1: cp1, controlPoint2: cp2)
    dome.stroke()

    let upper = NSBezierPath()
    upper.lineWidth = 11.0 * s
    upper.lineCapStyle = .round
    upper.move(to: pt(20.5, 45.0))
    upper.line(to: pt(79.5, 45.0))
    upper.stroke()

    let lower = NSBezierPath()
    lower.lineWidth = 11.0 * s
    lower.lineCapStyle = .round
    lower.move(to: pt(20.5, 86.0))
    lower.line(to: pt(79.5, 86.0))
    lower.stroke()

    // Center spool block carries the status tint (or monochrome in template mode)
    centerColor.setFill()
    let centerRect = NSRect(x: ox + 29.0 * s, y: oy + 56.0 * s, width: 42.0 * s, height: 19.0 * s)
    NSBezierPath(roundedRect: centerRect, xRadius: 4.5 * s, yRadius: 4.5 * s).fill()
}

func makeTemplateMenubarIcon() -> NSImage {
    let ptSize: CGFloat = 18
    let img = NSImage(size: NSSize(width: ptSize, height: ptSize), flipped: true) { dstRect in
        drawMenubarSpoolGlyph(in: dstRect, chromeColor: .black, centerColor: .black)
        return true
    }
    img.isTemplate = true
    return img
}

func makeTintedMenubarIcon(color: NSColor, fullIcon: Bool = false) -> NSImage {
    let ptSize: CGFloat = 18
    let img = NSImage(size: NSSize(width: ptSize, height: ptSize), flipped: true) { dstRect in
        let chromeColor = fullIcon ? color : NSColor.labelColor
        drawMenubarSpoolGlyph(in: dstRect, chromeColor: chromeColor, centerColor: color)
        return true
    }
    img.isTemplate = false
    return img
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    var statusItem: NSStatusItem!
    let model = AppState()
    let navHolder = MainNavHolder()
    var timer: Timer?
    var bgCheckTimer: Timer?

    private weak var mainWindow: NSWindow?
    private var openMainWindowClosure: (() -> Void)?
    private var sceneOpenWindowAction: (() -> Void)?
    private var pendingOpenMainWindow: Bool = false
    private var windowObservers: [NSObjectProtocol] = []
    private var uiStateCancellables: Set<AnyCancellable> = []
    private var navDistObserver: NSObjectProtocol? = nil
    private var statusAppIcons: [String: NSImage] = [:]
    private var menubarTintedIcons: [String: NSImage] = [:]
    private var lastAppIconName: String = ""

    private static var uiStateFileUrl: URL {
        SecretsVault.supportDirUrl.appendingPathComponent("ui_state.json")
    }

    private static var uiNavRequestFileUrl: URL {
        SecretsVault.supportDirUrl.appendingPathComponent("ui_nav_request.json")
    }

    deinit {
        if let obs = navDistObserver {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
    }

    func persistUiStateSnapshot() {
        guard !SecretsVault.isCliTestMode else { return }
        let cfg = model.configStore.config
        let winVisible = (mainWindow?.isVisible == true && mainWindow?.isMiniaturized != true) || model.isMainWindowVisible
        let payload: [String: Any] = [
            "appRunning": true,
            "windowVisible": winVisible,
            "section": navHolder.section.rawValue,
            "sectionTitleRu": navHolder.section.title(.ru),
            "sectionTitleEn": navHolder.section.title(.en),
            "rulesTab": navHolder.selectedRulesTab.rawValue,
            "diagTab": navHolder.selectedDiagTab.rawValue,
            "docsPage": navHolder.docsSelectedPageId ?? "",
            "selectedProfileId": cfg.selectedProfileId.uuidString,
            "selectedProfileName": cfg.selectedProfile.name,
            "activeProfileId": cfg.activeProfileId.uuidString,
            "activeProfileName": cfg.activeProfile.name,
            "onboardingVisible": model.showOnboardingOverlay,
            "lang": model.lang.rawValue,
            "updatedAt": Int(Date().timeIntervalSince1970),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
            _ = SecretsVault.writePrivateData(data, to: Self.uiStateFileUrl, excludeFromBackup: true)
        }
    }

    private static func mapNavSection(_ raw: String) -> AppSection? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "routes", "route": return .routes
        case "rules", "rule", "games": return .rules
        case "setup", "qr", "install", "devices": return .setup
        case "profileparams", "profile_params", "params", "parameters": return .profileParams
        case "subscriptions", "subscription", "subs", "sub": return .subscriptions
        case "vps", "server": return .vps
        case "diagnostics", "diag": return .diagnostics
        case "browsers", "browser": return .browsers
        case "settings", "setting", "prefs": return .settings
        case "docs", "doc", "help", "guides": return .docs
        default: return nil
        }
    }

    private static func mapRulesTab(_ raw: String) -> RulesTab? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "games", "game": return .games
        case "otherrules", "other_rules", "other": return .otherRules
        case "countries", "country": return .countries
        case "direct": return .direct
        case "reject", "block": return .reject
        case "system": return .system
        case "push": return .push
        default: return nil
        }
    }

    func handlePendingUiNavRequest() {
        guard !SecretsVault.isCliTestMode else { return }
        let url = Self.uiNavRequestFileUrl
        guard let data = try? Data(contentsOf: url) else { return }
        try? FileManager.default.removeItem(at: url)
        guard let req = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        let nowTs = Date().timeIntervalSince1970
        let reqTs = (req["ts"] as? NSNumber)?.doubleValue ?? 0
        guard reqTs <= 0 || (nowTs - reqTs) <= 60.0 else { return }

        var targetSection: AppSection? = nil
        if let rawSec = req["section"] as? String {
            targetSection = Self.mapNavSection(rawSec)
        }
        if let rawTab = req["rulesTab"] as? String, let mappedTab = Self.mapRulesTab(rawTab) {
            navHolder.selectedRulesTab = mappedTab
            if targetSection == nil {
                targetSection = .rules
            }
        }
        if let dpRaw = (req["docsPage"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !dpRaw.isEmpty {
            let dpNorm = dpRaw.allSatisfy(\.isNumber)
                ? String(format: "%02d", Int(dpRaw) ?? 0)
                : dpRaw
            let docsRepo = DocsRepository()
            docsRepo.reload(lang: model.lang)
            let dpLow = dpNorm.lowercased()
            if let page = docsRepo.pages.first(where: {
                $0.id.lowercased() == dpLow
                    || $0.id.lowercased().hasPrefix("\(dpLow)-")
                    || $0.id.lowercased().replacingOccurrences(of: ".md", with: "") == dpLow
            }) {
                navHolder.openDocs(pageId: page.id)
                if targetSection == nil {
                    targetSection = .docs
                }
            }
        }
        if let rawProf = (req["profile"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !rawProf.isEmpty {
            let low = rawProf.lowercased()
            if let match = model.configStore.config.profiles.first(where: {
                $0.id.uuidString.lowercased() == low || $0.name.lowercased() == low
            }), model.configStore.config.selectedProfileId != match.id {
                model.configStore.config.selectedProfileId = match.id
                model.configStore.save()
            }
        }
        let shouldDismiss = (req["dismissOnboarding"] as? Bool) ?? (targetSection != nil)
        openMainWindow(section: targetSection ?? navHolder.section, dismissOnboarding: shouldDismiss)
        persistUiStateSnapshot()
    }

    func registerSceneOpenWindow(_ action: @escaping () -> Void) {
        self.sceneOpenWindowAction = action
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let content = response.notification.request.content
        let info = content.userInfo
        let secRaw = (info["section"] as? String) ?? ""
        let targetSection = AppSection(rawValue: secRaw) ?? .diagnostics
        let rawBody = (info["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let body = rawBody.isEmpty ? content.body.trimmingCharacters(in: .whitespacesAndNewlines) : rawBody
        DispatchQueue.main.async { [weak self] in
            guard let self = self else {
                completionHandler()
                return
            }
            self.openMainWindow(section: targetSection, dismissOnboarding: true)
            if !body.isEmpty {
                self.model.showToast(body, importance: .standard, systemNotify: false, recordEvent: false)
            }
            completionHandler()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if AppState.canUseUserNotificationCenter {
            UNUserNotificationCenter.current().delegate = self
        }
        model.browserTestServer.onFinished = { [weak self] rep in
            guard let self = self else { return }
            let clean = !rep.ipv4.isEmpty && rep.ipv6Blocked && !rep.webrtcLeaked && rep.geoBlocked
            let cleanBrowserName = rep.browserName
                .replacingOccurrences(of: "По умолчанию · ", with: "")
                .replacingOccurrences(of: "Default · ", with: "")
            self.model.showToast(
                clean
                    ? self.model.tr("Тест приватности · \(cleanBrowserName): утечек нет", "Privacy test · \(cleanBrowserName): no leaks")
                    : self.model.tr("Тест приватности · \(cleanBrowserName): проверь результаты", "Privacy test · \(cleanBrowserName): check results"),
                importance: clean ? .standard : .critical,
                systemNotify: true,
                category: .browsers,
                targetSection: .browsers
            )
            if clean {
                self.model.clearDeliveredDesktopNotifications(categories: [.browsers])
            }
        }
        model.taskRunner.onDiagnosticsFinished = { [weak self] summary, silent in
            guard !silent, let self = self, let s = summary else { return }
            let issues = s.warn + s.err
            self.model.showToast(
                issues == 0
                    ? self.model.tr("Диагностика завершена: все проверки в порядке (\(s.ok))", "Diagnostics complete: all checks passed (\(s.ok))")
                    : self.model.tr("Диагностика завершена: есть замечания (\(issues))", "Diagnostics complete: \(issues) issue(s) found"),
                importance: issues == 0 ? .standard : .critical,
                systemNotify: true,
                category: .diagnostics,
                targetSection: .diagnostics
            )
            if issues == 0 {
                self.model.clearDeliveredDesktopNotifications(categories: [.diagnostics])
            }
        }
        model.applyAppearance()
        applyAppIcon(for: .off, force: true)
        statusItem = NSStatusBar.system.statusItem(withLength: 28)

        model.onStatusUpdated = { [weak self] health in
            self?.updateStatusButton(health)
        }
        model.onOpenControlCenter = { [weak self] section in
            self?.openMainWindow(section: section)
        }
        model.onPresenceModeChanged = { [weak self] in
            self?.applyPresenceMode()
        }
        model.authLock.onPrepareForAuth = { [weak self] in
            self?.bringMainWindowToFrontIfOpen()
        }
        model.authLock.onBringWindowToFront = { [weak self] in
            self?.bringMainWindowToFrontIfOpen()
        }

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusClick(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseUp])
            (button.cell as? NSButtonCell)?.highlightsBy = []
            button.title = ""
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            updateStatusButton(.off)
        }

        model.refreshAll()
        model.refreshNotificationAuthStatus()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            self.model.refreshNotificationAuthStatus()
            let isLoginOn = (SMAppService.mainApp.status == .enabled)
            if self.model.launchAtLoginEnabled != isLoginOn {
                self.model.launchAtLoginEnabled = isLoginOn
            }
        }
        applyPresenceMode()
        if !SecretsVault.isCliTestMode && (model.showOnboardingOverlay || model.openWindowOnLaunch) {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.openMainWindow(section: self.navHolder.section)
            }
        }
        if (model.externalIp.isEmpty || model.externalIpError) && !model.wdFrozen {
            model.scheduleAutoIpRefresh(delay: 0.8)
        }

        timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.model.refreshLight()
            self?.model.onPeriodicTick()
        }
        timer?.tolerance = 1.5

        if ProcessInfo.processInfo.environment["SHYTOKRYTO_SANDBOX_DIR"] == nil {
            bgCheckTimer = Timer.scheduledTimer(withTimeInterval: 600.0, repeats: true) { [weak self] _ in
                self?.model.runSilentBackgroundSelfHeal()
            }
            bgCheckTimer?.tolerance = 60.0
            DispatchQueue.main.asyncAfter(deadline: .now() + 20.0) { [weak self] in
                self?.model.runSilentBackgroundSelfHeal()
            }
        }

        if !SecretsVault.isCliTestMode {
            uiStateCancellables.removeAll()
            let uiChanged: [AnyPublisher<Void, Never>] = [
                navHolder.$section.map { _ in () }.eraseToAnyPublisher(),
                navHolder.$selectedRulesTab.map { _ in () }.eraseToAnyPublisher(),
                navHolder.$selectedDiagTab.map { _ in () }.eraseToAnyPublisher(),
                navHolder.$docsSelectedPageId.map { _ in () }.eraseToAnyPublisher(),
                model.$isMainWindowVisible.map { _ in () }.eraseToAnyPublisher(),
                model.$showOnboardingOverlay.map { _ in () }.eraseToAnyPublisher(),
                model.$lang.map { _ in () }.eraseToAnyPublisher(),
                model.configStore.$config.map { _ in () }.eraseToAnyPublisher(),
            ]
            Publishers.MergeMany(uiChanged)
                .debounce(for: .milliseconds(40), scheduler: DispatchQueue.main)
                .sink { [weak self] in
                    self?.persistUiStateSnapshot()
                }
                .store(in: &uiStateCancellables)

            navDistObserver = DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("local.shytokryto.navigate"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handlePendingUiNavRequest()
            }
            persistUiStateSnapshot()
            handlePendingUiNavRequest()
        }
    }

    func applyPresenceMode() {
        let apply = { [weak self] in
            guard let self = self else { return }
            let wantVisible = (self.model.presenceMode != .dockOnly)
            if self.statusItem?.isVisible != wantVisible {
                self.statusItem?.isVisible = wantVisible
            }
            let desired: NSApplication.ActivationPolicy = {
                switch self.model.presenceMode {
                case .menuBarOnly:
                    return .accessory
                case .dockOnly:
                    return .regular
                case .both:
                    return (self.mainWindow?.isVisible == true) ? .regular : .accessory
                }
            }()
            if NSApp.activationPolicy() != desired {
                NSApp.setActivationPolicy(desired)
            }
            if desired == .regular {
                self.applyAppIcon(for: self.model.overallHealth, force: false)
            }
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openMainWindow(section: navHolder.section)
        }
        return true
    }

    func attachMainWindow(_ win: NSWindow, openAction: @escaping () -> Void) {
        self.openMainWindowClosure = openAction
        let targetAppearance = model.resolvedNSAppearance
        if win.appearance != targetAppearance {
            win.appearance = targetAppearance
        }
        let isNewWindow = (mainWindow !== win)
        if isNewWindow {
            for obs in windowObservers {
                NotificationCenter.default.removeObserver(obs)
            }
            windowObservers.removeAll()
            mainWindow = win
            win.isReleasedWhenClosed = false
            win.collectionBehavior.insert(.moveToActiveSpace)

            let nc = NotificationCenter.default
            windowObservers.append(nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: win, queue: .main) { [weak self] _ in
                if self?.model.isMainWindowVisible != true {
                    self?.model.isMainWindowVisible = true
                }
                self?.applyPresenceMode()
                self?.persistUiStateSnapshot()
            })
            windowObservers.append(nc.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: win, queue: .main) { [weak self] _ in
                if self?.model.isMainWindowVisible != true {
                    self?.model.isMainWindowVisible = true
                }
                self?.applyPresenceMode()
                self?.persistUiStateSnapshot()
            })
            windowObservers.append(nc.addObserver(forName: NSWindow.didMiniaturizeNotification, object: win, queue: .main) { [weak self] _ in
                if self?.model.isMainWindowVisible != false {
                    self?.model.isMainWindowVisible = false
                }
                self?.applyPresenceMode()
                self?.persistUiStateSnapshot()
            })
            windowObservers.append(nc.addObserver(forName: NSWindow.willCloseNotification, object: win, queue: .main) { [weak self] _ in
                if self?.model.isMainWindowVisible != false {
                    self?.model.isMainWindowVisible = false
                }
                self?.model.authLock.lock()
                self?.persistUiStateSnapshot()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    self?.applyPresenceMode()
                }
            })
        }
        let nowVis = win.isVisible && !win.isMiniaturized
        let visChanged = (model.isMainWindowVisible != nowVis)
        if visChanged {
            model.isMainWindowVisible = nowVis
        }
        if pendingOpenMainWindow {
            pendingOpenMainWindow = false
            bringMainWindowToFrontIfOpen()
        } else if isNewWindow || visChanged {
            applyPresenceMode()
        }
    }

    func bringMainWindowToFrontIfOpen() {
        guard let w = mainWindow, w.isVisible || w.isMiniaturized else { return }
        if model.presenceMode != .menuBarOnly && NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        if w.isMiniaturized {
            w.deminiaturize(nil)
        }
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.makeMain()
        w.orderFrontRegardless()
        applyPresenceMode()
    }

    func openMainWindow(section: AppSection? = nil, dismissOnboarding: Bool = false) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if dismissOnboarding && self.model.showOnboardingOverlay {
                self.model.completeOnboarding()
            }
            if let sec = section {
                self.navHolder.section = sec
            }
            if self.model.presenceMode != .menuBarOnly && NSApp.activationPolicy() != .regular {
                NSApp.setActivationPolicy(.regular)
                self.applyAppIcon(for: self.model.overallHealth, force: true)
            }
            if let w = self.mainWindow {
                self.pendingOpenMainWindow = false
                let targetAppearance = self.model.resolvedNSAppearance
                if w.appearance != targetAppearance {
                    w.appearance = targetAppearance
                }
                if w.isMiniaturized {
                    w.deminiaturize(nil)
                }
                if !w.isVisible {
                    (self.openMainWindowClosure ?? self.sceneOpenWindowAction)?()
                    let mouseLoc = NSEvent.mouseLocation
                    let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(mouseLoc) }) ?? NSScreen.main
                    if let vis = targetScreen?.visibleFrame {
                        w.setFrameOrigin(NSPoint(x: round(vis.midX - w.frame.width / 2), y: round(vis.midY - w.frame.height / 2)))
                    }
                }
                NSRunningApplication.current.activate(options: [.activateAllWindows])
                NSApp.activate(ignoringOtherApps: true)
                w.makeKeyAndOrderFront(nil)
                w.makeMain()
                w.orderFrontRegardless()
                if !self.model.isMainWindowVisible {
                    self.model.isMainWindowVisible = true
                }
                self.applyPresenceMode()
                self.persistUiStateSnapshot()
            } else {
                self.pendingOpenMainWindow = true
                (self.openMainWindowClosure ?? self.sceneOpenWindowAction)?()
                if !self.model.isMainWindowVisible {
                    self.model.isMainWindowVisible = true
                }
                self.persistUiStateSnapshot()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                    guard let self = self, self.pendingOpenMainWindow else { return }
                    self.pendingOpenMainWindow = false
                    self.bringMainWindowToFrontIfOpen()
                    self.persistUiStateSnapshot()
                }
            }
        }
    }

    private func tintedMenubarIcon(for health: OverallHealth) -> (image: NSImage, appearsDisabled: Bool) {
        let mode = model.menubarTintMode
        let fullIcon = (mode == .alwaysColoredFull || mode == .monochromeAlertsFull)
        let alertsOnly = (mode == .monochromeAlerts || mode == .monochromeAlertsFull)
        let isDimmedTemplate = alertsOnly && health == .off
        let cacheKey = "\(mode.rawValue)_\(health)"
        if let hit = menubarTintedIcons[cacheKey] {
            return (hit, isDimmedTemplate)
        }
        let img: NSImage
        if alertsOnly {
            switch health {
            case .ok, .off:
                img = makeTemplateMenubarIcon()
            case .warning:
                img = makeTintedMenubarIcon(color: StatusPalette.amberNS, fullIcon: fullIcon)
            case .frozen:
                img = makeTintedMenubarIcon(color: StatusPalette.redNS, fullIcon: fullIcon)
            }
        } else {
            let color: NSColor
            switch health {
            case .ok:
                color = StatusPalette.greenNS
            case .warning:
                color = StatusPalette.amberNS
            case .frozen:
                color = StatusPalette.redNS
            case .off:
                color = NSColor.systemBlue
            }
            img = makeTintedMenubarIcon(color: color, fullIcon: fullIcon)
        }
        menubarTintedIcons[cacheKey] = img
        return (img, isDimmedTemplate)
    }

    func updateStatusButton(_ health: OverallHealth) {
        guard let button = statusItem.button else { return }
        var tip = "shytokryto: " + model.overallLabel
        if health == .frozen {
            tip = "shytokryto: " + model.tr("Kill Switch заморозил внешнюю сеть", "Kill Switch froze external network")
        }
        let rendered = tintedMenubarIcon(for: health)
        button.image = rendered.image
        button.appearsDisabled = rendered.appearsDisabled
        button.toolTip = tip
        self.applyAppIcon(for: health)
    }

    private func iconImage(for health: OverallHealth) -> NSImage {
        let iconName: String
        switch health {
        case .off:
            iconName = "off"
        case .ok:
            iconName = "success"
        case .warning:
            iconName = "warning"
        case .frozen:
            iconName = "error"
        }
        if let cached = statusAppIcons[iconName] {
            return cached
        }
        if let url = Bundle.main.url(forResource: iconName, withExtension: "icns"),
           let img = NSImage(contentsOf: url) {
            statusAppIcons[iconName] = img
            return img
        }
        let fallback = makeShytokrytoAppIcon()
        statusAppIcons[iconName] = fallback
        return fallback
    }

    private func applyAppIcon(for health: OverallHealth, force: Bool = false) {
        let iconName: String
        switch health {
        case .off:
            iconName = "off"
        case .ok:
            iconName = "success"
        case .warning:
            iconName = "warning"
        case .frozen:
            iconName = "error"
        }
        guard force || lastAppIconName != iconName else { return }
        lastAppIconName = iconName
        NSApp.applicationIconImage = iconImage(for: health)
        NSApp.dockTile.display()
    }

    @objc func handleStatusClick(_ sender: AnyObject?) {
        model.refreshLight()
        let menu = NSMenu()

        if let lock = model.engineLock {
            let busyItem = NSMenuItem(title: "⏳ \(lock.title)…", action: nil, keyEquivalent: "")
            busyItem.isEnabled = false
            menu.addItem(busyItem)
            menu.addItem(NSMenuItem.separator())
        }

        let ipTag = model.externalIp.isEmpty ? "" : " · \(model.externalIp)"
        let statusLine = NSMenuItem(title: model.overallLabel + ipTag, action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)

        let openItem = NSMenuItem(title: model.tr("Открыть shytokryto", "Open shytokryto"), action: #selector(menuOpenMain), keyEquivalent: "o")
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(NSMenuItem.separator())

        let vpnTitle = model.effectiveClashOn
            ? model.tr("Отключить VPN", "Disconnect VPN")
            : model.tr("Подключить VPN", "Connect VPN")
        let vpnItem = NSMenuItem(title: vpnTitle, action: (!model.isEngineLocked && model.clashInstalled) ? #selector(menuToggleVpn) : nil, keyEquivalent: "")
        vpnItem.target = self
        vpnItem.isEnabled = !model.isEngineLocked && model.clashInstalled
        menu.addItem(vpnItem)

        if model.wdInstalled {
            let ksTitle = model.effectiveWdOn
                ? model.tr("Отключить Kill Switch", "Disable Kill Switch")
                : model.tr("Включить Kill Switch", "Enable Kill Switch")
            let ksItem = NSMenuItem(title: ksTitle, action: !model.isEngineLocked ? #selector(menuToggleKs) : nil, keyEquivalent: "")
            ksItem.target = self
            ksItem.isEnabled = !model.isEngineLocked
            menu.addItem(ksItem)
        }

        if model.clashConnected || model.ksActive {
            let allOffItem = NSMenuItem(
                title: model.tr("Выйти в чистый DIRECT (выкл. всё)", "Switch to Pure DIRECT (Disable All)"),
                action: !model.isEngineLocked ? #selector(menuTurnOffAll) : nil,
                keyEquivalent: ""
            )
            allOffItem.target = self
            allOffItem.isEnabled = !model.isEngineLocked
            menu.addItem(allOffItem)
        }

        let reconItem = NSMenuItem(title: model.tr("Переподключить VPN", "Reconnect VPN"), action: (model.clashConnected && !model.isEngineLocked) ? #selector(menuReconnectVpn) : nil, keyEquivalent: "r")
        reconItem.target = self
        reconItem.isEnabled = model.clashConnected && !model.isEngineLocked
        menu.addItem(reconItem)

        let healItem = NSMenuItem(title: model.tr("Починить маршруты", "Repair Routes"), action: (model.clashConnected && !model.isEngineLocked && !model.routesLocked) ? #selector(menuHealRoutes) : nil, keyEquivalent: "")
        healItem.target = self
        healItem.isEnabled = model.clashConnected && !model.isEngineLocked && !model.routesLocked
        menu.addItem(healItem)

        let capTitle = model.isCaptivePortalActive
            ? model.tr("Вернуть защиту (гостевой Wi‑Fi)", "Restore Protection (Captive Wi‑Fi)")
            : model.tr("Вход в гостевой Wi‑Fi · 5 мин", "Captive Wi‑Fi Login · 5 min")
        let capItem = NSMenuItem(title: capTitle, action: !model.isEngineLocked ? #selector(menuToggleCaptive) : nil, keyEquivalent: "")
        capItem.target = self
        capItem.isEnabled = !model.isEngineLocked
        menu.addItem(capItem)

        menu.addItem(NSMenuItem.separator())

        let cfg = model.configStore.config
        if cfg.profiles.count > 1 {
            let profSub = NSMenu()
            let activeId = cfg.activeProfileId
            for p in cfg.profiles {
                let item = NSMenuItem(title: p.name, action: #selector(menuSelectProfile(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = p.id.uuidString
                item.state = (p.id == activeId) ? .on : .off
                item.isEnabled = !model.isEngineLocked
                profSub.addItem(item)
            }
            let profRoot = NSMenuItem(
                title: model.tr("Профиль", "Profile") + ": \(cfg.activeProfile.name)",
                action: nil,
                keyEquivalent: ""
            )
            profRoot.submenu = profSub
            menu.addItem(profRoot)
            menu.addItem(NSMenuItem.separator())
        }

        let jumps: [(AppSection, Selector)] = [
            (.routes, #selector(jumpRoutes)),
            (.rules, #selector(jumpRules)),
            (.setup, #selector(jumpSetup)),
            (.profileParams, #selector(jumpProfileParams)),
        ]
        for (sec, sel) in jumps {
            let it = NSMenuItem(title: sec.title(model.lang), action: sel, keyEquivalent: "")
            it.target = self
            menu.addItem(it)
        }
        menu.addItem(NSMenuItem.separator())

        var sysJumps: [(AppSection, Selector)] = []
        let actProf = cfg.activeProfile
        let actMode = cfg.effectiveRoutingMode(for: actProf.routingMode, profileId: actProf.id)
        if actMode.usesVpn || !cfg.subscriptions.isEmpty {
            sysJumps.append((.subscriptions, #selector(jumpSubscriptions)))
        }
        if actMode.usesVps || cfg.hasConfiguredVps {
            sysJumps.append((.vps, #selector(jumpVps)))
        }
        sysJumps.append(contentsOf: [
            (.diagnostics, #selector(jumpDiagnostics)),
            (.browsers, #selector(jumpBrowsers)),
            (.settings, #selector(jumpSettings)),
            (.docs, #selector(jumpDocs))
        ])
        for (sec, sel) in sysJumps {
            let it = NSMenuItem(title: sec.title(model.lang), action: sel, keyEquivalent: "")
            it.target = self
            menu.addItem(it)
        }

        menu.addItem(NSMenuItem.separator())

        let aboutItem = NSMenuItem(title: model.tr("О программе shytokryto", "About shytokryto"), action: #selector(showAboutPanel), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        let quitItem = NSMenuItem(title: model.tr("Завершить shytokryto", "Quit shytokryto"), action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        guard let btn = statusItem.button else { return }
        menu.delegate = self
        model.isMenuOpen = true
        statusItem.menu = menu
        btn.performClick(nil)
        model.isMenuOpen = false
        if statusItem.menu === menu {
            statusItem.menu = nil
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        model.isMenuOpen = false
        DispatchQueue.main.async { [weak self] in
            if self?.statusItem?.menu === menu {
                self?.statusItem?.menu = nil
            }
        }
    }

    @objc func showAboutPanel() {
        DispatchQueue.main.async {
            let blueIcon: NSImage = {
                if let url = Bundle.main.url(forResource: "off", withExtension: "icns"),
                   let img = NSImage(contentsOf: url) {
                    return img
                }
                return makeShytokrytoAppIcon()
            }()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            NSApp.activate(ignoringOtherApps: true)
            NSApp.orderFrontStandardAboutPanel(options: [
                .applicationName: "shytokryto",
                .applicationVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.2",
                .version: "",
                .applicationIcon: blueIcon
            ])
            self.model.applyAppearance()
        }
    }

    @objc func menuOpenMain() { openMainWindow(section: navHolder.section, dismissOnboarding: false) }
    @objc func menuToggleVpn() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.model.toggleClash(enable: !self.model.effectiveClashOn)
        }
    }
    @objc func menuToggleKs() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.model.toggleWatchdog(enable: !self.model.effectiveWdOn)
        }
    }
    @objc func menuTurnOffAll() {
        DispatchQueue.main.async { [weak self] in
            self?.model.toggleAll(enable: false)
        }
    }
    @objc func menuReconnectVpn() {
        DispatchQueue.main.async { [weak self] in
            self?.model.reconnectClash()
        }
    }
    @objc func menuHealRoutes() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if !self.model.apiConnected && self.model.clashConnected {
                self.model.fetchMihomoApi {
                    self.model.healNow()
                }
            } else {
                self.model.healNow()
            }
        }
    }
    @objc func menuToggleCaptive() {
        DispatchQueue.main.async { [weak self] in
            self?.model.toggleCaptivePortalPause()
        }
    }
    @objc func menuSelectProfile(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? String, let pid = UUID(uuidString: s) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.model.switchActiveProfile(pid)
        }
    }
    @objc func jumpRoutes() { openMainWindow(section: .routes, dismissOnboarding: true) }
    @objc func jumpRules() { openMainWindow(section: .rules, dismissOnboarding: true) }
    @objc func jumpSetup() { openMainWindow(section: .setup, dismissOnboarding: true) }
    @objc func jumpProfileParams() { openMainWindow(section: .profileParams, dismissOnboarding: true) }
    @objc func jumpSubscriptions() { openMainWindow(section: .subscriptions, dismissOnboarding: true) }
    @objc func jumpVps() { openMainWindow(section: .vps, dismissOnboarding: true) }
    @objc func jumpDiagnostics() { openMainWindow(section: .diagnostics, dismissOnboarding: true) }
    @objc func jumpBrowsers() { openMainWindow(section: .browsers, dismissOnboarding: true) }
    @objc func jumpDocs() { openMainWindow(section: .docs, dismissOnboarding: true) }
    @objc func jumpSettings() { openMainWindow(section: .settings, dismissOnboarding: true) }
    @objc func menuQuit() { NSApp.terminate(nil) }
}
