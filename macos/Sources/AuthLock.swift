// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import LocalAuthentication
import SwiftUI

/// Native Touch ID / Apple Watch / macOS password lock with 30-minute auto-lock,
/// zero idle CPU timer wakeups (single DispatchWorkItem), automatic lock on window close,
/// Mac sleep, or screen lock, and window re-activation.
final class AuthLockManager: ObservableObject {
    static let autoLockInterval: TimeInterval = 30 * 60 // 30 minutes

    @Published private(set) var protectionEnabled: Bool = true
    @Published private(set) var isUnlocked: Bool = false
    @Published private(set) var unlockExpiresAt: Date? = nil
    @Published private(set) var lastAuthError: String? = nil

    private var sessionUnlocked: Bool = false

    /// Hook called right BEFORE LAContext shows its sheet so the Touch ID prompt appears on the window's monitor.
    var onPrepareForAuth: (() -> Void)? = nil
    /// Hook called right AFTER LAContext finishes so windows stay front-and-center.
    var onBringWindowToFront: (() -> Void)? = nil
    /// Hook called whenever the session locks so open sheets/modals on protected tabs close immediately.
    var onDidLock: (() -> Void)? = nil

    private var isAuthenticating: Bool = false
    private var lockWorkItem: DispatchWorkItem?
    private var sleepObs: Any?
    private var screenLockObs: Any?

    init() {
        sleepObs = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.protectionEnabled else { return }
            self.lock()
        }
        screenLockObs = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.protectionEnabled else { return }
            self.lock()
        }
    }

    deinit {
        lockWorkItem?.cancel()
        if let o = sleepObs { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        if let o = screenLockObs { DistributedNotificationCenter.default().removeObserver(o) }
    }

    var remainingSeconds: Int {
        guard protectionEnabled, sessionUnlocked, let exp = unlockExpiresAt else { return 0 }
        return max(0, Int(ceil(exp.timeIntervalSinceNow)))
    }

    var formattedRemaining: String {
        let s = remainingSeconds
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    func setProtectionEnabled(_ enabled: Bool) {
        if enabled {
            protectionEnabled = true
            if !sessionUnlocked {
                lock()
            } else {
                isUnlocked = true
            }
        } else {
            lockWorkItem?.cancel()
            lockWorkItem = nil
            unlockExpiresAt = nil
            sessionUnlocked = false
            lastAuthError = nil
            protectionEnabled = false
            isUnlocked = true
        }
    }

    func verifyOwnerOnce(reason: String, completion: @escaping (Bool) -> Void) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.verifyOwnerOnce(reason: reason, completion: completion)
            }
            return
        }
        guard !isAuthenticating else {
            completion(false)
            return
        }
        isAuthenticating = true
        onPrepareForAuth?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            guard let self = self else { return }
            let ctx = LAContext()
            var err: NSError?
            let policy: LAPolicy = .deviceOwnerAuthentication
            guard ctx.canEvaluatePolicy(policy, error: &err) else {
                self.isAuthenticating = false
                self.lastAuthError = err?.localizedDescription
                self.restoreAppWindowFocus()
                completion(false)
                return
            }
            ctx.evaluatePolicy(policy, localizedReason: reason) { [weak self] ok, evalErr in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.isAuthenticating = false
                    if ok {
                        self.lastAuthError = nil
                    } else {
                        self.lastAuthError = evalErr?.localizedDescription
                    }
                    self.restoreAppWindowFocus()
                    completion(ok)
                }
            }
        }
    }

    func unlock(reason: String, completion: ((Bool) -> Void)? = nil) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.unlock(reason: reason, completion: completion)
            }
            return
        }
        if !protectionEnabled {
            isUnlocked = true
            completion?(true)
            return
        }
        if sessionUnlocked {
            extendSession()
            completion?(true)
            return
        }
        guard !isAuthenticating else {
            completion?(false)
            return
        }
        verifyOwnerOnce(reason: reason) { [weak self] ok in
            guard let self = self else { return }
            if ok {
                self.sessionUnlocked = true
                self.isUnlocked = true
                self.scheduleAutoLock()
            }
            completion?(ok)
        }
    }

    private func restoreAppWindowFocus() {
        onBringWindowToFront?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.onBringWindowToFront?()
        }
    }

    func extendSession() {
        guard protectionEnabled, sessionUnlocked else { return }
        scheduleAutoLock()
    }

    func lock() {
        lockWorkItem?.cancel()
        lockWorkItem = nil
        unlockExpiresAt = nil
        let wasUnlocked = sessionUnlocked
        sessionUnlocked = false
        if !protectionEnabled {
            isUnlocked = true
            return
        }
        isUnlocked = false
        if wasUnlocked {
            onDidLock?()
        }
    }

    private func scheduleAutoLock() {
        lockWorkItem?.cancel()
        let exp = Date().addingTimeInterval(Self.autoLockInterval)
        unlockExpiresAt = exp
        let item = DispatchWorkItem { [weak self] in
            self?.lock()
        }
        lockWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.autoLockInterval, execute: item)
    }
}

/// Centered empty state gate matching PrivacyLockGate (Apple Passwords / Peel style).
struct CenteredEmptyState<Action: View>: View {
    let systemImage: String
    let title: String
    let subtitle: String
    @ViewBuilder let action: () -> Action

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 48)
            ZStack {
                Circle()
                    .fill(.quaternary)
                    .frame(width: 56, height: 56)
                Image(systemName: systemImage)
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 6) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
            }
            action()
            Spacer(minLength: 48)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Wraps sensitive views (Credentials, Exceptions, Custom country sites) behind Touch ID / password.
struct PrivacyLockGate<Content: View>: View {
    @ObservedObject var auth: AuthLockManager
    let lang: AppLang
    let title: String
    let subtitle: String
    let content: () -> Content

    init(
        auth: AuthLockManager,
        lang: AppLang,
        title: String,
        subtitle: String,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.auth = auth
        self.lang = lang
        self.title = title
        self.subtitle = subtitle
        self.content = content
    }

    var body: some View {
        ZStack {
            if auth.isUnlocked {
                content()
                    .transition(.opacity)
            } else {
                CenteredEmptyState(systemImage: "touchid", title: title, subtitle: subtitle) {
                    Button(action: {
                        let reason = L(lang,
                                       "открыть защищённый раздел",
                                       "unlock protected section")
                        auth.unlock(reason: reason)
                    }) {
                        Text(L(lang, "Разблокировать", "Unlock"))
                            .padding(.horizontal, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    if let err = auth.lastAuthError, !err.isEmpty {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(StatusPalette.amber)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 380)
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: auth.isUnlocked)
    }
}
