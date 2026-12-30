// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import Darwin
import SwiftUI

@main
struct ShytokrytoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow
    private static var didSnapInitialOnboarding = false

    init() {
        Darwin.signal(SIGPIPE, SIG_IGN)
        ShytokrytoCliModes.handleIfRequested()
    }

    var body: some Scene {
        let _ = delegate.registerSceneOpenWindow { openWindow(id: "main") }
        Window("shytokryto", id: "main") {
            MainAppView(
                model: delegate.model,
                authLock: delegate.model.authLock,
                configStore: delegate.model.configStore,
                taskRunner: delegate.model.taskRunner,
                vpsMonitor: delegate.model.vpsMonitor,
                appUpdater: delegate.model.appUpdater,
                holder: delegate.navHolder
            )
            .preferredColorScheme(delegate.model.appearanceMode.preferredColorScheme)
            .frame(minWidth: 960, minHeight: 792)
            .background(
                MainWindowAccessor { win in
                    delegate.navHolder.mainWindow = win
                    if win.titlebarSeparatorStyle != .none {
                        win.titlebarSeparatorStyle = .none
                    }
                    if win.frameAutosaveName.isEmpty {
                        win.setFrameAutosaveName("shytokryto.MainWindow")
                    }
                    let minOuter = NSSize(width: 960, height: 820)
                    if win.minSize != minOuter {
                        win.minSize = minOuter
                    }
                    let contentMin = win.contentRect(forFrameRect: NSRect(origin: .zero, size: minOuter)).size
                    if win.contentMinSize != contentMin {
                        win.contentMinSize = contentMin
                    }
                    Self.installFloorConstraintsIfNeeded(on: win)
                    if delegate.model.showOnboardingOverlay && !Self.didSnapInitialOnboarding {
                        Self.didSnapInitialOnboarding = true
                        Self.snapWindowToMinimumSize(win, minOuter: minOuter)
                    } else if win.frame.width < minOuter.width || win.frame.height < minOuter.height {
                        var f = win.frame
                        f.size.width = max(f.size.width, minOuter.width)
                        f.size.height = max(f.size.height, minOuter.height)
                        win.setFrame(f, display: true)
                    }
                    delegate.attachMainWindow(win) {
                        openWindow(id: "main")
                    }
                }
            )
            .onChange(of: delegate.model.showOnboardingOverlay) { _, showing in
                if showing, let win = delegate.navHolder.mainWindow {
                    Self.snapWindowToMinimumSize(win, minOuter: NSSize(width: 960, height: 820))
                }
            }
        }
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .defaultSize(width: 988, height: 820)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(delegate.model.tr("О программе shytokryto", "About shytokryto")) {
                    delegate.showAboutPanel()
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button(delegate.model.tr("Параметры…", "Settings…")) {
                    delegate.openMainWindow(section: .settings)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .help) {
                Button(delegate.model.tr("Справка shytokryto", "shytokryto Help")) {
                    delegate.openMainWindow(section: .docs)
                }
                .keyboardShortcut("?", modifiers: .command)

                Button(delegate.model.tr("Экран приветствия и быстрой настройки…", "Welcome & Quick Setup…")) {
                    delegate.model.reopenOnboarding()
                }
            }
        }
    }

    private static var floorInstalledKey: UInt8 = 0

    private static func installFloorConstraintsIfNeeded(on win: NSWindow) {
        guard let cv = win.contentView else { return }
        if (objc_getAssociatedObject(cv, &floorInstalledKey) as? Bool) == true { return }
        objc_setAssociatedObject(cv, &floorInstalledKey, true, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        let w = cv.widthAnchor.constraint(greaterThanOrEqualToConstant: 960)
        w.priority = NSLayoutConstraint.Priority(999)
        w.isActive = true
        let h = cv.heightAnchor.constraint(greaterThanOrEqualToConstant: 792)
        h.priority = NSLayoutConstraint.Priority(999)
        h.isActive = true
    }

    private static func snapWindowToMinimumSize(_ win: NSWindow, minOuter: NSSize) {
        let cur = win.frame
        guard abs(cur.width - minOuter.width) > 1 || abs(cur.height - minOuter.height) > 1 else { return }
        let vis = (win.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var newX = round(cur.midX - minOuter.width / 2.0)
        var newY = round(cur.midY - minOuter.height / 2.0)
        newX = max(vis.minX + 12, min(vis.maxX - minOuter.width - 12, newX))
        newY = max(vis.minY + 12, min(vis.maxY - minOuter.height - 12, newY))
        win.setFrame(NSRect(origin: NSPoint(x: newX, y: newY), size: minOuter), display: true, animate: false)
    }
}

private struct MainWindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    final class Coordinator {
        weak var lastWindow: NSWindow?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let v = NSView(frame: .zero)
        DispatchQueue.main.async {
            if let win = v.window, context.coordinator.lastWindow !== win {
                context.coordinator.lastWindow = win
                onWindow(win)
            }
        }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let win = nsView.window, context.coordinator.lastWindow !== win else { return }
        context.coordinator.lastWindow = win
        DispatchQueue.main.async {
            onWindow(win)
        }
    }
}
