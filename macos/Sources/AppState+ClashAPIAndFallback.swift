// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import Foundation
import SwiftUI

extension AppState {
    func toggleCaptivePortalPause() {
        guard !isEngineLocked else { return }
        if !coreDaemonInstalled {
            installSystemDaemonsInApp(startAfterInstall: false)
            return
        }
        if isCaptivePortalActive {
            captivePortalUntil = nil
            let shouldReconnect = wasVpnOnBeforeCaptive || readCoreDesiredFlagSync("resumeAfterCaptive", fallback: true)
            wasVpnOnBeforeCaptive = false
            _ = mutateCoreDesiredState { d in
                d["captiveUntil"] = 0
                d["resumeAfterCaptive"] = false
                if shouldReconnect {
                    d["enabled"] = true
                    d["generation"] = ((d["generation"] as? Int) ?? 0) + 1
                }
            }
            showToast(tr("Гостевой режим завершён · защита возвращена", "Captive Wi‑Fi finished · protection restored"), systemNotify: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                self?.refreshAll()
                self?.scheduleAutoIpRefresh(delay: 1.0)
                self?.notifyReactiveDiagDirty(["killswitch", "core_tunnel", "world_ip"])
            }
        } else {
            let shouldResume = clashConnected || effectiveClashOn || wdFrozen || readCoreDesiredFlagSync("enabled", fallback: false)
            wasVpnOnBeforeCaptive = shouldResume
            let until = Date().addingTimeInterval(300)
            captivePortalUntil = until
            _ = mutateCoreDesiredState { d in
                d["resumeAfterCaptive"] = shouldResume
                d["captiveUntil"] = Int(until.timeIntervalSince1970)
                d["enabled"] = false
            }
            showToast(tr("Пауза защиты на 5 минут включена · войди в гостевой Wi‑Fi", "5-minute protection pause enabled · sign in to Wi‑Fi"), systemNotify: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.refreshLight(force: true)
                self?.notifyReactiveDiagDirty(["killswitch", "core_tunnel", "world_ip"])
            }
        }
    }

    var hasDetectedRouteIssue: Bool {
        guard apiConnected, clashConnected else { return false }
        if !preFallbackOrigin.isEmpty { return true }
        if proxyDelays["DIRECT"] == -1 { return false }
        for cat in categoryGroups {
            if cat.now == "DIRECT" || cat.now == "REJECT" { continue }
            if resolvedDelay(for: cat.now) == -1 { return true }
        }
        var keys: [String] = []
        let mode = configStore.config.routingMode
        let ruleTargets = Set(configStore.config.activeProfile.rules.filter(\.enabled).map { ConfigStore.normalizeLegacyRoute($0.target) })
        if mode.usesVpn {
            keys.append("VPN Авто")
            // Active categories (`categoryGroups` above) already catch broken direction VPN pools when selected.
            // Only inspect direction pools separately if referenced directly by a custom user rule.
            for dirPool in ["VPN РФ Авто", "VPN РФ", "VPN РБ Авто", "VPN РБ", "VPN АЗ Авто", "VPN АЗ"] where ruleTargets.contains(dirPool) {
                keys.append(dirPool)
            }
        }
        if mode.usesVps {
            keys.append("VPS")
        }
        if mode == .dual {
            keys.append("VPN Авто → VPS")
        }
        for key in keys {
            if groupResolvedNow[key] != nil || proxyDelays[key] != nil {
                if resolvedDelay(for: key) == -1 { return true }
            }
        }
        if mode.usesVps,
           let vpsLeaf = resolveLeafName(for: vpsDialerGroupName()),
           chainFailedNodes.contains(vpsLeaf) {
            return true
        }
        return false
    }

