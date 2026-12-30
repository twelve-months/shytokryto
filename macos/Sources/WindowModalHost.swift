// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import SwiftUI

final class ModalKeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Shared borderless modal sheet overlay window attached to the main window,
/// keeping unified resize/move tracking and guarded Esc dismissal.
struct WindowModalHost<Content: View>: NSViewRepresentable {
    let isPresented: Bool
    let resolvedAppearance: NSAppearance?
    let onDismiss: () -> Void
    let onTeardownCleanup: (() -> Void)?
    let content: () -> Content

    init(
        isPresented: Bool,
        resolvedAppearance: NSAppearance?,
        onDismiss: @escaping () -> Void,
        onTeardownCleanup: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.isPresented = isPresented
        self.resolvedAppearance = resolvedAppearance
        self.onDismiss = onDismiss
        self.onTeardownCleanup = onTeardownCleanup
        self.content = content
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSView {
        let v = NSView(frame: .zero)
        DispatchQueue.main.async {
            context.coordinator.sync(hostView: v, presented: context.coordinator.parent.isPresented)
        }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.parent = self
        if isPresented {
            DispatchQueue.main.async {
                context.coordinator.sync(hostView: nsView, presented: context.coordinator.parent.isPresented)
            }
        } else {
            context.coordinator.sync(hostView: nsView, presented: false)
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class Coordinator {
        var parent: WindowModalHost<Content>
        private var overlayWindow: NSWindow?
        private var resizeObserver: NSObjectProtocol?
        private var moveObserver: NSObjectProtocol?
        private var keyMonitor: Any?

        init(parent: WindowModalHost<Content>) {
            self.parent = parent
        }

        func sync(hostView: NSView, presented: Bool) {
            guard presented, let parentWin = hostView.window else {
                teardown()
                return
            }

            let root = parent.content()

            if let overlay = overlayWindow {
                let targetApp = parent.resolvedAppearance
                if overlay.appearance != targetApp { overlay.appearance = targetApp }
                overlay.setFrame(parentWin.frame, display: true)
                if let container = overlay.contentView,
                   let hv = container.subviews.first as? NSHostingView<Content> {
                    container.layer?.cornerRadius = resolvedWindowCornerRadius(parentWin)
                    hv.rootView = root
                }
                if overlay.parent !== parentWin {
                    parentWin.addChildWindow(overlay, ordered: .above)
                }
                if !overlay.isKeyWindow {
                    overlay.makeKeyAndOrderFront(nil)
                }
            } else {
                let overlay = ModalKeyWindow(
                    contentRect: parentWin.frame,
                    styleMask: [.borderless],
                    backing: .buffered,
                    defer: false
                )
                overlay.appearance = parent.resolvedAppearance
                overlay.isOpaque = false
                overlay.backgroundColor = .clear
                overlay.hasShadow = false
                overlay.isReleasedWhenClosed = false

                let container = NSView(frame: NSRect(origin: .zero, size: parentWin.frame.size))
                container.wantsLayer = true
                container.layer?.cornerCurve = .continuous
                container.layer?.cornerRadius = resolvedWindowCornerRadius(parentWin)
                container.layer?.masksToBounds = true
                container.autoresizingMask = [.width, .height]

                let hv = NSHostingView(rootView: root)
                hv.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(hv)
                NSLayoutConstraint.activate([
                    hv.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                    hv.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                    hv.topAnchor.constraint(equalTo: container.topAnchor),
                    hv.bottomAnchor.constraint(equalTo: container.bottomAnchor)
                ])

                overlay.contentView = container
                parentWin.addChildWindow(overlay, ordered: .above)
                overlay.makeKeyAndOrderFront(nil)
                self.overlayWindow = overlay

                resizeObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didResizeNotification,
                    object: parentWin,
                    queue: .main
                ) { [weak overlay, weak parentWin] _ in
                    guard let overlay = overlay, let parentWin = parentWin else { return }
                    overlay.setFrame(parentWin.frame, display: true)
                }

                moveObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didMoveNotification,
                    object: parentWin,
                    queue: .main
                ) { [weak overlay, weak parentWin] _ in
                    guard let overlay = overlay, let parentWin = parentWin else { return }
                    overlay.setFrame(parentWin.frame, display: false)
                }

                keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard event.keyCode == 53,
                          let overlay = self?.overlayWindow,
                          event.window === overlay else {
                        return event
                    }
                    if let tv = overlay.firstResponder as? NSTextView, tv.hasMarkedText() {
                        return event
                    }
                    if overlay.childWindows?.contains(where: { $0.isVisible }) == true {
                        return event
                    }
                    DispatchQueue.main.async {
                        self?.parent.onDismiss()
                    }
                    return nil
                }
            }
        }

        func teardown() {
            if let obs = resizeObserver {
                NotificationCenter.default.removeObserver(obs)
                resizeObserver = nil
            }
            if let obs = moveObserver {
                NotificationCenter.default.removeObserver(obs)
                moveObserver = nil
            }
            if let mon = keyMonitor {
                NSEvent.removeMonitor(mon)
                keyMonitor = nil
            }
            if let overlay = overlayWindow {
                let parentWin = overlay.parent
                parentWin?.removeChildWindow(overlay)
                overlay.orderOut(nil)
                overlay.close()
                overlayWindow = nil
                parentWin?.makeKeyAndOrderFront(nil)
                parent.onTeardownCleanup?()
            }
        }
    }
}
