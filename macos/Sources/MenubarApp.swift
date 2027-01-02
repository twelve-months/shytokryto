// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import Combine
import Darwin
import Network
import ServiceManagement
import SwiftUI
import UserNotifications

// MARK: - App State
final class AppState: ObservableObject {
    @Published var clashInstalled = false
    @Published var singBoxInstalled = false
    @Published var mihomoInstalled = false
    @Published var coreDaemonInstalled = false
    @Published var clashTunName = "" {
        didSet { scheduleRouteBannerSync() }
    }
    @Published var clashSettingsIssues: [String] = []
    @Published var yamlSyncState: YamlSyncState = .upToDate
    @Published var activeProfileUpdatedAt: Date? = nil
    @Published var yamlDefaultRoutes: [String: String] = [:]

    @Published var luluInstalled = false
    @Published var luluExtActive = false
    @Published var luluUiRunning = false
    @Published var luluPaused = false

    @Published var wdInstalled = false
    @Published var wdLegacy = false
    @Published var wdDisabled = false {
        didSet { scheduleRouteBannerSync() }
    }
    @Published var wdFrozen = false {
        didSet { scheduleRouteBannerSync() }
    }
    @Published var wdArmed = false

    @Published var captivePortalUntil: Date? = nil
    @Published var clockSkewSeconds: Int = 0
    @Published var hasPhysicalNetwork: Bool = true {
        didSet { scheduleRouteBannerSync() }
    }
    var wasVpnOnBeforeCaptive: Bool = false
    var isHandlingCaptiveExpiry: Bool = false
    var azChainAllCandidatesExhausted: Bool = false {
        didSet { scheduleRouteBannerSync() }
    }
    var lastAutoSubRefreshDate: Date? = nil
    var pathMonitor: NWPathMonitor? = nil
    var lastNetworkPathSignature: String = ""
    var wakeNeedsHeal: Bool = false
    @Published var routeBannerState: RouteBannerState = .hidden
    var openRoutePopoverIds: Set<String> = []
    var resolvedBannerClearWork: DispatchWorkItem? = nil
    var routeBannerSyncPending: Bool = false
    var isInitializingState: Bool = true
    var consecutiveProbeFailures: [String: Int] = [:]
    @Published var isSilentAutoHealing: Bool = false

    @Published var detectedBrowsers: [DetectedBrowser] = []
    @Published var webrtcProtectionEnabled = true
    @Published var tzExtStatus = ExtensionStatus()
    @Published var ubExtStatus = ExtensionStatus()
    @Published var rtcExtStatus = ExtensionStatus()

    @Published var categoryGroups: [ProxyGroupItem] = [] {
        didSet { scheduleRouteBannerSync() }
    }
    @Published var serverGroups: [ProxyGroupItem] = []
    @Published var vpsTargets: [String] = []
    @Published var proxyDelays: [String: Int] = [:] {
        didSet { scheduleRouteBannerSync() }
    }
    @Published var groupResolvedNow: [String: String] = [:]
    @Published var chainProxyDialers: [String: String] = [:]
    @Published var apiConnected = false {
        didSet { scheduleRouteBannerSync() }
    }
    @Published var lastPingDate: Date? = nil
    @Published var lang: AppLang = {
        let ud = UserDefaults.standard
        if let raw = ud.string(forKey: "shytokryto.lang") {
            if let l = AppLang(rawValue: raw) { return l }
            if raw == "az" {
                ud.set(AppLang.ru.rawValue, forKey: "shytokryto.lang")
            }
        }
        return .ru
    }()
    @Published var appearanceMode: AppAppearanceMode = {
        if let raw = UserDefaults.standard.string(forKey: "shytokryto.appearance"), let m = AppAppearanceMode(rawValue: raw) {
            return m
        }
        return .system
    }()
    @Published var presenceMode: AppPresenceMode = {
        if let raw = UserDefaults.standard.string(forKey: "shytokryto.presenceMode"), let m = AppPresenceMode(rawValue: raw) {
            return m
        }
        return .both
    }()
    @Published var menubarTintMode: MenubarTintMode = {
        if let raw = UserDefaults.standard.string(forKey: "shytokryto.menubarTintMode"), let m = MenubarTintMode(rawValue: raw) {
            return m
        }
        return .alwaysColored
    }()
    @Published var showOnboardingOverlay: Bool = {
        !UserDefaults.standard.bool(forKey: "shytokryto.hasCompletedOnboarding")
    }()
    @Published var subCachedNodeCount: Int = 0 {
        didSet { scheduleRouteBannerSync() }
    }
    @Published var subLastUpdatedDate: Date? = nil
    @Published var rulesLastUpdatedDate: Date? = nil
    @Published var subRefreshRunning: Bool = false
    @Published var subRefreshUsingCacheFallback: Bool = false {
        didSet { scheduleRouteBannerSync() }
    }
    @Published var subStatusById: [String: ProviderSubStatus] = [:]
    @Published var subTestResultsById: [UUID: SubscriptionTestResult] = [:]
    @Published var cliMcpStatus: CliInstallStatus? = nil
    @Published var isInstallingCli: Bool = false
    @Published var mcpBusyClientId: String? = nil
    @Published var pingOnRoutesOpen: Bool = UserDefaults.standard.bool(forKey: "shytokryto.pingOnRoutesOpen")
    @Published var autoPingEnabled: Bool = {
        if UserDefaults.standard.object(forKey: "shytokryto.autoPingEnabled.v2") == nil { return false }
        return UserDefaults.standard.bool(forKey: "shytokryto.autoPingEnabled.v2")
    }()
    @Published var autoPingInterval: Int = {
        let v = UserDefaults.standard.integer(forKey: "shytokryto.autoPingInterval")
        return [30, 60, 120, 300].contains(v) ? v : 60
    }()
    var lastTabOpenPingDate: Date? = nil
    @Published var autoFallbackEnabled: Bool = {
        if UserDefaults.standard.object(forKey: "shytokryto.autoFallbackEnabled") == nil { return true }
        return UserDefaults.standard.bool(forKey: "shytokryto.autoFallbackEnabled")
    }()
    @Published var proxyAzIpLock: Bool = {
        if UserDefaults.standard.object(forKey: "shytokryto.proxyAzIpLock") == nil { return true }
        return UserDefaults.standard.bool(forKey: "shytokryto.proxyAzIpLock")
    }() {
        didSet { scheduleRouteBannerSync() }
    }
    @Published var vpnFallbackToVps: Bool = {
        if let obj = UserDefaults.standard.object(forKey: "shytokryto.vpnFallbackToVps") as? Bool {
            return obj
        }
        if UserDefaults.standard.object(forKey: "shytokryto.chainFallbackToDirectAz") != nil {
            return UserDefaults.standard.bool(forKey: "shytokryto.chainFallbackToDirectAz")
        }
        return true
    }()
    var chainFallbackToDirectAz: Bool { vpnFallbackToVps }
    var vpnFallbackToAz: Bool { vpnFallbackToVps }

    @Published var autoRefreshSubEnabled: Bool = {
        if UserDefaults.standard.object(forKey: "shytokryto.autoRefreshSubEnabled") == nil { return true }
        return UserDefaults.standard.bool(forKey: "shytokryto.autoRefreshSubEnabled")
    }()
    @Published var desktopNotificationLevel: DesktopNotificationLevel = {
        let ud = UserDefaults.standard
        if let raw = ud.string(forKey: "shytokryto.desktopNotificationLevel"),
           let lvl = DesktopNotificationLevel(rawValue: raw) {
            return lvl
        }
        if ud.object(forKey: "shytokryto.desktopNotifications") != nil,
           ud.bool(forKey: "shytokryto.desktopNotifications") {
            return .important
        }
        return .off
    }()
    @Published var inAppToastLevel: InAppToastLevel = {
        if let raw = UserDefaults.standard.string(forKey: "shytokryto.inAppToastLevel"),
           let lvl = InAppToastLevel(rawValue: raw) {
            return lvl
        }
        return .all
    }()
    @Published var notificationAuthStatus: UNAuthorizationStatus = .notDetermined
    @Published var openWindowOnLaunch: Bool = false