    var defaultSystemBrowserName: String {
        if !(ProcessInfo.processInfo.environment["SHYTOKRYTO_SANDBOX_DIR"] ?? "").isEmpty,
           let mocked = detectedBrowsers.first(where: { $0.isDefault })?.name {
            return mocked
        }
        guard let targetUrl = URL(string: "https://example.com"),
              let appUrl = NSWorkspace.shared.urlForApplication(toOpen: targetUrl) else {
            return "Safari"
        }
        if let bundle = Bundle(url: appUrl),
           let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String) {
            return name
        }
        return appUrl.deletingPathExtension().lastPathComponent
    }

    var autoPingIntervalLabel: String {
        switch autoPingInterval {
        case 15: return tr("Live · 15 с", "Live · 15s")
        case 30: return tr("30 с", "30s")
        case 60: return tr("1 мин", "1 min")
        case 120: return tr("2 мин", "2 min")
        case 300: return tr("5 мин", "5 min")
        case 600: return tr("10 мин", "10 min")
        default:
            if autoPingInterval < 60 {
                return "\(max(1, autoPingInterval)) " + tr("с", "s")
            }
            return "\(max(1, autoPingInterval / 60)) " + tr("мин", "min")
        }
    }

    func onPeriodicTick() {
        if isSystemSleeping { return }

        // Auto-resume VPN & Kill Switch when 5-minute Captive Portal window expires
        if handleExpiredCaptiveIfNeeded() {
            return
        }

        let routesVisible = isRoutesTabVisible

        // Skip network probes while physical Wi-Fi / Ethernet is down (prevents false ✕ node bans while offline)
        guard hasPhysicalNetwork else { return }

        // 1. Live-ping mode: active ONLY while Routes tab is visible, honoring user's autoPingInterval!
        if autoPingEnabled && routesVisible && apiConnected && clashConnected && !bgPingInFlight && !isBusy("ping") && !isBusy("heal") && !isMenuOpen {
            let intervalSec = Double(max(30, autoPingInterval))
            let fullDue = lastFullPingDate.map { Date().timeIntervalSince($0) >= max(300.0, intervalSec) } ?? true
            if fullDue {
                measureDelays(silent: true)
                return
            }
            let due = lastPingDate.map { Date().timeIntervalSince($0) >= intervalSec } ?? true
            if due {
                measureActiveDelays()
                return
            }
        }

        let bgCheckRecent: Bool = {
            let bgStatusUrl = SUPPORT_DIR.appendingPathComponent("bg_check_status.json")
            guard let data = try? Data(contentsOf: bgStatusUrl),
                  let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let ts = doc["checkedAt"] as? Double ?? (doc["checkedAt"] as? Int).map(Double.init) else {
                return false
            }
            return (Date().timeIntervalSince1970 - ts) < 300.0
        }()

        // 2. Periodic local subscription refresh (every 6h on both sing-box & mihomo)
        if autoRefreshSubEnabled && clashConnected && !isEngineLocked && configStore.config.routingMode.usesVpn && !subRefreshRunning && !isSilentAutoHealing && !bgCheckRecent {
            let subDue: Bool = {
                if let last = lastAutoSubRefreshDate {
                    return Date().timeIntervalSince(last) >= 21600.0
                }
                let enabledSubs = configStore.config.subscriptions.filter(\.enabled)
                guard !enabledSubs.isEmpty else { return false }
                let nowDate = Date()
                for sub in enabledSubs {
                    let perSub = configStore.supportDirUrl.appendingPathComponent("provider_cache_\(sub.id.uuidString).json")
                    guard let attrs = try? FileManager.default.attributesOfItem(atPath: perSub.path),
                          let mtime = attrs[.modificationDate] as? Date else {
                        return true
                    }
                    if nowDate.timeIntervalSince(mtime) >= 21600.0 {
                        return true
                    }
                }
                return false
            }()
            if lastAutoSubRefreshDate == nil {
                lastAutoSubRefreshDate = Date()
            }
            if subDue {
                lastAutoSubRefreshDate = Date()
                refreshAllSubscriptionsNow(silent: true)
            }
        }

        // 2b. Periodic clean rule-set auto-sync (rulesAutoSyncHours)
        let rulesHours = configStore.config.rulesAutoSyncHours
        if rulesHours > 0 && !isEngineLocked && !isBusy("rules_sync") && !isSilentAutoHealing && !bgCheckRecent {
            let attemptDue = lastRulesSyncAttemptDate.map { Date().timeIntervalSince($0) >= 900.0 } ?? true
            if attemptDue {
                let stInfo = readRulesStatusState()
                let intervalSec = TimeInterval(rulesHours) * 3600.0
                let stale = (stInfo.checkedAt <= 0) || (Date().timeIntervalSince1970 - stInfo.checkedAt >= intervalSec)
                let needsOnlineUpgrade = stInfo.offlineBootstrapOnly || !stInfo.ruBlockedRemote || stInfo.srsCount < 8
                if stale || needsOnlineUpgrade {
                    lastRulesSyncAttemptDate = Date()
                    syncRulesNow(silent: true)
                }
            }
        }

        // 2c. Periodic GitHub app self-update check (autoCheckAppUpdatesHours)
        let appUpdHours = configStore.config.autoCheckAppUpdatesHours
        if appUpdHours > 0 && !isEngineLocked && !appUpdater.isChecking && !appUpdater.isUpdating && !isSilentAutoHealing && !bgCheckRecent {
            let attemptDue = lastAppUpdateCheckAttemptDate.map { Date().timeIntervalSince($0) >= 1800.0 } ?? true
            if attemptDue {
                let intervalSec = TimeInterval(appUpdHours) * 3600.0
                let stale = appUpdater.status.lastCheckedAt.map { Date().timeIntervalSince($0) >= intervalSec } ?? true
                if stale {
                    lastAppUpdateCheckAttemptDate = Date()
                    appUpdater.checkForUpdates(configStore: configStore, lang: lang, silent: true)
                }
            }
        }

        // 3. Light background Auto-Fallback guard (20s cadence, prioritized order even when hidden)
        if autoFallbackEnabled && apiConnected && clashConnected && !isEngineLocked && !bgPingInFlight && !azHealInFlight && !isBusy("ping") && !isBusy("heal") && !isMenuOpen {
            let guardDue = lastChainGuardDate.map { Date().timeIntervalSince($0) >= 20.0 } ?? true
            if guardDue {
                lastChainGuardDate = Date()
                let actProf = configStore.config.activeProfile
                let effMode = configStore.config.effectiveRoutingMode(for: actProf.routingMode, profileId: actProf.id)
                let activeTargets = Set(categoryGroups.map(\.now))
                let priorityOrder = ["VPN Авто → VPS", "VPN (БС) Авто → VPS", "VPN Авто", "VPN (БС) Авто", "VPS", "VPS (Hysteria2)", "VPN Ручной → VPS", "VPN Игры Авто", "VPN Торренты Авто", "VPN РФ Авто", "VPN РБ Авто", "VPN АЗ Авто", "VPN Ручной", "VPN Игры", "VPN Торренты", "VPN РФ", "VPN РБ", "VPN АЗ"]
                var orderedTargets: [String] = []
                for name in priorityOrder where activeTargets.contains(name) && !orderedTargets.contains(name) {
                    orderedTargets.append(name)
                }
                if effMode.usesVps && configStore.config.hasConfiguredVps && !orderedTargets.contains("VPS") && !orderedTargets.contains("VPN Авто → VPS") {
                    orderedTargets.append("VPS")
                }
                var probed = Set<String>()
                for target in orderedTargets.prefix(3) {
                    probed.insert(target)
                    pingSingleTarget(target)
                }
                for orig in preFallbackOrigin.values where !probed.contains(orig) {
                    probed.insert(orig)
                    pingSingleTarget(orig)
                    if probed.count >= 4 { break }
                }
            }
        }

        // 4. Periodic background re-verification of VPS health/updates & local component updates
        if !isEngineLocked && configStore.config.routingMode.usesVps && configStore.config.hasConfiguredVps {
            let curHealth = vpsMonitor.currentHealth(for: configStore.config)
            let hasPendingVpsWork = (curHealth?.hasAnyUpdates == true) || !vpsMonitor.activePersistentIssues(config: configStore.config, lang: lang).isEmpty
            let vpsInterval: TimeInterval = hasPendingVpsWork ? 600.0 : 1800.0
            let canAttemptSsh = lastBgVpsHealthProbeDate.map { Date().timeIntervalSince($0) >= min(300.0, vpsInterval) } ?? true
            if canAttemptSsh {
                let stale = curHealth.map { Date().timeIntervalSince1970 - $0.fetchedAt >= vpsInterval } ?? true
                if stale {
                    lastBgVpsHealthProbeDate = Date()
                    vpsMonitor.refreshServerHealthIfStale(configStore: configStore, appState: self, maxAge: vpsInterval)
                }
            }
        }

        if !isEngineLocked && (singBoxUpdateAvailable || mihomoUpdateAvailable || luluUpdateAvailable) {
            checkDependencyUpdates(silent: true)
        }
    }

    func syncResolvedGroupDelays(_ delays: inout [String: Int], resolved: [String: String]) {
        let skipDirect: Set<String> = [
            "DIRECT", "REJECT",
            "VPS", "VPS · Основной", "VPS (Fallback SNI)", "VPS (Hysteria2)",
            "VPN Авто → VPS", "VPN Авто → VPS · Основной", "VPN Авто → VPS (Fallback SNI)",
            "VPN → VPS (Основной)", "VPN → VPS #1", "VPN → VPS #2", "VPN → VPS #3",
            "VPN → VPS (Авто)", "VPN → VPS (Резерв)", "VPN → VPS (БС)",
            "VPN (БС) Авто → VPS", "VPN → VPS (БС) #1", "VPN → VPS (БС) #2", "VPN → VPS (БС) #3",
            "VPN Ручной → VPS", "VPN Ручной → VPS · Основной", "VPN Ручной → VPS (Fallback SNI)"
        ]
        func resolveLeaf(_ raw: String) -> String? {
            var curr = raw
            var visited = Set<String>([raw])
            while let next = resolved[curr], !next.isEmpty, !visited.contains(next) {
                visited.insert(next)
                curr = next
                if skipDirect.contains(curr) { break }
            }
            return (curr == raw) ? nil : curr
        }
        for groupName in resolved.keys where !skipDirect.contains(groupName) {
            if let leaf = resolveLeaf(groupName), let leafDelay = delays[leaf] {
                delays[groupName] = leafDelay
            }
        }
    }

    func loadActiveChainDialers() {
        let eng = configStore.config.coreEngine
        guard let url = activeProfileYamlUrl(coreEngine: eng) else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self,
                  let data = try? Data(contentsOf: url) else { return }
            var map: [String: String] = [:]
            if eng == .singBox {
                if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let outbounds = root["outbounds"] as? [[String: Any]] {
                    for ob in outbounds {
                        if let tag = ob["tag"] as? String,
                           let detour = ob["detour"] as? String,
                           !tag.isEmpty, !detour.isEmpty, tag.contains("→ VPS") {
                            map[tag] = detour
                        }
                    }
                }
            } else if let text = String(data: data, encoding: .utf8) {
                func unqYamlScalar(_ raw: String) -> String {
                    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if s.hasPrefix("\""), s.hasSuffix("\""), s.count >= 2,
                       let d = s.data(using: .utf8),
                       let decoded = try? JSONSerialization.jsonObject(with: d) as? String {
                        return decoded
                    }
                    if s.hasPrefix("'"), s.hasSuffix("'"), s.count >= 2 {
                        return String(s.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
                    }
                    return s
                }
                var curName: String? = nil
                for rawLine in text.components(separatedBy: .newlines) {
                    let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                    if trimmed == "proxy-groups:" || trimmed == "rules:" { break }
                    if trimmed.hasPrefix("- name:") {
                        let val = String(trimmed.dropFirst("- name:".count))
                        let nm = unqYamlScalar(val)
                        curName = nm.contains("→ VPS") ? nm : nil
                    } else if trimmed.hasPrefix("- "), !trimmed.hasPrefix("- name:") {
                        curName = nil
                    } else if let cn = curName, trimmed.hasPrefix("dialer-proxy:") {
                        let val = String(trimmed.dropFirst("dialer-proxy:".count))
                        let dl = unqYamlScalar(val)
                        if !dl.isEmpty { map[cn] = dl }
                        curName = nil
                    }
                }
            }
            DispatchQueue.main.async {
                if self.chainProxyDialers != map {
                    self.chainProxyDialers = map
                }
            }
        }
    }

    func fetchMihomoApi(completion: (() -> Void)? = nil) {
        fetchMihomoApiInternal(retry: 0, completion: completion)
    }

    func fetchMihomoApiInternal(retry: Int, gen: Int? = nil, completion: (() -> Void)? = nil) {
        let cfgSnap: ShytokrytoConfig
        let physNetUp: Bool
        let myGen: Int
        if Thread.isMainThread {
            if gen == nil { apiFetchGen &+= 1 }
            myGen = gen ?? apiFetchGen
            cfgSnap = configStore.config
            physNetUp = hasPhysicalNetwork
        } else {
            (myGen, cfgSnap, physNetUp) = DispatchQueue.main.sync {
                if gen == nil { self.apiFetchGen &+= 1 }
                return (gen ?? self.apiFetchGen, self.configStore.config, self.hasPhysicalNetwork)
            }
        }
        let (baseUrl, secret) = readMihomoController(coreEngine: cfgSnap.coreEngine, clashApiSecret: cfgSnap.clashApiSecret)
        guard let proxiesUrl = URL(string: "\(baseUrl)/proxies") else {
            DispatchQueue.main.async { completion?() }
            return
        }
        let providersUrl = URL(string: "\(baseUrl)/providers/proxies")

        let dg = DispatchGroup()
        let lock = NSLock()
        var proxiesDict: [String: [String: Any]]? = nil
        var providerDelays: [String: Int] = [:]

        var reqP = URLRequest(url: proxiesUrl, timeoutInterval: 3.0)
        reqP.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        if !secret.isEmpty { reqP.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
        dg.enter()
        localApiSession.dataTask(with: reqP) { data, _, err in
            defer { dg.leave() }
            guard err == nil, let data = data,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let proxies = root["proxies"] as? [String: [String: Any]] else { return }
            lock.lock(); proxiesDict = proxies; lock.unlock()
        }.resume()

        if let provUrl = providersUrl {
            var reqProv = URLRequest(url: provUrl, timeoutInterval: 3.0)
            reqProv.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            if !secret.isEmpty { reqProv.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
            dg.enter()
            localApiSession.dataTask(with: reqProv) { data, _, err in
                defer { dg.leave() }
                guard err == nil, let data = data,
                      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let providers = root["providers"] as? [String: [String: Any]] else { return }
                var found: [String: Int] = [:]
                for (_, pobj) in providers {
                    guard let list = pobj["proxies"] as? [[String: Any]] else { continue }
                    for item in list {
                        guard let name = item["name"] as? String, !name.isEmpty else { continue }
                        if let hist = item["history"] as? [[String: Any]],
                           let last = hist.last,
                           let d = last["delay"] as? Int, d > 0 {
                            found[name] = d
                        }
                    }
                }
                lock.lock()
                for (k, v) in found { providerDelays[k] = v }
                lock.unlock()
            }.resume()
        }

        dg.notify(queue: .main) {
            guard myGen == self.apiFetchGen else {
                completion?()
                return
            }
            guard let proxies = proxiesDict else {
                if retry < 1 && (self.clashConnected || self.isEngineLocked || self.isBusy("clash_apply") || self.subRefreshRunning) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                        self?.fetchMihomoApiInternal(retry: retry + 1, gen: myGen, completion: completion)
                    }
                    return
                }
                let holdTransient = self.isEngineLocked
                    || self.isBusy("clash_apply")
                    || self.isBusy("clash")
                    || self.isBusy("reconnect")
                    || self.isBusy("ping")
                    || self.isBusy("heal")
                    || self.subRefreshRunning
                if holdTransient && !self.categoryGroups.isEmpty {
                    completion?()
                    return
                }
                self.apiProbeMissCount += 1
                if !self.clashConnected || self.apiProbeMissCount >= 2 || self.categoryGroups.isEmpty {
                    self.apiConnected = false
                    self.didAutoMeasureDelays = false
                    self.categoryGroups = []
                    self.serverGroups = []
                    self.vpsTargets = []
                    self.proxyDelays = [:]
                    self.groupResolvedNow = [:]
                }
                completion?()
                return
            }
            self.apiProbeMissCount = 0

            var cats: [ProxyGroupItem] = []
            var srvs: [ProxyGroupItem] = []
            var used = Set<String>()
            var freshDelays = providerDelays
            var resolved: [String: String] = [:]

            let _ = physNetUp
            for (name, obj) in proxies {
                if let hist = obj["history"] as? [[String: Any]],
                   let last = hist.last,
                   let d = last["delay"] as? Int, d > 0 {
                    freshDelays[name] = d
                }
                if let now = obj["now"] as? String, !now.isEmpty {
                    resolved[name] = now
                }
            }

            func extract(_ name: String) -> ProxyGroupItem? {
                guard let obj = proxies[name],
                      let rawAll = obj["all"] as? [String], !rawAll.isEmpty else { return nil }
                let filtered = rawAll.filter { !self.isExcludedServer($0) }
                let all = filtered.isEmpty ? rawAll : filtered
                let rawNow = (obj["now"] as? String) ?? all[0]
                let now = all.contains(rawNow) ? rawNow : all[0]
                return ProxyGroupItem(id: name, name: name, now: now, all: all)
            }

            let actProf = self.configStore.config.activeProfile
            let mode = self.configStore.config.effectiveRoutingMode(for: actProf.routingMode, profileId: actProf.id)
            let dirs = Set(actProf.normalizedDirections)
            for name in CATEGORY_ORDER {
                if name == "🇷🇺 РФ" && !dirs.contains("RU") { continue }
                if name == "🇧🇾 РБ" && !dirs.contains("BY") { continue }
                if name == "🇦🇿 АЗ" && !dirs.contains("AZ") { continue }
                if let item = extract(name) { cats.append(item); used.insert(name) }
            }
            if mode.usesVpn {
                for name in SERVER_ORDER {
                    if !mode.usesVps && name == "VPN Авто (VPS)" { continue }
                    if name == "VPN РФ" && !dirs.contains("RU") { continue }
                    if name == "VPN РБ" && !dirs.contains("BY") { continue }
                    if name == "VPN АЗ" && !dirs.contains("AZ") { continue }
                    if let item = extract(name) { srvs.append(item); used.insert(name) }
                }
            } else {
                for name in SERVER_ORDER { used.insert(name) }
            }
            let internalSelectors: Set<String> = [
                "GLOBAL", "DIRECT", "REJECT",
                "VPS", "VPS (Звонки)", "Звонки Авто", "📞 Звонки",
                "VPN Авто → VPS", "VPN (БС) Авто → VPS", "VPN Ручной → VPS",
                "VPN → VPS (Основной)", "VPN → VPS #1", "VPN → VPS #2", "VPN → VPS #3",
                "VPN → VPS (Авто)", "VPN → VPS (Резерв)", "VPN → VPS (БС)",
                "VPN → VPS (БС) #1", "VPN → VPS (БС) #2", "VPN → VPS (БС) #3",
                "VPN Авто", "VPN Быстрый Авто", "VPN Резерв Авто",
                "VPN (БС) Авто", "VPN Белые списки Авто", "VPN Игры Авто", "VPN Торренты Авто",
                "VPN РФ Авто", "VPN РБ Авто", "VPN АЗ Авто"
            ]
            for (name, obj) in proxies.sorted(by: { $0.key < $1.key }) {
                if used.contains(name) || internalSelectors.contains(name) { continue }
                if (name == "🇷🇺 РФ" || name == "VPN РФ" || name == "VPN РФ Авто") && !dirs.contains("RU") { continue }
                if (name == "🇧🇾 РБ" || name == "VPN РБ" || name == "VPN РБ Авто") && !dirs.contains("BY") { continue }
                if (name == "🇦🇿 АЗ" || name == "VPN АЗ" || name == "VPN АЗ Авто") && !dirs.contains("AZ") { continue }
                if (obj["type"] as? String) == "Selector", let item = extract(name) {
                    cats.append(item)
                }
            }

            let vpsOrder = mode.usesVps
                ? (mode.usesVpn
                    ? ["VPN Авто → VPS", "VPN (БС) Авто → VPS", "VPS", "VPS (Hysteria2)", "VPN Ручной → VPS"]
                    : ["VPS", "VPS (Hysteria2)"])
                : []
            let foundVps = vpsOrder.filter { proxies[$0] != nil }

            if let fastObj = proxies["VPN Быстрый Авто"], let fastList = fastObj["all"] as? [String] {
                self.fastAutoMembers = Set(fastList)
            }
            if !self.apiConnected { self.apiConnected = true }
            if self.categoryGroups != cats { self.categoryGroups = cats }
            if self.serverGroups != srvs { self.serverGroups = srvs }
            if self.vpsTargets != foundVps { self.vpsTargets = foundVps }
            var merged = self.proxyDelays
            let now = Date()
            for (k, v) in freshDelays {
                if merged[k] == nil || (self.recentMeasuredAt[k].map { now.timeIntervalSince($0) >= 180.0 } ?? true) {
                    merged[k] = v
                }
                if v > 0 {
                    self.recordProbeOutcome(target: k, delay: v)
                }
            }
            self.syncResolvedGroupDelays(&merged, resolved: resolved)
            if self.proxyDelays != merged { self.proxyDelays = merged }
            if self.groupResolvedNow != resolved { self.groupResolvedNow = resolved }
            if self.chainProxyDialers.isEmpty { self.loadActiveChainDialers() }
            if !self.didAutoMeasureDelays && !self.bgPingInFlight && self.clashConnected {
                self.didAutoMeasureDelays = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    guard let self = self, self.apiConnected, self.clashConnected else { return }
                    self.measureActiveDelays()
                }
            }
            completion?()
            // Auto-heal immediately if core history already reports a broken Auto-VPS chain while VPS is alive
            if completion == nil && mode == .dual && self.autoFallbackEnabled && !self.azHealInFlight && !self.isEngineLocked {
                let directDead = (self.proxyDelays["VPS"] ?? 1) < 0
                if !directDead && self.proxyDelays["VPN Авто → VPS"] == -1 {
                    self.healAzChain()
                }
            }
        }
    }

    func isRuNodeName(_ name: String) -> Bool {
        if extractFlagCode(from: name) == "RU" { return true }
        let low = name.lowercased()
        return name.contains("🇷🇺") || low.contains("росси") || low.contains("russia") || low.contains("москв") || low.contains("moscow")
    }

    func isWhitelistNodeName(_ name: String) -> Bool {
        let low = name.lowercased()
        if name.contains("☁") || low.contains("whitelist") || low.contains("white list") || low.contains("white_list")
            || low.contains("бел") || low.contains("бс-") || low.contains("(бс") || low.contains("обход") {
            return true
        }
        return low.range(of: #"\b(?:wl\d*|бс\d*)\b"#, options: .regularExpression) != nil
    }

    func isUdpGamingNodeName(_ name: String) -> Bool {
        let low = name.lowercased()
        return name.contains("🎮") || low.contains("gaming") || low.contains("hysteria") || low.contains("hy2") || low.contains("tuic")
    }

    func isCoreVpsTransitNode(_ name: String) -> Bool {
        if isWhitelistNodeName(name) || isUdpGamingNodeName(name) || isRuNodeName(name) { return false }
        let low = name.lowercased()
        if low.contains("torrent") || low.contains("торрент") || low.contains("p2p") { return false }
        if let code = extractFlagCode(from: name),
           ["DE", "NL", "CH"].contains(code) {
            return true
        }
        return low.contains("герман") || low.contains("germany")
            || low.contains("нидерланд") || low.contains("netherlands")
            || low.contains("швейцар") || low.contains("switzerland")
    }

    func isPreferredVpsTransitNode(_ name: String) -> Bool {
        if isWhitelistNodeName(name) || isUdpGamingNodeName(name) || isRuNodeName(name) { return false }
        let low = name.lowercased()
        if low.contains("torrent") || low.contains("торрент") || low.contains("p2p") { return false }
        if let code = extractFlagCode(from: name),
           ["DE", "NL", "CH", "FI", "IT", "SK"].contains(code) {
            return true
        }
        return low.contains("герман") || low.contains("germany")
            || low.contains("нидерланд") || low.contains("netherlands")
            || low.contains("швейцар") || low.contains("switzerland")
            || low.contains("финлянд") || low.contains("finland")
            || low.contains("итали") || low.contains("italy")
            || low.contains("словак") || low.contains("slovakia")
    }

    func isChainTargetName(_ target: String) -> Bool {
        target == "VPN Авто → VPS" || target == "VPN (БС) Авто → VPS" || target == "VPN Ручной → VPS"
    }

    func recordProbeOutcome(target: String, delay: Int) {
        if delay > 0 {
            consecutiveProbeFailures[target] = 0
            if target == "VPN Авто → VPS" {
                azChainAllCandidatesExhausted = false
            }
        } else if delay < 0 {
            consecutiveProbeFailures[target, default: 0] += 1
        }
    }

    func probeDelayWithRetry(
        baseUrl: String,
        secret: String,
        target: String,
        urlQuery: String,
        timeoutMs: Int,
        retries: Int = 1,
        hasPhysicalNetwork: Bool = true
    ) -> Int? {
        var res = probeDelayOnce(baseUrl: baseUrl, secret: secret, target: target, urlQuery: urlQuery, timeoutMs: timeoutMs)
        var left = retries
        while left > 0 && (res ?? -1) < 0 && hasPhysicalNetwork {
            left -= 1
            usleep(120_000)
            if let retry = probeDelayOnce(baseUrl: baseUrl, secret: secret, target: target, urlQuery: urlQuery, timeoutMs: timeoutMs) {
                res = retry
                if retry > 0 { break }
            }
        }
        return res
    }

    func probeDelayOnce(
        baseUrl: String,
        secret: String,
        target: String,
        urlQuery: String,
        timeoutMs: Int
    ) -> Int? {
        var pathAllowed = CharacterSet.urlPathAllowed
        pathAllowed.remove(charactersIn: "/")
        let encUrl = urlQuery.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? urlQuery
        guard let enc = target.addingPercentEncoding(withAllowedCharacters: pathAllowed),
              let url = URL(string: "\(baseUrl)/proxies/\(enc)/delay?timeout=\(timeoutMs)&url=\(encUrl)") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: Double(timeoutMs) / 1000.0 + 1.2)
        if !secret.isEmpty { req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
        let sem = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var result: Int? = nil
        bgPingSession.dataTask(with: req) { data, resp, err in
            defer { sem.signal() }
            var measured: Int? = nil
            if err == nil, let data = data,
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let d = dict["delay"] as? Int, d > 0 {
                measured = d
            } else if (err as? URLError)?.code == .timedOut {
                measured = -1
            } else if let http = resp as? HTTPURLResponse, http.statusCode != 404 && http.statusCode != 401 && http.statusCode != 403 {
                measured = -1
            }
            if let measured {
                lock.lock()
                result = measured
                lock.unlock()
            }
        }.resume()
        _ = sem.wait(timeout: .now() + Double(timeoutMs) / 1000.0 + 1.8)
        lock.lock()
        let out = result
        lock.unlock()
        return out
    }

    func measureDelays(silent: Bool = false) {
        if !hasPhysicalNetwork {
            if !silent {
                showToast(tr("Нет подключения к Wi‑Fi или Ethernet", "No Wi‑Fi or Ethernet connection"))
            }
            return
        }
        guard apiConnected, !bgPingInFlight, !isBusy("ping") else { return }
        bgPingInFlight = true
        if !silent { beginBusy("ping") }
        let cfgSnap = configStore.config
        let netSnap = hasPhysicalNetwork
        let delaysSnap = proxyDelays
        let (baseUrl, secret) = readMihomoController(coreEngine: cfgSnap.coreEngine, clashApiSecret: cfgSnap.clashApiSecret)

        // Reset stale ✕ VPS flags on explicit manual Measure so previously glitched nodes get re-tested
        if !silent {
            clearExpiredOrAllChainFailures(clearAll: true)
            azChainAllCandidatesExhausted = false
        }

        let virtualNames: Set<String> = [
            "DIRECT", "REJECT",
            "VPS", "VPS · Основной", "VPS (Fallback SNI)", "VPS (Hysteria2)", "VPS (Звонки)",
            "VPN Авто → VPS", "VPN Авто → VPS · Основной", "VPN Авто → VPS (Fallback SNI)",
            "VPN → VPS (Основной)", "VPN → VPS #1", "VPN → VPS #2", "VPN → VPS #3",
            "VPN → VPS (Авто)", "VPN → VPS (Резерв)", "VPN → VPS (БС)",
            "VPN (БС) Авто → VPS", "VPN → VPS (БС) #1", "VPN → VPS (БС) #2", "VPN → VPS (БС) #3",
            "VPN Ручной → VPS", "VPN Ручной → VPS · Основной", "VPN Ручной → VPS (Fallback SNI)",
            "VPN Быстрый Авто", "VPN Резерв Авто", "VPN (БС) Авто", "VPN Белые списки Авто", "VPN Авто", "VPN Авто (VPS)",
            "VPN Игры Авто", "VPN Торренты Авто", "VPN РФ Авто", "VPN РБ Авто", "VPN АЗ Авто", "Звонки Авто", "Звонки (БС)",
            "VPN Ручной", "VPN Игры", "VPN Торренты", "VPN РФ", "VPN РБ", "VPN АЗ"
        ]
        var seenLeaves = Set<String>()
        var uniqueLeaves: [String] = []
        for grp in serverGroups {
            for member in grp.all where !virtualNames.contains(member) && !isExcludedServer(member) {
                if seenLeaves.insert(member).inserted {
                    uniqueLeaves.append(member)
                }
            }
        }
        for (_, nowTarget) in groupResolvedNow where !virtualNames.contains(nowTarget) && !isExcludedServer(nowTarget) {
            if seenLeaves.insert(nowTarget).inserted {
                uniqueLeaves.append(nowTarget)
            }
        }

        let lock = NSLock()
        var measured: [String: Int] = [:]

        let testUrl = "http://captive.apple.com/hotspot-detect.html"
        let resolvedSnap = groupResolvedNow
        let effMode = cfgSnap.effectiveRoutingMode(for: cfgSnap.activeProfile.routingMode, profileId: cfgSnap.activeProfile.id)
        let usesVpsMode = effMode.usesVps && cfgSnap.hasConfiguredVps

        // Phase 1a: Measure single-hop direct/VPS targets first (with 1-shot retry on transient timeout)
        let defaultVpsTargets: [String] = usesVpsMode
            ? (effMode.usesVpn ? ["VPS", "VPS (Hysteria2)", "VPN Авто → VPS", "VPN Ручной → VPS"] : ["VPS", "VPS (Hysteria2)"])
            : []
        let directTargets = ["DIRECT"] + (vpsTargets.isEmpty ? defaultVpsTargets : vpsTargets)
        let singleDirectTargets = directTargets.filter { !self.isChainTargetName($0) }
        let chainTargets = directTargets.filter { self.isChainTargetName($0) }
        let phase1aGroup = DispatchGroup()
        for target in singleDirectTargets {
            phase1aGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                defer { phase1aGroup.leave() }
                if let d = self.probeDelayWithRetry(baseUrl: baseUrl, secret: secret, target: target, urlQuery: testUrl, timeoutMs: 4500, retries: 1, hasPhysicalNetwork: netSnap) {
                    lock.lock(); measured[target] = d; lock.unlock()
                }
            }
        }

        // Phase 1b (2-hop chains with confirmation retry) & Phase 2 (bounded leaf scan)
        phase1aGroup.notify(queue: DispatchQueue.global(qos: .utility)) {
            if !chainTargets.isEmpty {
                lock.lock()
                let vpsAlive = (measured["VPS"] ?? measured["VPS (Hysteria2)"] ?? delaysSnap["VPS"] ?? 1) > 0
                lock.unlock()
                let chainGroup = DispatchGroup()
                for cTarget in chainTargets {
                    chainGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        defer { chainGroup.leave() }
                        var res = self.probeDelayOnce(baseUrl: baseUrl, secret: secret, target: cTarget, urlQuery: testUrl, timeoutMs: 6500)
                        if (res ?? -1) < 0 && vpsAlive {
                            usleep(120_000)
                            if let retry = self.probeDelayOnce(baseUrl: baseUrl, secret: secret, target: cTarget, urlQuery: testUrl, timeoutMs: 6000), retry > 0 {
                                res = retry
                            }
                        }
                        if let v = res {
                            lock.lock(); measured[cTarget] = v; lock.unlock()
                        }
                    }
                }
                chainGroup.wait()
            }

            let concSem = DispatchSemaphore(value: 8)
            let dg = DispatchGroup()
            for leaf in uniqueLeaves {
                let leafUrl = self.isRuNodeName(leaf) ? "https://ya.ru" : testUrl
                concSem.wait()
                dg.enter()
                DispatchQueue.global(qos: .utility).async {
                    defer {
                        concSem.signal()
                        dg.leave()
                    }
                    if let d = self.probeDelayWithRetry(baseUrl: baseUrl, secret: secret, target: leaf, urlQuery: leafUrl, timeoutMs: 4000, retries: 1, hasPhysicalNetwork: netSnap) {
                        lock.lock(); measured[leaf] = d; lock.unlock()
                    }
                }
            }
            dg.wait()

            DispatchQueue.main.async {
                let now = Date()
                var next = self.proxyDelays
                for (k, v) in measured {
                    next[k] = v
                    self.recentMeasuredAt[k] = now
                    self.recordProbeOutcome(target: k, delay: v)
                }
                self.syncResolvedGroupDelays(&next, resolved: resolvedSnap)
                self.proxyDelays = next
                self.lastPingDate = now
                self.lastFullPingDate = now
                self.bgPingInFlight = false
                if !silent { self.endBusy("ping") }
                self.updateChainFailureStatus(from: next)
                self.fetchMihomoApi {
                    self.evaluateAutoFallback()
                    self.optimizeAzAutoNodes(force: !silent)
                }
                if !silent {
                    self.showToast(self.tr("Пинг обновлён", "Latency updated"))
                }
            }
        }
    }

    // Ultra-light parallel background worker for Live mode: deduplicates leaf probes & syncs group delays
    func measureActiveDelays() {
        guard apiConnected, clashConnected, !bgPingInFlight, !isBusy("ping") else { return }
        bgPingInFlight = true
        let cfgSnap = configStore.config
        let netSnap = hasPhysicalNetwork
        let delaysSnap = proxyDelays
        let (baseUrl, secret) = readMihomoController(coreEngine: cfgSnap.coreEngine, clashApiSecret: cfgSnap.clashApiSecret)

        let effMode = cfgSnap.effectiveRoutingMode(for: cfgSnap.activeProfile.routingMode, profileId: cfgSnap.activeProfile.id)
        let usesVpsMode = effMode.usesVps && cfgSnap.hasConfiguredVps
        let defaultVpsTargets: [String] = usesVpsMode
            ? (effMode.usesVpn ? ["VPS", "VPS (Hysteria2)", "VPN Авто → VPS", "VPN Ручной → VPS"] : ["VPS", "VPS (Hysteria2)"])
            : []
        let directTargets = ["DIRECT"] + (vpsTargets.isEmpty ? defaultVpsTargets : vpsTargets)
        let singleDirectTargets = directTargets.filter { !self.isChainTargetName($0) }
        let chainTargets = directTargets.filter { self.isChainTargetName($0) }
        let activeGroups = ["VPN Авто", "VPN (БС) Авто", "VPN Авто (VPS)", "VPN Игры Авто", "VPN Торренты Авто", "VPN РФ Авто", "VPN РБ Авто", "VPN АЗ Авто", "VPN Ручной", "VPN Игры", "VPN Торренты", "VPN РФ", "VPN РБ", "VPN АЗ"].filter { groupResolvedNow[$0] != nil }

        // Group active selectors by their resolved leaf so identical servers are probed ONCE and stay synced
        var targetUrlByProbe: [String: String] = [:]
        var groupsForProbe: [String: [String]] = [:]
        for g in activeGroups {
            let leaf = resolveLeafName(for: g)
            let probeKey = (leaf?.isEmpty == false) ? leaf! : g
            let tUrl = (g == "VPN РФ" || g == "VPN РФ Авто" || isRuNodeName(probeKey))
                ? "https://ya.ru"
                : "http://captive.apple.com/hotspot-detect.html"
            targetUrlByProbe[probeKey] = targetUrlByProbe[probeKey] ?? tUrl
            groupsForProbe[probeKey, default: []].append(g)
        }
        for ct in chainTargets {
            if let cLeaf = chainEntryLeafName(for: ct), !cLeaf.isEmpty, targetUrlByProbe[cLeaf] == nil {
                targetUrlByProbe[cLeaf] = "http://captive.apple.com/hotspot-detect.html"
            }
        }

        let singleGroup = DispatchGroup()
        let lock = NSLock()
        var measured: [String: Int] = [:]
        let resolvedSnap = groupResolvedNow

        let defaultTestUrl = "http://captive.apple.com/hotspot-detect.html"

        for target in singleDirectTargets {
            singleGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                defer { singleGroup.leave() }
                if let v = self.probeDelayWithRetry(baseUrl: baseUrl, secret: secret, target: target, urlQuery: defaultTestUrl, timeoutMs: 4500, retries: 1, hasPhysicalNetwork: netSnap) {
                    lock.lock(); measured[target] = v; lock.unlock()
                }
            }
        }

        for (probeKey, tUrl) in targetUrlByProbe {
            singleGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                defer { singleGroup.leave() }
                if let v = self.probeDelayWithRetry(baseUrl: baseUrl, secret: secret, target: probeKey, urlQuery: tUrl, timeoutMs: 4200, retries: 1, hasPhysicalNetwork: netSnap) {
                    lock.lock()
                    measured[probeKey] = v
                    for g in (groupsForProbe[probeKey] ?? []) {
                        measured[g] = v
                    }
                    lock.unlock()
                }
            }
        }

        singleGroup.notify(queue: DispatchQueue.global(qos: .utility)) {
            if !chainTargets.isEmpty {
                lock.lock()
                let vpsAlive = (measured["VPS"] ?? measured["VPS (Hysteria2)"] ?? delaysSnap["VPS"] ?? 1) > 0
                lock.unlock()
                let chainGroup = DispatchGroup()
                for cTarget in chainTargets {
                    chainGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        defer { chainGroup.leave() }
                        var res = self.probeDelayOnce(baseUrl: baseUrl, secret: secret, target: cTarget, urlQuery: defaultTestUrl, timeoutMs: 6500)
                        if (res ?? -1) < 0 && vpsAlive {
                            usleep(120_000)
                            if let retry = self.probeDelayOnce(baseUrl: baseUrl, secret: secret, target: cTarget, urlQuery: defaultTestUrl, timeoutMs: 6000), retry > 0 {
                                res = retry
                            }
                        }
                        if let v = res {
                            lock.lock(); measured[cTarget] = v; lock.unlock()
                        }
                    }
                }
                chainGroup.wait()
            }

            DispatchQueue.main.async {
                let now = Date()
                var next = self.proxyDelays
                for (k, v) in measured {
                    next[k] = v
                    self.recentMeasuredAt[k] = now
                    self.recordProbeOutcome(target: k, delay: v)
                }
                self.syncResolvedGroupDelays(&next, resolved: resolvedSnap)
                self.proxyDelays = next
                self.lastPingDate = now
                self.bgPingInFlight = false
                self.updateChainFailureStatus(from: next)
                self.evaluateAutoFallback()
                self.optimizeAzAutoNodes(force: false)
            }
        }
    }

    func vpsDialerGroupName() -> String {
        return groupResolvedNow["VPN Авто (VPS)"] != nil ? "VPN Авто (VPS)" : "VPN Авто"
    }

    func syncChainFailedSet() {
        let now = Date().timeIntervalSince1970
        chainFailedTimestamps = chainFailedTimestamps.filter { (now - $0.value) < 600 }
        if chainFailedTimestamps.count >= 8 {
            chainFailedTimestamps = [:]
        }
        let next = Set(chainFailedTimestamps.keys)
        if chainFailedNodes != next { chainFailedNodes = next }
        UserDefaults.standard.set(chainFailedTimestamps, forKey: "shytokryto.chainFailedMap")
    }

    func clearExpiredOrAllChainFailures(clearAll: Bool) {
        if clearAll {
            chainFailedTimestamps = [:]
        }
        syncChainFailedSet()
    }

    func markChainCompatible(_ leaf: String) {
        guard !leaf.isEmpty else { return }
        chainFailedTimestamps.removeValue(forKey: leaf)
        syncChainFailedSet()
        azCompatOrder.removeAll { $0 == leaf }
        if isWhitelistNodeName(leaf) || isUdpGamingNodeName(leaf) {
            azCompatOrder.append(leaf)
        } else {
            azCompatOrder.insert(leaf, at: 0)
        }
        if azCompatOrder.count > 24 { azCompatOrder = Array(azCompatOrder.prefix(24)) }
        UserDefaults.standard.set(azCompatOrder, forKey: "shytokryto.azCompatOrder")
    }

    func markChainFailed(_ leaf: String) {
        guard !leaf.isEmpty else { return }
        chainFailedTimestamps[leaf] = Date().timeIntervalSince1970
        syncChainFailedSet()
    }

    // Remember VPN leaf servers that work on their own but fail the → VPS Reality chain
    func updateChainFailureStatus(from delays: [String: Int]) {
        let directVpsDelay = delays["VPS"] ?? proxyDelays["VPS"]
        let directVpsDead = (directVpsDelay ?? 1) < 0
        let vpsGroup = vpsDialerGroupName()

        for (chainName, firstGroup) in [("VPN Ручной → VPS", "VPN Ручной"), ("VPN Авто → VPS", vpsGroup)] {
            guard let d = delays[chainName], let leaf = resolveLeafName(for: firstGroup), !leaf.isEmpty else { continue }
            if d > 0 {
                markChainCompatible(leaf)
            } else if d < 0 && !directVpsDead {
                // For Auto-VPS chain when auto-fallback is on, let healAzChain() confirm with a retry before banning
                if chainName == "VPN Авто → VPS" && autoFallbackEnabled { continue }
                let leafDelay = delays[leaf] ?? proxyDelays[leaf] ?? 1
                if leafDelay >= 0 {
                    markChainFailed(leaf)
                }
            }
        }
    }

    func autoServerLeaf(for groupName: String, candidates: [String]) -> String? {
        let autoMap: [String: String] = [
            "VPN Игры": "VPN Игры Авто",
            "VPN Торренты": "VPN Торренты Авто",
            "VPN РФ": "VPN РФ Авто",
            "VPN РБ": "VPN РБ Авто",
            "VPN АЗ": "VPN АЗ Авто"
        ]
        let autoGroupName = autoMap[groupName] ?? "VPN Авто"
        if let leaf = resolveLeafName(for: autoGroupName), !leaf.isEmpty, candidates.contains(leaf) {
            return leaf
        }
        let excludedAuto: Set<String> = ["VPN Игры Авто", "VPN Торренты Авто", "VPN РФ Авто", "VPN РБ Авто", "VPN АЗ Авто", "VPN Авто"]
        var bestName: String? = nil
        var bestDelay = Int.max
        for cand in candidates {
            if excludedAuto.contains(cand) { continue }
            if let d = resolvedDelay(for: cand), d > 0, d < bestDelay {
                bestDelay = d
                bestName = cand
            }
        }
        return bestName
    }

    func secondaryBadgesForServer(_ rawName: String, autoLeaf: String?, azAutoLeaf: String?) -> [PingDisplay] {
        var badges: [PingDisplay] = []
        let special = Set(["VPN Игры Авто", "VPN Торренты Авто", "VPN РФ Авто", "VPN РБ Авто", "VPN АЗ Авто", "VPN Авто", "VPN Авто (VPS)"])
        if !special.contains(rawName) {
            if let auto = autoLeaf, rawName == auto {
                badges.append(PingDisplay(text: tr("Авто", "Auto"), colorDelay: 0, tone: .neutral))
            }
            if let vpsAuto = azAutoLeaf, rawName == vpsAuto {
                badges.append(PingDisplay(text: tr("Авто VPS", "Auto VPS"), colorDelay: 0, tone: .neutral))
            }
            if hasMultipleActiveSubscriptions, let prov = splitProviderSuffix(rawName).provider {
                badges.append(PingDisplay(text: prov, colorDelay: 0, tone: .neutral))
            }
            if chainFailedNodes.contains(rawName) {
                let d = resolvedDelay(for: rawName) ?? 0
                if d >= 0 {
                    badges.append(PingDisplay(text: "✕ \(vpsCountryCode)", colorDelay: -1, tone: .red))
                }
            }
        }
        return badges
    }

    // Trigger immediate Clash API group re-election when an auto url-test/fallback group shows dead (✕)
    func reelectAutoGroupsIfDead(_ groups: [String]) {
        guard apiConnected, clashConnected, !groups.isEmpty else { return }
        if let last = lastAutoReelectDate, Date().timeIntervalSince(last) < 6.0 { return }
        lastAutoReelectDate = Date()

        let (baseUrl, secret) = readMihomoController()
        var pathAllowed = CharacterSet.urlPathAllowed
        pathAllowed.remove(charactersIn: "/")
        let testUrl = "http://captive.apple.com/hotspot-detect.html"

        var expanded: [String] = []
        for g in groups {
            if g == "VPN Авто" {
                for sub in ["VPN Быстрый Авто", "VPN Резерв Авто", "VPN (БС) Авто", "VPN Авто"] where groupResolvedNow[sub] != nil {
                    if !expanded.contains(sub) { expanded.append(sub) }
                }
            } else if groupResolvedNow[g] != nil && !expanded.contains(g) {
                expanded.append(g)
            }
        }
        guard !expanded.isEmpty else { return }

        let dg = DispatchGroup()
        let lock = NSLock()
        var fresh: [String: Int] = [:]
        for grp in expanded {
            let grpTestUrl = (grp == "VPN РФ Авто" || grp == "VPN РФ") ? "https://ya.ru" : testUrl
            let encGrpTestUrl = grpTestUrl.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? grpTestUrl
            guard let enc = grp.addingPercentEncoding(withAllowedCharacters: pathAllowed),
                  let url = URL(string: "\(baseUrl)/group/\(enc)/delay?timeout=3500&url=\(encGrpTestUrl)") else { continue }
            dg.enter()
            var req = URLRequest(url: url, timeoutInterval: 4.5)
            if !secret.isEmpty { req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
            bgPingSession.dataTask(with: req) { data, _, err in
                defer { dg.leave() }
                guard err == nil, let data = data,
                      let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
                lock.lock()
                for (k, v) in dict {
                    if let d = v as? Int, d > 0 { fresh[k] = d }
                }
                lock.unlock()
            }.resume()
        }
        dg.notify(queue: .main) {
            if !fresh.isEmpty {
                var next = self.proxyDelays
                for (k, v) in fresh { next[k] = v }
                self.proxyDelays = next
            }
            self.fetchMihomoApi()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self.pingSingleTarget("VPN Авто → VPS")
            }
        }
    }

    // Fast prioritized full-list chain healer for VPN Авто (VPS) → VPS:
    // Handles 2nd/3rd/4th... consecutive failures rapidly using ranked priority order, NEVER drops VPS exit IP!
    func healAzChain(reasonFrom: String? = nil) {
        guard apiConnected, clashConnected, !azHealInFlight else { return }
        guard let vpsGrp = serverGroups.first(where: { $0.name == "VPN Авто (VPS)" }) else { return }

        azHealInFlight = true
        azHealing = true
        setHealingStage(tr("Проверяю VPS \(vpsCountryCode)…", "Checking VPS \(vpsCountryCode)…"))
        let currentNow = vpsGrp.now
        let currentLeaf = resolveLeafName(for: "VPN Авто (VPS)") ?? currentNow
        let vpnAutoLeaf = resolveLeafName(for: "VPN Авто")
        let allServers = vpsGrp.all.filter { $0 != "VPN Авто" && !isExcludedServer($0) }

        syncChainFailedSet()
        let failedSet = chainFailedNodes

        // Build ranked candidate queue (full coverage so 2nd, 3rd, 4th... dead/hijacked servers are skipped quickly)
        var orderedTargets: [(target: String, leaf: String)] = []
        var seenLeaves = Set<String>()

        func appendCandidate(target: String, leaf: String) {
            guard !leaf.isEmpty, !seenLeaves.contains(leaf), leaf != currentLeaf else { return }
            seenLeaves.insert(leaf)
            orderedTargets.append((target, leaf))
        }

        // Priority 1: current VPN Авто leader ONLY if it is a normal non-whitelist TCP node
        if let autoLeaf = vpnAutoLeaf, !isWhitelistNodeName(autoLeaf), !isUdpGamingNodeName(autoLeaf), !failedSet.contains(autoLeaf), (proxyDelays[autoLeaf] ?? 1) >= 0, vpsGrp.all.contains("VPN Авто") {
            appendCandidate(target: "VPN Авто", leaf: autoLeaf)
        }

        // Priority 2a: Core Baku-peered EU hubs (DE/NL/CH), known-alive first, sorted by lowest latency
        let byAliveThenDelay: (String, String) -> Bool = { [proxyDelays] a, b in
            let aKnown = (proxyDelays[a] ?? 0) > 0
            let bKnown = (proxyDelays[b] ?? 0) > 0
            if aKnown != bKnown { return aKnown }
            return (proxyDelays[a] ?? 9999) < (proxyDelays[b] ?? 9999)
        }
        let coreTier1Nodes = allServers
            .filter { isCoreVpsTransitNode($0) && !failedSet.contains($0) && (proxyDelays[$0] ?? 1) >= 0 }
            .sorted(by: byAliveThenDelay)
        for s in coreTier1Nodes { appendCandidate(target: s, leaf: s) }

        // Priority 2b: Secondary preferred EU hubs (FI/IT/SK), known-alive first, sorted by lowest latency
        let secTier1Nodes = allServers
            .filter { !isCoreVpsTransitNode($0) && isPreferredVpsTransitNode($0) && !failedSet.contains($0) && (proxyDelays[$0] ?? 1) >= 0 }
            .sorted(by: byAliveThenDelay)
        for s in secTier1Nodes { appendCandidate(target: s, leaf: s) }

        // Priority 3: other fast hub / previously proven VPS-compatible non-whitelist TCP servers strictly sorted by lowest latency
        let fastOrCompat = allServers
            .filter { !isWhitelistNodeName($0) && !isUdpGamingNodeName($0) && (fastAutoMembers.contains($0) || azCompatOrder.contains($0) || $0.contains("⚡")) && !failedSet.contains($0) && (proxyDelays[$0] ?? 1) >= 0 }
            .sorted { (proxyDelays[$0] ?? 9999) < (proxyDelays[$1] ?? 9999) }
        for s in fastOrCompat { appendCandidate(target: s, leaf: s) }

        // Priority 4: all other alive non-whitelist TCP servers not in failedSet (sorted by lowest ping)
        let restAlive = allServers
            .filter { !isWhitelistNodeName($0) && !isUdpGamingNodeName($0) && !failedSet.contains($0) && (proxyDelays[$0] ?? 1) >= 0 }
            .sorted { (proxyDelays[$0] ?? 9999) < (proxyDelays[$1] ?? 9999) }
        for s in restAlive { appendCandidate(target: s, leaf: s) }

        // Priority 5: on Mihomo prefer returning to "VPN Авто" first so native 3-tier fallback auto-heals back to fast EU,
        // otherwise whitelist (БС) or UDP/GAMING servers only as emergency last resort
        if configStore.config.coreEngine == .mihomo,
           let autoLeaf = vpnAutoLeaf,
           isWhitelistNodeName(autoLeaf),
           !failedSet.contains(autoLeaf),
           (proxyDelays[autoLeaf] ?? 1) >= 0,
           vpsGrp.all.contains("VPN Авто") {
            appendCandidate(target: "VPN Авто", leaf: autoLeaf)
        }
        let wlAlive = allServers
            .filter { (isWhitelistNodeName($0) || isUdpGamingNodeName($0)) && !failedSet.contains($0) && (proxyDelays[$0] ?? 1) >= 0 }
            .sorted { (proxyDelays[$0] ?? 9999) < (proxyDelays[$1] ?? 9999) }
        for s in wlAlive { appendCandidate(target: s, leaf: s) }

        // Priority 6: last resort — previously failed but currently alive servers (sorted by lowest ping)
        let retryAlive = allServers
            .filter { failedSet.contains($0) && (proxyDelays[$0] ?? 1) >= 0 }
            .sorted { (proxyDelays[$0] ?? 9999) < (proxyDelays[$1] ?? 9999) }
        for s in retryAlive { appendCandidate(target: s, leaf: s) }

        guard !orderedTargets.isEmpty else {
            azHealInFlight = false
            azHealing = false
            if !isBusy("heal") { setHealingStage(nil) }
            return
        }

        let cfgSnap = configStore.config
        let langSnap = lang
        let vpsCcSnap = vpsCountryCode
        let (baseUrl, secret) = readMihomoController(coreEngine: cfgSnap.coreEngine, clashApiSecret: cfgSnap.clashApiSecret)
        var pathAllowed = CharacterSet.urlPathAllowed
        pathAllowed.remove(charactersIn: "/")
        let testUrl = "http://captive.apple.com/hotspot-detect.html"
        let encTestUrl = testUrl.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? testUrl

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            defer {
                DispatchQueue.main.async {
                    self.azHealInFlight = false
                    self.azHealing = false
                    if !self.isBusy("heal") { self.healingStage = nil }
                    self.notifyStatusIcon()
                }
            }

            func syncRequest(_ req: URLRequest) -> (Data?, HTTPURLResponse?) {
                let sem = DispatchSemaphore(value: 0)
                let lock = NSLock()
                var outData: Data? = nil
                var outResp: HTTPURLResponse? = nil
                self.bgPingSession.dataTask(with: req) { d, r, _ in
                    lock.lock()
                    outData = d
                    outResp = r as? HTTPURLResponse
                    lock.unlock()
                    sem.signal()
                }.resume()
                let waitSec = max(5.0, req.timeoutInterval + 1.5)
                _ = sem.wait(timeout: .now() + waitSec)
                lock.lock()
                let res = (outData, outResp)
                lock.unlock()
                return res
            }

            func proxyExists(_ name: String) -> Bool {
                guard let enc = name.addingPercentEncoding(withAllowedCharacters: pathAllowed),
                      let url = URL(string: "\(baseUrl)/proxies/\(enc)") else { return false }
                var req = URLRequest(url: url, timeoutInterval: 2.0)
                if !secret.isEmpty { req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
                let (_, resp) = syncRequest(req)
                return (200...299).contains(resp?.statusCode ?? 0)
            }

            func probeProxy(_ name: String, timeoutMs: Int) -> Int {
                guard let enc = name.addingPercentEncoding(withAllowedCharacters: pathAllowed),
                      let url = URL(string: "\(baseUrl)/proxies/\(enc)/delay?timeout=\(timeoutMs)&url=\(encTestUrl)") else { return -1 }
                var req = URLRequest(url: url, timeoutInterval: Double(timeoutMs) / 1000.0 + 1.0)
                if !secret.isEmpty { req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
                let (data, _) = syncRequest(req)
                if let d = data,
                   let dict = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   let delay = dict["delay"] as? Int, delay > 0 {
                    return delay
                }
                return -1
            }

            func putGroup(_ group: String, target: String) -> Bool {
                guard let enc = group.addingPercentEncoding(withAllowedCharacters: pathAllowed),
                      let url = URL(string: "\(baseUrl)/proxies/\(enc)") else { return false }
                var req = URLRequest(url: url, timeoutInterval: 2.5)
                req.httpMethod = "PUT"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                if !secret.isEmpty { req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
                req.httpBody = try? JSONSerialization.data(withJSONObject: ["name": target])
                let (_, resp) = syncRequest(req)
                return (200...299).contains(resp?.statusCode ?? 0)
            }

            // Guard against Wi-Fi / internet drop: if even DIRECT is unreachable, wait quietly without banning nodes
            let directNetPing = probeProxy("DIRECT", timeoutMs: 2500)
            if directNetPing <= 0 {
                return
            }

            // Probe direct VPS health (may be ISP-blocked while 2-hop VPN Авто → VPS remains reachable!)
            let directVpsPing = probeProxy("VPS", timeoutMs: 2500)
            if directVpsPing <= 0 {
                DispatchQueue.main.async {
                    self.proxyDelays["VPS"] = -1
                }
            }

            // Confirm current managed 2-hop chain actually fails (prevents false ✕ badge on a single transient jitter)
            let chainProbeTarget = proxyExists("VPN → VPS (Основной)") ? "VPN → VPS (Основной)" : "VPN Авто → VPS"
            let confirmCurrent = probeProxy(chainProbeTarget, timeoutMs: 8000)
            if confirmCurrent > 0 {
                DispatchQueue.main.async {
                    self.azChainAllCandidatesExhausted = false
                    self.proxyDelays["VPN Авто → VPS"] = confirmCurrent
                    self.consecutiveProbeFailures["VPN Авто → VPS"] = 0
                    if directVpsPing > 0 {
                        self.proxyDelays["VPS"] = directVpsPing
                        self.consecutiveProbeFailures["VPS"] = 0
                    }
                    if !currentLeaf.isEmpty { self.markChainCompatible(currentLeaf) }
                }
                return
            }

            // Mark the confirmed failed starting node as incompatible with VPS chain when direct VPS is known alive
            DispatchQueue.main.async {
                if directVpsPing > 0, !currentLeaf.isEmpty, (self.proxyDelays[currentLeaf] ?? 1) >= 0 {
                    self.markChainFailed(currentLeaf)
                }
            }

            self.setHealingStage(L(langSnap, "Подбираю узел для VPS \(vpsCcSnap)…", "Picking transit node for VPS \(vpsCcSnap)…"))
            var consecutiveFailures = 0
            var bannedThisRun = 0
            for cand in orderedTargets {
                guard putGroup("VPN Авто (VPS)", target: cand.target) else { continue }
                usleep(80_000)
                let chainDelay = probeProxy(chainProbeTarget, timeoutMs: 8000)
                if chainDelay > 0 {
                    DispatchQueue.main.async {
                        self.azChainAllCandidatesExhausted = false
                        self.proxyDelays["VPN Авто → VPS"] = chainDelay
                        if directVpsPing > 0 {
                            self.proxyDelays["VPS"] = directVpsPing
                        }
                        self.markChainCompatible(cand.leaf)
                        self.fallbackInfo["VPN Авто (VPS)"] = reasonFrom ?? self.cleanShortServerName(currentLeaf)
                        self.fetchMihomoApi()
                        self.showToast(self.tr("Авто \(self.vpsCountryCode) → \(self.cleanShortServerName(cand.leaf)) (\(chainDelay) мс)", "Auto \(self.vpsCountryCode) → \(self.cleanShortServerName(cand.leaf)) (\(chainDelay) ms)"))
                        self.scheduleAutoIpRefresh(delay: 1.2)
                        self.notifyReactiveDiagDirty(["tun_route", "world_ip"])
                    }
                    return
                } else {
                    consecutiveFailures += 1
                    if directVpsPing > 0 && bannedThisRun < 3 {
                        bannedThisRun += 1
                        DispatchQueue.main.async {
                            if (self.proxyDelays[cand.leaf] ?? 1) >= 0 {
                                self.markChainFailed(cand.leaf)
                            }
                        }
                    }
                    if consecutiveFailures == 3 {
                        if probeProxy("DIRECT", timeoutMs: 2500) <= 0 {
                            break
                        }
                    }
                    if consecutiveFailures >= 6 {
                        break
                    }
                }
            }

            // All candidates failed to reach VPS while direct VPS is alive -> mark exhausted for direct VPS failover!
            _ = putGroup("VPN Авто (VPS)", target: currentNow)
            DispatchQueue.main.async {
                self.azChainAllCandidatesExhausted = true
                self.fetchMihomoApi {
                    self.evaluateAutoFallback()
                }
            }
        }
    }

    // Re-optimize VPN Авто (VPS) conservatively using real end-to-end 2-hop probes among best EU transits (excluding БС)
    func optimizeAzAutoNodes(force: Bool = false) {
        guard apiConnected, clashConnected, !azHealInFlight else { return }
        let mode = configStore.config.routingMode
        guard mode == .dual else { return }
        guard (proxyDelays["VPS"] ?? 0) > 0 || (proxyDelays["VPN Авто → VPS"] ?? 0) > 0 else { return }
        guard let vpsGrp = serverGroups.first(where: { $0.name == "VPN Авто (VPS)" }) else { return }
        if !force, let last = lastAzOptimizeDate, Date().timeIntervalSince(last) < 180 { return }

        let currentNow = vpsGrp.now
        let currentLeaf = resolveLeafName(for: "VPN Авто (VPS)") ?? currentNow
        let curOnWhitelist = isWhitelistNodeName(currentLeaf)
        let curOnUdpGaming = isUdpGamingNodeName(currentLeaf)
        let hasCoreTransit = vpsGrp.all.contains { $0 != "VPN Авто" && !isExcludedServer($0) && isCoreVpsTransitNode($0) }
        let curNotCore = hasCoreTransit && !isCoreVpsTransitNode(currentLeaf)
        let curChainDelay = proxyDelays["VPN Авто → VPS"] ?? 0
        let preferMihomoAutoRestore = (configStore.config.coreEngine == .mihomo)
            && (currentNow != "VPN Авто")
            && vpsGrp.all.contains("VPN Авто")
            && (resolveLeafName(for: "VPN Авто").map { (!hasCoreTransit || isCoreVpsTransitNode($0)) && !isWhitelistNodeName($0) && !isUdpGamingNodeName($0) && (proxyDelays[$0] ?? 1) >= 0 } ?? false)
        guard curChainDelay <= 0 || curChainDelay > 360 || curOnWhitelist || curOnUdpGaming || curNotCore || preferMihomoAutoRestore else { return }

        lastAzOptimizeDate = Date()
        let autoLeaf = resolveLeafName(for: "VPN Авто")
        let allServers = vpsGrp.all.filter { $0 != "VPN Авто" && !isExcludedServer($0) }

        var candidates: [(target: String, leaf: String)] = []
        var seenLeaves = Set<String>([currentLeaf])
        func addCand(target: String, leaf: String) {
            guard candidates.count < 5, !leaf.isEmpty, !seenLeaves.contains(leaf) else { return }
            seenLeaves.insert(leaf)
            candidates.append((target, leaf))
        }

        if let al = autoLeaf,
           !isWhitelistNodeName(al),
           !isUdpGamingNodeName(al),
           isCoreVpsTransitNode(al),
           !chainFailedNodes.contains(al),
           vpsGrp.all.contains("VPN Авто"),
           (proxyDelays[al] ?? 1) >= 0 {
            addCand(target: "VPN Авто", leaf: al)
        }
        let coreAliveCandidates = allServers
            .filter { isCoreVpsTransitNode($0) && !chainFailedNodes.contains($0) && (proxyDelays[$0] ?? 0) > 0 }
            .sorted { (proxyDelays[$0] ?? 9999) < (proxyDelays[$1] ?? 9999) }
        for s in coreAliveCandidates { addCand(target: s, leaf: s) }

        let coreUnknownCandidates = allServers
            .filter { isCoreVpsTransitNode($0) && !chainFailedNodes.contains($0) && proxyDelays[$0] == nil }
        for s in coreUnknownCandidates { addCand(target: s, leaf: s) }

        let secAliveCandidates = allServers
            .filter { !isCoreVpsTransitNode($0) && isPreferredVpsTransitNode($0) && !chainFailedNodes.contains($0) && (proxyDelays[$0] ?? 0) > 0 }
            .sorted { (proxyDelays[$0] ?? 9999) < (proxyDelays[$1] ?? 9999) }
        for s in secAliveCandidates { addCand(target: s, leaf: s) }

        if candidates.count < 5 {
            let fastCandidates = allServers
                .filter { !isWhitelistNodeName($0) && !isUdpGamingNodeName($0) && fastAutoMembers.contains($0) && !chainFailedNodes.contains($0) && (proxyDelays[$0] ?? 0) > 0 }
                .sorted { (proxyDelays[$0] ?? 9999) < (proxyDelays[$1] ?? 9999) }
            for s in fastCandidates { addCand(target: s, leaf: s) }
        }
        guard !candidates.isEmpty else { return }

        azHealInFlight = true
        let cfgSnap = configStore.config
        let (baseUrl, secret) = readMihomoController(coreEngine: cfgSnap.coreEngine, clashApiSecret: cfgSnap.clashApiSecret)
        var pathAllowed = CharacterSet.urlPathAllowed
        pathAllowed.remove(charactersIn: "/")
        let testUrl = "http://captive.apple.com/hotspot-detect.html"

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            defer {
                DispatchQueue.main.async {
                    self.azHealInFlight = false
                }
            }

            func putVpsAuto(_ target: String) -> Bool {
                guard let enc = "VPN Авто (VPS)".addingPercentEncoding(withAllowedCharacters: pathAllowed),
                      let url = URL(string: "\(baseUrl)/proxies/\(enc)") else { return false }
                var req = URLRequest(url: url, timeoutInterval: 2.5)
                req.httpMethod = "PUT"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                if !secret.isEmpty { req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
                req.httpBody = try? JSONSerialization.data(withJSONObject: ["name": target])
                let sem = DispatchSemaphore(value: 0)
                let lock = NSLock()
                var ok = false
                self.bgPingSession.dataTask(with: req) { _, r, _ in
                    let isOk = (200...299).contains((r as? HTTPURLResponse)?.statusCode ?? 0)
                    lock.lock()
                    ok = isOk
                    lock.unlock()
                    sem.signal()
                }.resume()
                _ = sem.wait(timeout: .now() + 3.0)
                lock.lock()
                let resOk = ok
                lock.unlock()
                return resOk
            }

            var best: (target: String, leaf: String, ms: Int)? = nil
            var mihomoAutoCand: (target: String, leaf: String, ms: Int)? = nil
            var liveProbed = 0
            for cand in candidates {
                guard putVpsAuto(cand.target) else { continue }
                usleep(80_000)
                let ms = self.probeDelayOnce(baseUrl: baseUrl, secret: secret, target: "VPN Авто → VPS", urlQuery: testUrl, timeoutMs: 6000) ?? -1
                if ms > 0 {
                    liveProbed += 1
                    if cand.target == "VPN Авто" {
                        mihomoAutoCand = (cand.target, cand.leaf, ms)
                    }
                    if best == nil || ms < best!.ms {
                        best = (cand.target, cand.leaf, ms)
                    }
                    if liveProbed >= 3 {
                        break
                    }
                }
            }

            let isMihomo = (cfgSnap.coreEngine == .mihomo)
            let chosenBest: (target: String, leaf: String, ms: Int)? = {
                guard let b = best else { return nil }
                if isMihomo, let ma = mihomoAutoCand, ma.ms <= b.ms + 40 {
                    return ma
                }
                return b
            }()

            if let winner = chosenBest,
               (curChainDelay <= 0 || curOnWhitelist || curOnUdpGaming || (curNotCore && self.isCoreVpsTransitNode(winner.leaf) && winner.ms <= curChainDelay) || (isMihomo && winner.target == "VPN Авто" && currentNow != "VPN Авто" && winner.ms <= curChainDelay + 25) || winner.ms <= curChainDelay - 40),
               putVpsAuto(winner.target) {
                DispatchQueue.main.async {
                    self.proxyDelays["VPN Авто → VPS"] = winner.ms
                    self.recordProbeOutcome(target: "VPN Авто → VPS", delay: winner.ms)
                    self.markChainCompatible(winner.leaf)
                    self.fetchMihomoApi()
                }
            } else {
                _ = putVpsAuto(currentNow)
            }
        }
    }

    // 1-click instant repair: clears temporary ✕ VPS bans, refreshes providers if needed, re-elects auto groups & heals VPS chain
    func healNow(silent: Bool = false, completion: (() -> Void)? = nil) {
        guard apiConnected, clashConnected, !isBusy("heal"), !azHealInFlight else {
            DispatchQueue.main.async { completion?() }
            return
        }
        beginBusy("heal")
        setHealingStage(tr("Проверяю сеть…", "Checking network…"))
        if !silent {
            clearExpiredOrAllChainFailures(clearAll: true)
        }
        let cfgSnap = configStore.config
        let langSnap = lang
        let (baseUrl, secret) = readMihomoController(coreEngine: cfgSnap.coreEngine, clashApiSecret: cfgSnap.clashApiSecret)
        var pathAllowed = CharacterSet.urlPathAllowed
        pathAllowed.remove(charactersIn: "/")
        let defaultTestUrl = "http://captive.apple.com/hotspot-detect.html"
        let encDefault = defaultTestUrl.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? defaultTestUrl
        let encRu = "https://ya.ru".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "https://ya.ru"
        let activeAutoGroups = ["VPN Быстрый Авто", "VPN Резерв Авто", "VPN (БС) Авто", "VPN Игры Авто", "VPN Торренты Авто", "VPN РФ Авто", "VPN РБ Авто", "VPN АЗ Авто"].filter { groupResolvedNow[$0] != nil }

        let actProf = cfgSnap.activeProfile
        let engineSnap = cfgSnap.coreEngine
        let modeSnap = cfgSnap.effectiveRoutingMode(for: actProf.routingMode, profileId: actProf.id)
        let dirsSnap = Set(actProf.normalizedDirections)
        let pxLabelSnap = "VPS \(vpsCountryCode)"
        let hasRuSnap = modeSnap.usesVpn && dirsSnap.contains("RU") && self.groupResolvedNow["VPN РФ"] != nil
        let hasBySnap = modeSnap.usesVpn && dirsSnap.contains("BY") && self.groupResolvedNow["VPN РБ"] != nil
        let hasAzSnap = modeSnap.usesVpn && dirsSnap.contains("AZ") && self.groupResolvedNow["VPN АЗ"] != nil
        let hasHy2Snap = modeSnap.usesVps && self.vpsTargets.contains("VPS (Hysteria2)")
        let hasPendingRestoreSnap = !self.preFallbackOrigin.isEmpty

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }

            func syncReq(_ req: URLRequest, waitSec: Double = 5.5) -> (Data?, Int) {
                let sem = DispatchSemaphore(value: 0)
                let lock = NSLock()
                var outData: Data? = nil
                var status = 0
                self.bgPingSession.dataTask(with: req) { d, r, _ in
                    lock.lock()
                    outData = d
                    status = (r as? HTTPURLResponse)?.statusCode ?? 0
                    lock.unlock()
                    sem.signal()
                }.resume()
                _ = sem.wait(timeout: .now() + waitSec)
                lock.lock()
                let res = (outData, status)
                lock.unlock()
                return res
            }

            func probe(_ target: String, urlStr: String = encDefault, timeoutMs: Int = 3500) -> Int {
                guard let enc = target.addingPercentEncoding(withAllowedCharacters: pathAllowed),
                      let url = URL(string: "\(baseUrl)/proxies/\(enc)/delay?timeout=\(timeoutMs)&url=\(urlStr)") else { return -1 }
                var req = URLRequest(url: url, timeoutInterval: Double(timeoutMs) / 1000.0 + 1.0)
                if !secret.isEmpty { req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
                let (data, _) = syncReq(req, waitSec: Double(timeoutMs) / 1000.0 + 1.5)
                if let d = data,
                   let dict = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   let delay = dict["delay"] as? Int, delay > 0 {
                    return delay
                }
                return -1
            }

            // 1. Check Wi-Fi / internet connectivity first
            let directMs = probe("DIRECT", timeoutMs: 2500)
            if directMs <= 0 {
                DispatchQueue.main.async {
                    self.endBusy("heal")
                    self.setHealingStage(nil)
                    if !silent {
                        self.showToast(self.tr("Нет интернета (Wi-Fi) · проверь сеть", "No internet (Wi-Fi) · check network"))
                    }
                    completion?()
                }
                return
            }

            // 2. Quick diagnostic check first — avoid touching healthy routes when everything is already OK!
            let mode = modeSnap
            let useVps = mode.usesVps
            let useVpn = mode.usesVpn
            let pxLabel = pxLabelSnap
            let hasRu = hasRuSnap
            let hasBy = hasBySnap
            let hasAz = hasAzSnap

            self.setHealingStage(L(langSnap, "Проверяю маршруты…", "Checking routes…"))
            let vpnAutoMs0 = useVpn ? probe("VPN Авто", timeoutMs: 3000) : 1
            let vpnRuMs0 = hasRu ? probe("VPN РФ", urlStr: encRu, timeoutMs: 3000) : 1
            let vpnByMs0 = hasBy ? probe("VPN РБ", timeoutMs: 3000) : 1
            let vpnAzMs0 = hasAz ? probe("VPN АЗ", timeoutMs: 3000) : 1
            let vpsXhttp0 = useVps ? probe("VPS", timeoutMs: 3500) : 1
            let vpsHy20 = hasHy2Snap ? probe("VPS (Hysteria2)", timeoutMs: 3500) : 1
            let chainMs0 = (useVps && useVpn) ? probe("VPN Авто → VPS", timeoutMs: 8000) : 1

            var didRefreshSub = false
            var didReelect = false
            var fresh: [String: Int] = ["DIRECT": directMs]
            if useVps {
                fresh["VPS"] = vpsXhttp0
                if hasHy2Snap { fresh["VPS (Hysteria2)"] = vpsHy20 }
                if useVpn { fresh["VPN Авто → VPS"] = chainMs0 }
            }
            if useVpn {
                fresh["VPN Авто"] = vpnAutoMs0 > 0 ? vpnAutoMs0 : -1
                if hasRu { fresh["VPN РФ"] = vpnRuMs0 > 0 ? vpnRuMs0 : -1 }
                if hasBy { fresh["VPN РБ"] = vpnByMs0 > 0 ? vpnByMs0 : -1 }
                if hasAz { fresh["VPN АЗ"] = vpnAzMs0 > 0 ? vpnAzMs0 : -1 }
            }

            let hasBrokenNow = (useVpn && (vpnAutoMs0 <= 0 || (hasRu && vpnRuMs0 <= 0) || (hasBy && vpnByMs0 <= 0) || (hasAz && vpnAzMs0 <= 0)))
                || (useVps && vpsXhttp0 <= 0)
                || (useVps && useVpn && chainMs0 <= 0)
            let hasPendingRestore = hasPendingRestoreSnap

            if !hasBrokenNow && !hasPendingRestore {
                DispatchQueue.main.async {
                    let now = Date()
                    var next = self.proxyDelays
                    for (k, v) in fresh {
                        next[k] = v
                        self.recentMeasuredAt[k] = now
                        self.recordProbeOutcome(target: k, delay: v)
                    }
                    self.proxyDelays = next
                    self.lastPingDate = now
                    self.endBusy("heal")
                    self.setHealingStage(nil)
                    self.fetchMihomoApi {
                        self.evaluateAutoFallback()
                        self.optimizeAzAutoNodes(force: !silent)
                    }
                    if !silent {
                        let refMs = (useVps && useVpn) ? chainMs0 : (useVps ? vpsXhttp0 : vpnAutoMs0)
                        let refLabel = (useVps && useVpn) ? self.tr("цепочка", "chain") : (useVps ? pxLabel : "VPN")
                        self.showToast(self.tr("Всё и так работает · \(refLabel) \(refMs) мс", "Everything is already healthy · \(refLabel) \(refMs) ms"))
                    }
                    self.syncRouteBannerState()
                    completion?()
                }
                return
            }

            // 3. Something needs repair: refresh subscription providers (HTTP PUT if present on Mihomo, else full subgen rewrite + reload)
            if useVpn && (vpnAutoMs0 <= 0 || (hasRu && vpnRuMs0 <= 0) || (hasBy && vpnByMs0 <= 0) || (hasAz && vpnAzMs0 <= 0)) {
                self.setHealingStage(L(langSnap, "Обновляю подписку…", "Refreshing subscription…"))
                var handledViaMihomoHttp = false
                if engineSnap == .mihomo {
                    var providerKeys: [String] = []
                    if let listUrl = URL(string: "\(baseUrl)/providers/proxies") {
                        var listReq = URLRequest(url: listUrl, timeoutInterval: 3.0)
                        if !secret.isEmpty { listReq.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
                        let (listData, _) = syncReq(listReq, waitSec: 3.5)
                        if let ld = listData,
                           let root = try? JSONSerialization.jsonObject(with: ld) as? [String: Any],
                           let provs = root["providers"] as? [String: [String: Any]] {
                            for (k, obj) in provs {
                                let vt = (obj["vehicleType"] as? String) ?? (obj["type"] as? String) ?? ""
                                if vt.caseInsensitiveCompare("HTTP") == .orderedSame {
                                    providerKeys.append(k)
                                }
                            }
                        }
                    }
                    for pk in providerKeys {
                        guard let encPk = pk.addingPercentEncoding(withAllowedCharacters: pathAllowed),
                              let provUrl = URL(string: "\(baseUrl)/providers/proxies/\(encPk)") else { continue }
                        var req = URLRequest(url: provUrl, timeoutInterval: 8.0)
                        req.httpMethod = "PUT"
                        if !secret.isEmpty { req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
                        let (_, code) = syncReq(req, waitSec: 9.0)
                        if (200...299).contains(code) {
                            didRefreshSub = true
                            handledViaMihomoHttp = true
                        }
                    }
                }
                if !handledViaMihomoHttp {
                    let ctlFileName = (engineSnap == .mihomo) ? "mihomo.yaml" : "sing-box.json"
                    let ctlUrl = SecretsVault.ctlDirUrl.appendingPathComponent(ctlFileName)
                    let beforeBytes = try? Data(contentsOf: ctlUrl)
                    let okWrite = self.configStore.writeRuntimeConfigs(refreshSubscription: true)
                    let afterBytes = try? Data(contentsOf: ctlUrl)
                    let provStatus = self.configStore.providerRefreshStatus()
                    if okWrite && provStatus.ok {
                        didRefreshSub = true
                        if afterBytes != nil && beforeBytes != afterBytes {
                            _ = self.mutateCoreDesiredState { d in
                                d["generation"] = ((d["generation"] as? Int) ?? 0) + 1
                            }
                            Thread.sleep(forTimeInterval: 1.5)
                        }
                    }
                }
            }

            // 4. Re-elect auto groups if VPN / direction / chain had issues
            if useVpn && (vpnAutoMs0 <= 0 || (hasRu && vpnRuMs0 <= 0) || (hasBy && vpnByMs0 <= 0) || (hasAz && vpnAzMs0 <= 0) || (useVps && chainMs0 <= 0)) {
                self.setHealingStage(L(langSnap, "Перевыбираю узлы…", "Re-electing nodes…"))
                didReelect = true
                for grp in activeAutoGroups {
                    let uEnc = (grp == "VPN РФ Авто") ? encRu : encDefault
                    guard let enc = grp.addingPercentEncoding(withAllowedCharacters: pathAllowed),
                          let url = URL(string: "\(baseUrl)/group/\(enc)/delay?timeout=3500&url=\(uEnc)") else { continue }
                    var req = URLRequest(url: url, timeoutInterval: 4.5)
                    if !secret.isEmpty { req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
                    let (data, _) = syncReq(req, waitSec: 5.0)
                    if let d = data, let dict = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                        for (k, v) in dict {
                            if let ms = v as? Int, ms > 0 { fresh[k] = ms }
                        }
                    }
                }
            }

            // 5. Re-probe after repair actions
            self.setHealingStage(L(langSnap, "Проверяю результат…", "Verifying routes…"))
            let vpsXhttp = useVps ? ((vpsXhttp0 > 0) ? vpsXhttp0 : probe("VPS", timeoutMs: 3500)) : 1
            let vpsHy2 = useVps ? ((vpsHy20 > 0) ? vpsHy20 : probe("VPS (Hysteria2)", timeoutMs: 3500)) : 1
            let chainMs = (useVps && useVpn) ? ((chainMs0 > 0) ? chainMs0 : probe("VPN Авто → VPS", timeoutMs: 8000)) : 1
            let vpnRuAfter = hasRu ? ((vpnRuMs0 > 0) ? vpnRuMs0 : probe("VPN РФ", urlStr: encRu, timeoutMs: 3500)) : 1
            let vpnByAfter = hasBy ? ((vpnByMs0 > 0) ? vpnByMs0 : probe("VPN РБ", timeoutMs: 3500)) : 1
            let vpnAzAfter = hasAz ? ((vpnAzMs0 > 0) ? vpnAzMs0 : probe("VPN АЗ", timeoutMs: 3500)) : 1
            let vpnAutoAfter = useVpn ? ((vpnAutoMs0 > 0) ? vpnAutoMs0 : probe("VPN Авто", timeoutMs: 3500)) : 1
            if useVps {
                fresh["VPS"] = vpsXhttp
                fresh["VPS (Hysteria2)"] = vpsHy2
                if useVpn { fresh["VPN Авто → VPS"] = chainMs }
            }
            if useVpn {
                if hasRu && vpnRuAfter > 0 { fresh["VPN РФ"] = vpnRuAfter }
                if hasBy && vpnByAfter > 0 { fresh["VPN РБ"] = vpnByAfter }
                if hasAz && vpnAzAfter > 0 { fresh["VPN АЗ"] = vpnAzAfter }
                if vpnAutoAfter > 0 { fresh["VPN Авто"] = vpnAutoAfter }
            }

            DispatchQueue.main.async {
                let now = Date()
                var next = self.proxyDelays
                for (k, v) in fresh {
                    next[k] = v
                    self.recentMeasuredAt[k] = now
                    self.recordProbeOutcome(target: k, delay: v)
                }
                self.proxyDelays = next
                self.lastPingDate = now
                self.endBusy("heal")
                self.notifyReactiveDiagDirty(["world_ip", "tun_route", "core_tunnel"])
                self.fetchMihomoApi {
                    let needsChainHeal = (useVps && useVpn && vpsXhttp > 0 && chainMs <= 0)
                    self.evaluateAutoFallback()
                    if needsChainHeal && !self.azHealInFlight {
                        self.healAzChain()
                    } else {
                        self.optimizeAzAutoNodes(force: !silent)
                        self.setHealingStage(nil)
                        if !silent {
                            var notes: [String] = []
                            if didRefreshSub { notes.append(self.tr("обновлена подписка", "sub refreshed")) }
                            if useVps && useVpn && didReelect && chainMs > 0 && chainMs0 <= 0 { notes.append(self.tr("цепочка \(chainMs) мс", "chain \(chainMs) ms")) }
                            if hasRu && vpnRuAfter > 0 && vpnRuMs0 <= 0 { notes.append(self.tr("VPN РФ \(vpnRuAfter) мс", "VPN RU \(vpnRuAfter) ms")) }
                            if hasBy && vpnByAfter > 0 && vpnByMs0 <= 0 { notes.append(self.tr("VPN РБ \(vpnByAfter) мс", "VPN BY \(vpnByAfter) ms")) }
                            if hasAz && vpnAzAfter > 0 && vpnAzMs0 <= 0 { notes.append(self.tr("VPN АЗ \(vpnAzAfter) мс", "VPN AZ \(vpnAzAfter) ms")) }
                            if useVps && vpsXhttp <= 0 && vpsHy2 > 0 { notes.append("Hysteria2 \(vpsHy2) " + self.tr("мс", "ms")) }
                            if !notes.isEmpty {
                                self.showToast(self.tr("Починено: ", "Fixed: ") + notes.joined(separator: " · "))
                            } else if (useVps && (vpsXhttp > 0 || vpsHy2 > 0)) || (!useVps && vpnAutoAfter > 0) {
                                let okMs = (useVps && useVpn && chainMs > 0) ? chainMs : (useVps ? max(vpsXhttp, vpsHy2) : vpnAutoAfter)
                                self.showToast(self.tr("Починено · \(okMs) мс", "Fixed · \(okMs) ms"))
                            } else {
                                self.showToast(self.tr("Сервер не отвечает · проверь настройки", "Server unreachable · check settings"))
                            }
                        }
                    }
                    self.scheduleAutoIpRefresh(delay: 1.0)
                    self.syncRouteBannerState()
                    completion?()
                }
            }
        }
    }

    // Automatic VPN & chain failover:
    // - Auto groups automatically re-elect live servers when dead (✕)
    // - Chains (→ VPS) auto-heal through VPN Авто (VPS) across all candidates, NEVER dropping VPS IP to plain VPN when locked!
    // - If VPS itself is down, categories using VPS stay untouched to prevent anti-fraud / IP blocks!
    func evaluateAutoFallback() {
        guard apiConnected, clashConnected else { return }

        let mode = configStore.config.routingMode
        let useVps = mode.usesVps
        let useVpn = mode.usesVpn

        // 0a. Ordered primary-first SNI fallback failover/recovery for sing-box desktop
        var sniSwitchedThisPass = Set<String>()
        if useVps && configStore.config.sniFallbackEnabled && configStore.config.coreEngine == .singBox {
            let sniChains: [(grp: String, prim: String, fb: String)] = [
                ("VPS", "VPS · Основной", "VPS (Fallback SNI)"),
                ("VPN Авто → VPS", "VPN Авто → VPS · Основной", "VPN Авто → VPS (Fallback SNI)"),
                ("VPN Ручной → VPS", "VPN Ручной → VPS · Основной", "VPN Ручной → VPS (Fallback SNI)")
            ]
            for item in sniChains {
                guard let curMember = groupResolvedNow[item.grp] else { continue }
                if curMember == item.prim {
                    let primDead = (proxyDelays[item.grp] == -1 || proxyDelays[item.prim] == -1)
                    if primDead {
                        if (proxyDelays[item.fb] ?? 0) > 0 {
                            sniSwitchedThisPass.insert(item.grp)
                            selectProxy(group: item.grp, target: item.fb, isFallback: true, fallbackFrom: item.prim)
                        } else {
                            let now = Date()
                            let lastFbProbe = lastSniFallbackProbeAt[item.fb] ?? .distantPast
                            if now.timeIntervalSince(lastFbProbe) >= 30.0 {
                                lastSniFallbackProbeAt[item.fb] = now
                                pingSingleTarget(item.fb)
                            }
                        }
                    }
                } else if curMember == item.fb {
                    if (proxyDelays[item.prim] ?? 0) > 0 {
                        sniSwitchedThisPass.insert(item.grp)
                        selectProxy(group: item.grp, target: item.prim, isFallback: false)
                    } else {
                        let lastProbe = recentMeasuredAt[item.prim] ?? .distantPast
                        if Date().timeIntervalSince(lastProbe) > 25 {
                            pingSingleTarget(item.prim)
                        }
                    }
                }
            }
        }

        // 0. Always re-elect dead Mihomo auto groups immediately (even if 2nd, 3rd, 4th servers fell)
        if useVpn {
            var deadAutoGroups: [String] = []
            for autoGrp in ["VPN Авто", "VPN (БС) Авто", "VPN Игры Авто", "VPN Торренты Авто", "VPN РФ Авто", "VPN РБ Авто", "VPN АЗ Авто"] {
                if groupResolvedNow[autoGrp] != nil && resolvedDelay(for: autoGrp) == -1 {
                    deadAutoGroups.append(autoGrp)
                }
            }
            if !deadAutoGroups.isEmpty {
                reelectAutoGroupsIfDead(deadAutoGroups)
            }
        }

        guard autoFallbackEnabled else { return }

        // Wi-Fi loss guard: if even DIRECT is dead, wait for internet without touching routes
        if proxyDelays["DIRECT"] == -1 { return }

        let directVpsDead = !useVps || (proxyDelays["VPS"] ?? 1) < 0
        let directVpsAlive = useVps && (proxyDelays["VPS"] ?? 0) > 0
        let directHy2Alive = useVps && (proxyDelays["VPS (Hysteria2)"] ?? 0) > 0
        let anyDirectVpsAlive = directVpsAlive || directHy2Alive
        let bestDirectVpsTarget = directVpsAlive ? "VPS" : "VPS (Hysteria2)"
        let chainVpsAlive = (mode == .dual) && (proxyDelays["VPN Авто → VPS"] ?? 0) > 0
        let vpnAutoAlive = useVpn && (resolvedDelay(for: "VPN Авто") ?? 0) > 0
        let vpnAutoDead = useVpn && resolvedDelay(for: "VPN Авто") == -1

        // 0b. Auto-restore categories back to their original route once the origin recovers!
        for cat in categoryGroups {
            guard let orig = preFallbackOrigin[cat.name] else { continue }
            if cat.now == orig {
                preFallbackOrigin.removeValue(forKey: cat.name)
                fallbackInfo.removeValue(forKey: cat.name)
                continue
            }
            if cat.all.contains(orig), (resolvedDelay(for: orig) ?? 0) > 0 {
                preFallbackOrigin.removeValue(forKey: cat.name)
                fallbackInfo.removeValue(forKey: cat.name)
                selectProxy(group: cat.name, target: orig, isFallback: false)
                showToast(
                    tr("Восстановлено: \(localizedGroupName(cat.name)) → \(formattedLabel(for: orig, isCategory: false))",
                       "Restored: \(localizedGroupName(cat.name)) → \(formattedLabel(for: orig, isCategory: false))"),
                    category: .routeFallback,
                    targetSection: .routes
                )
            }
        }
        if preFallbackOrigin.isEmpty {
            clearDeliveredDesktopNotifications(categories: [.routeFallback])
        }

        // 1. Auto-heal VPN Авто (VPS) → VPS whenever the chain is broken (including when direct VPS is ISP-blocked)
        if mode == .dual && proxyDelays["VPN Авто → VPS"] == -1 && !azHealInFlight {
            healAzChain()
        }

        // 2. Check VPN preset groups (VPN Игры, VPN Торренты, VPN РФ, VPN РБ, VPN АЗ, VPN Ручной)
        if useVpn {
            let autoPresetMap: [String: String] = [
                "VPN РФ": "VPN РФ Авто",
                "VPN РБ": "VPN РБ Авто",
                "VPN АЗ": "VPN АЗ Авто"
            ]
            for grp in serverGroups {
                if grp.name == "VPN Авто (VPS)" { continue }
                let curDelay = resolvedDelay(for: grp.now)
                guard curDelay == -1 else { continue }

                let fallbackLeaf: String? = {
                    switch grp.name {
                    case "VPN Игры":
                        return resolveLeafName(for: "VPN Игры Авто") ?? resolveLeafName(for: "VPN Авто")
                    case "VPN Торренты":
                        return resolveLeafName(for: "VPN Торренты Авто")
                    case "VPN РФ", "VPN РБ", "VPN АЗ":
                        return autoPresetMap[grp.name].flatMap { resolveLeafName(for: $0) }
                    default:
                        return resolveLeafName(for: "VPN Авто")
                    }
                }()
                if let targetLeaf = fallbackLeaf,
                   targetLeaf != grp.now,
                   grp.all.contains(targetLeaf),
                   (proxyDelays[targetLeaf] ?? 0) > 0 {
                    selectProxy(group: grp.name, target: targetLeaf, isFallback: true, fallbackFrom: grp.now)
                }
            }
        }

        // Probe unprobed VPS backups on primary failure so healthy backups are not skipped before measurement
        let primaryVpsOrChainFailed = (useVps && directVpsDead) || (mode == .dual && proxyDelays["VPN Авто → VPS"] == -1)
        if primaryVpsOrChainFailed {
            if proxyDelays["VPS (Hysteria2)"] == nil && vpsTargets.contains("VPS (Hysteria2)") {
                pingSingleTarget("VPS (Hysteria2)")
            }
            if proxyDelays["VPS"] == nil {
                pingSingleTarget("VPS")
            }
        }

        // 3. Check traffic categories with configurable Failover Rules + auto-restore
        for cat in categoryGroups {
            if cat.now == "DIRECT" || cat.now == "REJECT" { continue }
            if sniSwitchedThisPass.contains(cat.now) { continue }

            if cat.now == "VPS" {
                if directVpsDead {
                    if directHy2Alive && cat.all.contains("VPS (Hysteria2)") {
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: "VPS (Hysteria2)", isFallback: true, fallbackFrom: cat.now)
                    } else if chainVpsAlive && cat.all.contains("VPN Авто → VPS") {
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: "VPN Авто → VPS", isFallback: true, fallbackFrom: cat.now)
                    } else if !proxyAzIpLock && vpnAutoAlive && cat.all.contains("VPN Авто") {
                        // User explicitly disabled strict VPS IP Lock -> allow temporary fallback to plain VPN
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: "VPN Авто", isFallback: true, fallbackFrom: cat.now)
                    }
                }
                continue
            }

            if cat.now == "VPS (Hysteria2)" {
                if proxyDelays["VPS (Hysteria2)"] == -1 {
                    if directVpsAlive && cat.all.contains("VPS") {
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: "VPS", isFallback: true, fallbackFrom: cat.now)
                    } else if chainVpsAlive && cat.all.contains("VPN Авто → VPS") {
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: "VPN Авто → VPS", isFallback: true, fallbackFrom: cat.now)
                    } else if !proxyAzIpLock && vpnAutoAlive && cat.all.contains("VPN Авто") {
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: "VPN Авто", isFallback: true, fallbackFrom: cat.now)
                    }
                }
                continue
            }

            if cat.now == "VPN Ручной → VPS" {
                if !directVpsDead && proxyDelays["VPN Ручной → VPS"] == -1 {
                    if chainVpsAlive && cat.all.contains("VPN Авто → VPS") {
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: "VPN Авто → VPS", isFallback: true, fallbackFrom: cat.now)
                    } else if vpnFallbackToVps && vpnAutoDead && anyDirectVpsAlive && cat.all.contains(bestDirectVpsTarget) {
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: bestDirectVpsTarget, isFallback: true, fallbackFrom: cat.now)
                    } else if cat.all.contains("VPN Авто → VPS") {
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: "VPN Авто → VPS", isFallback: true, fallbackFrom: cat.now)
                        healAzChain(reasonFrom: cat.now)
                    }
                } else if directVpsDead && directHy2Alive && cat.all.contains("VPS (Hysteria2)") {
                    if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                    selectProxy(group: cat.name, target: "VPS (Hysteria2)", isFallback: true, fallbackFrom: cat.now)
                } else if directVpsDead && !directHy2Alive && !proxyAzIpLock && vpnAutoAlive && cat.all.contains("VPN Авто") {
                    if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                    selectProxy(group: cat.name, target: "VPN Авто", isFallback: true, fallbackFrom: cat.now)
                }
            } else if cat.now == "VPN Авто → VPS" {
                if proxyDelays["VPN Авто → VPS"] == -1 {
                    if !directVpsDead {
                        if (vpnAutoDead || azChainAllCandidatesExhausted) && vpnFallbackToVps && anyDirectVpsAlive && cat.all.contains(bestDirectVpsTarget) {
                            // Transit VPN unusable for chain while VPS itself is alive -> keep VPS IP directly with auto-restore!
                            if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                            selectProxy(group: cat.name, target: bestDirectVpsTarget, isFallback: true, fallbackFrom: cat.now)
                        } else if !azHealInFlight {
                            healAzChain()
                        }
                    } else if !azChainAllCandidatesExhausted && !azHealInFlight {
                        healAzChain()
                    } else if directHy2Alive && cat.all.contains("VPS (Hysteria2)") {
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: "VPS (Hysteria2)", isFallback: true, fallbackFrom: cat.now)
                    } else if !proxyAzIpLock && vpnAutoAlive && cat.all.contains("VPN Авто") {
                        // VPS completely down and user disabled strict VPS IP Lock -> temporary fallback to plain VPN
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: "VPN Авто", isFallback: true, fallbackFrom: cat.now)
                    }
                } else if (proxyDelays["VPN Авто → VPS"] ?? 0) > 0 {
                    azChainAllCandidatesExhausted = false
                }
            } else if cat.now == "VPN (БС) Авто → VPS" {
                if resolvedDelay(for: "VPN (БС) Авто → VPS") == -1 {
                    if chainVpsAlive && cat.all.contains("VPN Авто → VPS") {
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: "VPN Авто → VPS", isFallback: true, fallbackFrom: cat.now)
                    } else if vpnFallbackToVps && anyDirectVpsAlive && cat.all.contains(bestDirectVpsTarget) {
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: bestDirectVpsTarget, isFallback: true, fallbackFrom: cat.now)
                    } else if directHy2Alive && cat.all.contains("VPS (Hysteria2)") {
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: "VPS (Hysteria2)", isFallback: true, fallbackFrom: cat.now)
                    } else if !proxyAzIpLock && vpnAutoAlive && cat.all.contains("VPN Авто") {
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: "VPN Авто", isFallback: true, fallbackFrom: cat.now)
                    }
                }
            } else if cat.now.hasPrefix("VPN "),
                      cat.now != "VPN РФ", cat.now != "VPN РБ", cat.now != "VPN АЗ",
                      cat.name != "🇷🇺 РФ", cat.name != "🇧🇾 РБ", cat.name != "🇦🇿 АЗ" {
                // Non-chain, non-direction VPN route failed -> try VPN Авто first, then VPS if vpnFallbackToVps is enabled
                if resolvedDelay(for: cat.now) == -1 {
                    if cat.now != "VPN Авто", vpnAutoAlive, cat.all.contains("VPN Авто") {
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: "VPN Авто", isFallback: true, fallbackFrom: cat.now)
                    } else if vpnFallbackToVps && anyDirectVpsAlive && cat.all.contains(bestDirectVpsTarget) {
                        if preFallbackOrigin[cat.name] == nil { preFallbackOrigin[cat.name] = cat.now }
                        selectProxy(group: cat.name, target: bestDirectVpsTarget, isFallback: true, fallbackFrom: cat.now)
                    }
                }
            }
        }
        notifyStatusIcon()
    }

    func pingSingleTarget(_ target: String) {
        guard apiConnected else { return }
        let cfgSnap = configStore.config
        let netSnap = hasPhysicalNetwork
        let leafSnap = resolveLeafName(for: target)
        let (baseUrl, secret) = readMihomoController(coreEngine: cfgSnap.coreEngine, clashApiSecret: cfgSnap.clashApiSecret)
        let testUrl = (target == "VPN РФ" || target == "VPN РФ Авто")
            ? "https://ya.ru"
            : "http://captive.apple.com/hotspot-detect.html"
        let isChain = isChainTargetName(target)
        let tMs = isChain ? 6500 : 5000
        let retryCount = (isChain || target == "VPS" || target == "VPS (Hysteria2)" || target.hasPrefix("VPN ")) ? 1 : 0

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            guard let v = self.probeDelayWithRetry(baseUrl: baseUrl, secret: secret, target: target, urlQuery: testUrl, timeoutMs: tMs, retries: retryCount, hasPhysicalNetwork: netSnap) else { return }
            DispatchQueue.main.async {
                let now = Date()
                var next = self.proxyDelays
                let curLeaf = self.resolveLeafName(for: target)
                if curLeaf == leafSnap {
                    next[target] = v
                    self.recentMeasuredAt[target] = now
                    self.recordProbeOutcome(target: target, delay: v)
                }
                if let leaf = leafSnap, !leaf.isEmpty, leaf != "REJECT", !(target == "VPS" && leaf.contains("→ VPS")) {
                    next[leaf] = v
                    self.recentMeasuredAt[leaf] = now
                    self.recordProbeOutcome(target: leaf, delay: v)
                }
                self.proxyDelays = next
                self.updateChainFailureStatus(from: [target: v])
                self.evaluateAutoFallback()
                self.notifyStatusIcon()
            }
        }
    }

    // Walk nested groupResolvedNow chains (e.g. VPN РФ -> VPN РФ Авто -> Russia)
    func resolveLeafName(for rawName: String) -> String? {
        var curr = rawName
        var visited = Set<String>([rawName])
        while let next = groupResolvedNow[curr], !next.isEmpty, !visited.contains(next) {
            visited.insert(next)
            curr = next
        }
        return (curr == rawName) ? nil : curr
    }

    private static let chainGroupDialers: Set<String> = [
        "VPN Авто", "VPN Авто (VPS)", "VPN (БС) Авто", "VPN Белые списки Авто",
        "VPN Резерв Авто", "VPN Быстрый Авто", "VPN Ручной"
    ]

    func chainEntryTarget(for chainName: String) -> String {
        if let activeMember = groupResolvedNow[chainName],
           let dialer = chainProxyDialers[activeMember],
           !dialer.isEmpty {
            return dialer
        }
        if chainName.hasPrefix("VPN (БС) Авто →") { return "VPN (БС) Авто" }
        if chainName.hasPrefix("VPN Авто →") { return vpsDialerGroupName() }
        return "VPN Ручной"
    }

    func chainEntryLeafName(for chainName: String) -> String? {
        if let activeMember = groupResolvedNow[chainName],
           let dialer = chainProxyDialers[activeMember],
           !dialer.isEmpty {
            if let leaf = resolveLeafName(for: dialer) { return leaf }
            if !Self.chainGroupDialers.contains(dialer) { return dialer }
        }
        let fallbackGrp = chainName.hasPrefix("VPN (БС) Авто →")
            ? "VPN (БС) Авто"
            : (chainName.hasPrefix("VPN Авто →") ? vpsDialerGroupName() : "VPN Ручной")
        return resolveLeafName(for: fallbackGrp)
    }

    func resolvedDelay(for rawName: String) -> Int? {
        if rawName == "REJECT" { return nil }
        let directMeasured: Set<String> = [
            "DIRECT", "VPS", "VPS · Основной", "VPS (Fallback SNI)", "VPS (Hysteria2)",
            "VPN Авто → VPS", "VPN Авто → VPS · Основной", "VPN Авто → VPS (Fallback SNI)",
            "VPN → VPS (Основной)", "VPN → VPS #1", "VPN → VPS #2", "VPN → VPS #3",
            "VPN → VPS (Авто)", "VPN → VPS (Резерв)", "VPN → VPS (БС)",
            "VPN (БС) Авто → VPS", "VPN → VPS (БС) #1", "VPN → VPS (БС) #2", "VPN → VPS (БС) #3",
            "VPN Ручной → VPS", "VPN Ручной → VPS · Основной", "VPN Ручной → VPS (Fallback SNI)"
        ]
        if directMeasured.contains(rawName) {
            if let d = proxyDelays[rawName] { return d }
            if let sub = groupResolvedNow[rawName], let sd = proxyDelays[sub] { return sd }
            return nil
        }
        // Resolve leaf delay first so VPN Авто and VPN Ручной always match for the identical exit server
        if let leaf = resolveLeafName(for: rawName), let leafDelay = proxyDelays[leaf] {
            return leafDelay
        }
        if let d = proxyDelays[rawName] {
            return d
        }
        return nil
    }

    func calibratedSignalTone(for delay: Int, isChain: Bool) -> BadgeTone {
        if delay < 0 { return .red }
        if isChain {
            if delay <= 460 { return .green }
            if delay <= 780 { return .amber }
            return .red
        }
        if delay <= 260 { return .green }
        if delay <= 500 { return .amber }
        return .red
    }

    func calibratedColorDelay(for delay: Int, isChain: Bool) -> Int {
        if delay < 0 { return -1 }
        if delay == 0 { return 0 }
        if isChain {
            if delay <= 460 { return 180 }
            if delay <= 780 { return 320 }
            return 600
        }
        if delay <= 260 { return 180 }
        if delay <= 500 { return 320 }
        return 600
    }

    func resolvedPingDisplay(for rawName: String) -> PingDisplay? {
        if rawName == "REJECT" { return nil }
        if rawName == "VPN Авто → VPS" || rawName == "VPN (БС) Авто → VPS" || rawName == "VPN Ручной → VPS" {
            let firstGroup = chainEntryTarget(for: rawName)
            let hop1 = resolvedDelay(for: firstGroup)
            guard let total = proxyDelays[rawName] else {
                if let leaf = chainEntryLeafName(for: rawName), chainFailedNodes.contains(leaf) {
                    if let h1 = hop1, h1 > 0 {
                        return PingDisplay(text: "\(h1) + ✕", colorDelay: -1, tone: .red, isChain: true)
                    }
                    return PingDisplay(text: "✕ \(vpsCountryCode)", colorDelay: -1, tone: .red, isChain: true)
                }
                return nil
            }
            if total > 0 {
                let tone = calibratedSignalTone(for: total, isChain: true)
                let cDelay = calibratedColorDelay(for: total, isChain: true)
                if let h1 = hop1, h1 > 0, total > h1 {
                    let h2 = total - h1
                    return PingDisplay(text: "\(h1) + \(h2) = \(total) " + tr("мс", "ms"), colorDelay: cDelay, tone: tone, isChain: true)
                }
                return PingDisplay(text: "\(total) " + tr("мс", "ms"), colorDelay: cDelay, tone: tone, isChain: true)
            } else if total < 0 {
                if let h1 = hop1, h1 > 0 {
                    return PingDisplay(text: "\(h1) + ✕", colorDelay: -1, tone: .red, isChain: true)
                }
                return PingDisplay(text: "✕", colorDelay: -1, tone: .red, isChain: true)
            }
            return nil
        }
        guard let d = resolvedDelay(for: rawName) else { return nil }
        if d > 0 {
            return PingDisplay(
                text: "\(d) " + tr("мс", "ms"),
                colorDelay: calibratedColorDelay(for: d, isChain: false),
                tone: calibratedSignalTone(for: d, isChain: false),
                isChain: false
            )
        }
        if d < 0 { return PingDisplay(text: "✕", colorDelay: -1, tone: .red, isChain: false) }
        return nil
    }

    var activeRouteBannerIssues: [RouteBannerIssue] {
        var issues: [RouteBannerIssue] = []

        if !hasPhysicalNetwork {
            issues.append(RouteBannerIssue(
                id: "no_network",
                severity: "warn",
                icon: "wifi.slash",
                title: tr("Нет подключения к Wi‑Fi или Ethernet", "No Wi‑Fi or Ethernet connection"),
                subtitle: tr("Замеры и автопроверки возобновятся сразу после возврата сети", "Probes and health checks resume automatically when online"),
                actions: []
            ))
            return issues
        }

        if wdFrozen {
            if !effectiveClashOn && !wdDisabled {
                issues.append(RouteBannerIssue(
                    id: "killswitch_lockdown",
                    severity: "err",
                    icon: "lock.shield.fill",
                    title: tr("Сеть заблокирована · VPN выключен, Kill Switch включён", "Network blocked · VPN off, Kill Switch on"),
                    subtitle: tr("В строгом режиме внешний трафик закрыт. Включи VPN или отключи Kill Switch для прямого интернета (DIRECT).", "Strict Lockdown blocks external traffic while VPN is off. Enable VPN or turn off Kill Switch for DIRECT."),
                    actions: [
                        RouteBannerAction(id: "enable_vpn", label: tr("Включить VPN", "Connect VPN")),
                        RouteBannerAction(id: "disable_ks", label: tr("Выкл. Kill Switch", "Turn Off KS"))
                    ]
                ))
            } else {
                issues.append(RouteBannerIssue(
                    id: "killswitch_frozen",
                    severity: "err",
                    icon: "exclamationmark.shield.fill",
                    title: tr("Kill Switch заблокировал внешний трафик", "Kill Switch blocked external traffic"),
                    subtitle: tr("Туннель прервался — сеть изолирована, чтобы твой реальный IP не утёк", "Tunnel dropped — external network is frozen to protect your real IP"),
                    actions: [
                        RouteBannerAction(id: "enable_vpn", label: tr("Включить VPN", "Reconnect VPN")),
                        RouteBannerAction(id: "open_setup", label: tr("Службы", "Settings"))
                    ]
                ))
            }
        }

        if isCompletelyUnconfigured {
            issues.append(RouteBannerIssue(
                id: "unconfigured",
                severity: "warn",
                icon: "gearshape.2",
                title: tr("Не добавлены подписки и VPS", "No subscriptions or VPS configured"),
                subtitle: tr("Укажи ссылку VPN-подписки или подключи собственный VPS", "Add a VPN subscription URL or connect your own VPS"),
                actions: [
                    RouteBannerAction(id: "open_setup", label: tr("Настроить", "Configure"))
                ]
            ))
            return issues
        }

        let cfg = configStore.config
        let actProf = cfg.activeProfile
        let mode = cfg.effectiveRoutingMode(for: actProf.routingMode, profileId: actProf.id)

        if mode.usesVpn {
            if !cfg.hasValidVpnUrlFormat {
                issues.append(RouteBannerIssue(
                    id: "sub_missing",
                    severity: "warn",
                    icon: "link.badge.plus",
                    title: tr("Нет активной подписки VPN", "No active VPN subscription"),
                    subtitle: tr("Добавь подписку или переключи режим профиля на «Только VPS»", "Add a subscription or switch profile mode to VPS Only"),
                    actions: [
                        RouteBannerAction(id: "open_subscriptions", label: tr("Подписки", "Subscriptions"))
                    ]
                ))
            } else if subCachedNodeCount == 0 {
                issues.append(RouteBannerIssue(
                    id: "sub_empty",
                    severity: "err",
                    icon: "exclamationmark.triangle.fill",
                    title: tr("Нет серверов в кэше подписки", "No servers in subscription cache"),
                    subtitle: tr("Обнови подписки — при блокировке провайдера запрос пойдёт через туннель", "Refresh subscriptions — blocked hosts retry through active tunnel"),
                    actions: [
                        RouteBannerAction(id: "refresh_subs", label: tr("Обновить подписки", "Refresh Subs")),
                        RouteBannerAction(id: "open_subscriptions", label: tr("Открыть", "Open"))
                    ]
                ))
            } else if subRefreshUsingCacheFallback {
                issues.append(RouteBannerIssue(
                    id: "sub_cached",
                    severity: "warn",
                    icon: "clock.arrow.circlepath",
                    title: tr("Подписка работает из сохранённого кэша", "Subscription running on cached nodes"),
                    subtitle: tr("Свежее обновление не ответило · активно узлов из кэша: \(subCachedNodeCount)", "Latest fetch failed · \(subCachedNodeCount) cached node(s) active"),
                    actions: [
                        RouteBannerAction(id: "refresh_subs", label: tr("Обновить сейчас", "Refresh Now"))
                    ]
                ))
            }
        }

        if clashConnected && apiConnected && mode.usesVpn
            && (proxyDelays["VPN Авто"] ?? 1) < 0
            && (consecutiveProbeFailures["VPN Авто"] ?? 0) >= 2 {
            issues.append(RouteBannerIssue(
                id: "vpn_pool_dead",
                severity: "warn",
                icon: "exclamationmark.triangle.fill",
                title: tr("Узлы коммерческого VPN не отвечают", "Commercial VPN pool unreachable"),
                subtitle: tr("Попробуй автопочинку маршрутов или обнови серверы подписок", "Run route auto-heal or refresh subscription nodes"),
                actions: [
                    RouteBannerAction(id: "heal_routes", label: tr("Починить", "Heal")),
                    RouteBannerAction(id: "refresh_subs", label: tr("Обновить подписки", "Refresh Subs"))
                ]
            ))
        }

        if clashConnected && apiConnected && mode.usesVps {
            let tcpDead = (proxyDelays["VPS"] ?? 1) < 0 && (consecutiveProbeFailures["VPS"] ?? 0) >= 2
            let hy2Alive = (proxyDelays["VPS (Hysteria2)"] ?? 0) > 0
            let tcpAlive = (proxyDelays["VPS"] ?? 0) > 0

            if isVpsCompletelyUnreachable {
                let lockedSubtitle = tr(
                    "Антифрод-блокировка IP остановила трафик этих категорий — иначе сервисы с проверкой региона и сессии (стриминг, банки, ИИ-подписки, рабочие аккаунты) увидят смену страны. Исправь VPS или отключи блокировку в Параметрах.",
                    "Strict VPS IP Lock paused these routes so region-sensitive services, streaming, banking, and AI/work subscriptions don't flag a country change. Fix VPS or allow fallback in Parameters."
                )
                let fallbackSubtitle = tr(
                    "VPS недоступен — антифрод отключён, поэтому трафик временно идёт без твоего VPS (вернётся сам при восстановлении).",
                    "VPS is down — IP Lock is off, so traffic is temporarily routing without your VPS (auto-restores when VPS recovers)."
                )
                issues.append(RouteBannerIssue(
                    id: "vps_down",
                    severity: proxyAzIpLock ? "err" : "warn",
                    icon: "server.rack",
                    title: tr("Свой VPS \(vpsCountryCode) недоступен", "VPS \(vpsCountryCode) unreachable"),
                    subtitle: proxyAzIpLock ? lockedSubtitle : fallbackSubtitle,
                    actions: [
                        RouteBannerAction(id: "open_vps", label: tr("Проверить VPS", "Check VPS")),
                        RouteBannerAction(id: "open_profile_params", label: tr("Параметры", "Parameters"))
                    ]
                ))
            } else if tcpDead && hy2Alive {
                issues.append(RouteBannerIssue(
                    id: "vps_tcp_blocked",
                    severity: "warn",
                    icon: "bolt.horizontal.circle",
                    title: tr("Основной канал VPS не отвечает · Hysteria2 работает", "Primary VPS channel down · Hysteria2 online"),
                    subtitle: tr("Переключи маршруты на резервный UDP-протокол Hysteria2", "Switch affected routes to fallback UDP Hysteria2"),
                    actions: [
                        RouteBannerAction(id: "switch_hy2", label: tr("Включить Hysteria2", "Use Hysteria2")),
                        RouteBannerAction(id: "open_vps", label: tr("Открыть VPS", "Open VPS"))
                    ]
                ))
            } else if mode == .dual && (tcpAlive || hy2Alive) {
                let usesAutoChain = categoryGroups.contains { $0.now == "VPN Авто → VPS" }
                let usesManualChain = categoryGroups.contains { $0.now == "VPN Ручной → VPS" }
                let autoHealerActive = azHealing || azHealInFlight
                let autoChainBroken = usesAutoChain && !autoHealerActive && (proxyDelays["VPN Авто → VPS"] ?? 1) < 0 && (
                    azChainAllCandidatesExhausted ||
                    (!autoFallbackEnabled && (consecutiveProbeFailures["VPN Авто → VPS"] ?? 0) >= 2)
                )
                let manualChainBroken = usesManualChain && (proxyDelays["VPN Ручной → VPS"] == -1) && (consecutiveProbeFailures["VPN Ручной → VPS"] ?? 0) >= 2
                if autoChainBroken || manualChainBroken {
                    issues.append(RouteBannerIssue(
                        id: "chain_degraded",
                        severity: "warn",
                        icon: "point.topleft.down.curvedto.point.bottomright.up",
                        title: tr("Транзитный узел на VPS не доходит до сервера", "Transit hop to VPS failed"),
                        subtitle: tr("Сам VPS \(vpsCountryCode) онлайн — смени транзит или временно включи прямой VPS", "VPS \(vpsCountryCode) is online — rotate transit node or use direct VPS"),
                        actions: [
                            RouteBannerAction(id: "rotate_transit", label: tr("Сменить транзит", "Switch Transit")),
                            RouteBannerAction(id: "switch_direct_vps", label: tr("Прямой VPS", "Direct VPS"))
                        ]
                    ))
                }
            }
        }

        return issues
    }

    func computeActiveRouteBannerIssues() -> [RouteBannerIssue] {
        activeRouteBannerIssues
    }

    func setRoutePopoverOpen(id: String, isOpen: Bool) {
        let work = { [weak self] in
            guard let self = self else { return }
            if isOpen {
                self.openRoutePopoverIds.insert(id)
            } else {
                let removed = self.openRoutePopoverIds.remove(id) != nil
                if removed && self.openRoutePopoverIds.isEmpty {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                        self?.syncRouteBannerState()
                    }
                }
            }
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    func resetRouteBannerToHidden() {
        resolvedBannerClearWork?.cancel()
        resolvedBannerClearWork = nil
        routeBannerSyncPending = false
        routeBannerState = .hidden
    }

    func scheduleRouteBannerSync() {
        guard !isInitializingState else { return }
        let enqueue = { [weak self] in
            guard let self = self, !self.isInitializingState, !self.routeBannerSyncPending else { return }
            self.routeBannerSyncPending = true
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.routeBannerSyncPending = false
                self.syncRouteBannerState()
            }
        }
        if Thread.isMainThread { enqueue() } else { DispatchQueue.main.async(execute: enqueue) }
    }

    func syncRouteBannerState() {
        guard !isInitializingState else { return }
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.syncRouteBannerState() }
            return
        }
        guard openRoutePopoverIds.isEmpty else { return }

        let issues = computeActiveRouteBannerIssues()
        if !issues.isEmpty {
            resolvedBannerClearWork?.cancel()
            resolvedBannerClearWork = nil
            let next = RouteBannerState.issues(issues)
            if routeBannerState != next {
                if case .hidden = routeBannerState {
                    withAnimation(.snappy(duration: 0.24)) {
                        routeBannerState = next
                    }
                } else {
                    routeBannerState = next
                }
            }
            return
        }

        switch routeBannerState {
        case .issues:
            resolvedBannerClearWork?.cancel()
            let msg = tr("Проблема устранена · маршруты работают штатно", "Issue resolved · routes are healthy")
            clearDeliveredDesktopNotifications(categories: [.routeFallback])
            withAnimation(.snappy(duration: 0.24)) {
                routeBannerState = .resolved(msg)
            }
            let work = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                guard self.openRoutePopoverIds.isEmpty else { return }
                if case .resolved = self.routeBannerState {
                    withAnimation(.easeInOut(duration: 0.28)) {
                        self.routeBannerState = .hidden
                    }
                }
            }
            resolvedBannerClearWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: work)
        case .resolved, .hidden:
            break
        }
    }

    func runSilentBackgroundSelfHeal() {
        guard !isSystemSleeping,
              hasPhysicalNetwork,
              !isSilentAutoHealing,
              ProcessInfo.processInfo.environment["SHYTOKRYTO_SANDBOX_DIR"] == nil else { return }
        let fm = FileManager.default
        let resUrl = Bundle.main.resourceURL
        let candidates = [
            SUPPORT_DIR.appendingPathComponent("cli.py").path,
            resUrl?.appendingPathComponent("cli.py").path ?? "",
            WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/cli/shytokryto.py")
        ].filter { !$0.isEmpty }
        guard let cliPath = candidates.first(where: { fm.fileExists(atPath: $0) }) else { return }

        isSilentAutoHealing = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: resolvePython3Path())
            proc.arguments = [cliPath, "bg-check", "--json"]
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/Library/Frameworks/Python.framework/Versions/Current/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            proc.environment = env
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try? proc.run()
            proc.waitUntilExit()
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let now = Date()
                self.isSilentAutoHealing = false
                self.lastAutoSubRefreshDate = now
                self.lastRulesSyncAttemptDate = now
                self.lastAppUpdateCheckAttemptDate = now
                self.syncProviderStatsFromDisk()
                self.refreshRulesLastUpdatedDate()
                self.loadPersistedDepUpdateStatus()
                self.vpsMonitor.reloadHealthFromDisk()
                self.refreshAll()
            }
        }
    }

    func runRouteBannerAction(_ actionId: String) {
        switch actionId {
        case "rotate_transit":
            clearExpiredOrAllChainFailures(clearAll: false)
            for cat in categoryGroups where cat.now == "VPN Ручной → VPS" {
                if cat.all.contains("VPN Авто → VPS") {
                    selectProxy(group: cat.name, target: "VPN Авто → VPS", isFallback: true, fallbackFrom: cat.now)
                }
            }
            if !azHealInFlight {
                healAzChain()
            }
        case "switch_hy2":
            var switched = false
            for cat in categoryGroups {
                let onVpsTcp = (cat.now == "VPS" || cat.now == "VPN Авто → VPS" || cat.now == "VPN Ручной → VPS")
                if onVpsTcp && cat.all.contains("VPS (Hysteria2)") {
                    selectProxy(group: cat.name, target: "VPS (Hysteria2)")
                    switched = true
                }
            }
            if !switched, let vpsCat = categoryGroups.first(where: { $0.all.contains("VPS (Hysteria2)") }) {
                selectProxy(group: vpsCat.name, target: "VPS (Hysteria2)")
            }
        case "switch_direct_vps":
            let directTarget = (proxyDelays["VPS"] ?? 0) > 0
                ? "VPS"
                : ((proxyDelays["VPS (Hysteria2)"] ?? 0) > 0 ? "VPS (Hysteria2)" : "VPS")
            for cat in categoryGroups {
                if (cat.now == "VPN Авто → VPS" || cat.now == "VPN Ручной → VPS"), cat.all.contains(directTarget) {
                    selectProxy(group: cat.name, target: directTarget)
                }
            }
        case "open_vps":
            openControlCenter(.vps)
            if configStore.config.hasConfiguredVps {
                vpsMonitor.refreshServerHealthIfStale(configStore: configStore, appState: self, maxAge: 0)
            }
        case "open_profile_params":
            openControlCenter(.profileParams)
        case "refresh_subs":
            refreshAllSubscriptionsNow(silent: false)
        case "heal_routes":
            healNow(silent: false)
        case "enable_vpn":
            toggleClash(enable: true)
        case "disable_ks":
            toggleWatchdog(enable: false)
        case "open_subscriptions":
            openControlCenter(.subscriptions)
        case "open_setup":
            let actProf = configStore.config.activeProfile
            let effMode = configStore.config.effectiveRoutingMode(for: actProf.routingMode, profileId: actProf.id)
            if !configStore.config.hasValidVpnUrlFormat && effMode.usesVpn {
                openControlCenter(.subscriptions)
            } else {
                openControlCenter(.settings)
            }
        default:
            break
        }
    }

    private static let validIsoCountryCodes: Set<String> = [
        "AD", "AE", "AF", "AG", "AL", "AM", "AO", "AR", "AT", "AU", "AZ",
        "BA", "BB", "BD", "BE", "BF", "BG", "BH", "BJ", "BN", "BO", "BR", "BS", "BT", "BW", "BY", "BZ",
        "CA", "CD", "CF", "CG", "CH", "CI", "CL", "CM", "CN", "CO", "CR", "CU", "CV", "CY", "CZ",
        "DE", "DJ", "DK", "DM", "DO", "DZ",
        "EC", "EE", "EG", "ER", "ES", "ET",
        "FI", "FJ", "FM", "FO", "FR",
        "GA", "GB", "GD", "GE", "GH", "GI", "GL", "GM", "GN", "GQ", "GR", "GT", "GW", "GY",
        "HK", "HN", "HR", "HT", "HU",
        "ID", "IE", "IL", "IN", "IQ", "IR", "IS", "IT",
        "JM", "JO", "JP",
        "KE", "KG", "KH", "KR", "KW", "KZ",
        "LA", "LB", "LC", "LI", "LK", "LR", "LS", "LT", "LU", "LV", "LY",
        "MA", "MC", "MD", "ME", "MG", "MK", "ML", "MM", "MN", "MO", "MR", "MT", "MU", "MV", "MW", "MX", "MY", "MZ",
        "NA", "NE", "NG", "NI", "NL", "NO", "NP", "NZ",
        "OM",
        "PA", "PE", "PG", "PH", "PK", "PL", "PR", "PS", "PT", "PY",
        "QA",
        "RO", "RS", "RU", "RW",
        "SA", "SC", "SD", "SE", "SG", "SI", "SK", "SL", "SM", "SN", "SO", "SR", "SV", "SY", "SZ",
        "TD", "TG", "TH", "TJ", "TL", "TM", "TN", "TO", "TR", "TT", "TW", "TZ",
        "UA", "UG", "US", "UY", "UZ",
        "VA", "VC", "VE", "VN",
        "WS", "YE", "ZA", "ZM", "ZW"
    ]

    private static let excludedIsoTokens: Set<String> = [
        "VL", "SS", "VM", "IP", "TV", "HD", "AI", "IO", "ME", "TO", "WS",
        "H2", "WG", "HY", "QU", "TX", "RX", "V4", "V6", "EU", "AS", "NA",
        "SA", "AF", "OC", "UDP", "TCP"
    ]

    private static let keywordCountryMap: [(String, String)] = [
        // United Kingdom
        ("великобритан", "GB"), ("united kingdom", "GB"), ("great britain", "GB"), ("england", "GB"),
        ("лондон", "GB"), ("london", "GB"), ("манчестер", "GB"), ("manchester", "GB"), ("британ", "GB"), ("英国", "GB"), ("böyük britaniya", "GB"),
        // Germany
        ("герман", "DE"), ("germany", "DE"), ("deutschland", "DE"), ("almaniya", "DE"),
        ("франкфурт", "DE"), ("frankfurt", "DE"), ("берлин", "DE"), ("berlin", "DE"), ("мюнхен", "DE"), ("munich", "DE"), ("德国", "DE"),
        // Russia
        ("росси", "RU"), ("russia", "RU"), ("rusiya", "RU"), ("москв", "RU"), ("moscow", "RU"),
        ("санкт-петербург", "RU"), ("saint petersburg", "RU"), ("st petersburg", "RU"), ("новосибирск", "RU"), ("екатеринбург", "RU"), ("казань", "RU"), ("俄罗斯", "RU"),
        // United States
        ("сша", "US"), ("united states", "US"), ("america", "US"), ("америк", "US"), ("amerika", "US"),
        ("нью-йорк", "US"), ("new york", "US"), ("лос-анджелес", "US"), ("los angeles", "US"), ("майами", "US"), ("miami", "US"),
        ("чикаго", "US"), ("chicago", "US"), ("даллас", "US"), ("dallas", "US"), ("сиэтл", "US"), ("seattle", "US"),
        ("сан-хосе", "US"), ("san jose", "US"), ("хьюстон", "US"), ("houston", "US"), ("вашингтон", "US"), ("ashburn", "US"), ("美国", "US"),
        // Netherlands
        ("нидерланд", "NL"), ("голланд", "NL"), ("netherlands", "NL"), ("holland", "NL"), ("niderland", "NL"),
        ("амстердам", "NL"), ("amsterdam", "NL"), ("роттердам", "NL"), ("荷兰", "NL"),
        // Azerbaijan
        ("азербайджан", "AZ"), ("azerbaijan", "AZ"), ("azərbaycan", "AZ"), ("баку", "AZ"), ("baku", "AZ"), ("bakı", "AZ"),
        // Ukraine
        ("украин", "UA"), ("україн", "UA"), ("ukraine", "UA"), ("ukrayna", "UA"), ("киев", "UA"), ("київ", "UA"), ("kyiv", "UA"), ("kiev", "UA"), ("乌克兰", "UA"),
        // Turkey
        ("турц", "TR"), ("turkey", "TR"), ("türkiye", "TR"), ("türkiyə", "TR"), ("стамбул", "TR"), ("istanbul", "TR"), ("анкара", "TR"), ("ankara", "TR"), ("измир", "TR"), ("izmir", "TR"), ("土耳其", "TR"),
        // UAE
        ("оаэ", "AE"), ("united arab emirates", "AE"), ("emirates", "AE"), ("дубай", "AE"), ("dubai", "AE"), ("абу-даби", "AE"), ("abu dhabi", "AE"), ("阿联酋", "AE"),
        // Israel
        ("израил", "IL"), ("israel", "IL"), ("тель-авив", "IL"), ("tel aviv", "IL"),
        // Kazakhstan
        ("казахстан", "KZ"), ("kazakhstan", "KZ"), ("алматы", "KZ"), ("almaty", "KZ"), ("астана", "KZ"), ("astana", "KZ"),
        // France
        ("франц", "FR"), ("france", "FR"), ("fransa", "FR"), ("париж", "FR"), ("paris", "FR"), ("марсель", "FR"), ("marseille", "FR"), ("法国", "FR"),
        // Sweden
        ("швец", "SE"), ("sweden", "SE"), ("isveç", "SE"), ("стокгольм", "SE"), ("stockholm", "SE"), ("瑞典", "SE"),
        // Finland
        ("финлянд", "FI"), ("finland", "FI"), ("finlandiya", "FI"), ("хельсинки", "FI"), ("helsinki", "FI"), ("芬兰", "FI"),
        // Poland
        ("польш", "PL"), ("poland", "PL"), ("polşa", "PL"), ("варшав", "PL"), ("warsaw", "PL"), ("краков", "PL"), ("krakow", "PL"), ("гдыня", "PL"), ("波兰", "PL"),
        // Switzerland
        ("швейцар", "CH"), ("switzerland", "CH"), ("isveçrə", "CH"), ("цюрих", "CH"), ("zurich", "CH"), ("zürich", "CH"), ("женева", "CH"), ("geneva", "CH"), ("瑞士", "CH"),
        // Australia (must appear strictly before Austria so "австрал..." doesn't match "австр")
        ("австрал", "AU"), ("australia", "AU"), ("сидней", "AU"), ("sydney", "AU"), ("мельбурн", "AU"), ("melbourne", "AU"), ("澳大利亚", "AU"),
        // Austria
        ("австр", "AT"), ("austria", "AT"), ("вена", "AT"), ("vienna", "AT"), ("wien", "AT"),
        // Czechia
        ("чех", "CZ"), ("czech", "CZ"), ("прага", "CZ"), ("prague", "CZ"),
        // Japan
        ("япон", "JP"), ("japan", "JP"), ("yaponiya", "JP"), ("токио", "JP"), ("tokyo", "JP"), ("осака", "JP"), ("osaka", "JP"), ("日本", "JP"),
        // Singapore
        ("сингапур", "SG"), ("singapore", "SG"), ("sinqapur", "SG"), ("新加坡", "SG"),
        // China & Iran
        ("китай", "CN"), ("china", "CN"), ("çin", "CN"), ("пекин", "CN"), ("beijing", "CN"),
        ("шанхай", "CN"), ("shanghai", "CN"), ("шэньчжэнь", "CN"), ("shenzhen", "CN"), ("гуанчжоу", "CN"), ("guangzhou", "CN"), ("中国", "CN"),
        ("иран", "IR"), ("iran", "IR"), ("тегеран", "IR"), ("tehran", "IR"), ("ایران", "IR"),
        // Hong Kong & Taiwan & Korea
        ("гонконг", "HK"), ("hong kong", "HK"), ("hongkong", "HK"), ("香港", "HK"),
        ("тайван", "TW"), ("taiwan", "TW"), ("тайбэй", "TW"), ("taipei", "TW"), ("台湾", "TW"),
        ("коре", "KR"), ("korea", "KR"), ("koreya", "KR"), ("сеул", "KR"), ("seoul", "KR"), ("韩国", "KR"),
        // Canada
        ("канад", "CA"), ("canada", "CA"), ("торонто", "CA"), ("toronto", "CA"), ("монреал", "CA"), ("montreal", "CA"), ("ванкувер", "CA"), ("vancouver", "CA"), ("加拿大", "CA"),
        // Spain & Portugal & Italy & Greece
        ("испан", "ES"), ("spain", "ES"), ("ispaniya", "ES"), ("мадрид", "ES"), ("madrid", "ES"), ("барселон", "ES"), ("barcelona", "ES"), ("西班牙", "ES"),
        ("португал", "PT"), ("portugal", "PT"), ("лиссабон", "PT"), ("lisbon", "PT"),
        ("итал", "IT"), ("italy", "IT"), ("italiya", "IT"), ("милан", "IT"), ("milan", "IT"), ("рим", "IT"), ("rome", "IT"), ("意大利", "IT"),
        ("грец", "GR"), ("greece", "GR"), ("афины", "GR"), ("athens", "GR"),
        // Baltics
        ("латв", "LV"), ("latvia", "LV"), ("рига", "LV"), ("riga", "LV"),
        ("эстон", "EE"), ("estonia", "EE"), ("таллин", "EE"), ("tallinn", "EE"),
        ("литв", "LT"), ("lithuania", "LT"), ("вильнюс", "LT"), ("vilnius", "LT"),
        // Caucasus & CIS
        ("груз", "GE"), ("georgia", "GE"), ("gürcüstan", "GE"), ("тбилиси", "GE"), ("tbilisi", "GE"),
        ("армен", "AM"), ("armenia", "AM"), ("ереван", "AM"), ("yerevan", "AM"),
        ("беларус", "BY"), ("belarus", "BY"), ("минск", "BY"), ("minsk", "BY"),
        ("узбекистан", "UZ"), ("uzbekistan", "UZ"), ("ташкент", "UZ"), ("tashkent", "UZ"),
        ("молдов", "MD"), ("moldova", "MD"), ("кишин", "MD"), ("chisinau", "MD"),
        // Balkans & Eastern Europe
        ("серб", "RS"), ("serbia", "RS"), ("белград", "RS"), ("belgrade", "RS"),
        ("болга", "BG"), ("bulgaria", "BG"), ("софия", "BG"), ("sofia", "BG"),
        ("румын", "RO"), ("romania", "RO"), ("бухарест", "RO"), ("bucharest", "RO"),
        ("венгр", "HU"), ("hungary", "HU"), ("будапешт", "HU"), ("budapest", "HU"),
        ("словак", "SK"), ("slovakia", "SK"), ("братислава", "SK"), ("bratislava", "SK"),
        ("хорват", "HR"), ("croatia", "HR"), ("словен", "SI"), ("slovenia", "SI"),
        ("албан", "AL"), ("albania", "AL"), ("кипр", "CY"), ("cyprus", "CY"),
        // Nordics & Western Europe
        ("норвег", "NO"), ("norway", "NO"), ("осло", "NO"), ("oslo", "NO"),
        ("дани", "DK"), ("denmark", "DK"), ("копенгаген", "DK"), ("copenhagen", "DK"),
        ("бельг", "BE"), ("belgium", "BE"), ("брюссель", "BE"), ("brussels", "BE"),
        ("ирланд", "IE"), ("ireland", "IE"), ("дублин", "IE"), ("dublin", "IE"),
        ("исланд", "IS"), ("iceland", "IS"), ("люксембург", "LU"), ("luxembourg", "LU"),
        // APAC, Americas, Africa
        ("новая зеланд", "NZ"), ("new zealand", "NZ"), ("окленд", "NZ"), ("auckland", "NZ"),
        ("бразил", "BR"), ("brazil", "BR"), ("сан-паулу", "BR"), ("sao paulo", "BR"), ("巴西", "BR"),
        ("инди", "IN"), ("india", "IN"), ("мумбаи", "IN"), ("mumbai", "IN"), ("бангалор", "IN"), ("bangalore", "IN"), ("делли", "IN"), ("delhi", "IN"), ("印度", "IN"),
        ("вьетнам", "VN"), ("vietnam", "VN"),
        ("таиланд", "TH"), ("thailand", "TH"), ("бангкок", "TH"), ("bangkok", "TH"),
        ("индонез", "ID"), ("indonesia", "ID"), ("джакарт", "ID"), ("jakarta", "ID"),
        ("малайз", "MY"), ("malaysia", "MY"), ("куала-лумпур", "MY"), ("kuala lumpur", "MY"),
        ("филиппин", "PH"), ("philippines", "PH"), ("манила", "PH"), ("manila", "PH"),
        ("аргентин", "AR"), ("argentina", "AR"), ("буэнос-айрес", "AR"), ("buenos aires", "AR"),
        ("мексик", "MX"), ("mexico", "MX"), ("мехико", "MX"),
        ("чили", "CL"), ("chile", "CL"), ("колумб", "CO"), ("colombia", "CO"),
        ("юар", "ZA"), ("south africa", "ZA"), ("йоханнесбург", "ZA"), ("johannesburg", "ZA")
    ]

    func extractFlagCode(from raw: String) -> String? {
        let scalars = Array(raw.unicodeScalars)
        for i in 0..<(max(0, scalars.count - 1)) {
            let a = scalars[i].value
            let b = scalars[i + 1].value
            if (0x1F1E6...0x1F1FF).contains(a), (0x1F1E6...0x1F1FF).contains(b) {
                let c1 = UnicodeScalar(65 + Int(a - 0x1F1E6))!
                let c2 = UnicodeScalar(65 + Int(b - 0x1F1E6))!
                let iso = String([Character(c1), Character(c2)])
                return iso == "UK" ? "GB" : iso
            }
        }
        let low = raw.lowercased()
        for (needle, code) in Self.keywordCountryMap {
            if low.contains(needle) { return code }
        }
        // Fallback: delimited / bracketed / numbered ISO-2 prefix/suffix tokens like [DE], (NL), US-01, FR | Paris, UK01
        if let rx = try? NSRegularExpression(pattern: #"(?:^|[\s\[\(\|\-_/·•:,])([A-Za-z]{2})(?=[\s\]\)\|\-_/\d·•:,]|$)"#, options: []) {
            let ns = raw as NSString
            let matches = rx.matches(in: raw, options: [], range: NSRange(location: 0, length: ns.length))
            for m in matches where m.numberOfRanges > 1 {
                let rawTok = ns.substring(with: m.range(at: 1)).uppercased()
                let iso = (rawTok == "UK") ? "GB" : rawTok
                if !Self.excludedIsoTokens.contains(iso), Self.validIsoCountryCodes.contains(iso) {
                    return iso
                }
            }
        }
        return nil
    }

    func countryFlagCode(forCategoryOrTarget rawName: String) -> String? {
        let norm = ConfigStore.normalizeLegacyRoute(rawName)
        switch norm {
        case "🇷🇺 РФ", "VPN РФ", "VPN РФ Авто":
            return "RU"
        case "🇧🇾 РБ", "VPN РБ", "VPN РБ Авто":
            return "BY"
        case "🇦🇿 АЗ", "VPN АЗ", "VPN АЗ Авто":
            return "AZ"
        case "VPS", "VPS (Hysteria2)", "VPN Авто (VPS)":
            return vpsCountryCode
        case "🌍 Мир", "🎮 Игры", "🔔 Push", "🧲 Торренты", "⭐ Исключения", "DIRECT", "REJECT", "VPN Авто", "VPN Ручной", "VPN Игры", "VPN Торренты", "VPN Торренты Авто":
            return nil
        default:
            if let dc = ConfigStore.directionCode(forCategoryTag: norm) {
                return dc
            }
            return extractFlagCode(from: norm)
        }
    }

    private static let knownCountryNames: Set<String> = {
        var out: Set<String> = [
            "сша", "оаэ", "юар", "южная корея", "чехия", "великобритания", "голландия",
            "турция", "швейцария", "гонконг", "сингапур", "россия", "азербайджан",
            "usa", "uk", "uae", "south korea", "czechia", "czech republic",
            "turkiye", "turkey", "netherlands", "holland", "hong kong", "singapore",
            "russia", "united states", "united kingdom"
        ]
        for langId in ["ru", "en"] {
            let loc = Locale(identifier: langId)
            for region in Locale.Region.isoRegions {
                if let name = loc.localizedString(forRegionCode: region.identifier)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                   !name.isEmpty {
                    out.insert(name)
                }
            }
        }
        return out
    }()

    var hasMultipleActiveSubscriptions: Bool {
        let cfg = configStore.config
        return cfg.activeSubscriptions(for: cfg.activeProfileId).count > 1
    }

    func splitProviderSuffix(_ raw: String) -> (base: String, provider: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("]"), let openIdx = trimmed.lastIndex(of: "["), openIdx > trimmed.startIndex else {
            return (raw, nil)
        }
        let beforeIdx = trimmed.index(before: openIdx)
        guard trimmed[beforeIdx] == " " else {
            return (raw, nil)
        }
        let provStart = trimmed.index(after: openIdx)
        let provEnd = trimmed.index(before: trimmed.endIndex)
        let prov = String(trimmed[provStart..<provEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
        let base = String(trimmed[..<beforeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
        if prov.isEmpty || base.isEmpty {
            return (raw, nil)
        }
        return (base, prov)
    }

    func cleanLocationName(_ raw: String) -> String {
        let baseRaw = splitProviderSuffix(raw).base
        let filtered = baseRaw.unicodeScalars.filter { sc in
            let v = sc.value
            let isRegional = (v >= 0x1F1E6 && v <= 0x1F1FF)
            let isMisc = (v >= 0x1F300 && v <= 0x1FAFF) || (v >= 0x2600 && v <= 0x27BF) || v == 0xFE0F || v == 0x200D
            return !isRegional && !isMisc
        }
        var joined = String(filtered)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let edgeTrimSet = CharacterSet(charactersIn: "|•·-–—/:, ")
        joined = joined.trimmingCharacters(in: edgeTrimSet)
        if joined.isEmpty { return baseRaw }
        let shortUs = (lang == .ru) ? "США" : "USA"
        for longUs in [
            "Соединённые Штаты Америки",
            "Соединенные Штаты Америки",
            "Соединённые Штаты",
            "Соединенные Штаты",
            "United States of America",
            "United States"
        ] {
            joined = joined.replacingOccurrences(of: longUs, with: shortUs, options: .caseInsensitive)
        }

        let parts = joined.split(separator: ",", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if parts.count == 2 {
            let a = parts[0]
            let b = parts[1]
            if a.caseInsensitiveCompare(b) == .orderedSame {
                return a
            }
            if Self.knownCountryNames.contains(b.lowercased()) && !Self.knownCountryNames.contains(a.lowercased()) {
                return "\(b), \(a)"
            }
            return "\(a), \(b)"
        }
        return joined
    }

    func cleanShortServerName(_ raw: String) -> String {
        return cleanLocationName(raw)
    }

    // Clean display title (without ping, because ping is rendered cleanly in badge & attributed menu suffix)
    func formattedLabel(for rawName: String, isCategory: Bool) -> String {
        if rawName == "DIRECT" || rawName == "REJECT" { return rawName }
        let autoPools: Set<String> = ["VPN (БС) Авто", "VPN Игры Авто", "VPN Торренты Авто", "VPN РФ Авто", "VPN РБ Авто", "VPN АЗ Авто"]
        let disp = localizedGroupName(rawName)
        if autoPools.contains(rawName) || (!isCategory && rawName == "VPN Авто") {
            if let leaf = resolveLeafName(for: rawName) {
                return "\(disp) · \(cleanLocationName(leaf))"
            }
            return disp
        }
        if isCategory {
            if let leaf = resolveLeafName(for: rawName) {
                return "\(disp) · \(cleanLocationName(leaf))"
            }
            return disp
        }
        return cleanLocationName(disp)
    }

    func menuSections(for group: ProxyGroupItem, isCategory: Bool) -> [MenuSection] {
        let items = group.all.filter { !isExcludedServer($0) }
        func countrySortKey(_ opt: MenuOption) -> String {
            let firstPart = opt.displayTitle
                .split(separator: ",", maxSplits: 1, omittingEmptySubsequences: true)
                .first
                .map { String($0).trimmingCharacters(in: .whitespaces) } ?? opt.displayTitle
            if Self.knownCountryNames.contains(firstPart.lowercased()) {
                return firstPart
            }
            if let code = opt.flagCode {
                return countryDisplayName(for: code)
            }
            return firstPart
        }
        func sortServerOptions(_ list: [MenuOption], pinAutoRaw: String? = nil) -> [MenuOption] {
            list.sorted { a, b in
                if let autoRaw = pinAutoRaw {
                    let aAuto = (a.rawValue == autoRaw)
                    let bAuto = (b.rawValue == autoRaw)
                    if aAuto != bAuto { return aAuto }
                }
                let cmp = countrySortKey(a).localizedStandardCompare(countrySortKey(b))
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return a.displayTitle.localizedStandardCompare(b.displayTitle) == .orderedAscending
            }
        }
        if isCategory {
            let autoPoolTags: Set<String> = [
                "VPN Авто", "VPN (БС) Авто", "VPN Игры Авто", "VPN Торренты Авто",
                "VPN РФ Авто", "VPN РБ Авто", "VPN АЗ Авто"
            ]
            let manualPresetTags: Set<String> = [
                "VPN Ручной", "VPN Игры", "VPN Торренты",
                "VPN РФ", "VPN РБ", "VPN АЗ"
            ]
            var autoSelect: [MenuOption] = []
            var sysPresets: [MenuOption] = []
            var customPresets: [MenuOption] = []
            var block: [MenuOption] = []
            var direct: [MenuOption] = []
            var other: [MenuOption] = []

            for raw in items {
                let isSysVps = (raw == "VPS" || raw == "VPS (Hysteria2)" || raw.contains("→ VPS"))
                let isAutoPool = autoPoolTags.contains(raw)
                let isManualPreset = manualPresetTags.contains(raw) || (raw.hasPrefix("VPN ") && !isSysVps && !isAutoPool)
                let leaf: String? = {
                    if isAutoPool || isManualPreset {
                        return resolveLeafName(for: raw)
                    }
                    if isSysVps && raw.contains("→") {
                        return chainEntryLeafName(for: raw)
                    }
                    return nil
                }()
                let showInlineLeaf = (isAutoPool || isManualPreset)
                let opt = MenuOption(
                    rawValue: raw,
                    displayTitle: localizedGroupName(raw),
                    flagCode: (showInlineLeaf ? leaf.flatMap { extractFlagCode(from: $0) } : nil) ?? countryFlagCode(forCategoryOrTarget: raw),
                    detailTitle: showInlineLeaf ? leaf.map { cleanLocationName($0) } : nil,
                    pingDisplay: resolvedPingDisplay(for: raw)
                )
                if isAutoPool {
                    autoSelect.append(opt)
                } else if isSysVps {
                    sysPresets.append(opt)
                } else if isManualPreset {
                    customPresets.append(opt)
                } else if raw == "REJECT" {
                    block.append(opt)
                } else if raw == "DIRECT" {
                    direct.append(opt)
                } else {
                    other.append(opt)
                }
            }
            var sections: [MenuSection] = []
            if !autoSelect.isEmpty { sections.append(MenuSection(header: tr("Автовыбор", "Auto Select"), items: autoSelect)) }
            if !sysPresets.isEmpty { sections.append(MenuSection(header: tr("Системные пресеты", "System Presets"), items: sysPresets)) }
            if !customPresets.isEmpty { sections.append(MenuSection(header: tr("Настраиваемые пресеты", "Configurable Presets"), items: customPresets)) }
            if !block.isEmpty { sections.append(MenuSection(header: tr("Блокировка", "Block"), items: block)) }
            if !other.isEmpty { sections.append(MenuSection(header: tr("Другое", "Other"), items: other)) }
            if !direct.isEmpty { sections.append(MenuSection(header: tr("Напрямую", "Direct"), items: direct)) }
            if sections.count == 1 {
                return [MenuSection(header: nil, items: sections[0].items)]
            }
            return sections
        } else if group.name == "VPN Торренты" {
            let skipAutoSet: Set<String> = ["REJECT", "DIRECT", "VPN Торренты Авто", "VPN Авто"]
            let cleanItems = items.filter { !skipAutoSet.contains($0) }
            let autoLeaf = autoServerLeaf(for: group.name, candidates: cleanItems)
            var primary: [MenuOption] = []
            var rest: [MenuOption] = []
            for raw in cleanItems {
                let low = raw.lowercased()
                let opt = MenuOption(
                    rawValue: raw,
                    displayTitle: cleanLocationName(raw),
                    flagCode: extractFlagCode(from: raw),
                    pingDisplay: resolvedPingDisplay(for: raw),
                    secondaryBadges: secondaryBadgesForServer(raw, autoLeaf: autoLeaf, azAutoLeaf: nil)
                )
                if low.contains("torrent") || low.contains("p2p") || low.contains("торрент") {
                    primary.append(opt)
                } else {
                    rest.append(opt)
                }
            }
            var sections: [MenuSection] = []
            if !primary.isEmpty {
                sections.append(MenuSection(
                    header: tr("Для торрентов (P2P)", "Torrents (P2P)"),
                    items: sortServerOptions(primary)
                ))
            }
            if !rest.isEmpty {
                sections.append(MenuSection(
                    header: tr("Остальные серверы", "Other Servers"),
                    items: sortServerOptions(rest)
                ))
            }
            return sections
        } else if group.name == "VPN Игры" {
            let skipAutoSet: Set<String> = ["REJECT", "VPN Игры Авто", "VPN Авто"]
            let cleanItems = items.filter { !skipAutoSet.contains($0) && $0 != "DIRECT" }
            let autoLeaf = autoServerLeaf(for: group.name, candidates: cleanItems)
            var primary: [MenuOption] = []
            var rest: [MenuOption] = []
            var direct: [MenuOption] = []
            for raw in items where !skipAutoSet.contains(raw) {
                if raw == "DIRECT" {
                    direct.append(MenuOption(rawValue: raw, displayTitle: "DIRECT", flagCode: nil, pingDisplay: resolvedPingDisplay(for: raw), secondaryBadges: []))
                    continue
                }
                let low = raw.lowercased()
                let opt = MenuOption(
                    rawValue: raw,
                    displayTitle: cleanLocationName(raw),
                    flagCode: extractFlagCode(from: raw),
                    pingDisplay: resolvedPingDisplay(for: raw),
                    secondaryBadges: secondaryBadgesForServer(raw, autoLeaf: autoLeaf, azAutoLeaf: nil)
                )
                if raw.contains("🎮") || low.contains("gaming") {
                    primary.append(opt)
                } else {
                    rest.append(opt)
                }
            }
            var sections: [MenuSection] = []
            if !primary.isEmpty {
                sections.append(MenuSection(
                    header: tr("Для игр", "Gaming"),
                    items: sortServerOptions(primary)
                ))
            }
            if !rest.isEmpty {
                sections.append(MenuSection(
                    header: tr("Остальные серверы", "Other Servers"),
                    items: sortServerOptions(rest)
                ))
            }
            if !direct.isEmpty {
                sections.append(MenuSection(header: tr("Напрямую", "Direct"), items: direct))
            }
            return sections
        } else if group.name == "VPN РФ" || group.name == "VPN РБ" || group.name == "VPN АЗ" {
            let dirSpecs: (autoTag: String, countryIso: String, header: String) = {
                switch group.name {
                case "VPN РФ": return ("VPN РФ Авто", "RU", tr("Россия", "Russia"))
                case "VPN РБ": return ("VPN РБ Авто", "BY", tr("Беларусь", "Belarus"))
                default: return ("VPN АЗ Авто", "AZ", tr("Азербайджан", "Azerbaijan"))
                }
            }()
            let skipAutoSet: Set<String> = ["REJECT", dirSpecs.autoTag, "VPN Авто"]
            let cleanItems = items.filter { !skipAutoSet.contains($0) && $0 != "DIRECT" }
            let autoLeaf = autoServerLeaf(for: group.name, candidates: cleanItems)
            var primary: [MenuOption] = []
            var rest: [MenuOption] = []
            var direct: [MenuOption] = []
            for raw in items where !skipAutoSet.contains(raw) {
                if raw == "DIRECT" {
                    direct.append(MenuOption(rawValue: raw, displayTitle: "DIRECT", flagCode: nil, pingDisplay: resolvedPingDisplay(for: raw), secondaryBadges: []))
                    continue
                }
                let opt = MenuOption(
                    rawValue: raw,
                    displayTitle: cleanLocationName(raw),
                    flagCode: extractFlagCode(from: raw),
                    pingDisplay: resolvedPingDisplay(for: raw),
                    secondaryBadges: secondaryBadgesForServer(raw, autoLeaf: autoLeaf, azAutoLeaf: nil)
                )
                if extractFlagCode(from: raw) == dirSpecs.countryIso {
                    primary.append(opt)
                } else {
                    rest.append(opt)
                }
            }
            var sections: [MenuSection] = []
            if !primary.isEmpty {
                sections.append(MenuSection(
                    header: dirSpecs.header,
                    items: sortServerOptions(primary)
                ))
            }
            if !rest.isEmpty {
                sections.append(MenuSection(
                    header: tr("Остальные серверы", "Other Servers"),
                    items: sortServerOptions(rest)
                ))
            }
            if !direct.isEmpty {
                sections.append(MenuSection(header: tr("Напрямую", "Direct"), items: direct))
            }
            return sections
        } else {
            let autoLeaf = autoServerLeaf(for: group.name, candidates: items)
            let vpsAutoLeaf = resolveLeafName(for: "VPN Авто (VPS)")
            let autoWord = tr("Авто", "Auto")
            let multiSubs = hasMultipleActiveSubscriptions
            let hasTaggedNodes = multiSubs && items.contains { $0 != "VPN Авто" && $0 != "DIRECT" && splitProviderSuffix($0).provider != nil }

            if hasTaggedNodes {
                var autoOpt: [MenuOption] = []
                var byProvider: [String: [MenuOption]] = [:]
                var uncategorized: [MenuOption] = []
                var direct: [MenuOption] = []

                for raw in items {
                    if raw == "DIRECT" {
                        direct.append(MenuOption(rawValue: raw, displayTitle: "DIRECT", flagCode: nil, pingDisplay: resolvedPingDisplay(for: raw), secondaryBadges: []))
                        continue
                    }
                    let isAuto = (raw == "VPN Авто")
                    let leaf = isAuto ? resolveLeafName(for: raw) : raw
                    let provName = isAuto ? nil : splitProviderSuffix(raw).provider
                    let autoLeafBadges: [PingDisplay] = {
                        if isAuto {
                            var bs = [PingDisplay(text: autoWord, colorDelay: 0, tone: .neutral)]
                            if let lf = leaf, let lp = splitProviderSuffix(lf).provider {
                                bs.append(PingDisplay(text: lp, colorDelay: 0, tone: .neutral))
                            }
                            return bs
                        }
                        var bs: [PingDisplay] = []
                        if let auto = autoLeaf, raw == auto {
                            bs.append(PingDisplay(text: autoWord, colorDelay: 0, tone: .neutral))
                        }
                        if let vpsAuto = vpsAutoLeaf, raw == vpsAuto {
                            bs.append(PingDisplay(text: tr("Авто VPS", "Auto VPS"), colorDelay: 0, tone: .neutral))
                        }
                        if chainFailedNodes.contains(raw) {
                            let d = resolvedDelay(for: raw) ?? 0
                            if d >= 0 {
                                bs.append(PingDisplay(text: "✕ \(vpsCountryCode)", colorDelay: -1, tone: .red))
                            }
                        }
                        return bs
                    }()
                    let opt = MenuOption(
                        rawValue: raw,
                        displayTitle: leaf.map { cleanLocationName($0) } ?? autoWord,
                        flagCode: leaf.flatMap { extractFlagCode(from: $0) },
                        pingDisplay: resolvedPingDisplay(for: raw),
                        secondaryBadges: autoLeafBadges
                    )
                    if isAuto {
                        autoOpt.append(opt)
                    } else if let pn = provName {
                        byProvider[pn, default: []].append(opt)
                    } else {
                        uncategorized.append(opt)
                    }
                }

                var sections: [MenuSection] = []
                if !autoOpt.isEmpty {
                    sections.append(MenuSection(header: tr("Автовыбор", "Auto Select"), items: autoOpt))
                }
                var emittedProviders: Set<String> = []
                for sub in configStore.config.subscriptions {
                    let sname = sub.name.isEmpty ? "VPN" : sub.name
                    if let opts = byProvider[sname], !opts.isEmpty {
                        sections.append(MenuSection(header: sname, items: sortServerOptions(opts)))
                        emittedProviders.insert(sname)
                    }
                }
                for pn in byProvider.keys.sorted() where !emittedProviders.contains(pn) {
                    if let opts = byProvider[pn], !opts.isEmpty {
                        sections.append(MenuSection(header: pn, items: sortServerOptions(opts)))
                    }
                }
                if !uncategorized.isEmpty {
                    sections.append(MenuSection(header: tr("Остальные серверы", "Other Servers"), items: sortServerOptions(uncategorized)))
                }
                if !direct.isEmpty {
                    sections.append(MenuSection(header: tr("Напрямую", "Direct"), items: direct))
                }
                if sections.count == 1 {
                    return [MenuSection(header: nil, items: sections[0].items)]
                }
                return sections
            }

            var autoOpt: [MenuOption] = []
            var best: [MenuOption] = []
            var gaming: [MenuOption] = []
            var russia: [MenuOption] = []
            var white: [MenuOption] = []
            var regular: [MenuOption] = []
            var direct: [MenuOption] = []

            for raw in items {
                if raw == "DIRECT" {
                    direct.append(MenuOption(rawValue: raw, displayTitle: "DIRECT", flagCode: nil, pingDisplay: resolvedPingDisplay(for: raw), secondaryBadges: []))
                    continue
                }
                let low = raw.lowercased()
                let isAuto = (raw == "VPN Авто")
                let leaf = isAuto ? resolveLeafName(for: raw) : raw
                let badges = isAuto
                    ? [PingDisplay(text: autoWord, colorDelay: 0, tone: .neutral)]
                    : secondaryBadgesForServer(raw, autoLeaf: autoLeaf, azAutoLeaf: vpsAutoLeaf)
                let opt = MenuOption(
                    rawValue: raw,
                    displayTitle: leaf.map { cleanLocationName($0) } ?? autoWord,
                    flagCode: leaf.flatMap { extractFlagCode(from: $0) },
                    pingDisplay: resolvedPingDisplay(for: raw),
                    secondaryBadges: badges
                )
                if isAuto {
                    autoOpt.append(opt)
                } else if raw.contains("🇷🇺") || low.contains("russia") || low.contains("россия") || low.contains("москва") {
                    russia.append(opt)
                } else if raw.contains("🎮") || low.contains("gaming") {
                    gaming.append(opt)
                } else if isWhitelistNodeName(raw) {
                    white.append(opt)
                } else if raw.contains("🚀") || raw.contains("⚡") || low.contains("auto") || low.contains("best") {
                    best.append(opt)
                } else {
                    regular.append(opt)
                }
            }
            var sections: [MenuSection] = []
            if !autoOpt.isEmpty { sections.append(MenuSection(header: tr("Автовыбор", "Auto Select"), items: autoOpt)) }
            if !best.isEmpty { sections.append(MenuSection(header: tr("Быстрые серверы", "Fast Servers"), items: sortServerOptions(best))) }
            if !regular.isEmpty { sections.append(MenuSection(header: tr("Остальные серверы", "Other Servers"), items: sortServerOptions(regular))) }
            if !gaming.isEmpty { sections.append(MenuSection(header: tr("Для игр", "Gaming"), items: sortServerOptions(gaming))) }
            if !russia.isEmpty { sections.append(MenuSection(header: tr("Россия", "Russia"), items: sortServerOptions(russia))) }
            if !white.isEmpty { sections.append(MenuSection(header: tr("БС (белые списки)", "Whitelist (БС)"), items: sortServerOptions(white))) }
            if !direct.isEmpty { sections.append(MenuSection(header: tr("Напрямую", "Direct"), items: direct)) }
            if sections.count == 1 {
                return [MenuSection(header: nil, items: sections[0].items)]
            }
            return sections
        }
    }


}