    static var canUseUserNotificationCenter: Bool {
        !SecretsVault.isCliTestMode
            && Bundle.main.bundleURL.pathExtension == "app"
            && Bundle.main.bundleIdentifier != nil
    }
    var toastDismissWork: DispatchWorkItem? = nil
    @Published var recentEvents: [AppEventEntry] = []
    var wakeGraceUntil: Date = .distantPast
    var deliveredAlertIdsByCategory: [NotificationAlertCategory: [String]] = [:]
    var isWithinWakeGraceWindow: Bool { Date() < wakeGraceUntil }
    var lastSettingsFingerprint: String = ""
    @Published var launchAtLoginEnabled: Bool = (SMAppService.mainApp.status == .enabled)
    @Published var singBoxCurrentVersion: String = ""
    @Published var singBoxLatestVersion: String = ""
    @Published var singBoxUpdateAvailable: Bool = false
    @Published var mihomoCurrentVersion: String = ""
    @Published var mihomoLatestVersion: String = ""
    @Published var mihomoUpdateAvailable: Bool = false
    @Published var preFallbackOrigin: [String: String] = [:]
    @Published var fallbackInfo: [String: String] = [:]
    @Published var chainFailedNodes: Set<String> = []
    var fastAutoMembers: Set<String> = []
    var chainFailedTimestamps: [String: TimeInterval] = {
        let now = Date().timeIntervalSince1970
        let raw = (UserDefaults.standard.dictionary(forKey: "shytokryto.chainFailedMap") as? [String: TimeInterval]) ?? [:]
        let filtered = raw.filter { (now - $0.value) < 600 }
        return filtered.count >= 8 ? [:] : filtered
    }()
    var azCompatOrder: [String] = UserDefaults.standard.stringArray(forKey: "shytokryto.azCompatOrder") ?? []
    @Published var azHealing: Bool = false {
        didSet { scheduleRouteBannerSync() }
    }
    @Published var healingStage: String? = nil
    @Published var luluCurrentVersion: String = ""
    @Published var luluLatestVersion: String = ""
    @Published var luluUpdateAvailable: Bool = false
    @Published var brewUpdateLocked: Bool = false
    @Published var lastUpdateCheckDate: Date? = nil
    @Published var subTestRunning: Bool = false
    @Published var subTestOk: Bool? = nil
    @Published var subTestWarn: Bool = false
    @Published var subTestStatus: String = ""
    @Published var verifiedVpnSubUrl: String = ""
    var azHealInFlight: Bool = false
    var lastAzOptimizeDate: Date? = nil
    var lastAutoReelectDate: Date? = nil
    var lastChainGuardDate: Date? = nil
    var lastBgVpsHealthProbeDate: Date? = nil
    var lastRulesSyncAttemptDate: Date? = nil
    var lastAppUpdateCheckAttemptDate: Date? = nil
    @Published var isMainWindowVisible: Bool = false
    @Published var activeMainSection: AppSection = .routes
    var isRoutesTabVisible: Bool {
        isMainWindowVisible && activeMainSection == .routes && !showOnboardingOverlay
    }
    var recentMeasuredAt: [String: Date] = [:]
    var lastSniFallbackProbeAt: [String: Date] = [:]
    @Published var bgPingInFlight: Bool = false
    var isPingingRoutes: Bool {
        bgPingInFlight || isBusy("ping")
    }
    var lastFullPingDate: Date? = nil
    lazy var bgPingSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 4.5
        cfg.timeoutIntervalForResource = 5.5
        cfg.httpMaximumConnectionsPerHost = 8
        let q = OperationQueue()
        q.name = "shytokryto.ping.worker"
        q.qualityOfService = .utility
        q.maxConcurrentOperationCount = 8
        return URLSession(configuration: cfg, delegate: nil, delegateQueue: q)
    }()

    @Published var externalIp = ""
    @Published var externalIpError = false
    @Published var lanIp = ""
    var ipAutoWork: DispatchWorkItem?
    @Published var busyKeys: Set<String> = []
    @Published var engineLock: EngineLockState? = nil
    var engineLockWatchdog: DispatchWorkItem? = nil
    @Published var isMenuOpen = false
    @Published var toastText: String? = nil

    // Optimistic UI overrides so switches slide immediately on click without flickering
    @Published var pendingAllOn: Bool? = nil
    @Published var pendingClashOn: Bool? = nil
    @Published var pendingWdOn: Bool? = nil
    @Published var pendingWebrtc: Bool? = nil
    @Published var pendingBrowsers: [String: Bool] = [:]

    var onStatusUpdated: ((OverallHealth) -> Void)?
    var onOpenControlCenter: ((ControlCenterSection) -> Void)?
    var onPresenceModeChanged: (() -> Void)?
    var onReactiveDiagDirty: (([String]) -> Void)? = nil
    let authLock = AuthLockManager()
    let configStore = ConfigStore()
    let taskRunner = InAppTaskRunner()
    let browserTestServer = BrowserTestServer()
    let vpsMonitor = VPSMonitor()
    let appUpdater = AppUpdater()
    var didAutoMeasureDelays = false
    var isSystemSleeping = false
    var apiProbeMissCount: Int = 0
    let refreshQueue = DispatchQueue(label: "shytokryto.refresh.serial", qos: .utility)
    let desiredStateQueue = DispatchQueue(label: "shytokryto.desired.serial", qos: .userInitiated)
    let localApiSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 3.0
        cfg.timeoutIntervalForResource = 5.0
        cfg.httpMaximumConnectionsPerHost = 12
        cfg.waitsForConnectivity = false
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: cfg)
    }()
    var refreshGen: Int = 0
    var apiFetchGen: Int = 0
    var cancellables = Set<AnyCancellable>()

    static func detectSingBoxPathSync() -> String? {
        let fm = FileManager.default
        return ["/opt/homebrew/bin/sing-box", "/usr/local/bin/sing-box"].first { fm.isExecutableFile(atPath: $0) }
    }

    static func detectMihomoPathSync() -> String? {
        let fm = FileManager.default
        return ["/opt/homebrew/bin/mihomo", "/usr/local/bin/mihomo"].first { fm.isExecutableFile(atPath: $0) }
    }

    var activeEngineLabel: String {
        configStore.config.coreEngine == .singBox ? "sing-box" : "mihomo"
    }


    struct CachedControllerStamp: Equatable {
        let activeEngine: String
        let statusMtime: TimeInterval
        let sbMtime: TimeInterval
        let mhMtime: TimeInterval
        let secretInput: String
        let resultCtrl: String
        let resultSecret: String
    }

    struct CachedKsLegacyStamp {
        var mtime: TimeInterval = -1
        var size: Int64 = -1
        var isLegacy: Bool = true
    }

    let metaCacheLock = NSLock()
    var cachedController: CachedControllerStamp? = nil
    var cachedKsLegacy = CachedKsLegacyStamp()


    func notifyReactiveDiagDirty(_ ids: [String]) {
        let unique = Array(Set(ids))
        guard !unique.isEmpty else { return }
        let fire: () -> Void = { [weak self] in
            self?.onReactiveDiagDirty?(unique)
        }
        if Thread.isMainThread {
            fire()
        } else {
            DispatchQueue.main.async(execute: fire)
        }
    }

    func syncActiveProfileTogglesFromConfig() {
        let prof = configStore.config.activeProfile
        if autoFallbackEnabled != prof.autoFallback { autoFallbackEnabled = prof.autoFallback }
        if vpnFallbackToVps != prof.vpnFallbackToVps { vpnFallbackToVps = prof.vpnFallbackToVps }
        if proxyAzIpLock != prof.strictVpsIpLock { proxyAzIpLock = prof.strictVpsIpLock }
        let wantAuth = configStore.config.requireBiometricAuth
        if authLock.protectionEnabled != wantAuth {
            authLock.setProtectionEnabled(wantAuth)
        }
        let ud = UserDefaults.standard
        ud.set(autoFallbackEnabled, forKey: "shytokryto.autoFallbackEnabled")
        ud.set(vpnFallbackToVps, forKey: "shytokryto.vpnFallbackToVps")
        ud.set(vpnFallbackToVps, forKey: "shytokryto.chainFallbackToDirectAz")
        ud.set(vpnFallbackToVps, forKey: "shytokryto.vpnFallbackToAz")
        ud.set(proxyAzIpLock, forKey: "shytokryto.proxyAzIpLock")
    }

    func resetStaleFallbackState() {
        let work = { [weak self] in
            guard let self = self else { return }
            self.preFallbackOrigin.removeAll()
            self.fallbackInfo.removeAll()
            self.azChainAllCandidatesExhausted = false
            self.consecutiveProbeFailures.removeAll()
            self.lastSniFallbackProbeAt.removeAll()
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    init() {
        defer { self.isInitializingState = false }
        self.chainFailedNodes = Set(self.chainFailedTimestamps.keys)
        SecretsVault.hardenSupportPermissions()
        self.authLock.setProtectionEnabled(configStore.config.requireBiometricAuth)

        let fm = FileManager.default
        let ud = UserDefaults.standard
        if let udOpen = ud.object(forKey: "shytokryto.openWindowOnLaunch") as? Bool {
            self.openWindowOnLaunch = udOpen
        } else {
            self.openWindowOnLaunch = configStore.config.openWindowOnLaunch
        }
        let sbInst = (Self.detectSingBoxPathSync() != nil)
        let mhInst = (Self.detectMihomoPathSync() != nil)
        self.singBoxInstalled = sbInst
        self.mihomoInstalled = mhInst
        self.coreDaemonInstalled = Self.isCoreDaemonReadySync()
        self.clashInstalled = (configStore.config.coreEngine == .singBox) ? sbInst : mhInst
        self.syncActiveProfileTogglesFromConfig()
        self.clashTunName = self.detectTunSync()

        let ksNewInst = fm.fileExists(atPath: KS_PLIST)
        let ksOldInst = fm.fileExists(atPath: KS_OLD_PLIST)
        self.wdInstalled = ksNewInst || ksOldInst
        if self.wdInstalled {
            self.wdDisabled = ksNewInst ? fm.fileExists(atPath: KS_DIS) : fm.fileExists(atPath: KS_OLD_DIS)
            self.wdFrozen = ksNewInst ? fm.fileExists(atPath: KS_FRZ) : fm.fileExists(atPath: KS_OLD_FRZ)
            self.wdArmed = ksNewInst ? fm.fileExists(atPath: KS_ARM) : fm.fileExists(atPath: KS_OLD_ARM)
        }

        let luluInst = (self.detectLuluAppPathSync() != nil)
        self.luluInstalled = luluInst
        if luluInst {
            self.luluPaused = self.detectLuluPausedSync()
            self.luluExtActive = ud.bool(forKey: "shytokryto.lastLuluExtActive")
        }

        self.lanIp = self.detectLanIpSync()
        if !self.clashTunName.isEmpty, let cachedIp = ud.string(forKey: "shytokryto.lastExternalIp"), !cachedIp.isEmpty {
            self.externalIp = cachedIp
        }

        self.syncProviderStatsFromDisk()
        if let cacheMtime = (try? fm.attributesOfItem(atPath: configStore.providerCacheUrl.path)[.modificationDate]) as? Date {
            self.lastAutoSubRefreshDate = cacheMtime
        } else {
            self.lastAutoSubRefreshDate = self.subLastUpdatedDate
        }
        self.refreshRulesLastUpdatedDate()
        if self.subCachedNodeCount > 0 && configStore.config.hasValidVpnUrlFormat {
            self.verifiedVpnSubUrl = configStore.config.vpnSubUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        self.loadPersistedDepUpdateStatus()
        guard !SecretsVault.isCliTestMode && SecretsVault.sandboxRootUrl == nil else {
            return
        }
        Self.syncBundledCliScriptsIfNeeded()
        self.refreshCliAndMcpStatus()

        let vpsDirtyIds = ["vps_ports", "vps_sni", "vps_ssh", "vps_remote_profile", "vps_configured"]
        vpsMonitor.$isUpdatingStack
            .dropFirst()
            .removeDuplicates()
            .filter { !$0 }
            .sink { [weak self] _ in
                self?.notifyReactiveDiagDirty(vpsDirtyIds)
            }
            .store(in: &cancellables)
        vpsMonitor.$isRebootingVPS
            .dropFirst()
            .removeDuplicates()
            .filter { !$0 }
            .sink { [weak self] _ in
                self?.notifyReactiveDiagDirty(vpsDirtyIds)
            }
            .store(in: &cancellables)
        vpsMonitor.$isSyncingKeys
            .dropFirst()
            .removeDuplicates()
            .filter { !$0 }
            .sink { [weak self] _ in
                self?.notifyReactiveDiagDirty(vpsDirtyIds)
            }
            .store(in: &cancellables)

        let wsnc = NSWorkspace.shared.notificationCenter
        wsnc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.isSystemSleeping = true
        }
        wsnc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.armWakeGraceWindow(seconds: 20.0)
            self.isSystemSleeping = false
            self.wakeNeedsHeal = true
            self.bgPingSession.reset {}
            DispatchQueue.global(qos: .utility).async {
                let t = Process()
                t.executableURL = URL(fileURLWithPath: "/usr/bin/dscacheutil")
                t.arguments = ["-flushcache"]
                t.standardOutput = FileHandle.nullDevice
                t.standardError = FileHandle.nullDevice
                try? t.run()
                t.waitUntilExit()
            }
            for delay in [0.4, 2.0, 6.0, 12.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self = self, !self.isSystemSleeping, !self.isEngineLocked else { return }
                    self.refreshLight(force: true)
                    if delay == 0.4 && self.clashConnected {
                        self.scheduleAutoIpRefresh(delay: 0.2)
                    } else if (delay == 2.0 || (delay == 6.0 && self.wakeNeedsHeal)) && self.autoFallbackEnabled && self.clashConnected && self.hasPhysicalNetwork {
                        self.wakeNeedsHeal = false
                        self.healNow(silent: true)
                    } else if self.clashConnected {
                        self.scheduleAutoIpRefresh(delay: 0.5)
                    }
                }
            }
        }

        let nw = NWPathMonitor()
        self.pathMonitor = nw
        nw.pathUpdateHandler = { [weak self] path in
            let physIfaces = path.availableInterfaces.filter {
                $0.type == .wifi || $0.type == .wiredEthernet || $0.type == .cellular
            }
            let hasPhys = !physIfaces.isEmpty
            let gwSig = path.gateways.map { String(describing: $0) }.sorted().joined(separator: ",")
            let baseSig = "\(String(describing: path.status))-\(hasPhys ? "up" : "down")-\(physIfaces.map(\.name).joined(separator: ","))-\(gwSig)"
            DispatchQueue.main.async {
                guard let self = self, !self.isSystemSleeping else { return }
                let curLan = self.detectLanIpSync()
                let sig = "\(baseSig)-\(curLan)"
                let wasUp = self.hasPhysicalNetwork
                self.hasPhysicalNetwork = hasPhys
                if self.lastNetworkPathSignature.isEmpty {
                    self.lastNetworkPathSignature = sig
                    if !hasPhys {
                        self.externalIp = ""
                        self.externalIpError = false
                    }
                    self.onStatusUpdated?(self.overallHealth)
                    return
                }
                guard self.lastNetworkPathSignature != sig else { return }
                self.lastNetworkPathSignature = sig
                self.lanIp = curLan
                if !hasPhys {
                    self.ipAutoWork?.cancel()
                    self.externalIp = ""
                    self.externalIpError = false
                    self.onStatusUpdated?(self.overallHealth)
                } else {
                    self.refreshAfterNetworkReturn(wasCompletelyDown: !wasUp)
                }
            }
        }
        nw.start(queue: DispatchQueue(label: "shytokryto.nwpath", qos: .utility))

        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("local.shytokryto.settingsChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reloadSettingsFromDefaults()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
            guard let self = self else { return }
            self.vpsMonitor.autoSyncSubgenIfOutdated(configStore: self.configStore)
        }
    }

    private static func computeSettingsReloadFingerprint(configStore: ConfigStore) -> String {
        let fm = FileManager.default
        let ud = UserDefaults.standard
        let fileTag: (URL) -> String = { url in
            guard let attrs = try? fm.attributesOfItem(atPath: url.path) else { return "0:0" }
            let sz = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let mt = Int(((attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) * 1000.0)
            return "\(mt):\(sz)"
        }
        let udParts = [
            ud.string(forKey: "shytokryto.lang") ?? "",
            ud.string(forKey: "shytokryto.appearance") ?? "",
            ud.string(forKey: "shytokryto.presenceMode") ?? "",
            ud.string(forKey: "shytokryto.menubarTintMode") ?? "",
            ud.object(forKey: "shytokryto.openWindowOnLaunch").map { "\($0)" } ?? "",
            ud.object(forKey: "shytokryto.pingOnRoutesOpen").map { "\($0)" } ?? "",
            ud.object(forKey: "shytokryto.autoPingEnabled.v2").map { "\($0)" } ?? "",
            "\(ud.integer(forKey: "shytokryto.autoPingInterval"))",
            ud.object(forKey: "shytokryto.autoRefreshSubEnabled").map { "\($0)" } ?? "",
            ud.string(forKey: "shytokryto.desktopNotificationLevel") ?? "",
            ud.string(forKey: "shytokryto.inAppToastLevel") ?? "",
        ].joined(separator: "|")
        let filesTag = [
            configStore.stateFileUrl,
            configStore.providerStatusUrl,
            configStore.rulesStatusUrl,
            SUPPORT_DIR.appendingPathComponent("dep_updates_status.json"),
            SUPPORT_DIR.appendingPathComponent("vps_health.json"),
        ].map(fileTag).joined(separator: ",")
        return "\(udParts)#\(filesTag)"
    }

    func reloadSettingsFromDefaults(force: Bool = false) {
        let ud = UserDefaults.standard
        ud.synchronize()
        let curFp = Self.computeSettingsReloadFingerprint(configStore: configStore)
        let fpChanged = force || lastSettingsFingerprint.isEmpty || curFp != lastSettingsFingerprint
        if fpChanged {
            lastSettingsFingerprint = curFp
            SecretsVault.hardenSupportPermissions()
            let prevActiveProfileId = configStore.config.activeProfileId
            configStore.load()
            if configStore.config.activeProfileId != prevActiveProfileId {
                resetStaleFallbackState()
            }
            authLock.setProtectionEnabled(configStore.config.requireBiometricAuth)
            syncActiveProfileTogglesFromConfig()

            if let raw = ud.string(forKey: "shytokryto.lang") {
                let nextLang = AppLang(rawValue: raw) ?? .ru
                if raw == "az" {
                    ud.set(nextLang.rawValue, forKey: "shytokryto.lang")
                }
                if nextLang != lang {
                    lang = nextLang
                }
            }
            if let rawApp = ud.string(forKey: "shytokryto.appearance"), let m = AppAppearanceMode(rawValue: rawApp), m != appearanceMode {
                appearanceMode = m
                applyAppearance()
            }
            if let rawPres = ud.string(forKey: "shytokryto.presenceMode"), let pm = AppPresenceMode(rawValue: rawPres), pm != presenceMode {
                presenceMode = pm
                onPresenceModeChanged?()
            }
            if let rawTint = ud.string(forKey: "shytokryto.menubarTintMode"), let tm = MenubarTintMode(rawValue: rawTint), tm != menubarTintMode {
                menubarTintMode = tm
                onStatusUpdated?(overallHealth)
            }
            if let udOpen = ud.object(forKey: "shytokryto.openWindowOnLaunch") as? Bool {
                openWindowOnLaunch = udOpen
            } else {
                openWindowOnLaunch = configStore.config.openWindowOnLaunch
            }
            if ud.object(forKey: "shytokryto.pingOnRoutesOpen") != nil {
                pingOnRoutesOpen = ud.bool(forKey: "shytokryto.pingOnRoutesOpen")
            }
            if ud.object(forKey: "shytokryto.autoPingEnabled.v2") != nil {
                autoPingEnabled = ud.bool(forKey: "shytokryto.autoPingEnabled.v2")
            }
            let iv = ud.integer(forKey: "shytokryto.autoPingInterval")
            if [30, 60, 120, 300].contains(iv) {
                autoPingInterval = iv
            }
            if ud.object(forKey: "shytokryto.autoRefreshSubEnabled") != nil {
                autoRefreshSubEnabled = ud.bool(forKey: "shytokryto.autoRefreshSubEnabled")
            }
            if let rawDn = ud.string(forKey: "shytokryto.desktopNotificationLevel"), let lvl = DesktopNotificationLevel(rawValue: rawDn) {
                desktopNotificationLevel = lvl
            } else if ud.object(forKey: "shytokryto.desktopNotifications") != nil {
                desktopNotificationLevel = ud.bool(forKey: "shytokryto.desktopNotifications") ? .important : .off
            }
            if Self.canUseUserNotificationCenter {
                refreshNotificationAuthStatus { [weak self] st in
                    guard let self = self else { return }
                    if self.desktopNotificationLevel != .off && st == .notDetermined {
                        self.setDesktopNotificationLevel(self.desktopNotificationLevel, silent: true)
                    }
                }
            }
            if let rawIn = ud.string(forKey: "shytokryto.inAppToastLevel"), let inLvl = InAppToastLevel(rawValue: rawIn) {
                inAppToastLevel = inLvl
            }
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            syncProviderStatsFromDisk()
            refreshRulesLastUpdatedDate()
            loadPersistedDepUpdateStatus()
            vpsMonitor.reloadHealthFromDisk()
        }
        refreshCliAndMcpStatus()
        refreshAll()
        notifyStatusIcon()
    }

    func loadPersistedDepUpdateStatus() {
        let ud = UserDefaults.standard
        let savedTs = ud.double(forKey: "shytokryto.lastDepUpdateCheckAt")
        if savedTs > 0 && lastUpdateCheckDate == nil {
            lastUpdateCheckDate = Date(timeIntervalSince1970: savedTs)
        }
        let statusUrl = SUPPORT_DIR.appendingPathComponent("dep_updates_status.json")
        guard let data = try? Data(contentsOf: statusUrl),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let ts = root["checkedAt"] as? Double, ts > 0 {
            let dt = Date(timeIntervalSince1970: ts)
            if lastUpdateCheckDate == nil || dt > (lastUpdateCheckDate ?? .distantPast) {
                lastUpdateCheckDate = dt
            }
        } else if let tsInt = root["checkedAt"] as? Int, tsInt > 0 {
            let dt = Date(timeIntervalSince1970: TimeInterval(tsInt))
            if lastUpdateCheckDate == nil || dt > (lastUpdateCheckDate ?? .distantPast) {
                lastUpdateCheckDate = dt
            }
        }
        if let deps = root["dependencies"] as? [String: [String: Any]] {
            if let sb = deps["sing-box"] {
                if let c = sb["current"] as? String, !c.isEmpty { singBoxCurrentVersion = c }
                if let l = sb["latest"] as? String, !l.isEmpty { singBoxLatestVersion = l }
                singBoxUpdateAvailable = (sb["update_available"] as? Bool) ?? false
            }
            if let mh = deps["mihomo"] {
                if let c = mh["current"] as? String, !c.isEmpty { mihomoCurrentVersion = c }
                if let l = mh["latest"] as? String, !l.isEmpty { mihomoLatestVersion = l }
                mihomoUpdateAvailable = (mh["update_available"] as? Bool) ?? false
            }
            if let lu = deps["lulu"] {
                if let c = lu["current"] as? String, !c.isEmpty { luluCurrentVersion = c }
                if let l = lu["latest"] as? String, !l.isEmpty { luluLatestVersion = l }
                luluUpdateAvailable = (lu["update_available"] as? Bool) ?? false
            }
        }
        if let locks = root["locks"] as? [String: Any], let b = locks["brew_locked"] as? Bool {
            brewUpdateLocked = b
        }
    }

    func notifyStatusIcon() {
        if Thread.isMainThread {
            onStatusUpdated?(overallHealth)
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.onStatusUpdated?(self.overallHealth)
            }
        }
    }

    func setHealingStage(_ stage: String?) {
        let apply = {
            if self.healingStage != stage {
                self.healingStage = stage
            }
            self.onStatusUpdated?(self.overallHealth)
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    var clashConnected: Bool { !clashTunName.isEmpty }
    var effectiveClashOn: Bool { pendingClashOn ?? clashConnected }
    var effectiveWdOn: Bool { pendingWdOn ?? !wdDisabled }
    var ksActive: Bool { wdInstalled && (effectiveWdOn || wdFrozen) }
    var effectiveWebrtc: Bool { pendingWebrtc ?? webrtcProtectionEnabled }

    func effectiveBrowserConfigured(_ br: DetectedBrowser) -> Bool {
        pendingBrowsers[br.id] ?? br.configured
    }

    var vpsCountryCode: String {
        let cc = configStore.config.vpsCountryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return (cc.count == 2 && cc.allSatisfy({ $0.isLetter })) ? cc : "DE"
    }

    var vpsCountryName: String {
        countryDisplayName(for: vpsCountryCode)
    }

    func countryDisplayName(for code: String) -> String {
        let norm = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if norm.isEmpty || norm == "NONE" {
            return tr("Выключена", "Off · None")
        }
        switch norm {
        case "US":
            return tr("США", "USA")
        case "AE":
            return tr("ОАЭ", "UAE")
        case "GB", "UK":
            return tr("Великобритания", "UK")
        case "RU":
            return tr("Россия", "Russia")
        case "BY":
            return tr("Беларусь", "Belarus")
        case "AZ":
            return tr("Азербайджан", "Azerbaijan")
        case "CN":
            return tr("Китай", "China")
        case "IR":
            return tr("Иран", "Iran")
        default:
            break
        }
        if let loc = Locale(identifier: lang.rawValue).localizedString(forRegionCode: norm), !loc.isEmpty {
            return loc
        }
        return norm
    }

    func stripLeadingEmojis(_ raw: String) -> String {
        var scalars = Substring.UnicodeScalarView(raw.unicodeScalars)
        while let first = scalars.first {
            let v = first.value
            let isFlag = (v >= 0x1F1E6 && v <= 0x1F1FF)
            let isMiscEmoji = (v >= 0x1F300 && v <= 0x1FAFF) || (v >= 0x2600 && v <= 0x27BF) || v == 0xFE0F || v == 0x200D
            if isFlag || isMiscEmoji || first == " " {
                scalars = scalars.dropFirst()
            } else {
                break
            }
        }
        let cleaned = String(scalars).trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? raw : cleaned
    }

    var vpsPrimaryTransportLabel: String {
        if configStore.config.coreEngine == .singBox {
            return "Vision"
        }
        return configStore.config.transport.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "xhttp"
            ? "Vision"
            : "XHTTP"
    }

    func localizedGroupName(_ raw: String) -> String {
        switch raw {
        case "🌍 Мир": return tr("Весь мир", "World")
        case "🇷🇺 РФ": return countryDisplayName(for: "RU")
        case "🇧🇾 РБ": return countryDisplayName(for: "BY")
        case "🇦🇿 АЗ": return countryDisplayName(for: "AZ")
        case "🎮 Игры": return tr("Игры", "Games")
        case "📞 Звонки": return tr("Звонки", "Calls")
        case "🔔 Push": return "Push"
        case "🧲 Торренты": return tr("Торренты", "Torrents")
        case "⭐ Исключения": return tr("Другие правила", "Other Rules")
        case "VPN Авто": return tr("VPN Авто", "VPN Auto")
        case "VPN Быстрый Авто": return tr("VPN Быстрый Авто", "VPN Fast Auto")
        case "VPN Резерв Авто": return tr("VPN Резерв Авто", "VPN Reserve Auto")
        case "VPN (БС) Авто": return tr("VPN (БС) Авто", "VPN (WL) Auto")
        case "VPN Белые списки Авто": return tr("VPN (БС) Авто", "VPN (WL) Auto")
        case "VPN Авто (VPS)": return tr("VPN Авто (VPS \(vpsCountryCode))", "VPN Auto (VPS \(vpsCountryCode))")
        case "VPN (БС) Авто → VPS": return tr("VPN (БС) Авто → VPS \(vpsCountryCode) · \(vpsPrimaryTransportLabel)", "VPN (WL) Auto → VPS \(vpsCountryCode) · \(vpsPrimaryTransportLabel)")
        case "VPN (БС) → VPS": return tr("VPN (БС) Авто → VPS \(vpsCountryCode) · \(vpsPrimaryTransportLabel)", "VPN (WL) Auto → VPS \(vpsCountryCode) · \(vpsPrimaryTransportLabel)")
        case "VPN Ручной": return tr("VPN Ручной", "VPN Manual")
        case "VPN Игры": return tr("VPN Игры", "VPN Games")
        case "VPN Игры Авто": return tr("VPN Игры Авто", "VPN Games Auto")
        case "VPN Торренты": return tr("VPN Торренты", "VPN Torrents")
        case "VPN Торренты Авто": return tr("VPN Торренты Авто", "VPN Torrents Auto")
        case "REJECT": return tr("Заблокировать (REJECT)", "Block (REJECT)")
        case "VPN РФ": return tr("VPN Россия", "VPN Russia")
        case "VPN РФ Авто": return tr("VPN Россия Авто", "VPN Russia Auto")
        case "VPN РБ": return tr("VPN Беларусь", "VPN Belarus")
        case "VPN РБ Авто": return tr("VPN Беларусь Авто", "VPN Belarus Auto")
        case "VPN АЗ": return tr("VPN Азербайджан", "VPN Azerbaijan")
        case "VPN АЗ Авто": return tr("VPN Азербайджан Авто", "VPN Azerbaijan Auto")
        case "VPN Авто → VPS":
            return tr("VPN Авто → VPS \(vpsCountryCode) · \(vpsPrimaryTransportLabel)", "VPN Auto → VPS \(vpsCountryCode) · \(vpsPrimaryTransportLabel)")
        case "VPN Ручной → VPS":
            return tr("VPN Ручной → VPS \(vpsCountryCode) · \(vpsPrimaryTransportLabel)", "VPN Manual → VPS \(vpsCountryCode) · \(vpsPrimaryTransportLabel)")
        case "VPS": return "VPS \(vpsCountryCode) · \(vpsPrimaryTransportLabel)"
        case "VPS · Основной": return tr("VPS \(vpsCountryCode) · Основной", "VPS \(vpsCountryCode) · Primary")
        case "VPS (Fallback SNI)": return "VPS \(vpsCountryCode) · Fallback SNI"
        case "VPS (Hysteria2)": return "VPS \(vpsCountryCode) · Hysteria2"
        case "VPS (Звонки)": return tr("VPS \(vpsCountryCode) · Звонки Авто", "VPS \(vpsCountryCode) · Calls Auto")
        case "Звонки Авто": return tr("Звонки Авто", "Calls Auto")
        case "Звонки (БС)": return tr("Звонки (БС)", "Calls (WL)")
        default: return stripLeadingEmojis(raw)
        }
    }

    var isEngineLocked: Bool { engineLock != nil }

    func scheduleEngineLockWatchdog(id: UUID, timeout: TimeInterval) {
        engineLockWatchdog?.cancel()
        let wd = DispatchWorkItem { [weak self] in
            guard let self = self, self.engineLock?.id == id else { return }
            self.engineLock = nil
            self.showToast(self.tr("Операция заняла слишком много времени — блокировка снята", "Operation timed out — lock released"))
            self.refreshAll()
        }
        engineLockWatchdog = wd
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: wd)
    }

    func beginEngineLock(title: String, stage: String, icon: String = "shield.lefthalf.filled", timeout: TimeInterval = 35.0) -> UUID {
        let id = UUID()
        let state = EngineLockState(id: id, title: title, stage: stage, icon: icon)
        let work = { [weak self] in
            guard let self = self else { return }
            self.engineLock = state
            self.scheduleEngineLockWatchdog(id: id, timeout: timeout)
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
        return id
    }

    func extendEngineLock(_ id: UUID, timeout: TimeInterval = 180.0) {
        let work = { [weak self] in
            guard let self = self, self.engineLock?.id == id else { return }
            self.scheduleEngineLockWatchdog(id: id, timeout: timeout)
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    func updateEngineStage(_ id: UUID, _ stage: String) {
        let work = { [weak self] in
            guard let self = self, var cur = self.engineLock, cur.id == id else { return }
            cur.stage = stage
            self.engineLock = cur
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    func updateEngineSteps(_ id: UUID, stage: String, steps: [EngineLockStep]) {
        let work = { [weak self] in
            guard let self = self, var cur = self.engineLock, cur.id == id else { return }
            cur.stage = stage
            cur.steps = steps
            self.engineLock = cur
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    func endEngineLock(_ id: UUID) {
        let work = { [weak self] in
            guard let self = self, self.engineLock?.id == id else { return }
            self.engineLockWatchdog?.cancel()
            self.engineLockWatchdog = nil
            self.engineLock = nil
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    func isBusy(_ key: String) -> Bool { busyKeys.contains(key) }

    func beginBusy(_ key: String) {
        if Thread.isMainThread {
            self.busyKeys.insert(key)
        } else {
            DispatchQueue.main.async { self.busyKeys.insert(key) }
        }
    }

    func endBusy(_ key: String) {
        if Thread.isMainThread {
            self.busyKeys.remove(key)
        } else {
            DispatchQueue.main.async { self.busyKeys.remove(key) }
        }
    }

    var routesLocked: Bool {
        isBusy("heal") || azHealing || isEngineLocked
    }

    var hasCriticalRouteIssue: Bool {
        guard apiConnected, clashConnected else { return false }
        if proxyDelays["DIRECT"] == -1 { return false }
        for cat in categoryGroups {
            if cat.now == "DIRECT" || cat.now == "REJECT" { continue }
            if resolvedDelay(for: cat.now) == -1 { return true }
        }
        return false
    }

    var singBoxUpdateSubtitle: String {
        if !singBoxInstalled { return tr("Не установлен — опциональное ядро (нажми «Установить»)", "Not installed — optional engine (click Install)") }
        let cur = singBoxCurrentVersion.isEmpty ? "—" : "v\(singBoxCurrentVersion)"
        if singBoxUpdateAvailable && !singBoxLatestVersion.isEmpty {
            return tr("Доступна v\(singBoxLatestVersion) (сейчас \(cur))", "v\(singBoxLatestVersion) available (current \(cur))")
        }
        if !singBoxLatestVersion.isEmpty {
            return tr("Актуальна (\(cur))", "Up to date (\(cur))")
        }
        return tr("Установлена \(cur) · резервное ядро", "Installed \(cur) · backup engine")
    }

    var mihomoUpdateSubtitle: String {
        if !mihomoInstalled { return tr("Не установлен — нажми «Установить» (работает и без Homebrew)", "Not installed — click Install (works with or without Homebrew)") }
        let cur = mihomoCurrentVersion.isEmpty ? "—" : "v\(mihomoCurrentVersion)"
        if mihomoUpdateAvailable && !mihomoLatestVersion.isEmpty {
            return tr("Доступна v\(mihomoLatestVersion) (сейчас \(cur))", "v\(mihomoLatestVersion) available (current \(cur))")
        }
        if !mihomoLatestVersion.isEmpty {
            return tr("Актуальна (\(cur))", "Up to date (\(cur))")
        }
        return tr("Установлена \(cur) · основное ядро", "Installed \(cur) · primary engine")
    }

    var luluUpdateSubtitle: String {
        if !luluInstalled { return tr("Не установлен — рекомендуемый 2-й слой (нажми «Установить»)", "Not installed — recommended 2nd layer (click Install)") }
        let cur = luluCurrentVersion.isEmpty ? "—" : "v\(luluCurrentVersion)"
        let lockTag = brewUpdateLocked
            ? tr(" · brew заблокирован", " · brew locked")
            : tr(" · brew не заблокирован", " · brew unlocked")
        if luluUpdateAvailable && !luluLatestVersion.isEmpty {
            return tr("Доступна v\(luluLatestVersion) (сейчас \(cur))", "v\(luluLatestVersion) available (current \(cur))")
        }
        if !luluLatestVersion.isEmpty {
            return tr("Актуальна (\(cur))", "Up to date (\(cur))") + lockTag
        }
        return tr("Установлена \(cur) · нажми «Проверить»", "Installed \(cur) · click Check")
    }

    func checkDependencyUpdates(silent: Bool = false, force: Bool = false) {
        if isBusy("dep_check") { return }
        let hasPendingDepUpdates = singBoxUpdateAvailable || mihomoUpdateAvailable || luluUpdateAvailable
        let minSilentInterval: TimeInterval = hasPendingDepUpdates ? 900 : 21600
        if silent && !force, let last = lastUpdateCheckDate, Date().timeIntervalSince(last) < minSilentInterval { return }
        beginBusy("dep_check")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let cliPaths = [
                SUPPORT_DIR.appendingPathComponent("cli.py").path,
                WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/cli/shytokryto.py")
            ].filter { !$0.isEmpty }
            guard let cli = cliPaths.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
                DispatchQueue.main.async { self.endBusy("dep_check") }
                return
            }
            let (rc, out) = runExec(resolvePython3Path(), [cli, "updates", "--json"], env: self.cliExecEnv(), mergeStderr: false)
            var sbCur = ""; var sbLat = ""; var sbUpd = false
            var mhCur = ""; var mhLat = ""; var mhUpd = false
            var lCur = ""; var lLat = ""; var lUpd = false
            var bLock = false
            if rc == 0, let data = out.data(using: .utf8),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let deps = root["dependencies"] as? [String: [String: Any]] {
                    if let sb = deps["sing-box"] {
                        sbCur = (sb["current"] as? String) ?? ""
                        sbLat = (sb["latest"] as? String) ?? ""
                        sbUpd = (sb["update_available"] as? Bool) ?? false
                    }
                    if let mh = deps["mihomo"] {
                        mhCur = (mh["current"] as? String) ?? ""
                        mhLat = (mh["latest"] as? String) ?? ""
                        mhUpd = (mh["update_available"] as? Bool) ?? false
                    }
                    if let l = deps["lulu"] {
                        lCur = (l["current"] as? String) ?? ""
                        lLat = (l["latest"] as? String) ?? ""
                        lUpd = (l["update_available"] as? Bool) ?? false
                    }
                }
                if let locks = root["locks"] as? [String: Any] {
                    bLock = (locks["brew_locked"] as? Bool) ?? false
                }
            }
            DispatchQueue.main.async {
                if !sbCur.isEmpty { self.singBoxCurrentVersion = sbCur }
                if !sbLat.isEmpty { self.singBoxLatestVersion = sbLat }
                self.singBoxUpdateAvailable = sbUpd
                if !mhCur.isEmpty { self.mihomoCurrentVersion = mhCur }
                if !mhLat.isEmpty { self.mihomoLatestVersion = mhLat }
                self.mihomoUpdateAvailable = mhUpd
                if !lCur.isEmpty { self.luluCurrentVersion = lCur }
                if !lLat.isEmpty { self.luluLatestVersion = lLat }
                self.luluUpdateAvailable = lUpd
                self.brewUpdateLocked = bLock
                let now = Date()
                self.lastUpdateCheckDate = now
                UserDefaults.standard.set(now.timeIntervalSince1970, forKey: "shytokryto.lastDepUpdateCheckAt")
                self.endBusy("dep_check")
                self.notifyStatusIcon()
                if !silent {
                    if sbUpd || mhUpd || lUpd {
                        self.showToast(self.tr("Найдены обновления компонентов", "Component updates available"))
                    } else if !sbLat.isEmpty || !mhLat.isEmpty || !lLat.isEmpty {
                        self.showToast(self.tr("Все компоненты актуальны", "All components are up to date"))
                    } else {
                        self.showToast(self.tr("Не удалось проверить GitHub", "Failed to check GitHub"))
                    }
                }
            }
        }
    }

    func openControlCenter(_ section: ControlCenterSection = .routes) {
        onOpenControlCenter?(section)
    }

    func updateDependencyInApp(_ token: String, openSettings: Bool = true, completion: ((Bool) -> Void)? = nil) {
        guard !isEngineLocked, !isBusy("dep_update"), !taskRunner.isRunning else {
            DispatchQueue.main.async { completion?(false) }
            return
        }
        beginBusy("dep_update")
        if openSettings {
            openControlCenter(.settings)
        }
        let fm = FileManager.default
        let supportCli = SUPPORT_DIR.appendingPathComponent("cli.py").path
        let bundledCli = Bundle.main.resourceURL?.appendingPathComponent("cli.py").path ?? ""
        let cli = (!fm.fileExists(atPath: supportCli) && !bundledCli.isEmpty && fm.fileExists(atPath: bundledCli)) ? bundledCli : supportCli
        let isInstalling = (token == "mihomo" && !mihomoInstalled)
            || (token == "sing-box" && !singBoxInstalled)
            || (token == "lulu" && !luluInstalled)
        let pyBin = resolvePython3Path()
        let escPy = "'" + pyBin.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let escCli = "'" + cli.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let escLang = "'" + lang.rawValue.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let escToken = "'" + token.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let cmd = "\(escPy) \(escCli) --lang \(escLang) update \(escToken)"
        let title = isInstalling
            ? tr("Установка \(token)", "Installing \(token)")
            : tr("Обновление \(token)", "Updating \(token)")
        let stage = isInstalling
            ? tr("Загрузка с проверкой SHA-256 и установка \(token)…", "Downloading with SHA-256 check & installing \(token)…")
            : tr("Безутечное обновление (загрузка через VPN → установка → проверка ядра)…", "Zero-leak update (pre-fetch via VPN → install → verify core)…")
        let lockId = beginEngineLock(
            title: title,
            stage: stage,
            icon: "arrow.down.circle.fill",
            timeout: 420.0
        )
        taskRunner.runBackgroundCommand(
            title: title,
            shellCommand: cmd,
            onOutputLine: { [weak self] line in
                guard let self = self else { return }
                self.extendEngineLock(lockId, timeout: 300.0)
                let clean = line
                    .replacingOccurrences(of: "\u{001B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let prefixes = ["[0/", "[1/", "[2/", "[3/", "[4/", "[OK]", "[ERR]", "==>", "Already downloaded:", "Downloading", "Pouring", "Fetching", "Error:"]
                if prefixes.contains(where: { clean.hasPrefix($0) }) {
                    self.updateEngineStage(lockId, String(clean.prefix(140)))
                }
            }
        ) { [weak self] rc in
            guard let self = self else {
                completion?(false)
                return
            }
            self.endBusy("dep_update")
            self.endEngineLock(lockId)
            self.loadPersistedDepUpdateStatus()
            self.checkDependencyUpdates(silent: true, force: true)
            self.notifyReactiveDiagDirty(["core_daemon", "core_configs", "lulu"])
            self.refreshAll()
            if rc == 0 {
                self.showToast(
                    isInstalling
                        ? self.tr("Компонент \(token) установлен", "Installed \(token)")
                        : self.tr("Компоненты обновлены", "Components updated")
                )
            } else {
                self.showToast(
                    isInstalling
                        ? self.tr("Не удалось установить \(token) — проверь сеть или вывод задачи", "Failed to install \(token) — check network or task output")
                        : self.tr("Не удалось обновить \(token) — проверь вывод задачи", "Failed to update \(token) — check task output")
                )
            }
            completion?(rc == 0)
        }
    }

    func applyConfigStoreToClashMi() {
        autoApplyConfigToCore(reason: tr("Конфигурация применена", "Configuration applied"), forceReload: true)
    }

    func switchCoreEngine(_ newEngine: CoreEngine) {
        guard !isEngineLocked, configStore.config.coreEngine != newEngine else { return }
        configStore.config.coreEngine = newEngine
        configStore.save()
        clashInstalled = (newEngine == .singBox) ? singBoxInstalled : mihomoInstalled
        preFallbackOrigin.removeAll()
        fallbackInfo.removeAll()
        autoApplyConfigToCore(reason: tr("Активное ядро: \(newEngine.title(lang))", "Active engine: \(newEngine.title(lang))"), forceReload: true)
    }

    func autoApplyConfigToCore(
        reason: String? = nil,
        refreshSubscription: Bool = false,
        existingLockId: UUID? = nil,
        skipVpsSync: Bool = false,
        unlockOnFinish: Bool = true,
        forceReload: Bool = false,
        completion: (() -> Void)? = nil
    ) {
        guard !isBusy("clash_apply") else {
            if unlockOnFinish, let lid = existingLockId { endEngineLock(lid) }
            DispatchQueue.main.async { completion?() }
            return
        }
        beginBusy("clash_apply")
        let wasConnected = clashConnected
        let lockId: UUID? = existingLockId ?? (wasConnected ? beginEngineLock(
            title: tr("Обновляю конфигурацию ядра", "Updating Core Configuration"),
            stage: tr("Собираю профили sing-box и mihomo…", "Building sing-box & mihomo profiles…"),
            icon: "gearshape.2.fill",
            timeout: 30.0
        ) : nil)

        let cfgSnap = configStore.config
        let langSnap = lang
        let engineSnap = cfgSnap.coreEngine
        let secretSnap = cfgSnap.clashApiSecret
        let engineRaw = engineSnap.rawValue
        let engineLabel = activeEngineLabel
        let reloadStageText = tr("Перезагружаю службу \(engineLabel)…", "Reloading \(engineLabel) daemon…")
        let activeCtlName = (engineRaw == "mihomo") ? "mihomo.yaml" : "sing-box.json"
        let activeCtlUrl = SecretsVault.ctlDirUrl.appendingPathComponent(activeCtlName)
        let lockHasNoSteps = (lockId != nil) ? (self.engineLock?.steps.isEmpty ?? true) : false

        DispatchQueue.global(qos: .userInitiated).async {
            let finishUnlock = {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                    if unlockOnFinish, let lid = lockId { self.endEngineLock(lid) }
                    completion?()
                }
            }

            let beforeCtlBytes = try? Data(contentsOf: activeCtlUrl)
            let prevDesiredEngine: String = {
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: CORE_DESIRED)),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
                return (obj["engine"] as? String) ?? ""
            }()

            let okWrite = self.configStore.writeRuntimeConfigs(refreshSubscription: refreshSubscription)
            let afterCtlBytes = try? Data(contentsOf: activeCtlUrl)
            let configChanged = (beforeCtlBytes == nil || afterCtlBytes == nil || beforeCtlBytes != afterCtlBytes || prevDesiredEngine != engineRaw)
            SecretsVault.hardenSupportPermissions()
            if !skipVpsSync {
                self.vpsMonitor.pushSubgenStateToVPS(configStore: self.configStore, appState: nil)
            }
            var apiReady = false
            if okWrite && FileManager.default.isWritableFile(atPath: CORE_CTL_DIR) {
                if forceReload || configChanged || !wasConnected {
                    if let lid = lockId, lockHasNoSteps {
                        self.updateEngineStage(lid, reloadStageText)
                    }
                    var targetGen = 1
                    self.mutateCoreDesiredState { d in
                        let nextGen = ((d["generation"] as? Int) ?? 0) + 1
                        targetGen = nextGen
                        d["engine"] = engineRaw
                        d["generation"] = nextGen
                    }
                    if wasConnected {
                        for _ in 0..<18 {
                            usleep(300_000)
                            let st = self.readCoreStatusStateSync()
                            if let st, st.generation >= targetGen, !st.lastError.isEmpty {
                                break
                            }
                            let genReady = (st == nil) || (st!.generation >= targetGen && st!.running)
                            if genReady
                                && self.isClashConnectedSync(coreEngine: engineSnap, clashApiSecret: secretSnap)
                                && self.probeMihomoApiSync(coreEngine: engineSnap, clashApiSecret: secretSnap) {
                                apiReady = true
                                break
                            }
                        }
                        self.scheduleAutoIpRefresh(delay: 1.4)
                    }
                } else {
                    apiReady = true
                }
            }
            if okWrite, let r = reason, !r.isEmpty {
                self.showToast(r)
            } else if !okWrite {
                self.showToast(L(langSnap, "Не удалось собрать профиль ядра", "Failed to build core profile"))
            }

            self.endBusy("clash_apply")
            self.loadActiveChainDialers()
            self.syncProviderStatsFromDisk()
            self.notifyReactiveDiagDirty(["core_configs", "core_tunnel", "tun_route", "dns_fakeip", "doh_resolvers", "world_ip", "file_security", "subs_list"])
            self.refreshLight(force: true)
            self.refreshAll()
            if wasConnected && (apiReady || self.probeMihomoApiSync(coreEngine: engineSnap, clashApiSecret: secretSnap)) {
                DispatchQueue.main.async {
                    self.fetchMihomoApi {
                        finishUnlock()
                    }
                }
            } else {
                finishUnlock()
            }
        }
    }

    func switchActiveProfile(_ id: UUID) {
        guard !isEngineLocked, !isBusy("clash_apply") else { return }
        guard let idx = configStore.config.profiles.firstIndex(where: { $0.id == id }) else { return }
        let targetName = configStore.config.profiles[idx].name
        if configStore.config.activeProfileId == id {
            syncActiveProfileTogglesFromConfig()
            return
        }
        let lockId = beginEngineLock(
            title: tr("Активирую профиль «\(targetName)»", "Activating Profile “\(targetName)”"),
            stage: tr("Подготавливаю маршруты и обновляю ядро…", "Preparing routes & reloading core…"),
            icon: "arrow.triangle.2.circlepath.circle.fill",
            timeout: 35.0
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self] in
            guard let self = self else { return }
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                self.configStore.config.activeProfileId = id
                self.configStore.config.selectedProfileId = id
                _ = self.configStore.reconcileRoutingMode()
                self.configStore.save()
                self.syncActiveProfileTogglesFromConfig()
            }
            self.resetStaleFallbackState()
            self.autoApplyConfigToCore(
                reason: self.tr("Активный профиль: \(targetName)", "Active profile: \(targetName)"),
                existingLockId: lockId
            )
        }
    }

    static func syncBundledCliScriptsIfNeeded() {
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            let resUrl = Bundle.main.resourceURL
            SecretsVault.ensureSecureDirectory(SUPPORT_DIR)

            let scriptMappings: [(dstName: String, mode: Int, sources: [String])] = [
                ("cli.py", 0o755, [
                    resUrl?.appendingPathComponent("cli.py").path ?? "",
                    WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/cli/shytokryto.py")
                ]),
                ("shytokryto_mcp.py", 0o755, [
                    resUrl?.appendingPathComponent("shytokryto_mcp.py").path ?? "",
                    WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/cli/shytokryto_mcp.py")
                ]),
                ("apply.py", 0o755, [
                    resUrl?.appendingPathComponent("apply.py").path ?? "",
                    WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/cli/apply.py")
                ]),
                ("diag.py", 0o755, [
                    resUrl?.appendingPathComponent("diag.py").path ?? "",
                    WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/cli/diag.py")
                ]),
                ("subgen.py", 0o755, [
                    resUrl?.appendingPathComponent("subgen.py").path ?? "",
                    WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/vps/shytokryto-subgen.py")
                ]),
                ("rules_sync.py", 0o755, [
                    resUrl?.appendingPathComponent("rules_sync.py").path ?? "",
                    resUrl?.appendingPathComponent("cli/rules_sync.py").path ?? "",
                    WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/cli/rules_sync.py")
                ]),
                ("_common.py", 0o644, [
                    resUrl?.appendingPathComponent("_common.py").path ?? "",
                    WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/cli/_common.py")
                ]),
                ("vps_ops.py", 0o644, [
                    resUrl?.appendingPathComponent("vps_ops.py").path ?? "",
                    WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/vps/vps_ops.py")
                ]),
                ("VERSION", 0o644, [
                    resUrl?.appendingPathComponent("VERSION").path ?? "",
                    WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/VERSION")
                ]),
                ("99-shytokryto.conf", 0o644, [
                    resUrl?.appendingPathComponent("99-shytokryto.conf").path ?? "",
                    WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/vps/99-shytokryto.conf")
                ])
            ]

            var cliUpdated = false
            for (dstName, perm, sources) in scriptMappings {
                guard let srcPath = sources.first(where: { !$0.isEmpty && fm.fileExists(atPath: $0) }) else { continue }
                let dst = SUPPORT_DIR.appendingPathComponent(dstName)
                let srcData = try? Data(contentsOf: URL(fileURLWithPath: srcPath))
                let dstData = try? Data(contentsOf: dst)
                if srcData != nil && srcData != dstData {
                    try? srcData?.write(to: dst, options: .atomic)
                    if dstName == "cli.py" || dstName == "VERSION" {
                        cliUpdated = true
                    }
                }
                try? fm.setAttributes([.posixPermissions: perm], ofItemAtPath: dst.path)
            }

            let localBin = fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
            try? fm.createDirectory(at: localBin, withIntermediateDirectories: true)
            let linkUrl = localBin.appendingPathComponent("shytokryto")
            let cliTarget = SUPPORT_DIR.appendingPathComponent("cli.py").path
            if fm.fileExists(atPath: cliTarget) {
                let desiredWrapper = buildCliLauncherWrapperScript(cliTarget: cliTarget)
                let curSym = try? fm.destinationOfSymbolicLink(atPath: linkUrl.path)
                let curWrapper = (curSym == nil) ? (try? String(contentsOf: linkUrl, encoding: .utf8)) : nil
                if curSym != nil || curWrapper != desiredWrapper {
                    try? fm.removeItem(at: linkUrl)
                    if (try? desiredWrapper.write(to: linkUrl, atomically: true, encoding: .utf8)) != nil {
                        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: linkUrl.path)
                    }
                }
            }
            if cliUpdated && fm.fileExists(atPath: cliTarget) && !SecretsVault.isCliTestMode {
                let mig = Process()
                mig.executableURL = URL(fileURLWithPath: resolvePython3Path())
                mig.arguments = [cliTarget, "migrate"]
                mig.standardOutput = FileHandle.nullDevice
                mig.standardError = FileHandle.nullDevice
                try? mig.run()
                mig.waitUntilExit()
            }
            let sentinel = SUPPORT_DIR.appendingPathComponent("rules/ru-blocked.srs").path
            if !fm.fileExists(atPath: sentinel) && fm.fileExists(atPath: RULES_SYNC_PY_PATH) {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: resolvePython3Path())
                p.arguments = [
                    RULES_SYNC_PY_PATH,
                    "--offline",
                    "--out-dir", SUPPORT_DIR.appendingPathComponent("rules").path,
                    "--status", SUPPORT_DIR.appendingPathComponent("rules_status.json").path
                ]
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                try? p.run()
                p.waitUntilExit()
            }
            SecretsVault.hardenSupportPermissions()
        }
    }

    var isCompletelyUnconfigured: Bool {
        !configStore.config.hasConfiguredVps && !configStore.config.hasValidVpnUrlFormat
    }

    var needsVpnSetupAttention: Bool {
        isCompletelyUnconfigured || (configStore.config.routingMode.usesVpn && !configStore.config.hasValidVpnUrlFormat(for: configStore.config.activeProfileId))
    }

    func completeOnboarding(openSettingsIfUnconfigured: Bool = false) {
        UserDefaults.standard.set(true, forKey: "shytokryto.hasCompletedOnboarding")
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            showOnboardingOverlay = false
        }
        if openSettingsIfUnconfigured && needsVpnSetupAttention {
            onOpenControlCenter?(.settings)
        }
    }

    func reopenOnboarding() {
        let openWizard = {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                self.showOnboardingOverlay = true
            }
            self.onOpenControlCenter?(self.navSectionForReopen())
        }
        if configStore.config.requireBiometricAuth && !authLock.isUnlocked {
            authLock.verifyOwnerOnce(reason: tr("открыть мастер быстрой настройки", "open the quick setup wizard")) { ok in
                guard ok else { return }
                openWizard()
            }
        } else {
            openWizard()
        }
    }

    func navSectionForReopen() -> AppSection {
        needsVpnSetupAttention ? .settings : .routes
    }

    /// Triggered automatically when Wi-Fi / Ethernet returns (or manually from the offline banner).
    func armWakeGraceWindow(seconds: TimeInterval = 20.0) {
        let apply = {
            let candidate = Date().addingTimeInterval(seconds)
            if candidate > self.wakeGraceUntil {
                self.wakeGraceUntil = candidate
            }
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    func clearRecentEvents() {
        let apply = {
            self.recentEvents.removeAll()
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    func refreshAfterNetworkReturn(wasCompletelyDown: Bool = true) {
        armWakeGraceWindow(seconds: wasCompletelyDown ? 15.0 : 10.0)
        lanIp = detectLanIpSync()
        externalIpError = false
        bgPingSession.reset {}
        if wasCompletelyDown {
            clearExpiredOrAllChainFailures(clearAll: true)
        }
        onStatusUpdated?(overallHealth)

        for delay in [0.8, 3.0, 6.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self, !self.isSystemSleeping, self.hasPhysicalNetwork, !self.isEngineLocked else { return }
                self.lanIp = self.detectLanIpSync()
                if delay == 0.8 {
                    self.refreshLight(force: true)
                    self.scheduleAutoIpRefresh(delay: 0.1)
                } else if delay == 3.0 {
                    if self.clashConnected {
                        self.measureDelays(silent: true)
                    }
                    self.scheduleAutoIpRefresh(delay: 0.2)
                } else {
                    if self.externalIp.isEmpty || self.externalIpError {
                        self.scheduleAutoIpRefresh(delay: 0.1)
                    }
                    if self.clashConnected && self.hasDetectedRouteIssue {
                        if self.autoFallbackEnabled {
                            self.healNow(silent: true)
                        } else {
                            self.measureActiveDelays()
                        }
                    }
                }
            }
        }
    }

    func setMenubarTintMode(_ mode: MenubarTintMode) {
        guard menubarTintMode != mode else { return }
        menubarTintMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "shytokryto.menubarTintMode")
        onStatusUpdated?(overallHealth)
    }

    var isVpsCompletelyUnreachable: Bool {
        guard hasPhysicalNetwork, clashConnected, apiConnected, configStore.config.routingMode.usesVps else {
            return false
        }
        guard proxyDelays["VPS"] == -1, (consecutiveProbeFailures["VPS"] ?? 0) >= 2 else { return false }
        if (proxyDelays["VPS (Fallback SNI)"] ?? 0) > 0 { return false }
        if configStore.config.routingMode == .dual {
            if (proxyDelays["VPN Авто → VPS"] ?? 0) > 0 { return false }
            if (proxyDelays["VPN (БС) Авто → VPS"] ?? 0) > 0 { return false }
            if (proxyDelays["VPN Ручной → VPS"] ?? 0) > 0 { return false }
        }
        if vpsTargets.contains("VPS (Hysteria2)") {
            return proxyDelays["VPS (Hysteria2)"] == -1 && (consecutiveProbeFailures["VPS (Hysteria2)"] ?? 0) >= 2
        }
        return true
    }

    func readRulesStatusState() -> (
        checkedAt: TimeInterval,
        updatedAt: TimeInterval,
        setHashes: [String: String],
        offlineBootstrapOnly: Bool,
        ruBlockedRemote: Bool,
        srsCount: Int
    ) {
        let rulesDir = configStore.supportDirUrl.appendingPathComponent("rules", isDirectory: true)
        let srsFiles = (try? FileManager.default.contentsOfDirectory(atPath: rulesDir.path))?
            .filter { $0.hasSuffix(".srs") } ?? []
        guard let data = try? Data(contentsOf: configStore.rulesStatusUrl),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (0, 0, [:], true, false, srsFiles.count)
        }
        let chk = (obj["lastCheckedAt"] as? Double) ?? Double((obj["lastCheckedAt"] as? Int) ?? 0)
        let upd = (obj["lastUpdatedAt"] as? Double) ?? Double((obj["lastUpdatedAt"] as? Int) ?? 0)
        let offlineOnly = (obj["offlineBootstrapOnly"] as? Bool) ?? false
        var hashes: [String: String] = [:]
        var ruRemote = false
        if let sets = obj["sets"] as? [String: [String: Any]] {
            for (k, v) in sets {
                hashes[k] = (v["sha256"] as? String) ?? ""
                if k == "ru-blocked", (v["source"] as? String) == "remote" {
                    ruRemote = true
                }
            }
        }
        return (chk, upd, hashes, offlineOnly, ruRemote, srsFiles.count)
    }

    func refreshRulesLastUpdatedDate() {
        let info = readRulesStatusState()
        let ts = max(info.checkedAt, info.updatedAt)
        let d: Date? = ts > 0 ? Date(timeIntervalSince1970: ts) : nil
        if Thread.isMainThread {
            if rulesLastUpdatedDate != d { rulesLastUpdatedDate = d }
        } else {
            DispatchQueue.main.async {
                if self.rulesLastUpdatedDate != d { self.rulesLastUpdatedDate = d }
            }
        }
    }

    func readRulesStatusTimestamps() -> (checkedAt: TimeInterval, updatedAt: TimeInterval, setHashes: [String: String]) {
        let s = readRulesStatusState()
        return (s.checkedAt, s.updatedAt, s.setHashes)
    }

    func syncRulesNow(silent: Bool = false, completion: ((Bool) -> Void)? = nil) {
        guard !isBusy("rules_sync") else {
            DispatchQueue.main.async { completion?(false) }
            return
        }
        let fm = FileManager.default
        let resUrl = Bundle.main.resourceURL
        let candidates = [
            RULES_SYNC_PY_PATH,
            resUrl?.appendingPathComponent("rules_sync.py").path ?? "",
            resUrl?.appendingPathComponent("cli/rules_sync.py").path ?? "",
            WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/cli/rules_sync.py")
        ].filter { !$0.isEmpty }
        guard let scriptPath = candidates.first(where: { fm.fileExists(atPath: $0) }) else {
            if !silent {
                showToast(tr("Скрипт rules_sync.py не найден", "rules_sync.py script not found"))
            }
            DispatchQueue.main.async { completion?(false) }
            return
        }

        beginBusy("rules_sync")
        let useProxy = clashConnected
        let prevSnap = readRulesStatusTimestamps()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async { completion?(false) }
                return
            }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: resolvePython3Path())
            proc.arguments = [scriptPath]
            var env = ProcessInfo.processInfo.environment
            if useProxy {
                env["HTTP_PROXY"] = "http://127.0.0.1:7890"
                env["HTTPS_PROXY"] = "http://127.0.0.1:7890"
                env["ALL_PROXY"] = "http://127.0.0.1:7890"
            }
            proc.environment = env
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            var rc: Int32 = 1
            do {
                try proc.run()
                proc.waitUntilExit()
                rc = proc.terminationStatus
            } catch {
                rc = 1
            }

            let nextSnap = self.readRulesStatusTimestamps()
            let rulesChanged = (rc == 0) && (nextSnap.updatedAt > prevSnap.updatedAt || nextSnap.setHashes != prevSnap.setHashes)
            if rulesChanged {
                let okWrite = self.configStore.writeRuntimeConfigs()
                if okWrite && useProxy && FileManager.default.isWritableFile(atPath: CORE_CTL_DIR) {
                    _ = self.mutateCoreDesiredState { d in
                        d["generation"] = ((d["generation"] as? Int) ?? 0) + 1
                    }
                }
            }
            SecretsVault.hardenSupportPermissions()

            DispatchQueue.main.async {
                self.endBusy("rules_sync")
                self.refreshRulesLastUpdatedDate()
                self.notifyReactiveDiagDirty(["rules_sync", "core_configs"])
                if !silent {
                    if rc == 0 && rulesChanged {
                        self.showToast(self.tr("Базы правил обновлены и применены", "Rule-sets updated and applied"))
                    } else if rc == 0 {
                        self.showToast(self.tr("Базы правил актуальны", "Rule-sets are up to date"))
                    } else {
                        self.showToast(self.tr("Не удалось обновить базы правил", "Failed to sync rule-sets"))
                    }
                }
                completion?(rc == 0)
            }
        }
    }

    func syncProviderStatsFromDisk() {
        let stats = configStore.providerCacheStats()
        let provStatus = configStore.providerRefreshStatus()
        let rawMap = configStore.subscriptionStatusMap()
        var parsedMap: [String: ProviderSubStatus] = [:]
        for (sid, raw) in rawMap {
            let rawReasons = (raw["skippedReasons"] as? [String: Any]) ?? [:]
            var parsedReasons: [String: Int] = [:]
            for (rk, rv) in rawReasons {
                if let iv = rv as? Int, iv > 0 {
                    parsedReasons[rk] = iv
                } else if let dv = rv as? Double, Int(dv) > 0 {
                    parsedReasons[rk] = Int(dv)
                }
            }
            parsedMap[sid] = ProviderSubStatus(
                name: (raw["name"] as? String) ?? "",
                ok: (raw["ok"] as? Bool) ?? false,
                usedCacheFallback: (raw["usedCacheFallback"] as? Bool) ?? false,
                nodeCount: (raw["nodeCount"] as? Int) ?? 0,
                skippedNodes: (raw["skippedNodes"] as? Int) ?? 0,
                skippedReasons: parsedReasons,
                lastLiveSuccessAt: (raw["lastLiveSuccessAt"] as? Double) ?? TimeInterval((raw["lastLiveSuccessAt"] as? Int) ?? 0),
                expireAt: (raw["expireAt"] as? Double) ?? TimeInterval((raw["expireAt"] as? Int) ?? 0),
                usedBytes: (raw["usedBytes"] as? Int64) ?? Int64((raw["usedBytes"] as? Int) ?? 0),
                totalBytes: (raw["totalBytes"] as? Int64) ?? Int64((raw["totalBytes"] as? Int) ?? 0),
                error: (raw["error"] as? String) ?? ""
            )
        }
        let apply = {
            self.subCachedNodeCount = provStatus.count > 0 ? provStatus.count : stats.count
            if let dt = stats.updatedAt {
                self.subLastUpdatedDate = dt
            }
            self.subRefreshUsingCacheFallback = provStatus.usedCacheFallback
            self.subStatusById = parsedMap
            self.syncRouteBannerState()
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    func refreshAllSubscriptionsNow(silent: Bool = false, completion: (() -> Void)? = nil) {
        let activeForProfile = !configStore.config.activeSubscriptions(for: configStore.config.activeProfileId).isEmpty
        guard (activeForProfile || configStore.config.hasValidVpnUrlFormat), !subRefreshRunning else {
            if !silent && !subRefreshRunning {
                showToast(tr("Сначала добавь ссылку подписки VPN", "Add a VPN subscription URL first"))
            }
            DispatchQueue.main.async { completion?() }
            return
        }
        let engineSnap = configStore.config.coreEngine
        let wasConnectedSnap = clashConnected
        subRefreshRunning = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let activeCtlName = (engineSnap == .singBox) ? "sing-box.json" : "mihomo.yaml"
            let activeCtlUrl = SecretsVault.ctlDirUrl.appendingPathComponent(activeCtlName)
            let beforeCtlBytes = try? Data(contentsOf: activeCtlUrl)
            let okWrite = self.configStore.writeRuntimeConfigs(refreshSubscription: true)
            let afterCtlBytes = try? Data(contentsOf: activeCtlUrl)
            let configChanged = okWrite && (afterCtlBytes != nil && beforeCtlBytes != afterCtlBytes)
            self.vpsMonitor.pushSubgenStateToVPS(configStore: self.configStore, appState: nil)
            SecretsVault.hardenSupportPermissions()
            let stats = self.configStore.providerCacheStats()
            let provStatus = self.configStore.providerRefreshStatus()
            if wasConnectedSnap && provStatus.ok && configChanged {
                _ = self.mutateCoreDesiredState { d in
                    d["generation"] = ((d["generation"] as? Int) ?? 0) + 1
                }
            }
            DispatchQueue.main.async {
                self.subRefreshRunning = false
                self.syncProviderStatsFromDisk()
                let totalCount = max(stats.count, provStatus.count)
                if self.subLastUpdatedDate == nil {
                    self.subLastUpdatedDate = Date()
                }
                if !silent {
                    if provStatus.ok && totalCount > 0 {
                        self.showToast(self.tr("Серверы подписок обновлены (\(totalCount) узлов)", "Subscriptions refreshed (\(totalCount) nodes)"))
                    } else if provStatus.usedCacheFallback && totalCount > 0 {
                        self.showToast(self.tr("Ссылка подписки не ответила — работают узлы кэша (\(totalCount))", "Subscription link failed — keeping \(totalCount) cached nodes active"))
                    } else {
                        self.showToast(self.tr("Не удалось загрузить узлы подписки — проверь ссылки", "Could not fetch subscription nodes — check URLs"))
                    }
                }
                var dirtyIds = ["subs_list", "core_configs"]
                for sub in self.configStore.config.subscriptions {
                    dirtyIds.append("sub_\(sub.id.uuidString)")
                }
                self.notifyReactiveDiagDirty(dirtyIds)
                self.refreshAll()
                completion?()
            }
        }
    }

    func tr(_ ru: @autoclosure () -> String, _ en: @autoclosure () -> String) -> String {
        L(lang, ru(), en())
    }

    func setLang(_ newLang: AppLang) {
        guard lang != newLang else { return }
        lang = newLang
        UserDefaults.standard.set(newLang.rawValue, forKey: "shytokryto.lang")
        onStatusUpdated?(overallHealth)
    }

    func setAppearanceMode(_ mode: AppAppearanceMode) {
        guard appearanceMode != mode else { return }
        appearanceMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "shytokryto.appearance")
        applyAppearance()
    }

    var resolvedNSAppearance: NSAppearance? {
        switch appearanceMode {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    func applyAppearance() {
        let apply: () -> Void = {
            let target = self.resolvedNSAppearance
            if let app = NSApp, app.appearance != nil {
                app.appearance = nil
            }
            for w in NSApp?.windows ?? [] {
                let cls = String(describing: type(of: w))
                if cls.contains("NSStatusBarWindow") || NSStringFromClass(type(of: w)).contains("StatusBar") || w.level == .statusBar {
                    if w.appearance != nil {
                        w.appearance = nil
                    }
                    continue
                }
                if w.appearance != target {
                    w.appearance = target
                    w.invalidateShadow()
                }
            }
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    func setPresenceMode(_ mode: AppPresenceMode) {
        guard presenceMode != mode else { return }
        presenceMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "shytokryto.presenceMode")
        onPresenceModeChanged?()
    }

    func setPingOnRoutesOpen(_ enable: Bool) {
        pingOnRoutesOpen = enable
        UserDefaults.standard.set(enable, forKey: "shytokryto.pingOnRoutesOpen")
    }

    func triggerPingOnRoutesOpen() {
        guard !SecretsVault.isCliTestMode && SecretsVault.sandboxRootUrl == nil else { return }
        guard (autoPingEnabled || pingOnRoutesOpen), apiConnected, clashConnected, !bgPingInFlight, !isBusy("ping"), !isMenuOpen else { return }
        let now = Date()
        let cooldown: TimeInterval = autoPingEnabled ? 5.0 : 8.0
        if let last = lastTabOpenPingDate, now.timeIntervalSince(last) < cooldown { return }
        lastTabOpenPingDate = now
        let needFull = lastFullPingDate.map { now.timeIntervalSince($0) >= 300 } ?? true
        if needFull {
            measureDelays(silent: true)
        } else {
            measureActiveDelays()
        }
    }

    func setAutoPingEnabled(_ enable: Bool) {
        autoPingEnabled = enable
        UserDefaults.standard.set(enable, forKey: "shytokryto.autoPingEnabled.v2")
        if enable && apiConnected && clashConnected && !bgPingInFlight && isRoutesTabVisible {
            let needFull = lastFullPingDate.map { Date().timeIntervalSince($0) >= 300 } ?? true
            if needFull {
                measureDelays(silent: true)
            } else {
                measureActiveDelays()
            }
        }
    }

    func setAutoPingInterval(_ seconds: Int) {
        let clamped = [30, 60, 120, 300].contains(seconds) ? seconds : 60
        autoPingInterval = clamped
        UserDefaults.standard.set(clamped, forKey: "shytokryto.autoPingInterval")
    }

    func setAutoFallbackEnabled(_ enable: Bool) {
        autoFallbackEnabled = enable
        configStore.config.activeProfile.autoFallback = enable
        configStore.save()
        UserDefaults.standard.set(enable, forKey: "shytokryto.autoFallbackEnabled")
        if !enable {
            fallbackInfo = [:]
            preFallbackOrigin = [:]
        } else if apiConnected && clashConnected {
            evaluateAutoFallback()
        }
    }

    func setProxyAzIpLock(_ enable: Bool) {
        proxyAzIpLock = enable
        configStore.config.activeProfile.strictVpsIpLock = enable
        configStore.save()
        UserDefaults.standard.set(enable, forKey: "shytokryto.proxyAzIpLock")
        if autoFallbackEnabled && apiConnected && clashConnected {
            evaluateAutoFallback()
        }
    }

    func setVpnFallbackToVps(_ enable: Bool) {
        vpnFallbackToVps = enable
        configStore.config.activeProfile.vpnFallbackToVps = enable
        configStore.save()
        UserDefaults.standard.set(enable, forKey: "shytokryto.vpnFallbackToVps")
        UserDefaults.standard.set(enable, forKey: "shytokryto.chainFallbackToDirectAz")
        UserDefaults.standard.set(enable, forKey: "shytokryto.vpnFallbackToAz")
        if autoFallbackEnabled && apiConnected && clashConnected {
            evaluateAutoFallback()
        }
    }

    func setAutoRefreshSubEnabled(_ enable: Bool) {
        autoRefreshSubEnabled = enable
        UserDefaults.standard.set(enable, forKey: "shytokryto.autoRefreshSubEnabled")
        showToast(enable
            ? tr("Автообновление подписки включено (раз в час)", "Hourly subscription auto-refresh enabled")
            : tr("Автообновление подписки выключено", "Subscription auto-refresh disabled"))
    }

    func setLaunchAtLogin(_ enable: Bool, silent: Bool = false) {
        do {
            if enable {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            if !silent {
                showToast(enable
                    ? tr("Автозапуск shytokryto при входе включён", "Launch at login enabled")
                    : tr("Автозапуск при входе выключен", "Launch at login disabled"))
            }
        } catch {
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            if !silent {
                showToast(tr("Не удалось изменить автозапуск в macOS", "Could not update Login Item in macOS"))
            }
        }
    }

    func setDesktopNotificationLevel(_ level: DesktopNotificationLevel, silent: Bool = false, completion: ((Bool) -> Void)? = nil) {
        if level != .off {
            guard Self.canUseUserNotificationCenter else {
                desktopNotificationLevel = level
                UserDefaults.standard.set(level.rawValue, forKey: "shytokryto.desktopNotificationLevel")
                UserDefaults.standard.set(true, forKey: "shytokryto.desktopNotifications")
                DispatchQueue.main.async { completion?(true) }
                return
            }
            let center = UNUserNotificationCenter.current()
            center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
                DispatchQueue.main.async {
                    guard let self = self else {
                        completion?(granted)
                        return
                    }
                    self.notificationAuthStatus = granted ? .authorized : .denied
                    self.refreshNotificationAuthStatus()
                    if granted {
                        self.desktopNotificationLevel = level
                        UserDefaults.standard.set(level.rawValue, forKey: "shytokryto.desktopNotificationLevel")
                        UserDefaults.standard.set(true, forKey: "shytokryto.desktopNotifications")
                        if !silent {
                            self.showToast(
                                self.tr("Уведомления macOS: \(level.title(.ru))", "macOS notifications: \(level.title(.en))"),
                                importance: .verbose,
                                systemNotify: false
                            )
                        }
                    } else {
                        self.desktopNotificationLevel = .off
                        UserDefaults.standard.set(DesktopNotificationLevel.off.rawValue, forKey: "shytokryto.desktopNotificationLevel")
                        UserDefaults.standard.set(false, forKey: "shytokryto.desktopNotifications")
                        if !silent {
                            self.showToast(
                                self.tr("Разреши уведомления для shytokryto в Системных настройках macOS", "Allow notifications for shytokryto in macOS System Settings"),
                                importance: .critical,
                                systemNotify: false
                            )
                            self.openNotificationSystemSettings()
                        }
                    }
                    completion?(granted)
                }
            }
        } else {
            desktopNotificationLevel = .off
            UserDefaults.standard.set(DesktopNotificationLevel.off.rawValue, forKey: "shytokryto.desktopNotificationLevel")
            UserDefaults.standard.set(false, forKey: "shytokryto.desktopNotifications")
            refreshNotificationAuthStatus()
            if !silent {
                showToast(
                    tr("Системные уведомления выключены", "macOS notifications disabled"),
                    importance: .verbose,
                    systemNotify: false
                )
            }
            completion?(true)
        }
    }

    var onboardingMissingPermissionCount: Int {
        var missing = 0
        if clashInstalled && (!coreDaemonInstalled || !wdInstalled || wdLegacy) {
            missing += 1
        }
        if Self.canUseUserNotificationCenter
            && notificationAuthStatus != .denied
            && (notificationAuthStatus == .notDetermined || desktopNotificationLevel == .off) {
            missing += 1
        }
        if !launchAtLoginEnabled {
            missing += 1
        }
        return missing
    }

    func requestAllOnboardingPermissions() {
        if !launchAtLoginEnabled {
            setLaunchAtLogin(true, silent: true)
        }
        let proceedToDaemons = { [weak self] in
            guard let self = self else { return }
            if self.clashInstalled && (!self.coreDaemonInstalled || !self.wdInstalled || self.wdLegacy) {
                self.installSystemDaemonsInApp(startAfterInstall: false)
            } else {
                self.refreshNotificationAuthStatus()
                self.showToast(self.tr("Разрешения и автозапуск настроены", "Permissions & startup configured"))
            }
        }
        if Self.canUseUserNotificationCenter
            && notificationAuthStatus != .denied
            && (notificationAuthStatus == .notDetermined || desktopNotificationLevel == .off) {
            setDesktopNotificationLevel(.important, silent: true) { _ in
                proceedToDaemons()
            }
        } else {
            proceedToDaemons()
        }
    }

    func setInAppToastLevel(_ level: InAppToastLevel) {
        inAppToastLevel = level
        UserDefaults.standard.set(level.rawValue, forKey: "shytokryto.inAppToastLevel")
    }

    func setOpenWindowOnLaunch(_ enable: Bool) {
        openWindowOnLaunch = enable
        configStore.config.openWindowOnLaunch = enable
        configStore.save()
        UserDefaults.standard.set(enable, forKey: "shytokryto.openWindowOnLaunch")
    }

    func readCoreDesiredFlagSync(_ key: String, fallback: Bool = false) -> Bool {
        SecretsVault.withDesiredStateLock {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: CORE_DESIRED)),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let val = obj[key] as? Bool else {
                return fallback
            }
            return val
        }
    }


    func selectProxy(group: String, target: String, isFallback: Bool = false, fallbackFrom: String? = nil) {
        if isEngineLocked && !isFallback { return }
        let cfgSnap = configStore.config
        let (baseUrl, secret) = readMihomoController(coreEngine: cfgSnap.coreEngine, clashApiSecret: cfgSnap.clashApiSecret)
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        guard let encoded = group.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "\(baseUrl)/proxies/\(encoded)") else { return }

        var req = URLRequest(url: url, timeoutInterval: 3.0)
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !secret.isEmpty { req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["name": target])

        bgPingSession.dataTask(with: req) { _, resp, err in
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if err == nil, let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                    if isFallback {
                        self.fallbackInfo[group] = fallbackFrom ?? self.tr("прежний узел", "previous node")
                    } else {
                        self.fallbackInfo.removeValue(forKey: group)
                        self.preFallbackOrigin.removeValue(forKey: group)
                    }
                    self.fetchMihomoApi()
                    if group == "VPN Ручной" {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                            guard let self = self else { return }
                            if self.proxyDelays[target] == nil {
                                self.pingSingleTarget(target)
                            }
                            self.pingSingleTarget("VPN Ручной → VPS")
                        }
                    } else if group == "VPN Авто (VPS)" {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                            self?.pingSingleTarget("VPN Авто → VPS")
                        }
                    }
                    if isFallback {
                        self.showToast(
                            self.tr("Фолбэк: ", "Fallback: ") + "\(self.localizedGroupName(group)) → \(self.formattedLabel(for: target, isCategory: false))",
                            category: .routeFallback,
                            targetSection: .routes,
                            suppressDesktopDuringWake: true
                        )
                    } else {
                        self.showToast("\(self.localizedGroupName(group)) → \(self.formattedLabel(for: target, isCategory: false))")
                        self.notifyReactiveDiagDirty(["tun_route", "world_ip"])
                    }
                    if group == "🌍 Мир" || group == "VPN Ручной" || group == "VPN Авто (VPS)" || group == "VPN Авто" {
                        self.scheduleAutoIpRefresh(delay: 0.9)
                    }
                } else if !isFallback {
                    self.showToast(self.tr("Не удалось переключить ", "Failed to switch ") + self.localizedGroupName(group))
                }
            }
        }.resume()
    }

    func flushActiveCoreConnectionsSync(coreEngine: CoreEngine? = nil, clashApiSecret: String? = nil) {
        let (baseUrl, secret) = readMihomoController(coreEngine: coreEngine, clashApiSecret: clashApiSecret)
        guard !baseUrl.isEmpty, let url = URL(string: "\(baseUrl)/connections") else { return }
        var req = URLRequest(url: url, timeoutInterval: 2.5)
        req.httpMethod = "DELETE"
        if !secret.isEmpty {
            req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }
        let sem = DispatchSemaphore(value: 0)
        localApiSession.dataTask(with: req) { _, _, _ in
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 2.8)
    }

    func recoverAfterVpsReboot(wasConnected: Bool, lockId: UUID?, completion: @escaping () -> Void) {
        var engineSnap: CoreEngine = .singBox
        var secretSnap = ""
        var langSnap: AppLang = .ru
        let resetState = {
            self.clearExpiredOrAllChainFailures(clearAll: true)
            self.consecutiveProbeFailures.removeAll()
            self.lastSniFallbackProbeAt.removeAll()
            for key in ["VPS", "VPS · Основной", "VPS (Fallback SNI)", "VPS (Hysteria2)", "VPN Авто → VPS", "VPN → VPS (Основной)", "VPN → VPS #1", "VPN → VPS #2", "VPN → VPS #3", "VPN → VPS (Авто)", "VPN → VPS (Резерв)", "VPN → VPS (БС)", "VPN (БС) Авто → VPS", "VPN → VPS (БС) #1", "VPN → VPS (БС) #2", "VPN → VPS (БС) #3", "VPN Ручной → VPS"] {
                self.proxyDelays.removeValue(forKey: key)
            }
            self.externalIpError = false
            engineSnap = self.configStore.config.coreEngine
            secretSnap = self.configStore.config.clashApiSecret
            langSnap = self.lang
        }
        if Thread.isMainThread {
            resetState()
        } else {
            DispatchQueue.main.sync(execute: resetState)
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async { completion() }
                return
            }
            if wasConnected {
                let fm = FileManager.default
                let tunUp = !self.detectTunSync().isEmpty
                let apiUp = tunUp && self.probeMihomoApiSync(coreEngine: engineSnap, clashApiSecret: secretSnap)
                let frozen = fm.fileExists(atPath: KS_FRZ)
                if !tunUp || !apiUp {
                    if frozen {
                        _ = self.mutateCoreDesiredState { d in
                            d["killswitchDisabled"] = false
                            d["resetKillswitch"] = ((d["resetKillswitch"] as? Int) ?? 0) + 1
                        }
                    }
                    _ = self.connectClashSmart(lockId: lockId, coreEngine: engineSnap, langSnap: langSnap)
                } else {
                    if frozen {
                        _ = self.mutateCoreDesiredState { d in
                            d["resetKillswitch"] = ((d["resetKillswitch"] as? Int) ?? 0) + 1
                        }
                        usleep(350_000)
                    }
                    self.flushActiveCoreConnectionsSync(coreEngine: engineSnap, clashApiSecret: secretSnap)
                }
                _ = runShell("/usr/bin/dscacheutil -flushcache 2>/dev/null || true")
            }

            DispatchQueue.main.async {
                self.refreshLight(force: true)
                self.refreshAll()
                self.notifyReactiveDiagDirty(["core_tunnel", "killswitch", "tun_route", "world_ip", "vps_ports", "vps_sni", "vps_ssh"])
                if wasConnected {
                    self.fetchMihomoApi {
                        self.measureDelays(silent: true)
                        self.scheduleAutoIpRefresh(delay: 0.6)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                        guard let self = self else { return }
                        if self.externalIpError || self.externalIp.isEmpty {
                            self.checkExternalIp(silent: true, retryCount: 0)
                        }
                    }
                }
                completion()
            }
        }
    }

    func connectClashSmart(lockId: UUID? = nil, coreEngine: CoreEngine? = nil, langSnap: AppLang? = nil) -> Bool {
        let fm = FileManager.default
        let resolvedEngine = coreEngine ?? configStore.config.coreEngine
        let resolvedLang = langSnap ?? lang
        let resolvedEngineLabel = (resolvedEngine == .singBox) ? "sing-box" : "mihomo"
        if let lid = lockId {
            updateEngineStage(lid, L(resolvedLang, "Собираю профиль ядра \(resolvedEngineLabel)…", "Building \(resolvedEngineLabel) profile…"))
        }
        guard configStore.writeRuntimeConfigs() else { return false }

        if !fm.isWritableFile(atPath: CORE_CTL_DIR) || !Self.isCoreDaemonReadySync() {
            if let lid = lockId {
                updateEngineStage(lid, L(resolvedLang, "Устанавливаю системные службы (Touch ID)…", "Installing system daemons (Touch ID)…"))
            }
            let candidates = [
                Bundle.main.resourceURL?.appendingPathComponent("daemons/install.sh").path ?? "",
                WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/macos/daemons/install.sh")
            ].filter { !$0.isEmpty }
            guard let installSh = candidates.first(where: { fm.fileExists(atPath: $0) }) else {
                return false
            }
            let (rc, _) = runAdminShell("SHYTOKRYTO_OWNER=\(shellQuote(NSUserName())) SHYTOKRYTO_LANG=\(shellQuote(resolvedLang.rawValue)) /bin/bash \(shellQuote(installSh))")
            guard rc == 0 else { return false }
            DispatchQueue.main.async {
                self.coreDaemonInstalled = true
                self.wdInstalled = true
                self.wdLegacy = false
            }
            _ = configStore.writeRuntimeConfigs()
        }

        if let lid = lockId {
            updateEngineStage(lid, L(resolvedLang, "Запускаю туннель \(resolvedEngineLabel) (TUN)…", "Starting \(resolvedEngineLabel) TUN tunnel…"))
        }
        var targetGen = 1
        _ = mutateCoreDesiredState { d in
            let nextGen = ((d["generation"] as? Int) ?? 0) + 1
            targetGen = nextGen
            d["enabled"] = true
            d["engine"] = resolvedEngine.rawValue
            d["captiveUntil"] = 0
            d["generation"] = nextGen
        }
        DispatchQueue.main.async { self.captivePortalUntil = nil }

        for _ in 0..<36 {
            usleep(300_000)
            let st = readCoreStatusStateSync()
            if let st, st.generation >= targetGen, !st.lastError.isEmpty {
                return false
            }
            let genReady = (st == nil) || (st!.generation >= targetGen && st!.running)
            if genReady && !detectTunSync().isEmpty {
                return true
            }
        }
        return !detectTunSync().isEmpty
    }

    func disconnectClashSmart(lockId: UUID? = nil, coreEngine: CoreEngine? = nil, langSnap: AppLang? = nil) -> Bool {
        let resolvedEngine = coreEngine ?? configStore.config.coreEngine
        let resolvedLang = langSnap ?? lang
        let resolvedEngineLabel = (resolvedEngine == .singBox) ? "sing-box" : "mihomo"
        if let lid = lockId {
            updateEngineStage(lid, L(resolvedLang, "Останавливаю туннель \(resolvedEngineLabel)…", "Stopping \(resolvedEngineLabel) tunnel…"))
        }
        if FileManager.default.isWritableFile(atPath: CORE_CTL_DIR) {
            _ = mutateCoreDesiredState { d in
                d["enabled"] = false
                d["engine"] = resolvedEngine.rawValue
            }
        } else {
            // Legacy fallback if user turned OFF before installing v5 daemon
            _ = runShell("osascript -e 'tell application \"Clash Mi\" to quit' 2>/dev/null; pkill -ix 'Clash Mi' 2>/dev/null || true")
        }
        for _ in 0..<12 {
            usleep(300_000)
            if detectTunSync().isEmpty { return true }
        }
        return detectTunSync().isEmpty
    }

    func toggleAll(enable: Bool) {
        guard !isEngineLocked, !isBusy("all"), !isBusy("clash") else { return }
        if enable && isCompletelyUnconfigured {
            onOpenControlCenter?(.settings)
            showToast(tr("Сначала добавь подписку VPN или подключи VPS", "Add a VPN subscription or connect a VPS first"))
            return
        }
        beginBusy("all")
        let langSnap = lang
        let engineSnap = configStore.config.coreEngine
        let lockId = beginEngineLock(
            title: enable
                ? tr("Включаю всю защиту", "Enabling Full Protection")
                : tr("Отключаю всю защиту", "Disabling Full Protection"),
            stage: enable
                ? tr("Готовлю Kill Switch и туннель \(activeEngineLabel)…", "Preparing Kill Switch & \(activeEngineLabel)…")
                : tr("Останавливаю туннель и ставлю Kill Switch на паузу…", "Stopping tunnel & pausing Kill Switch…"),
            icon: enable ? "shield.checkered" : "shield.slash",
            timeout: 45.0
        )
        pendingAllOn = enable
        pendingClashOn = enable
        let wdInstalledSnap = wdInstalled
        if wdInstalledSnap { pendingWdOn = enable }
        let luluAppPathSnap = enable ? detectLuluAppPathSync() : nil
        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                self.endBusy("all")
                self.endEngineLock(lockId)
                self.refreshAll()
                self.notifyReactiveDiagDirty(["core_tunnel", "killswitch", "tun_route", "world_ip", "core_configs"])
            }
            if enable {
                if let luluPath = luluAppPathSnap {
                    self.updateEngineStage(lockId, L(langSnap, "Проверяю LuLu Firewall…", "Checking LuLu Firewall…"))
                    _ = runExec("/usr/bin/open", ["-g", luluPath])
                }
                _ = self.mutateCoreDesiredState { d in
                    d["killswitchDisabled"] = false
                    d["captiveUntil"] = 0
                }
                let ok = self.connectClashSmart(lockId: lockId, coreEngine: engineSnap, langSnap: langSnap)
                if !ok {
                    DispatchQueue.main.async {
                        self.pendingAllOn = nil
                        self.pendingClashOn = nil
                        self.pendingWdOn = nil
                    }
                }
                self.showToast(ok ? L(langSnap, "Вся защита включена", "All protection enabled") : L(langSnap, "Не удалось поднять туннель — проверь Настройки", "Could not start tunnel — check Settings"))
                if ok { self.scheduleAutoIpRefresh(delay: 1.6) }
            } else {
                _ = self.mutateCoreDesiredState { d in
                    d["enabled"] = false
                    d["killswitchDisabled"] = true
                }
                _ = self.disconnectClashSmart(lockId: lockId, coreEngine: engineSnap, langSnap: langSnap)
                _ = runShell("/usr/bin/dscacheutil -flushcache 2>/dev/null || true")
                self.showToast(L(langSnap, "Вся защита выключена, DNS сброшен", "All protection off, DNS flushed"))
                self.scheduleAutoIpRefresh(delay: 1.0)
            }
        }
    }

    func toggleClash(enable: Bool, completion: (() -> Void)? = nil) {
        guard !isEngineLocked, !isBusy("clash"), !isBusy("all") else {
            DispatchQueue.main.async { completion?() }
            return
        }
        if enable && !clashInstalled {
            onOpenControlCenter?(.settings)
            showToast(
                tr("Пакет \(activeEngineLabel) не установлен — установи его в мастере или Настройках → Обновления компонентов", "Package \(activeEngineLabel) is not installed — install it in Welcome setup or Settings → Component Updates"),
                importance: .critical
            )
            DispatchQueue.main.async { completion?() }
            return
        }
        if enable && isCompletelyUnconfigured {
            onOpenControlCenter?(.settings)
            showToast(tr("Сначала добавь подписку VPN или подключи VPS", "Add a VPN subscription or connect a VPS first"))
            DispatchQueue.main.async { completion?() }
            return
        }
        beginBusy("clash")
        let langSnap = lang
        let engineSnap = configStore.config.coreEngine
        let lockId = beginEngineLock(
            title: enable
                ? tr("Подключаю VPN", "Connecting VPN")
                : tr("Отключаю VPN", "Disconnecting VPN"),
            stage: enable
                ? tr("Подготавливаю ядро \(activeEngineLabel)…", "Preparing \(activeEngineLabel) core…")
                : tr("Закрываю туннель…", "Closing tunnel…"),
            icon: enable ? "network" : "network.slash",
            timeout: 35.0
        )
        pendingClashOn = enable
        let engineLabelSnap = activeEngineLabel
        let ksStillActiveSnap = wdInstalled && !wdDisabled
        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                self.endBusy("clash")
                self.endEngineLock(lockId)
                self.refreshAll()
                self.notifyReactiveDiagDirty(["core_tunnel", "tun_route", "world_ip", "core_configs"])
                DispatchQueue.main.async { completion?() }
            }
            if enable {
                let ok = self.connectClashSmart(lockId: lockId, coreEngine: engineSnap, langSnap: langSnap)
                if !ok {
                    DispatchQueue.main.async { self.pendingClashOn = nil }
                }
                self.showToast(ok ? L(langSnap, "VPN подключён (\(engineLabelSnap))", "VPN connected (\(engineLabelSnap))") : L(langSnap, "Не удалось запустить туннель — проверь раздел Установки", "Failed to start tunnel — check Setup"))
                if ok { self.scheduleAutoIpRefresh(delay: 1.6) }
            } else {
                let ok = self.disconnectClashSmart(lockId: lockId, coreEngine: engineSnap, langSnap: langSnap)
                if ok && ksStillActiveSnap {
                    self.showToast(L(langSnap, "VPN отключён · Kill Switch удерживает интернет закрытым (выключи Kill Switch для DIRECT)", "VPN disconnected · Kill Switch keeps internet locked (turn off Kill Switch for DIRECT)"))
                } else {
                    self.showToast(ok ? L(langSnap, "VPN отключён", "VPN disconnected") : L(langSnap, "Отправлена команда отключения", "Disconnect signal sent"))
                }
                self.scheduleAutoIpRefresh(delay: 1.0)
            }
        }
    }

    func reconnectClash() {
        guard !isEngineLocked, !isBusy("reconnect"), !isBusy("clash") else { return }
        beginBusy("reconnect")
        let engineSnap = configStore.config.coreEngine
        let secretSnap = configStore.config.clashApiSecret
        let langSnap = lang
        let lockId = beginEngineLock(
            title: tr("Переподключаю VPN", "Reconnecting VPN"),
            stage: tr("Перезапускаю ядро \(activeEngineLabel) и сбрасываю соединения…", "Restarting \(activeEngineLabel) & resetting connections…"),
            icon: "arrow.clockwise",
            timeout: 25.0
        )
        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                self.endBusy("reconnect")
                self.endEngineLock(lockId)
                self.refreshAll()
                self.notifyReactiveDiagDirty(["core_tunnel", "tun_route", "world_ip"])
            }
            _ = self.configStore.writeRuntimeConfigs()
            var targetGen = 1
            _ = self.mutateCoreDesiredState { d in
                let nextGen = ((d["generation"] as? Int) ?? 0) + 1
                targetGen = nextGen
                d["enabled"] = true
                d["engine"] = engineSnap.rawValue
                d["generation"] = nextGen
            }
            for _ in 0..<18 {
                usleep(350_000)
                let st = self.readCoreStatusStateSync()
                if let st, st.generation >= targetGen, !st.lastError.isEmpty {
                    break
                }
                let genReady = (st == nil) || (st!.generation >= targetGen && st!.running)
                if genReady
                    && !self.detectTunSync().isEmpty
                    && self.probeMihomoApiSync(coreEngine: engineSnap, clashApiSecret: secretSnap) {
                    break
                }
            }
            self.showToast(L(langSnap, "VPN переподключён", "VPN reconnected"))
            self.scheduleAutoIpRefresh(delay: 1.4)
        }
    }

    func resetRoutesToYamlDefaults() {
        guard apiConnected, !isBusy("save_routes") else { return }
        let targets: [(String, String)] = categoryGroups.compactMap { grp in
            guard let saved = yamlDefaultRoutes[grp.name], saved != grp.now else { return nil }
            return (grp.name, saved)
        }
        guard !targets.isEmpty else { return }
        let targetMap = Dictionary(uniqueKeysWithValues: targets)

        // Optimistic single-frame update so toolbar Undo/Save pills dismiss smoothly without layout jitter
        withAnimation(.snappy(duration: 0.18)) {
            self.categoryGroups = self.categoryGroups.map { grp in
                if let saved = targetMap[grp.name] {
                    return ProxyGroupItem(id: grp.id, name: grp.name, now: saved, all: grp.all)
                }
                return grp
            }
            for (grp, saved) in targets {
                self.groupResolvedNow[grp] = saved
                self.fallbackInfo.removeValue(forKey: grp)
            }
        }

        beginBusy("save_routes")
        let (baseUrl, secret) = readMihomoController()
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")

        let dg = DispatchGroup()
        let lock = NSLock()
        var okCount = 0

        for (grp, target) in targets {
            guard let encoded = grp.addingPercentEncoding(withAllowedCharacters: allowed),
                  let url = URL(string: "\(baseUrl)/proxies/\(encoded)") else { continue }
            var req = URLRequest(url: url, timeoutInterval: 3.0)
            req.httpMethod = "PUT"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !secret.isEmpty { req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["name": target])

            dg.enter()
            bgPingSession.dataTask(with: req) { _, resp, err in
                defer { dg.leave() }
                if err == nil, let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                    lock.lock(); okCount += 1; lock.unlock()
                }
            }.resume()
        }

        dg.notify(queue: .main) {
            self.endBusy("save_routes")
            self.scheduleAutoIpRefresh(delay: 0.9)
            if okCount == targets.count {
                self.showToast(self.tr("Изменения маршрутов отменены", "Route changes reverted"))
            } else {
                self.fetchMihomoApi()
                if okCount > 0 {
                    self.showToast(self.tr("Отменено \(okCount) из \(targets.count) маршрутов", "Reverted \(okCount) of \(targets.count) routes"))
                } else {
                    self.showToast(self.tr("Не удалось отменить изменения маршрутов", "Failed to revert route changes"))
                }
            }
            self.notifyReactiveDiagDirty(["tun_route", "world_ip"])
        }
    }

    func saveCurrentRoutesToConfig() {
        guard apiConnected, !isBusy("save_routes"), !changedRouteCategories.isEmpty else { return }
        let snapshot: [String: String] = Dictionary(uniqueKeysWithValues: categoryGroups.map { ($0.name, $0.now) })
        beginBusy("save_routes")
        if let v = snapshot["🌍 Мир"] { configStore.config.activeProfile.defaults.world = v }
        if let v = snapshot["🇷🇺 РФ"] { configStore.config.activeProfile.defaults.ru = v }
        if let v = snapshot["🇧🇾 РБ"] { configStore.config.activeProfile.defaults.by = v }
        if let v = snapshot["🇦🇿 АЗ"] { configStore.config.activeProfile.defaults.az = v }
        if let v = snapshot["🎮 Игры"] { configStore.config.activeProfile.defaults.games = v }
        if let v = snapshot["🔔 Push"] { configStore.config.activeProfile.defaults.push = v }
        if let v = snapshot["🧲 Торренты"] { configStore.config.activeProfile.defaults.torrents = v }
        if let v = snapshot["⭐ Исключения"] { configStore.config.activeProfile.defaults.exceptions = v }
        configStore.save()
        fallbackInfo = [:]
        preFallbackOrigin = [:]
        withAnimation(.snappy(duration: 0.18)) {
            self.yamlDefaultRoutes = self.readYamlDefaultRoutes()
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = self.configStore.writeRuntimeConfigs()
            self.vpsMonitor.pushSubgenStateToVPS(configStore: self.configStore, appState: nil)
            DispatchQueue.main.async {
                self.endBusy("save_routes")
                self.refreshLight()
                self.notifyReactiveDiagDirty(["core_configs", "tun_route", "vps_remote_profile"])
                self.showToast(ok
                    ? self.tr("Маршруты по умолчанию сохранены", "Default routes saved")
                    : self.tr("Не удалось сохранить маршруты по умолчанию", "Failed to save default routes"))
            }
        }
    }

    func fixOrApplyClashMi(applyYaml: Bool, completion: (() -> Void)? = nil) {
        autoApplyConfigToCore(reason: tr("Параметры ядра применены", "Core settings applied"), forceReload: true, completion: completion)
        notifyReactiveDiagDirty(["core_configs", "core_daemon"])
    }

    func toggleWatchdog(enable: Bool, completion: (() -> Void)? = nil) {
        guard !isEngineLocked, !isBusy("watchdog"), !isBusy("all") else {
            DispatchQueue.main.async { completion?() }
            return
        }
        if Self.isCoreDaemonReadySync() && FileManager.default.isWritableFile(atPath: CORE_CTL_DIR) {
            beginBusy("watchdog")
            pendingWdOn = enable
            _ = mutateCoreDesiredState { d in
                d["killswitchDisabled"] = !enable
                if enable {
                    d["resetKillswitch"] = ((d["resetKillswitch"] as? Int) ?? 0) + 1
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                guard let self = self else { return }
                self.refreshLight(force: true)
                self.notifyReactiveDiagDirty(["killswitch", "core_daemon", "world_ip"])
                self.showToast(enable
                    ? self.tr("Kill Switch включён", "Kill Switch enabled")
                    : self.tr("Kill Switch на паузе", "Kill Switch paused"))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.endBusy("watchdog")
                self?.refreshLight(force: true)
                completion?()
            }
            scheduleAutoIpRefresh(delay: 1.1)
            return
        }
        installSystemDaemonsInApp(startAfterInstall: false, completion: completion)
    }

    var externalIpSubtitle: String {
        if !hasPhysicalNetwork { return tr("Нет сети", "No network") }
        if wdFrozen { return tr("Сеть заморожена (Kill Switch)", "Network frozen (Kill Switch)") }
        if externalIpError { return tr("Нет ответа · проверь VPN / DNS", "No response · check VPN / DNS") }
        if externalIp.isEmpty { return tr("Определяется автоматически или по кнопке", "Auto-detected or click to check") }
        let targetIp = configStore.config.serverIp
        let actProf = configStore.config.activeProfile
        let mode = configStore.config.effectiveRoutingMode(for: actProf.routingMode, profileId: actProf.id)
        if mode.usesVps && configStore.config.hasConfiguredVps && externalIp == targetIp {
            return "\(externalIp) · VPS \(vpsCountryCode) (\(vpsCountryName))"
        }
        return clashConnected
            ? tr("\(externalIp) · через VPN", "\(externalIp) · via VPN")
            : tr("\(externalIp) · напрямую (без VPN)", "\(externalIp) · direct (no VPN)")
    }

    func scheduleAutoIpRefresh(delay: Double = 1.4) {
        let schedule = { [weak self] in
            guard let self = self else { return }
            self.ipAutoWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.checkExternalIp(silent: true, retryCount: 0)
            }
            self.ipAutoWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
        if Thread.isMainThread { schedule() } else { DispatchQueue.main.async(execute: schedule) }
    }

    private static let httpDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return df
    }()

    func checkExternalIp(silent: Bool = false, retryCount: Int = 0) {
        guard !SecretsVault.isCliTestMode && SecretsVault.sandboxRootUrl == nil else { return }
        if isBusy("ip") {
            if silent {
                scheduleAutoIpRefresh(delay: 1.5)
            }
            return
        }
        if !hasPhysicalNetwork {
            externalIp = ""
            externalIpError = false
            if !silent {
                showToast(tr("Нет подключения к Wi‑Fi или Ethernet", "No Wi‑Fi or Ethernet connection"))
            }
            return
        }
        if wdFrozen {
            externalIpError = true
            externalIp = ""
            if !silent { showToast(tr("Сеть заморожена Kill Switch", "Network frozen by Kill Switch")) }
            return
        }
        let targetIp = configStore.config.serverIp
        beginBusy("ip")
        DispatchQueue.global(qos: .utility).async {
            let endpoints = [
                "https://api4.ipify.org",
                "https://ipv4.icanhazip.com",
                "https://api.ipify.org"
            ]
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 4.0
            cfg.timeoutIntervalForResource = 5.0
            let session = URLSession(configuration: cfg)
            defer { session.finishTasksAndInvalidate() }

            var foundIp = ""
            var detectedSkew: Int? = nil

            for ep in endpoints {
                guard let url = URL(string: ep) else { continue }
                let sem = DispatchSemaphore(value: 0)
                let lock = NSLock()
                var body = ""
                var dateHdr: String? = nil
                session.dataTask(with: url) { data, resp, err in
                    var b = ""
                    if err == nil, let d = data, let s = String(data: d, encoding: .utf8) {
                        b = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    let dh = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Date")
                    lock.lock()
                    body = b
                    dateHdr = dh
                    lock.unlock()
                    sem.signal()
                }.resume()
                _ = sem.wait(timeout: .now() + 4.5)

                lock.lock()
                let bodySnap = body
                let dateSnap = dateHdr
                lock.unlock()

                let parts = bodySnap.split(separator: ".")
                if parts.count == 4 && parts.allSatisfy({ Int($0).map { (0...255).contains($0) } ?? false }) {
                    foundIp = bodySnap
                    if let dh = dateSnap, let serverDate = Self.httpDateFormatter.date(from: dh) {
                        detectedSkew = Int(abs(serverDate.timeIntervalSinceNow))
                    }
                    break
                }
            }

            DispatchQueue.main.async {
                self.endBusy("ip")
                if let skew = detectedSkew {
                    self.clockSkewSeconds = skew
                }
                if !foundIp.isEmpty {
                    self.externalIp = foundIp
                    self.externalIpError = false
                    UserDefaults.standard.set(foundIp, forKey: "shytokryto.lastExternalIp")
                    if !silent {
                        self.showToast((!targetIp.isEmpty && foundIp == targetIp) ? "IP: \(foundIp) (VPS \(self.vpsCountryCode) ✓)" : "IP: \(foundIp)")
                    }
                } else if silent && retryCount < 2 && !self.wdFrozen {
                    let nextDelay: Double = (retryCount == 0) ? 2.0 : 3.0
                    DispatchQueue.main.asyncAfter(deadline: .now() + nextDelay) { [weak self] in
                        self?.checkExternalIp(silent: true, retryCount: retryCount + 1)
                    }
                } else {
                    self.externalIp = ""
                    self.externalIpError = true
                    if !silent {
                        self.showToast(self.tr("Нет ответа · проверь VPN / DNS", "No response · check VPN / DNS"))
                    }
                }
                self.notifyReactiveDiagDirty(["world_ip", "clock_skew"])
            }
        }
    }

    func flushDns(completion: (() -> Void)? = nil) {
        guard !isBusy("dns") else {
            DispatchQueue.main.async { completion?() }
            return
        }
        let langSnap = lang
        beginBusy("dns")
        DispatchQueue.global(qos: .userInitiated).async {
            let daemonSupportsDnsFlush = Self.isCoreDaemonReadySync()
                && FileManager.default.isWritableFile(atPath: CORE_CTL_DIR)
                && ((try? String(contentsOfFile: CORE_SH, encoding: .utf8))?.contains("flushDnsNonce") == true)
            if daemonSupportsDnsFlush {
                _ = runShell("/usr/bin/dscacheutil -flushcache 2>/dev/null || true")
                if self.mutateCoreDesiredState({ d in
                    d["flushDnsNonce"] = ((d["flushDnsNonce"] as? Int) ?? 0) + 1
                }) {
                    usleep(200_000)
                    self.endBusy("dns")
                    self.showToast(L(langSnap, "Кэш DNS сброшен", "DNS cache flushed"))
                    self.notifyReactiveDiagDirty(["dns_fakeip", "doh_resolvers", "dev_localhost"])
                    DispatchQueue.main.async { completion?() }
                    return
                }
            }
            let (rc, _) = runAdminShell("dscacheutil -flushcache; killall -HUP mDNSResponder")
            self.endBusy("dns")
            self.showToast(rc == 0 ? L(langSnap, "Кэш DNS сброшен", "DNS cache flushed") : L(langSnap, "Отменено", "Canceled"))
            if rc == 0 {
                self.notifyReactiveDiagDirty(["dns_fakeip", "doh_resolvers", "dev_localhost"])
            }
            DispatchQueue.main.async { completion?() }
        }
    }

    func localLogUrls() -> [URL] {
        let fm = FileManager.default
        let coreLog = URL(fileURLWithPath: "/var/log/shytokryto-core.log")
        let hcLog = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/shytokryto-healthcheck.log")
        var urls: [URL] = []
        if SecretsVault.sandboxRootUrl == nil && fm.fileExists(atPath: coreLog.path) {
            urls.append(coreLog)
        }
        if fm.fileExists(atPath: hcLog.path) {
            urls.append(hcLog)
        }
        return urls
    }

    func localLogsSizeBytes() -> UInt64 {
        let fm = FileManager.default
        var total: UInt64 = 0
        let corePath = "/var/log/shytokryto-core.log"
        if SecretsVault.sandboxRootUrl == nil, fm.fileExists(atPath: corePath) {
            var st = stat()
            if stat(corePath, &st) == 0 && st.st_size > 0 {
                total += UInt64(st.st_size)
            }
        }
        let hcPath = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/shytokryto-healthcheck.log").path
        if fm.fileExists(atPath: hcPath) {
            var st = stat()
            if stat(hcPath, &st) == 0 && st.st_size > 0 {
                total += UInt64(st.st_size)
            }
        }
        return total
    }

    func localLogsSubtitle() -> String {
        let sz = localLogsSizeBytes()
        if sz == 0 {
            return tr(
                "Только ошибки (error, 0600), Fake-IP только в RAM · сейчас 0 Б",
                "Errors only (0600), RAM-only Fake-IP · currently 0 B"
            )
        }
        let fmt = ByteCountFormatter()
        fmt.countStyle = .file
        let szStr = fmt.string(fromByteCount: Int64(min(sz, UInt64(Int64.max))))
        return tr(
            "Только ошибки (error, 0600), Fake-IP только в RAM · \(szStr)",
            "Errors only (0600), RAM-only Fake-IP · \(szStr)"
        )
    }

    func revealLocalLogsInFinder() {
        let fm = FileManager.default
        let urls = localLogUrls()
        if !urls.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
            return
        }
        let logsDir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs", isDirectory: true)
        NSWorkspace.shared.activateFileViewerSelecting([logsDir])
    }

    func clearLocalLogs(completion: (() -> Void)? = nil) {
        guard !isBusy("clear_logs") else {
            DispatchQueue.main.async { completion?() }
            return
        }
        let langSnap = lang
        beginBusy("clear_logs")
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let hcUrl = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/shytokryto-healthcheck.log")
            if fm.fileExists(atPath: hcUrl.path) {
                if let fh = try? FileHandle(forWritingTo: hcUrl) {
                    try? fh.truncate(atOffset: 0)
                    try? fh.close()
                } else {
                    try? Data().write(to: hcUrl, options: .atomic)
                }
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: hcUrl.path)
            }
            if SecretsVault.sandboxRootUrl == nil {
                try? fm.removeItem(atPath: "/tmp/shytokryto-healthcheck.log")
                let daemonSupportsClearLog = Self.isCoreDaemonReadySync()
                    && fm.isWritableFile(atPath: CORE_CTL_DIR)
                    && ((try? String(contentsOfFile: CORE_SH, encoding: .utf8))?.contains("clearLogNonce") == true)
                if daemonSupportsClearLog {
                    if self.mutateCoreDesiredState({ d in
                        d["clearLogNonce"] = ((d["clearLogNonce"] as? Int) ?? 0) + 1
                    }) {
                        usleep(200_000)
                        self.endBusy("clear_logs")
                        self.showToast(L(langSnap, "Локальные логи очищены", "Local logs cleared"))
                        DispatchQueue.main.async { completion?() }
                        return
                    }
                }
                if fm.fileExists(atPath: "/var/log/shytokryto-core.log") {
                    var st = stat()
                    if stat("/var/log/shytokryto-core.log", &st) == 0 && st.st_size > 0 {
                        let (rc, _) = runAdminShell("if [ -L /var/log/shytokryto-core.log ]; then rm -f /var/log/shytokryto-core.log && install -m 600 -o root -g wheel /dev/null /var/log/shytokryto-core.log; else : > /var/log/shytokryto-core.log && chmod 600 /var/log/shytokryto-core.log; fi")
                        self.endBusy("clear_logs")
                        self.showToast(rc == 0 ? L(langSnap, "Локальные логи очищены", "Local logs cleared") : L(langSnap, "Отменено", "Canceled"))
                        DispatchQueue.main.async { completion?() }
                        return
                    }
                }
            }
            self.endBusy("clear_logs")
            self.showToast(L(langSnap, "Локальные логи очищены", "Local logs cleared"))
            DispatchQueue.main.async { completion?() }
        }
    }

    func openUrl(_ str: String) {
        if let u = URL(string: str) { NSWorkspace.shared.open(u) }
    }

    /// Builds an ordered daemon teardown script: bootout killswitch before core so PF doesn't stall traffic when utun drops, flush anchor & release any stored PF token.
    private static func daemonRemovalScript(removeStateDbAndLegacy: Bool) -> String {
        var parts = [
            "launchctl bootout system/local.shytokryto.killswitch 2>/dev/null || true",
            "launchctl bootout system/local.clash.watchdog 2>/dev/null || true",
            "launchctl bootout system/local.shytokryto.core 2>/dev/null || true",
            "pfctl -a com.apple/shytokryto -F all 2>/dev/null || true",
            "if [ -s /var/run/shytokryto-pf.token ]; then tok=\"$(cat /var/run/shytokryto-pf.token 2>/dev/null | tr -cd '0-9')\"; [ -n \"$tok\" ] && pfctl -X \"$tok\" 2>/dev/null || true; fi"
        ]
        var rmTargets = "/Library/LaunchDaemons/local.shytokryto.core.plist /Library/LaunchDaemons/local.shytokryto.killswitch.plist /usr/local/bin/shytokryto-cored.sh /usr/local/bin/shytokryto-killswitch.sh /etc/pf.shytokryto-killswitch.conf /var/db/shytokryto-killswitch.disabled /var/run/shytokryto-killswitch.frozen /var/run/shytokryto-killswitch.armed /var/run/shytokryto-killswitch.reset /var/run/shytokryto-killswitch.pipe /var/run/shytokryto-pf.token /var/run/shytokryto-cored-child.pid /var/run/shytokryto-captive-until /var/log/shytokryto-core.log"
        if removeStateDbAndLegacy {
            rmTargets += " /var/db/shytokryto /Library/LaunchDaemons/local.clash.watchdog.plist /usr/local/bin/clash-watchdog.sh /etc/pf.clash-freeze.conf /var/db/clash-watchdog.disabled /var/run/clash-watchdog.frozen /var/run/clash-watchdog.armed /var/run/clash-watchdog.reset /var/run/clash-watchdog.pipe"
        }
        parts.append("rm -rf \(rmTargets)")
        if removeStateDbAndLegacy {
            parts.append("dscacheutil -flushcache 2>/dev/null || true")
            parts.append("killall -HUP mDNSResponder 2>/dev/null || true")
        }
        return parts.joined(separator: "; ")
    }

    func resetThisMacConfiguration() {
        let cfgSnapshot = configStore.config
        let langSnap = lang
        guard !isEngineLocked, !isBusy("mac_reset"), !isBusy("full_reset") else { return }
        guard confirmDialog(
            title: tr("Сбросить настройки этого Mac?", "Reset this Mac's configuration?"),
            message: tr(
                "Будут удалены только профили этого Mac и неиспользуемые ссылки на VPS (сам сервер, 3x-ui, Caddy и другие компьютеры Mac не пострадают).\n\nАктивный туннель будет остановлен, Kill Switch снят, локальные ключи SecretsVault и управляемый SSH-алиас очищены, а приложение вернётся к начальному экрану приветствия.\n\nСистемные службы и пакеты (sing-box, mihomo, LuLu) останутся для быстрой повторной настройки.",
                "Only this Mac's synced profiles and unused links on your VPS will be removed (the VPS server, 3x-ui, Caddy, and other Macs remain untouched).\n\nThe active tunnel will stop, Kill Switch will disarm, local SecretsVault keys and managed SSH alias will be cleared, and the app will return to the Welcome setup screen.\n\nSystem daemons and packages (sing-box, mihomo, LuLu) remain installed for fast re-setup."
            ),
            confirmTitle: tr("Сбросить настройки", "Reset Mac"),
            cancelTitle: tr("Отмена", "Cancel"),
            destructive: true
        ) else { return }

        let runReset = {
            self.beginBusy("mac_reset")
            var steps = [
                EngineLockStep(title: L(langSnap, "Отзыв профилей этого Mac на VPS", "Revoking this Mac's profiles on VPS"), status: .active),
                EngineLockStep(title: L(langSnap, "Остановка туннеля и снятие Kill Switch", "Stopping tunnel & disarming Kill Switch"), status: .pending),
                EngineLockStep(title: L(langSnap, "Очистка ключей SecretsVault и профилей", "Clearing SecretsVault, SSH alias & profiles"), status: .pending),
                EngineLockStep(title: L(langSnap, "Возврат к экрану приветствия", "Returning to Welcome setup"), status: .pending)
            ]
            let lockId = self.beginEngineLock(
                title: L(langSnap, "Сброс настроек этого Mac", "Resetting This Mac"),
                stage: steps[0].title,
                icon: "arrow.counterclockwise.circle.fill",
                timeout: 45.0
            )
            self.updateEngineSteps(lockId, stage: steps[0].title, steps: steps)

            DispatchQueue.global(qos: .userInitiated).async {
                // Step 1: Remove only this Mac's profiles from VPS (leave VPS & other Macs intact)
                self.vpsMonitor.stopPanelTunnel()
                _ = self.vpsMonitor.removeThisMacProfilesFromVPS(config: cfgSnapshot, timeout: 8)

                // Step 2: Stop tunnel & disarm Kill Switch + flush DNS
                steps[0].status = .done
                steps[1].status = .active
                self.updateEngineSteps(lockId, stage: steps[1].title, steps: steps)
                if FileManager.default.isWritableFile(atPath: CORE_CTL_DIR) {
                    _ = self.mutateCoreDesiredState { d in
                        d["enabled"] = false
                        d["killswitchDisabled"] = true
                        d["clearLogNonce"] = ((d["clearLogNonce"] as? Int) ?? 0) + 1
                        d["generation"] = ((d["generation"] as? Int) ?? 0) + 1
                    }
                    usleep(700_000)
                }
                if SecretsVault.sandboxRootUrl == nil {
                    DispatchQueue.main.async { self.flushDns() }
                }

                // Step 3: Clear local SecretsVault, caches, managed SSH alias, and reset configStore
                steps[1].status = .done
                steps[2].status = .active
                self.updateEngineSteps(lockId, stage: steps[2].title, steps: steps)
                let fm = FileManager.default
                try? fm.removeItem(at: SecretsVault.vaultFileUrl)
                try? fm.removeItem(at: SecretsVault.runtimeSecretsUrl)
                for auxName in ["vps_health.json", "provider_status.json", "bg_check_status.json", "ui_state.json", "rules_status.json"] {
                    try? fm.removeItem(at: SUPPORT_DIR.appendingPathComponent(auxName))
                }
                if SecretsVault.sandboxRootUrl == nil {
                    try? fm.removeItem(at: fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/shytokryto-healthcheck.log"))
                    try? fm.removeItem(atPath: "/tmp/shytokryto-healthcheck.log")
                }
                if let items = try? fm.contentsOfDirectory(at: SUPPORT_DIR, includingPropertiesForKeys: nil) {
                    for u in items where u.lastPathComponent.hasPrefix("provider_cache") && u.pathExtension == "json" {
                        try? fm.removeItem(at: u)
                    }
                }
                VPSMonitor.removeManagedSshAliasesFromUserConfig()
                let ud = UserDefaults.standard
                for k in [
                    "shytokryto.vpsUptimeSeconds",
                    "shytokryto.vpsUptimeFetchedAt",
                    "shytokryto.vpsRebootRequired",
                    "shytokryto.lastSyncedSubgenSha256",
                    "shytokryto.chainFailedMap",
                    "shytokryto.azCompatOrder",
                    "shytokryto.subStatusById"
                ] {
                    ud.removeObject(forKey: k)
                }
                DispatchQueue.main.sync {
                    self.vpsMonitor.health = nil
                    self.vpsMonitor.lastError = nil
                    self.vpsMonitor.statusNote = ""
                    self.vpsMonitor.vpsUptimeSeconds = nil
                    self.vpsMonitor.vpsRebootRequired = false
                    self.subStatusById.removeAll()
                    self.subTestResultsById.removeAll()
                    self.resetStaleFallbackState()
                    self.chainFailedNodes.removeAll()
                    self.chainFailedTimestamps.removeAll()
                    self.configStore.config = ShytokrytoConfig()
                    self.syncActiveProfileTogglesFromConfig()
                }
                self.configStore.save()
                _ = self.configStore.writeRuntimeConfigs(refreshSubscription: false)

                // Step 4: Return cleanly to Welcome onboarding
                steps[2].status = .done
                steps[3].status = .active
                self.updateEngineSteps(lockId, stage: steps[3].title, steps: steps)
                usleep(250_000)
                steps[3].status = .done
                self.updateEngineSteps(lockId, stage: L(langSnap, "Готово", "Done"), steps: steps)
                usleep(200_000)

                DispatchQueue.main.async {
                    ud.set(false, forKey: "shytokryto.hasCompletedOnboarding")
                    self.showOnboardingOverlay = true
                    self.endBusy("mac_reset")
                    self.endEngineLock(lockId)
                    self.notifyReactiveDiagDirty(["core_configs", "core_tunnel", "killswitch", "subs_list", "file_security", "world_ip"])
                    self.refreshLight(force: true)
                    self.refreshAll()
                    self.showToast(L(langSnap, "Настройки этого Mac сброшены", "This Mac's configuration reset"))
                }
            }
        }

        if cfgSnapshot.requireBiometricAuth {
            authLock.verifyOwnerOnce(
                reason: tr("Подтверди сброс настроек этого Mac", "Authenticate to reset this Mac")
            ) { ok in
                guard ok else { return }
                runReset()
            }
        } else {
            runReset()
        }
    }

    func fullRollbackEverything() {
        let cfgSnapshot = configStore.config
        let langSnap = lang
        guard !isEngineLocked, !isBusy("full_reset"), !isBusy("mac_reset") else { return }
        guard confirmDialog(
            title: tr("Полностью удалить shytokryto с Mac?", "Uninstall shytokryto from this Mac?"),
            message: tr(
                "Будут полностью удалены:\n• Профили этого Mac на VPS (сам сервер, 3x-ui и другие Mac останутся целы)\n• Службы ядра, Kill Switch (pf), LaunchAgent и кэш DNS\n• Запреты на обновление ПО (brew unpin sing-box mihomo и HOMEBREW_FORBIDDEN_* в ~/.zshrc)\n• Политики браузеров, управляемый SSH-алиас, SecretsVault, CLI и shytokryto.app\n\nПакеты sing-box, mihomo и LuLu останутся в системе (откреплены в Homebrew).",
                "This will completely remove:\n• This Mac's profiles on your VPS (the VPS itself & other Macs stay 100% intact)\n• Core daemon, Kill Switch (pf), LaunchAgent & DNS cache\n• Software update locks (brew unpin sing-box mihomo & HOMEBREW_FORBIDDEN_* in ~/.zshrc)\n• Browser policies, managed SSH alias, SecretsVault, CLI & shytokryto.app\n\nsing-box, mihomo, and LuLu remain installed (unpinned in Homebrew)."
            ),
            confirmTitle: tr("Удалить полностью", "Uninstall"),
            cancelTitle: tr("Отмена", "Cancel"),
            destructive: true
        ) else { return }

        let runUninstall = {
            self.beginBusy("full_reset")
            var steps = [
                EngineLockStep(title: L(langSnap, "Отзыв профилей этого Mac на VPS", "Removing this Mac's profiles from VPS"), status: .active),
                EngineLockStep(title: L(langSnap, "Удаление служб ядра, Kill Switch (pf) и LaunchAgent", "Removing daemons, pf Kill Switch & LaunchAgent"), status: .pending),
                EngineLockStep(title: L(langSnap, "Снятие блокировок обновлений ПО, политик и алиасов", "Removing software update locks, browser policies & aliases"), status: .pending),
                EngineLockStep(title: L(langSnap, "Удаление ключей, настроек и shytokryto.app", "Removing vault, settings & shytokryto.app"), status: .pending)
            ]
            let lockId = self.beginEngineLock(
                title: L(langSnap, "Удаление shytokryto с Mac", "Uninstalling shytokryto"),
                stage: steps[0].title,
                icon: "trash.circle.fill",
                timeout: 90.0
            )
            self.updateEngineSteps(lockId, stage: steps[0].title, steps: steps)

            DispatchQueue.global(qos: .userInitiated).async {
                // Step 1: Revoke ONLY this Mac's profiles from VPS (keep VPS & other users untouched)
                self.vpsMonitor.stopPanelTunnel()
                _ = self.vpsMonitor.removeThisMacProfilesFromVPS(config: cfgSnapshot, timeout: 8)

                // Step 2: Remove root LaunchDaemons, pf Kill Switch, LaunchAgent, and flush DNS
                steps[0].status = .done
                steps[1].status = .active
                self.updateEngineSteps(lockId, stage: steps[1].title, steps: steps)

                let fm = FileManager.default
                if SecretsVault.sandboxRootUrl == nil {
                    let hasDaemons = fm.fileExists(atPath: CORE_PLIST) || fm.fileExists(atPath: KS_PLIST) || fm.fileExists(atPath: "/var/db/shytokryto")
                    if hasDaemons {
                        let (adminRc, _) = runAdminShell(Self.daemonRemovalScript(removeStateDbAndLegacy: true))
                        if adminRc != 0 && (fm.fileExists(atPath: CORE_PLIST) || fm.fileExists(atPath: KS_PLIST)) {
                            DispatchQueue.main.async {
                                self.endBusy("full_reset")
                                self.endEngineLock(lockId)
                                self.showToast(L(langSnap, "Удаление отменено — нужны права администратора", "Uninstall cancelled — administrator privileges required"))
                            }
                            return
                        }
                    } else {
                        DispatchQueue.main.async { self.flushDns() }
                    }
                    _ = runShell("launchctl bootout \"gui/$(id -u)/local.shytokryto.healthcheck\" 2>/dev/null || true; rm -f \"$HOME/Library/LaunchAgents/local.shytokryto.healthcheck.plist\" \"$HOME/Library/Logs/shytokryto-healthcheck.log\" /tmp/shytokryto-healthcheck.log")
                }

                // Step 3: Remove software update pins/blocks, browser policies, SSH aliases & Login Item
                steps[1].status = .done
                steps[2].status = .active
                self.updateEngineSteps(lockId, stage: steps[2].title, steps: steps)

                if SecretsVault.sandboxRootUrl == nil {
                    let allBrowsers = self.scanInstalledBrowsers()
                    for br in allBrowsers {
                        if br.engine == .chromium {
                            for k in ["DnsOverHttpsMode", "DefaultGeolocationSetting", "BlockThirdPartyCookies", "WebRtcIPHandling", "QuicAllowed"] {
                                _ = runExec("/usr/bin/defaults", ["delete", br.id, k])
                            }
                            if let sp = br.supportPath {
                                let extDir = sp + "/External Extensions"
                                _ = runExec("/bin/rm", ["-f",
                                    extDir + "/\(EXT_TIMEZONE).json",
                                    extDir + "/\(EXT_UBLOCK_LITE).json",
                                    extDir + "/\(EXT_WEBRTC).json"
                                ])
                            }
                        } else if br.engine == .gecko {
                            Self.mutateGeckoPrefsPlist(bundleId: br.id) { d in
                                for k in ["EnterprisePoliciesEnabled", "DNSOverHTTPS", "Permissions", "Preferences", "ExtensionSettings"] {
                                    d.removeValue(forKey: k)
                                }
                            }
                        }
                    }

                    let unlockSoftwareAndShell = #"""
export PATH="/opt/homebrew/bin:/usr/local/bin:/Library/Frameworks/Python.framework/Versions/Current/bin:$PATH"
if command -v brew >/dev/null 2>&1; then
    HOMEBREW_FORBIDDEN_FORMULAE="" HOMEBREW_FORBIDDEN_CASKS="" brew unpin sing-box mihomo >/dev/null 2>&1 || true
fi
PY_BIN=""
for _py in /opt/homebrew/bin/python3 /usr/local/bin/python3 /Library/Frameworks/Python.framework/Versions/Current/bin/python3 /Library/Frameworks/Python.framework/Versions/3.*/bin/python3; do
    if [ -x "$_py" ]; then PY_BIN="$_py"; break; fi
done
if [ -z "$PY_BIN" ] && [ -x /usr/bin/python3 ] && (xcode-select -p >/dev/null 2>&1 || [ -d /Library/Developer/CommandLineTools/usr/bin ]); then
    PY_BIN="/usr/bin/python3"
fi
if [ -n "$PY_BIN" ]; then
"$PY_BIN" - <<'PYEOF'
import os
zshrc = os.path.expanduser("~/.zshrc")
if os.path.exists(zshrc):
    lines = open(zshrc, encoding="utf-8", errors="ignore").splitlines()
    out = []
    skip_block = False
    for ln in lines:
        s = ln.strip()
        if s in ("# === SHYTOKRYTO ALIASES ===", "# === CLASH-MI-ER ALIASES ==="):
            skip_block = True
            continue
        if skip_block:
            if s in ("# === END SHYTOKRYTO ALIASES ===", "# === END CLASH-MI-ER ALIASES ==="):
                skip_block = False
            continue
        if s in (
            '# === SHYTOKRYTO HOMEBREW LOCK ===',
            'export HOMEBREW_FORBIDDEN_CASKS="lulu"',
            'export HOMEBREW_FORBIDDEN_FORMULAE="sing-box mihomo"',
        ):
            continue
        out.append(ln)
    cleaned = "\n".join(out).strip("\n")
    with open(zshrc, "w", encoding="utf-8") as f:
        f.write((cleaned + "\n") if cleaned else "")
PYEOF
fi
rm -f "$HOME/.zshrc.shytokryto.bak" "$HOME/.local/bin/shytokryto"
osascript -e 'tell application "System Events" to if (exists login item "shytokryto") then delete login item "shytokryto"' 2>/dev/null || true
"""#
                    _ = runShell(unlockSoftwareAndShell)
                    let cliPyPath = SUPPORT_DIR.appendingPathComponent("cli.py").path
                    if fm.fileExists(atPath: cliPyPath) {
                        _ = runExec(resolvePython3Path(), [cliPyPath, "mcp", "disconnect", "all", "--json"])
                    }
                    try? SMAppService.mainApp.unregister()
                    VPSMonitor.removeManagedSshAliasesFromUserConfig()
                }

                // Step 4: Delete SecretsVault, Support dir, Preferences, App bundle & quit
                steps[2].status = .done
                steps[3].status = .active
                self.updateEngineSteps(lockId, stage: steps[3].title, steps: steps)
                usleep(250_000)

                try? fm.removeItem(at: SecretsVault.keyDirUrl)
                try? fm.removeItem(at: SecretsVault.supportDirUrl)
                let sshControlTmp = "/tmp/shytokryto-ssh-\(getuid())"
                try? fm.removeItem(atPath: sshControlTmp)
                if SecretsVault.sandboxRootUrl == nil {
                    _ = runShell("defaults delete local.shytokryto.menubar 2>/dev/null || true")
                }

                steps[3].status = .done
                self.updateEngineSteps(lockId, stage: L(langSnap, "Удаление завершено", "Uninstall complete"), steps: steps)
                usleep(250_000)

                if SecretsVault.sandboxRootUrl == nil {
                    let escapedBundle = Bundle.main.bundlePath.replacingOccurrences(of: "'", with: "'\\''")
                    let rmApp = "(sleep 1 && rm -rf '\(escapedBundle)' \"$HOME/Applications/shytokryto.app\" \"/Applications/shytokryto.app\") >/dev/null 2>&1 &"
                    _ = runShell(rmApp)
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                } else {
                    DispatchQueue.main.async {
                        self.endBusy("full_reset")
                        self.endEngineLock(lockId)
                    }
                }
            }
        }

        if cfgSnapshot.requireBiometricAuth {
            authLock.verifyOwnerOnce(
                reason: tr("Подтверди полное удаление shytokryto", "Authenticate to uninstall shytokryto")
            ) { ok in
                guard ok else { return }
                runUninstall()
            }
        } else {
            runUninstall()
        }
    }
}

