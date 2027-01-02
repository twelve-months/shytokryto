// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import Darwin
import Foundation
import UserNotifications

extension AppState {
    func enablePoliciesForAllBrowsers(completion: (() -> Void)? = nil) {
        let targets = detectedBrowsers.filter { $0.engine != .safari && !$0.configured }
        var dirtyIds: [String] = []
        let dg = DispatchGroup()
        for br in targets {
            let safeId = br.id.replacingOccurrences(of: #"[^a-zA-Z0-9_]"#, with: "_", options: .regularExpression)
            dirtyIds.append("browser_\(safeId)")
            dg.enter()
            toggleBrowser(br, enable: true) {
                dg.leave()
            }
        }
        dg.notify(queue: .main) { [weak self] in
            guard let self = self else {
                completion?()
                return
            }
            if !dirtyIds.isEmpty {
                self.notifyReactiveDiagDirty(dirtyIds)
                self.showToast(self.tr("Политики приватности включены всем браузерам — перезапусти (Cmd+Q)", "Privacy policies enabled for all browsers — restart (Cmd+Q)"))
            }
            completion?()
        }
    }

    func installExtensionsForAllBrowsers() {
        if !tzExtStatus.isCoveredEverywhere && tzExtStatus.eligibleCount > 0 {
            manageExtension(extKey: "tz", install: true)
        }
        if !ubExtStatus.isCoveredEverywhere && ubExtStatus.eligibleCount > 0 {
            manageExtension(extKey: "ub", install: true)
        }
        if !rtcExtStatus.isCoveredEverywhere && rtcExtStatus.eligibleCount > 0 {
            manageExtension(extKey: "rtc", install: true)
        }
        let dirtyIds = detectedBrowsers.filter { $0.engine != .safari }.map {
            "browser_" + $0.id.replacingOccurrences(of: #"[^a-zA-Z0-9_]"#, with: "_", options: .regularExpression)
        }
        if !dirtyIds.isEmpty {
            notifyReactiveDiagDirty(dirtyIds)
        }
        showToast(tr("Расширения добавлены всем браузерам — перезапусти через Cmd+Q", "Extensions queued for all browsers — restart via Cmd+Q"))
    }

    func toggleExtensionForBrowser(_ br: DetectedBrowser, extKey: String, install: Bool) {
        let busyKey = "ext_\(br.id)_\(extKey)"
        guard !isBusy(busyKey) else { return }
        beginBusy(busyKey)
        let langSnap = lang
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let extId = (extKey == "tz") ? EXT_TIMEZONE : ((extKey == "rtc") ? EXT_WEBRTC : EXT_UBLOCK_LITE)
            var changed = false

            if br.engine == .chromium {
                if let sp = br.supportPath, !(extKey == "ub" && br.id.lowercased().hasPrefix("com.brave.")) {
                    let extDir = URL(fileURLWithPath: sp).appendingPathComponent("External Extensions")
                    let jsonUrl = extDir.appendingPathComponent("\(extId).json")
                    if install {
                        var already = false
                        if let subs = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: sp), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                            for s in subs where fm.fileExists(atPath: s.appendingPathComponent("Extensions/\(extId)").path) {
                                already = true
                                break
                            }
                        }
                        if !already {
                            try? fm.createDirectory(at: extDir, withIntermediateDirectories: true)
                            let payload = "{\"external_update_url\":\"https://clients2.google.com/service/update2/crx\"}\n"
                            try? payload.write(to: jsonUrl, atomically: true, encoding: .utf8)
                            changed = true
                        }
                    } else if fm.fileExists(atPath: jsonUrl.path) {
                        try? fm.removeItem(at: jsonUrl)
                        changed = true
                    }
                }
            } else if br.engine == .gecko && extKey == "ub" {
                changed = Self.updateGeckoUBlockExtensionPlist(bundleId: br.id, install: install)
            }

            self.endBusy(busyKey)
            let label = (extKey == "tz") ? "Spoof Timezone" : ((extKey == "rtc") ? "WebRTC Leak Prevent" : (br.engine == .gecko ? "uBlock Origin" : "uBlock Origin Lite"))
            if install {
                self.showToast(changed
                    ? L(langSnap, "\(label) добавлен в \(br.name) — перезапусти браузер (Cmd+Q)", "\(label) added to \(br.name) — restart (Cmd+Q)")
                    : L(langSnap, "\(label) уже установлен в \(br.name)", "\(label) already installed in \(br.name)"))
            } else {
                self.showToast(changed
                    ? L(langSnap, "Манифест \(label) убран из \(br.name) (Cmd+Q)", "\(label) manifest removed from \(br.name) (Cmd+Q)")
                    : L(langSnap, "Расширение установлено внутри браузера — удали его в настройках \(br.name)", "Installed inside browser — remove in \(br.name) extensions"))
            }
            let safeId = br.id.replacingOccurrences(of: #"[^a-zA-Z0-9_]"#, with: "_", options: .regularExpression)
            self.notifyReactiveDiagDirty(["browser_\(safeId)"])
            self.refreshAll()
        }
    }

    func installSystemDaemonsInApp(startAfterInstall: Bool = false, completion: (() -> Void)? = nil) {
        guard !isEngineLocked, !taskRunner.isRunning else {
            DispatchQueue.main.async { completion?() }
            return
        }
        let langSnap = lang
        let engineSnap = configStore.config.coreEngine
        let engineLabelSnap = activeEngineLabel
        let lockId = beginEngineLock(
            title: tr("Установка системных служб", "Installing System Daemons"),
            stage: tr("Подтверди права администратора (Touch ID / пароль)…", "Confirm administrator privileges (Touch ID / password)…"),
            icon: "shield.lefthalf.filled",
            timeout: 65.0
        )
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async { completion?() }
                return
            }
            _ = self.configStore.writeRuntimeConfigs()
            let fm = FileManager.default
            let candidates = [
                Bundle.main.resourceURL?.appendingPathComponent("daemons/install.sh").path ?? "",
                WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/macos/daemons/install.sh")
            ].filter { !$0.isEmpty }
            guard let installSh = candidates.first(where: { fm.fileExists(atPath: $0) }) else {
                self.endEngineLock(lockId)
                self.showToast(L(langSnap, "Скрипт установки служб не найден в ресурсах приложения", "Daemon installer script missing from app bundle"))
                DispatchQueue.main.async { completion?() }
                return
            }
            let owner = NSUserName()
            let script = "SHYTOKRYTO_OWNER=\(shellQuote(owner)) SHYTOKRYTO_LANG=\(shellQuote(langSnap.rawValue)) /bin/bash \(shellQuote(installSh))"
            let (rc, _) = runAdminShell(script)
            if rc == 0 {
                DispatchQueue.main.async {
                    self.coreDaemonInstalled = true
                    self.wdInstalled = true
                    self.wdLegacy = false
                }
                if startAfterInstall {
                    self.updateEngineStage(lockId, L(langSnap, "Запускаю ядро \(engineLabelSnap)…", "Starting \(engineLabelSnap) core…"))
                    _ = self.connectClashSmart(lockId: lockId, coreEngine: engineSnap, langSnap: langSnap)
                    self.scheduleAutoIpRefresh(delay: 1.6)
                }
                self.showToast(startAfterInstall
                    ? L(langSnap, "Службы установлены, VPN (\(engineLabelSnap)) подключён", "Daemons installed & VPN (\(engineLabelSnap)) connected")
                    : L(langSnap, "Системные службы установлены и обновлены", "System daemons installed & updated"))
                self.notifyReactiveDiagDirty(["core_daemon", "killswitch", "core_tunnel", "file_security", "guard_agent"])
            } else {
                DispatchQueue.main.async {
                    self.pendingClashOn = nil
                    self.pendingAllOn = nil
                }
                self.showToast(L(langSnap, "Установка служб отменена", "Daemon installation canceled"))
            }
            self.endEngineLock(lockId)
            self.refreshAll()
            DispatchQueue.main.async { completion?() }
        }
    }

    var isCaptivePortalActive: Bool {
        guard let until = captivePortalUntil else { return false }
        return until.timeIntervalSinceNow > 1
    }

    var captivePortalRemainingSeconds: Int {
        guard let until = captivePortalUntil else { return 0 }
        return max(0, Int(ceil(until.timeIntervalSinceNow)))
    }

    var overallHealth: OverallHealth {
        if wdFrozen { return .frozen }
        if isCaptivePortalActive { return .warning }
        if clashConnected {
            if !hasPhysicalNetwork { return .warning }
            let routesClean = !hasDetectedRouteIssue && !(isBusy("heal") || azHealing) && clockSkewSeconds <= 45
            return routesClean ? .ok : .warning
        }
        return .off
    }

    var overallLabel: String {
        switch overallHealth {
        case .ok: return tr("VPN подключён · \(activeEngineLabel)", "VPN connected · \(activeEngineLabel)")
        case .warning:
            if isCaptivePortalActive {
                let mins = max(1, (captivePortalRemainingSeconds + 59) / 60)
                return tr("Вход в гостевой Wi‑Fi · ещё ~\(mins) мин", "Captive Wi‑Fi login · ~\(mins) min left")
            }
            if !hasPhysicalNetwork {
                return tr("Ожидание сети · нет Wi‑Fi / Ethernet", "Waiting for network · no Wi‑Fi / Ethernet")
            }
            if clashConnected {
                if clockSkewSeconds > 45 {
                    return tr("VPN подключён · рассинхрон часов (\(clockSkewSeconds) с)", "VPN connected · clock skew (\(clockSkewSeconds)s)")
                }
                if let stage = healingStage {
                    return tr("Восстановление: \(stage)", "Recovering: \(stage)")
                }
                if hasCriticalRouteIssue {
                    return tr("VPN подключён · сбой маршрута (проверь Маршруты)", "VPN connected · route failure (check Routes)")
                }
                if !preFallbackOrigin.isEmpty {
                    return tr("VPN подключён · активен временный резерв маршрута", "VPN connected · temporary fallback active")
                }
                if hasDetectedRouteIssue {
                    return tr("VPN подключён · проблема узла (проверь Маршруты)", "VPN connected · node issue (check Routes)")
                }
            }
            return tr("Проверка состояния…", "Checking status…")
        case .frozen: return tr("Сеть заморожена · Kill Switch", "Network frozen · Kill Switch")
        case .off: return clashInstalled ? tr("VPN выключен", "VPN disconnected") : tr("Ядро \(activeEngineLabel) не установлено", "Engine \(activeEngineLabel) not installed")
        }
    }

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "dd.MM.yyyy, HH:mm"
        return df
    }()

    func formatShortDate(_ date: Date?) -> String? {
        guard let d = date else { return nil }
        return Self.shortDateFormatter.string(from: d)
    }

    var clashSettingsSubtitle: String {
        if !clashInstalled { return tr("Сначала установи \(activeEngineLabel)", "Install \(activeEngineLabel) first") }
        if !coreDaemonInstalled {
            return tr("Требуется установка фоновой службы (1 клик)", "System daemon install required (1 click)")
        }
        if clashSettingsIssues.isEmpty {
            return tr("В порядке · \(activeEngineLabel), DoH, mixed TUN, анти-DPI", "OK · \(activeEngineLabel), DoH, mixed TUN, anti-DPI")
        }
        return tr("Проверить: ", "Check: ") + clashSettingsIssues.joined(separator: ", ")
    }

    var yamlSyncSubtitle: String {
        switch yamlSyncState {
        case .missing:
            return tr("Конфигурация ещё не собрана", "Configuration not built yet")
        case .upToDate:
            if let dt = formatShortDate(activeProfileUpdatedAt) {
                return tr("В порядке · обновлена \(dt)", "Up to date · \(dt)")
            }
            return tr("В порядке · актуальна", "Up to date")
        case .needsApply:
            return tr("Есть неприменённые изменения", "Pending changes to apply")
        }
    }

    var changedRouteCategories: [String] {
        guard apiConnected, !yamlDefaultRoutes.isEmpty else { return [] }
        var diff: [String] = []
        for grp in categoryGroups {
            if let saved = yamlDefaultRoutes[grp.name], saved != grp.now {
                diff.append(grp.name)
            }
        }
        return diff
    }

    var wdStatusText: String {
        if !wdInstalled { return tr("Не установлен · нажми в Настройках", "Not installed · install in Settings") }
        if isCaptivePortalActive {
            return tr("Гостевой Wi‑Fi (\(captivePortalRemainingSeconds) с)", "Captive Wi‑Fi (\(captivePortalRemainingSeconds)s)")
        }
        if wdFrozen { return tr("Заморозил внешний интернет (pf)", "External network frozen (pf)") }
        if wdDisabled { return tr("На паузе · обычная сеть открыта", "Paused · normal network open") }
        if wdArmed {
            return wdLegacy
                ? tr("На охране · доступно обновление якоря pf", "Armed · pf anchor update available")
                : tr("На охране · якорь pf (~50 мс)", "Armed · pf anchor (~50ms)")
        }
        return tr("Ждёт подключения туннеля", "Waiting for tunnel")
    }

    private static func unescapeYamlScalar(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count >= 2 && ((s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'"))) {
            s.removeFirst()
            s.removeLast()
        }
        if let re8 = try? NSRegularExpression(pattern: #"\\U([0-9A-Fa-f]{8})"#) {
            let matches = re8.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed()
            for m in matches {
                if let r1 = Range(m.range(at: 1), in: s),
                   let code = UInt32(s[r1], radix: 16),
                   let scalar = UnicodeScalar(code),
                   let fullR = Range(m.range, in: s) {
                    s.replaceSubrange(fullR, with: String(scalar))
                }
            }
        }
        if let re4 = try? NSRegularExpression(pattern: #"\\u([0-9A-Fa-f]{4})"#) {
            let matches = re4.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed()
            for m in matches {
                if let r1 = Range(m.range(at: 1), in: s),
                   let code = UInt32(s[r1], radix: 16),
                   let scalar = UnicodeScalar(code),
                   let fullR = Range(m.range, in: s) {
                    s.replaceSubrange(fullR, with: String(scalar))
                }
            }
        }
        return s
    }

    private static func extractSubscriptionNodeNames(from rawText: String) -> [String] {
        let schemes = ["vless://", "vmess://", "trojan://", "ss://", "hy2://", "hysteria2://", "tuic://", "anytls://", "wireguard://", "wg://", "socks5://", "socks://", "socks5h://", "shadowtls://", "shadow-tls://", "mieru://"]
        let exclRe = try? NSRegularExpression(
            pattern: #"(?i)Ukraine|Украин|Киев|Kyiv|Kiev|Україн|Київ|乌克兰|🇺🇦|\bUA\b|не\s+поддержива|not\s+supported|unsupported\s+app|app\s+not\s+supported|update\s+your\s+app|подписка\s+не\s*активн|подписка\s+истекл|subscription\s+(?:inactive|expired)|account\s+disabled|осталось\s*:|истекает\s*:|тариф\s*:|Traffic\s*:|Expire\s*:|Remaining\s*:"#
        )
        var names: [String] = []

        func parseLines(_ text: String) {
            let lines = text.components(separatedBy: .newlines)
            let hasTopLevelProxies = lines.contains { raw in
                let trimmed = raw.trimmingCharacters(in: .whitespaces)
                return trimmed == "proxies:" && !raw.hasPrefix(" ") && !raw.hasPrefix("\t")
            }
            var inProxies = !hasTopLevelProxies
            for rawLine in lines {
                let s = rawLine.trimmingCharacters(in: .whitespaces)
                if s.isEmpty || s.hasPrefix("#") { continue }
                if hasTopLevelProxies {
                    let isTopLevelKey = !rawLine.hasPrefix(" ") && !rawLine.hasPrefix("\t") && !s.hasPrefix("-")
                    if isTopLevelKey {
                        if s == "proxies:" {
                            inProxies = true
                            continue
                        } else if inProxies {
                            inProxies = false
                            continue
                        }
                    }
                    if !inProxies { continue }
                }
                if s.hasPrefix("- name:") || s.hasPrefix("- \"name\":") || s.hasPrefix("- 'name':") {
                    if let colonIdx = s.firstIndex(of: ":") {
                        let val = unescapeYamlScalar(String(s[s.index(after: colonIdx)...]))
                        if !val.isEmpty { names.append(val) }
                    }
                } else if s.hasPrefix("- {") && s.contains("name:") {
                    if let rng = s.range(of: #"name\s*:\s*([^,}]+)"#, options: .regularExpression) {
                        let sub = String(s[rng])
                        if let colonIdx = sub.firstIndex(of: ":") {
                            let val = unescapeYamlScalar(String(sub[sub.index(after: colonIdx)...]))
                            if !val.isEmpty { names.append(val) }
                        }
                    }
                } else {
                    let lowLine = s.lowercased()
                    if schemes.contains(where: { lowLine.hasPrefix($0) }) {
                        if let hashIdx = s.lastIndex(of: "#") {
                            let frag = String(s[s.index(after: hashIdx)...]).removingPercentEncoding ?? String(s[s.index(after: hashIdx)...])
                            let clean = frag.trimmingCharacters(in: .whitespacesAndNewlines)
                            names.append(clean.isEmpty ? "Node" : clean)
                        } else {
                            names.append(URL(string: s)?.host ?? "Node")
                        }
                    }
                }
            }
        }

        parseLines(rawText)
        if names.isEmpty {
            let b64Clean = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            let rem = b64Clean.count % 4
            let padded = rem == 0 ? b64Clean : b64Clean + String(repeating: "=", count: 4 - rem)
            if let decData = Data(base64Encoded: padded), let decStr = String(data: decData, encoding: .utf8) {
                parseLines(decStr)
            }
        }
        return names.filter { n in
            exclRe?.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)) == nil
        }
    }

    private static func parseSubscriptionUserinfoHeader(_ resp: HTTPURLResponse?) -> (expireAt: TimeInterval?, usedBytes: Int64?, totalBytes: Int64?) {
        guard let http = resp else { return (nil, nil, nil) }
        var rawHeader = ""
        for (k, v) in http.allHeaderFields {
            if String(describing: k).lowercased() == "subscription-userinfo" {
                rawHeader = String(describing: v)
                break
            }
        }
        guard !rawHeader.isEmpty else { return (nil, nil, nil) }
        var up: Int64 = 0
        var down: Int64 = 0
        var hasTraffic = false
        var total: Int64? = nil
        var expire: TimeInterval? = nil
        for part in rawHeader.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard kv.count == 2 else { continue }
            let key = kv[0].lowercased()
            let valStr = kv[1]
            switch key {
            case "upload":
                if let v = Int64(valStr) { up = max(0, v); hasTraffic = true }
            case "download":
                if let v = Int64(valStr) { down = max(0, v); hasTraffic = true }
            case "total":
                if let v = Int64(valStr), v > 0 { total = v }
            case "expire":
                if let v = Double(valStr), v > 0 { expire = v }
            default:
                break
            }
        }
        return (expire, hasTraffic ? (up + down) : nil, total)
    }

    func testSubscriptionEntry(_ entry: VPNSubscriptionEntry, saveOnSuccess: Bool = false, completion: ((Bool) -> Void)? = nil) {
        performSubscriptionTest(entry: entry, rawUrl: entry.url, saveOnSuccess: saveOnSuccess, completion: completion)
    }

    func testSubscriptionUrl(_ rawUrl: String, saveOnSuccess: Bool = false, completion: ((Bool) -> Void)? = nil) {
        performSubscriptionTest(entry: nil, rawUrl: rawUrl, saveOnSuccess: saveOnSuccess, completion: completion)
    }

    func performSubscriptionTest(entry: VPNSubscriptionEntry?, rawUrl: String, saveOnSuccess: Bool, completion: ((Bool) -> Void)?) {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let entryId = entry?.id

        func publishResult(running: Bool, ok: Bool?, warn: Bool, status: String, nodeCount: Int = 0, expireAt: TimeInterval? = nil, usedBytes: Int64? = nil, totalBytes: Int64? = nil) {
            if let eid = entryId {
                self.subTestResultsById[eid] = SubscriptionTestResult(
                    running: running,
                    ok: ok,
                    warn: warn,
                    status: status,
                    nodeCount: nodeCount,
                    expireAt: expireAt,
                    usedBytes: usedBytes,
                    totalBytes: totalBytes
                )
            }
            self.subTestRunning = running
            self.subTestOk = ok
            self.subTestWarn = warn
            self.subTestStatus = status
        }

        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = url.host, !host.isEmpty else {
            DispatchQueue.main.async {
                if self.verifiedVpnSubUrl == trimmed { self.verifiedVpnSubUrl = "" }
                publishResult(
                    running: false,
                    ok: false,
                    warn: false,
                    status: self.tr("Некорректный URL подписки (нужен http:// или https://)", "Invalid subscription URL (http:// or https:// required)")
                )
                completion?(false)
            }
            return
        }

        DispatchQueue.main.async {
            publishResult(
                running: true,
                ok: nil,
                warn: false,
                status: self.tr("Проверяю ссылку и загружаю список серверов…", "Verifying URL & fetching server list…")
            )
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10.0
        cfg.timeoutIntervalForResource = 12.0
        let session = URLSession(configuration: cfg)
        var req = URLRequest(url: url, timeoutInterval: 10.0)
        req.setValue("clash.meta/1.19.34", forHTTPHeaderField: "User-Agent")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        let osVer = ProcessInfo.processInfo.operatingSystemVersion
        req.setValue(SecretsVault.clientInstanceId(), forHTTPHeaderField: "x-hwid")
        req.setValue("macOS", forHTTPHeaderField: "x-device-os")
        req.setValue("\(osVer.majorVersion).\(osVer.minorVersion).\(osVer.patchVersion)", forHTTPHeaderField: "x-ver-os")
        req.setValue("Mac", forHTTPHeaderField: "x-device-model")

        session.dataTask(with: req) { [weak self] data, resp, err in
            defer { session.finishTasksAndInvalidate() }
            guard let self = self else { return }
            let httpResp = resp as? HTTPURLResponse
            let httpCode = httpResp?.statusCode ?? 0
            if let err = err {
                DispatchQueue.main.async {
                    if self.verifiedVpnSubUrl == trimmed { self.verifiedVpnSubUrl = "" }
                    publishResult(
                        running: false,
                        ok: false,
                        warn: false,
                        status: self.tr("Ошибка подключения: \(err.localizedDescription)", "Connection error: \(err.localizedDescription)")
                    )
                    completion?(false)
                }
                return
            }
            guard (200...299).contains(httpCode), let bodyData = data else {
                DispatchQueue.main.async {
                    if self.verifiedVpnSubUrl == trimmed { self.verifiedVpnSubUrl = "" }
                    publishResult(
                        running: false,
                        ok: false,
                        warn: false,
                        status: self.tr("Неверная ссылка: сервер ответил HTTP \(httpCode)", "Invalid URL: server returned HTTP \(httpCode)")
                    )
                    completion?(false)
                }
                return
            }

            let userInfo = Self.parseSubscriptionUserinfoHeader(httpResp)
            let text = String(data: bodyData, encoding: .utf8) ?? ""
            let nodeNames = Self.extractSubscriptionNodeNames(from: text)
            let nodeCount = nodeNames.count

            DispatchQueue.main.async {
                guard nodeCount > 0 else {
                    if self.verifiedVpnSubUrl == trimmed { self.verifiedVpnSubUrl = "" }
                    publishResult(
                        running: false,
                        ok: false,
                        warn: false,
                        status: self.tr("Ссылка не является рабочей подпиской (0 поддерживаемых серверов)", "Not a valid subscription (0 supported proxy servers found)")
                    )
                    completion?(false)
                    return
                }

                self.verifiedVpnSubUrl = trimmed
                let prof = self.configStore.config.activeProfile
                let dirs = prof.normalizedDirections
                var dirSummaryParts: [String] = []
                var missingDirNames: [String] = []
                for dc in dirs {
                    let matches = self.configStore.countNodesForCountry(dc, in: nodeNames)
                    let cName = self.countryDisplayName(for: dc)
                    if matches > 0 {
                        dirSummaryParts.append("\(cName): \(matches)")
                    } else if !(dc == self.vpsCountryCode && prof.routingMode.usesVps && self.configStore.config.hasConfiguredVps) {
                        missingDirNames.append(cName)
                    }
                }

                let expired = userInfo.expireAt.map { Date().timeIntervalSince1970 >= $0 } ?? false
                let isWarn = !missingDirNames.isEmpty || expired
                let msg: String
                if expired {
                    msg = self.tr(
                        "Срок действия подписки истёк (\(nodeCount) серверов)",
                        "Subscription expired (\(nodeCount) servers)"
                    )
                } else if !missingDirNames.isEmpty {
                    let missStr = missingDirNames.joined(separator: ", ")
                    msg = self.tr(
                        "Подписка проверена (\(nodeCount) серверов), но нет узлов для: \(missStr)",
                        "Verified (\(nodeCount) servers), but 0 nodes match: \(missStr)"
                    )
                } else if !dirSummaryParts.isEmpty {
                    let dirStr = dirSummaryParts.joined(separator: ", ")
                    msg = self.tr(
                        "Подписка проверена · \(nodeCount) серверов (\(dirStr))",
                        "Subscription verified · \(nodeCount) servers (\(dirStr))"
                    )
                } else {
                    msg = self.tr(
                        "Подписка проверена · \(nodeCount) серверов готово к работе",
                        "Subscription verified · \(nodeCount) servers ready"
                    )
                }

                publishResult(
                    running: false,
                    ok: true,
                    warn: isWarn,
                    status: msg,
                    nodeCount: nodeCount,
                    expireAt: userInfo.expireAt,
                    usedBytes: userInfo.usedBytes,
                    totalBytes: userInfo.totalBytes
                )

                if saveOnSuccess {
                    if var savedEntry = entry {
                        savedEntry.url = trimmed
                        if savedEntry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            savedEntry.name = ShytokrytoConfig.friendlySubName(fromHost: host)
                        }
                        if let idx = self.configStore.config.subscriptions.firstIndex(where: { $0.id == savedEntry.id }) {
                            self.configStore.config.subscriptions[idx] = savedEntry
                        } else {
                            self.configStore.config.subscriptions.append(savedEntry)
                        }
                    } else {
                        self.configStore.config.vpnSubUrl = trimmed
                    }
                    self.configStore.save()
                    _ = self.configStore.reconcileRoutingMode()
                    self.autoApplyConfigToCore(refreshSubscription: true)
                    let stats = self.configStore.providerCacheStats()
                    self.subCachedNodeCount = max(nodeCount, stats.count)
                    self.subLastUpdatedDate = stats.updatedAt ?? Date()
                }
                completion?(true)
            }
        }.resume()
    }

    func detectLuluAppPathSync() -> String? {
        let fm = FileManager.default
        let candidates = [
            "/Applications/LuLu.app",
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/LuLu.app").path
        ]
        return candidates.first { fm.fileExists(atPath: $0) }
    }

    func detectLuluPausedSync() -> Bool {
        let paths = [
            "/Library/Objective-See/LuLu/preferences.plist",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/com.objective-see.lulu.plist").path
        ]
        for p in paths {
            if let dict = NSDictionary(contentsOfFile: p) as? [String: Any] {
                if let dis = dict["disabled"] as? Bool { return dis }
                if let disNum = dict["disabled"] as? NSNumber { return disNum.boolValue }
            }
        }
        return false
    }

    func isMinorToast(_ msg: String) -> Bool {
        let low = msg.lowercased()
        let minorPrefixes = [
            "скопировано", "copied",
            "команда скопирована", "command copied",
            "отчёт скопирован", "report copied",
            "ссылка импорта", "sing-box://", "секретный https", "secret https", "https url",
            "ссылка clash mi", "clash mi link", "ссылка rabbithole", "rabbithole link",
            "инструкция для ии", "ai assistant prompt",
            "пинг обновлён", "latency updated",
            "статусы обновлены", "statuses refreshed",
            "кэш dns сброшен", "dns cache flushed",
            "состояние и обновления vps проверены", "vps health & updates checked",
            "профиль sing-box сохранён", "sing-box profile saved",
            "профиль mihomo (.yaml) сохранён", "mihomo (.yaml) profile saved",
            "архив для clash mi (.zip) сохранён", "clash mi backup (.zip) saved",
            "отменено", "canceled", "cancelled"
        ]
        return minorPrefixes.contains { low.hasPrefix($0) || low.contains($0) }
    }

    func classifyImportance(for msg: String) -> NotificationImportance {
        if isMinorToast(msg) {
            return .verbose
        }
        let low = msg.lowercased()
        let criticalTokens = [
            "не удалось", "ошибка", "неверный", "не найден", "недоступен", "отсутствует",
            "не установлен", "замечания", "проверь", "заморожен", "заблокировал", "обрыв", "удерживает интернет закрытым",
            "авторезерв", "резервный", "гостевой wi", "паузе", "истёк", "истек", "исчерпан",
            "перезагрузка ядра", "обновление доступно", "kill switch отключён", "вся защита выключена",
            "failed", "error", "wrong", "invalid", "missing", "unreachable", "not installed",
            "issue(s)", "check results", "frozen", "keeps internet locked", "fallback",
            "captive", "paused", "expired", "kernel reboot", "update available",
            "kill switch disabled", "all protection off", "could not", "not found"
        ]
        if criticalTokens.contains(where: { low.contains($0) }) {
            return .critical
        }
        return .standard
    }

    func inferNotificationMeta(for msg: String) -> (NotificationAlertCategory, AppSection) {
        let low = msg.lowercased()
        if low.contains("kill switch") || low.contains("заморожен") || low.contains("заблокировал") || low.contains("обрыв") {
            return (.killSwitchFreeze, .routes)
        }
        if low.contains("фолбэк") || low.contains("fallback") || low.contains("резерв") || low.contains("маршрут") || low.contains("восстановлено") || low.contains("route") || low.contains("restored") {
            return (.routeFallback, .routes)
        }
        if low.contains("диагност") || low.contains("diagnostic") {
            return (.diagnostics, .diagnostics)
        }
        if low.contains("vps") || low.contains("3x-ui") || low.contains("ssh") {
            return (.vps, .vps)
        }
        if low.contains("подписк") || low.contains("subscription") {
            return (.subscriptions, .subscriptions)
        }
        if low.contains("браузер") || low.contains("webrtc") || low.contains("приватности") || low.contains("browser") || low.contains("privacy") {
            return (.browsers, .browsers)
        }
        return (.general, .diagnostics)
    }

    func clearDeliveredDesktopNotifications(categories: [NotificationAlertCategory]) {
        guard Self.canUseUserNotificationCenter, !categories.isEmpty else { return }
        let apply = {
            var trackedIds: [String] = []
            for cat in categories {
                if let list = self.deliveredAlertIdsByCategory.removeValue(forKey: cat) {
                    trackedIds.append(contentsOf: list)
                }
            }
            let center = UNUserNotificationCenter.current()
            if !trackedIds.isEmpty {
                center.removeDeliveredNotifications(withIdentifiers: trackedIds)
            }
            let prefixes = categories.map { "shytokryto.\($0.rawValue)." }
            center.getDeliveredNotifications { delivered in
                let matched = delivered.map(\.request.identifier).filter { id in
                    prefixes.contains(where: { id.hasPrefix($0) })
                }
                if !matched.isEmpty {
                    center.removeDeliveredNotifications(withIdentifiers: matched)
                }
            }
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    func refreshNotificationAuthStatus(completion: ((UNAuthorizationStatus) -> Void)? = nil) {
        guard Self.canUseUserNotificationCenter else {
            DispatchQueue.main.async {
                completion?(.notDetermined)
            }
            return
        }
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let status = settings.authorizationStatus
            DispatchQueue.main.async {
                self?.notificationAuthStatus = status
                completion?(status)
            }
        }
    }

    func openNotificationSystemSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(u)
        }
    }

    func postDesktopNotification(
        title: String = "shytokryto",
        body: String,
        importance: NotificationImportance = .critical,
        category: NotificationAlertCategory = .general,
        targetSection: AppSection? = nil
    ) {
        guard Self.canUseUserNotificationCenter, !body.isEmpty else { return }
        switch desktopNotificationLevel {
        case .off:
            return
        case .important:
            guard importance == .critical else { return }
        case .all:
            guard importance != .verbose else { return }
        }
        let effSection = targetSection ?? .diagnostics
        let reqId = "shytokryto.\(category.rawValue).\(UUID().uuidString)"
        let track = {
            var arr = self.deliveredAlertIdsByCategory[category] ?? []
            arr.append(reqId)
            if arr.count > 12 {
                arr.removeFirst(arr.count - 12)
            }
            self.deliveredAlertIdsByCategory[category] = arr
        }
        if Thread.isMainThread { track() } else { DispatchQueue.main.async(execute: track) }
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = [
            "section": effSection.rawValue,
            "body": body,
            "category": category.rawValue
        ]
        let req = UNNotificationRequest(identifier: reqId, content: content, trigger: nil)
        center.add(req, withCompletionHandler: nil)
    }

    func showToast(
        _ msg: String,
        importance: NotificationImportance? = nil,
        systemNotify: Bool? = nil,
        systemTitle: String? = nil,
        category: NotificationAlertCategory? = nil,
        targetSection: AppSection? = nil,
        suppressDesktopDuringWake: Bool = false,
        recordEvent: Bool = true
    ) {
        guard !msg.isEmpty else { return }
        DispatchQueue.main.async {
            let effImportance = importance ?? self.classifyImportance(for: msg)
            let inferred = self.inferNotificationMeta(for: msg)
            let effCategory = category ?? inferred.0
            let effSection = targetSection ?? inferred.1
            if recordEvent && effImportance != .verbose {
                let now = Date()
                let isRecentDup = self.recentEvents.first.map {
                    $0.message == msg && abs(now.timeIntervalSince($0.timestamp)) < 3.0
                } ?? false
                if !isRecentDup {
                    self.recentEvents.insert(
                        AppEventEntry(
                            id: UUID(),
                            timestamp: now,
                            message: msg,
                            importance: effImportance,
                            targetSection: effSection,
                            category: effCategory
                        ),
                        at: 0
                    )
                    if self.recentEvents.count > 20 {
                        self.recentEvents.removeLast(self.recentEvents.count - 20)
                    }
                }
            }
            let showInWindow: Bool = {
                switch self.inAppToastLevel {
                case .all: return true
                case .important: return effImportance == .critical
                case .off: return false
                }
            }()
            if showInWindow {
                self.toastDismissWork?.cancel()
                self.toastText = msg
                let work = DispatchWorkItem { [weak self] in
                    guard let self = self, self.toastText == msg else { return }
                    self.toastText = nil
                }
                self.toastDismissWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
            }

            let shouldPost = (systemNotify ?? (effImportance != .verbose)) && !(suppressDesktopDuringWake && self.isWithinWakeGraceWindow)
            if shouldPost {
                self.postDesktopNotification(
                    title: systemTitle ?? "shytokryto",
                    body: msg,
                    importance: effImportance,
                    category: effCategory,
                    targetSection: effSection
                )
            }
        }
    }

    @discardableResult
    func mutateCoreDesiredState(_ transform: (inout [String: Any]) -> Void) -> Bool {
        desiredStateQueue.sync {
            SecretsVault.withDesiredStateLock {
                let fm = FileManager.default
                guard fm.isWritableFile(atPath: CORE_CTL_DIR) else { return false }
                let ctlDirUrl = URL(fileURLWithPath: CORE_CTL_DIR, isDirectory: true)
                let desiredUrl = URL(fileURLWithPath: CORE_DESIRED)
                let tmpUrl = ctlDirUrl.appendingPathComponent(".desired-\(UUID().uuidString).tmp")
                var dict: [String: Any] = [:]
                if let data = try? Data(contentsOf: desiredUrl),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    dict = obj
                }
                transform(&dict)
                guard let outData = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]) else {
                    return false
                }
                do {
                    try outData.write(to: tmpUrl, options: .withoutOverwriting)
                    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmpUrl.path)
                    if Darwin.rename(tmpUrl.path, desiredUrl.path) != 0 {
                        try? fm.removeItem(at: tmpUrl)
                        return false
                    }
                    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: desiredUrl.path)
                } catch {
                    try? fm.removeItem(at: tmpUrl)
                    return false
                }
                let fd = Darwin.open(CORE_WAKE, O_WRONLY | O_NONBLOCK)
                if fd >= 0 {
                    _ = "wake\n".withCString { Darwin.write(fd, $0, strlen($0)) }
                    Darwin.close(fd)
                }
                return true
            }
        }
    }

    func isCoreChildProcessRunningSync() -> Bool {
        guard let raw = try? String(contentsOfFile: CORE_CHILD_PID, encoding: .utf8),
              let pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              pid > 1 else { return false }
        return Darwin.kill(pid, 0) == 0 || errno == EPERM
    }

    func isLuluUiRunningSync() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            let bid = (app.bundleIdentifier ?? "").lowercased()
            return bid.contains("objective-see.lulu") || app.localizedName == "LuLu"
        }
    }

    static func isCoreDaemonReadySync() -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: CORE_PLIST), fm.fileExists(atPath: CORE_SH) else { return false }
        let fd = Darwin.open(CORE_WAKE, O_WRONLY | O_NONBLOCK)
        if fd >= 0 {
            Darwin.close(fd)
            return true
        }
        return false
    }

    func readRawCaptiveUntilSync() -> TimeInterval {
        if let raw = try? String(contentsOfFile: CAPTIVE_UNTIL_FILE, encoding: .utf8) {
            let digits = raw.filter(\.isNumber)
            if let ts = TimeInterval(digits), ts > 0 {
                return ts
            }
        }
        return SecretsVault.withDesiredStateLock {
            if let data = try? Data(contentsOf: URL(fileURLWithPath: CORE_DESIRED)),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let tsInt = obj["captiveUntil"] as? Int, tsInt > 0 {
                return TimeInterval(tsInt)
            }
            return 0
        }
    }

    func readCaptiveUntilSync() -> Date? {
        if let raw = try? String(contentsOfFile: CAPTIVE_UNTIL_FILE, encoding: .utf8) {
            let digits = raw.filter(\.isNumber)
            if let ts = TimeInterval(digits), ts > Date().timeIntervalSince1970 {
                return Date(timeIntervalSince1970: ts)
            }
        }
        return SecretsVault.withDesiredStateLock {
            if let data = try? Data(contentsOf: URL(fileURLWithPath: CORE_DESIRED)),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let tsInt = obj["captiveUntil"] as? Int,
               TimeInterval(tsInt) > Date().timeIntervalSince1970 {
                return Date(timeIntervalSince1970: TimeInterval(tsInt))
            }
            return nil
        }
    }

    func handleExpiredCaptiveIfNeeded() -> Bool {
        guard !isHandlingCaptiveExpiry else { return false }
        let nowTs = Date().timeIntervalSince1970
        let rawDesiredTs = readRawCaptiveUntilSync()
        let memExpired = (captivePortalUntil != nil && Date() >= captivePortalUntil!)
        let diskExpired = (rawDesiredTs > 0 && rawDesiredTs <= nowTs)
        guard memExpired || diskExpired else { return false }

        isHandlingCaptiveExpiry = true
        captivePortalUntil = nil
        let shouldReconnect = wasVpnOnBeforeCaptive || readCoreDesiredFlagSync("resumeAfterCaptive", fallback: true)
        let alreadyConnected = clashConnected
        wasVpnOnBeforeCaptive = false
        var didMutateCaptive = false
        _ = mutateCoreDesiredState { d in
            let diskCap = (d["captiveUntil"] as? Double) ?? Double((d["captiveUntil"] as? Int) ?? 0)
            if diskCap > 0 || (d["resumeAfterCaptive"] as? Bool) == true {
                didMutateCaptive = true
            }
            d["captiveUntil"] = 0
            d["resumeAfterCaptive"] = false
            if shouldReconnect && !alreadyConnected && didMutateCaptive {
                d["enabled"] = true
                d["generation"] = ((d["generation"] as? Int) ?? 0) + 1
            }
        }
        guard didMutateCaptive || memExpired else {
            isHandlingCaptiveExpiry = false
            return false
        }
        if !alreadyConnected {
            showToast(tr("5 мин истекли · защита автоматически возвращена", "5 min elapsed · protection automatically restored"), systemNotify: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.isHandlingCaptiveExpiry = false
            self?.refreshAll()
            self?.scheduleAutoIpRefresh(delay: 1.0)
            self?.notifyReactiveDiagDirty(["killswitch", "core_tunnel", "world_ip"])
        }
        return true
    }

    func expectedTunPrefixes() -> [String] {
        ["172.19.0.", "198.18.0."]
    }

    func enumerateIPv4Interfaces() -> [(String, String)] {
        var result: [(String, String)] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return result }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            let flags = Int32(cur.pointee.ifa_flags)
            if (flags & IFF_UP) != 0,
               let addr = cur.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: cur.pointee.ifa_name)
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    result.append((name, String(cString: host)))
                }
            }
            ptr = cur.pointee.ifa_next
        }
        return result
    }

    func detectTunSync() -> String {
        let prefixes = expectedTunPrefixes()
        for (name, ip) in enumerateIPv4Interfaces() where name.hasPrefix("utun") {
            for pref in prefixes where ip.hasPrefix(pref) {
                return name
            }
        }
        return ""
    }

    func detectLanIpSync() -> String {
        let ifcs = enumerateIPv4Interfaces()
        for preferred in ["en0", "en1", "en2", "en3"] {
            if let hit = ifcs.first(where: { $0.0 == preferred && !$0.1.hasPrefix("169.254.") }) {
                return hit.1
            }
        }
        if let anyPrivate = ifcs.first(where: {
            $0.0.hasPrefix("en") && ($0.1.hasPrefix("192.168.") || $0.1.hasPrefix("10.") || $0.1.hasPrefix("172."))
        }) {
            return anyPrivate.1
        }
        return ""
    }

    func readCoreStatusStateSync() -> (generation: Int, running: Bool, lastError: String)? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: CORE_STATUS)),
              let st = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return (
            generation: (st["generation"] as? Int) ?? 0,
            running: (st["running"] as? Bool) ?? false,
            lastError: (st["lastError"] as? String) ?? ""
        )
    }

    func probeMihomoApiSync(coreEngine: CoreEngine? = nil, clashApiSecret: String? = nil) -> Bool {
        let (baseUrl, secret) = readMihomoController(coreEngine: coreEngine, clashApiSecret: clashApiSecret)
        guard let url = URL(string: "\(baseUrl)/version") else { return false }
        func attemptOnce() -> Bool {
            var req = URLRequest(url: url, timeoutInterval: 1.2)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            if !secret.isEmpty { req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
            let sem = DispatchSemaphore(value: 0)
            let lock = NSLock()
            var alive = false
            localApiSession.dataTask(with: req) { data, resp, err in
                if err == nil, let http = resp as? HTTPURLResponse, http.statusCode == 200,
                   let data = data, !data.isEmpty {
                    lock.lock()
                    alive = true
                    lock.unlock()
                }
                sem.signal()
            }.resume()
            _ = sem.wait(timeout: .now() + 1.4)
            lock.lock()
            let out = alive
            lock.unlock()
            return out
        }
        if attemptOnce() { return true }
        Thread.sleep(forTimeInterval: 0.2)
        return attemptOnce()
    }

    func isClashConnectedSync(coreEngine: CoreEngine? = nil, clashApiSecret: String? = nil) -> Bool {
        if !detectTunSync().isEmpty { return true }
        return probeMihomoApiSync(coreEngine: coreEngine, clashApiSecret: clashApiSecret)
    }

    func activeProfileYamlUrl(coreEngine: CoreEngine? = nil) -> URL? {
        let eng = coreEngine ?? configStore.config.coreEngine
        return eng == .singBox ? configStore.singBoxJsonUrl : configStore.mihomoYamlUrl
    }

    func fileModDate(_ url: URL?) -> Date? {
        guard let url = url else { return nil }
        return (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    func readActiveProfileUpdateDate(yamlUrl: URL? = nil) -> Date? {
        fileModDate(yamlUrl ?? activeProfileYamlUrl())
    }

    func computeYamlSyncState(yamlUrl: URL? = nil) -> YamlSyncState {
        let target = yamlUrl ?? activeProfileYamlUrl()
        guard let url = target, FileManager.default.fileExists(atPath: url.path) else {
            return .missing
        }
        return .upToDate
    }

    func readYamlDefaultRoutes(using cfgOverride: ShytokrytoConfig? = nil) -> [String: String] {
        let cfg = cfgOverride ?? configStore.config
        let prof = cfg.activeProfile
        let d = prof.defaults
        let mode = cfg.effectiveRoutingMode(for: prof.routingMode, profileId: prof.id)
        let dirs = Set(prof.normalizedDirections)
        let useVpnTor = mode.usesVpn && !cfg.activeSubscriptions(for: prof.id).isEmpty
        let hasTorNodes = useVpnTor && configStore.hasCachedTorrentNodes(for: prof.id)
        let hasAnyProxy = useVpnTor || (mode.usesVps && cfg.hasConfiguredVps)
        var map: [String: String] = [
            "🌍 Мир": cfg.clampedRoute(d.world, for: mode, profileId: prof.id),
            "🎮 Игры": cfg.clampedRoute(d.games, for: mode, profileId: prof.id),
            "🔔 Push": cfg.clampedRoute(d.push, for: mode, profileId: prof.id),
            "🧲 Торренты": ConfigStore.clampedTorrentRoute(d.torrents, usesVpn: useVpnTor, hasTorrentNodes: hasTorNodes, hasAnyProxy: hasAnyProxy),
            "⭐ Исключения": cfg.clampedRoute(d.exceptions, for: mode, profileId: prof.id)
        ]
        if dirs.contains("RU") {
            map["🇷🇺 РФ"] = cfg.clampedRoute(d.ru, for: mode, directionCode: "RU", forbidDirect: prof.isDirectForbidden(for: "RU"), profileId: prof.id)
        }
        if dirs.contains("BY") {
            map["🇧🇾 РБ"] = cfg.clampedRoute(d.by, for: mode, directionCode: "BY", forbidDirect: prof.isDirectForbidden(for: "BY"), profileId: prof.id)
        }
        if dirs.contains("AZ") {
            map["🇦🇿 АЗ"] = cfg.clampedRoute(d.az, for: mode, directionCode: "AZ", forbidDirect: prof.isDirectForbidden(for: "AZ"), profileId: prof.id)
        }
        return map
    }

    func auditClashMiSettings(lang langOverride: AppLang? = nil, lanBypass lanBypassOverride: Bool? = nil) -> ([String], Bool) {
        var issues: [String] = []
        let fm = FileManager.default
        let useLang = langOverride ?? lang
        let lanBypassVal = lanBypassOverride ?? configStore.config.activeProfile.lanBypass
        if !fm.fileExists(atPath: CORE_PLIST) || !fm.fileExists(atPath: CORE_SH) {
            issues.append(L(useLang, "установи службу ядра", "install core daemon"))
        }
        return (issues, lanBypassVal)
    }

    // MARK: - Zero-Hardcode Dynamic Browser Discovery
    func detectEngine(for appUrl: URL) -> BrowserEngine? {
        let fm = FileManager.default
        let contents = appUrl.appendingPathComponent("Contents")

        let geckoMarkers = [
            contents.appendingPathComponent("MacOS/XUL").path,
            contents.appendingPathComponent("MacOS/libxul.dylib").path,
            contents.appendingPathComponent("Resources/omni.ja").path
        ]
        if geckoMarkers.contains(where: { fm.fileExists(atPath: $0) }) {
            return .gecko
        }

        let fwDir = contents.appendingPathComponent("Frameworks")
        if let items = try? fm.contentsOfDirectory(at: fwDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            let names = items.map { $0.lastPathComponent.lowercased() }
            if names.contains(where: { $0.contains("electron framework") }) {
                return nil
            }
            for item in items where item.pathExtension == "framework" {
                let low = item.lastPathComponent.lowercased()
                if low.contains("chromium") || low.contains("chrome") {
                    return .chromium
                }
                let resDirs = [
                    item.appendingPathComponent("Resources"),
                    item.appendingPathComponent("Versions/Current/Resources")
                ]
                for rdir in resDirs {
                    if fm.fileExists(atPath: rdir.appendingPathComponent("icudtl.dat").path) ||
                       fm.fileExists(atPath: rdir.appendingPathComponent("chrome_100_percent.pak").path) ||
                       fm.fileExists(atPath: rdir.appendingPathComponent("resources.pak").path) {
                        return .chromium
                    }
                    if let rfiles = try? fm.contentsOfDirectory(atPath: rdir.path),
                       rfiles.contains(where: { $0.hasPrefix("v8_context_snapshot") || $0.hasSuffix(".pak") }) {
                        return .chromium
                    }
                }
            }
        }

        let appRes = contents.appendingPathComponent("Resources")
        if fm.fileExists(atPath: appRes.appendingPathComponent("icudtl.dat").path) ||
           fm.fileExists(atPath: appRes.appendingPathComponent("chrome_100_percent.pak").path) {
            return .chromium
        }

        return nil
    }

    func detectChromiumSupportPath(bundleId: String, appName: String) -> String? {
        let fm = FileManager.default
        let appSupport = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let bidLow = bundleId.lowercased()

        let knownMap: [(String, String)] = [
            ("com.google.chrome.canary", "Google/Chrome Canary"),
            ("com.google.chrome.beta", "Google/Chrome Beta"),
            ("com.google.chrome", "Google/Chrome"),
            ("com.brave.browser.beta", "BraveSoftware/Brave-Browser-Beta"),
            ("com.brave.browser.nightly", "BraveSoftware/Brave-Browser-Nightly"),
            ("com.brave.browser", "BraveSoftware/Brave-Browser"),
            ("com.microsoft.edgemac", "Microsoft Edge"),
            ("com.vivaldi.vivaldi", "Vivaldi"),
            ("org.chromium.chromium", "Chromium"),
            ("company.thebrowser.browser", "Arc/User Data"),
            ("company.thebrowser.dia", "Dia/User Data"),
            ("ai.perplexity.comet", "Comet"),
            ("com.operasoftware.opera", "com.operasoftware.Opera")
        ]
        for (prefix, rel) in knownMap {
            if bidLow == prefix || bidLow.hasPrefix(prefix + ".") {
                let p = appSupport.appendingPathComponent(rel).path
                if fm.fileExists(atPath: p) || bidLow == "com.google.chrome" || bidLow == "com.brave.browser" {
                    return p
                }
            }
        }

        // Dynamic scan of ~/Library/Application Support (depth 1 & 2) for Chromium's "Local State"
        let cleanApp = appName.lowercased().replacingOccurrences(of: " browser", with: "").replacingOccurrences(of: " ", with: "")
        let bidTail = bidLow.split(separator: ".").last.map(String.init) ?? ""
        let direct = appSupport.appendingPathComponent(appName)
        if fm.fileExists(atPath: direct.appendingPathComponent("Local State").path) {
            return direct.path
        }
        if fm.fileExists(atPath: direct.appendingPathComponent("User Data/Local State").path) {
            return direct.appendingPathComponent("User Data").path
        }

        if let level1 = try? fm.contentsOfDirectory(at: appSupport, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for dir1 in level1 {
                let n1 = dir1.lastPathComponent.lowercased().replacingOccurrences(of: " ", with: "")
                let matches1 = (!cleanApp.isEmpty && (n1.contains(cleanApp) || cleanApp.contains(n1))) ||
                               (!bidTail.isEmpty && bidTail.count > 2 && n1.contains(bidTail))
                if matches1 {
                    if fm.fileExists(atPath: dir1.appendingPathComponent("Local State").path) {
                        return dir1.path
                    }
                    if let level2 = try? fm.contentsOfDirectory(at: dir1, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                        for dir2 in level2 {
                            if fm.fileExists(atPath: dir2.appendingPathComponent("Local State").path) {
                                return dir2.path
                            }
                        }
                    }
                }
            }
        }
        return nil
    }

    func inspectExtensionStatuses(browsers: [DetectedBrowser]) -> (ExtensionStatus, ExtensionStatus, ExtensionStatus) {
        let fm = FileManager.default
        var tz = ExtensionStatus()
        var ub = ExtensionStatus()
        var rtc = ExtensionStatus()

        func isInstalledInChromium(base: String, extId: String) -> Bool {
            let baseUrl = URL(fileURLWithPath: base)
            guard let items = try? fm.contentsOfDirectory(at: baseUrl, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
                return false
            }
            for item in items {
                let candidate = item.appendingPathComponent("Extensions").appendingPathComponent(extId)
                if fm.fileExists(atPath: candidate.path) { return true }
            }
            return false
        }

        for br in browsers {
            if br.engine == .chromium {
                guard let sp = br.supportPath else { continue }
                tz.eligibleCount += 1
                let tzJson = URL(fileURLWithPath: sp).appendingPathComponent("External Extensions/\(EXT_TIMEZONE).json").path
                if isInstalledInChromium(base: sp, extId: EXT_TIMEZONE) {
                    tz.installedIn.append(br.name)
                } else if fm.fileExists(atPath: tzJson) {
                    tz.queuedIn.append(br.name)
                } else {
                    tz.missingIn.append(br.name)
                }

                // Brave has built-in Shields, skip uBlock Lite for Brave
                if !br.id.lowercased().hasPrefix("com.brave.") {
                    ub.eligibleCount += 1
                    let ubJson = URL(fileURLWithPath: sp).appendingPathComponent("External Extensions/\(EXT_UBLOCK_LITE).json").path
                    if isInstalledInChromium(base: sp, extId: EXT_UBLOCK_LITE) {
                        ub.installedIn.append(br.name)
                    } else if fm.fileExists(atPath: ubJson) {
                        ub.queuedIn.append(br.name)
                    } else {
                        ub.missingIn.append(br.name)
                    }
                }

                rtc.eligibleCount += 1
                let rtcJson = URL(fileURLWithPath: sp).appendingPathComponent("External Extensions/\(EXT_WEBRTC).json").path
                if isInstalledInChromium(base: sp, extId: EXT_WEBRTC) {
                    rtc.installedIn.append(br.name)
                } else if fm.fileExists(atPath: rtcJson) {
                    rtc.queuedIn.append(br.name)
                } else {
                    rtc.missingIn.append(br.name)
                }
            } else if br.engine == .gecko {
                // Gecko browsers support uBlock Origin natively via ExtensionSettings plist
                ub.eligibleCount += 1
                let p = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/\(br.id).plist")
                if let dict = NSDictionary(contentsOf: p) as? [String: Any],
                   let exts = dict["ExtensionSettings"] as? [String: Any],
                   let ubo = exts["uBlock0@raymondhill.net"] as? [String: Any],
                   let mode = ubo["installation_mode"] as? String,
                   mode == "normal_installed" || mode == "force_installed" {
                    ub.installedIn.append(br.name)
                } else {
                    ub.missingIn.append(br.name)
                }
            }
        }
        return (tz, ub, rtc)
    }

    func scanInstalledBrowsers() -> [DetectedBrowser] {
        guard let httpsUrl = URL(string: "https://example.com") else { return [] }
        let ws = NSWorkspace.shared
        let fm = FileManager.default
        let homeApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path

        let candidates = ws.urlsForApplications(toOpen: httpsUrl)

        var seenIds = Set<String>()
        var found: [DetectedBrowser] = []
        let defaultBid: String = {
            if let targetUrl = URL(string: "https://example.com"),
               let appUrl = NSWorkspace.shared.urlForApplication(toOpen: targetUrl),
               let bid = Bundle(url: appUrl)?.bundleIdentifier,
               !bid.isEmpty {
                return bid.lowercased()
            }
            return "com.apple.safari"
        }()

        for appUrl in candidates {
            let path = appUrl.path
            guard fm.fileExists(atPath: path) else { continue }
            guard let bundle = Bundle(url: appUrl), let bid = bundle.bundleIdentifier, !bid.isEmpty else { continue }
            if seenIds.contains(bid) { continue }
            let isDefaultBrowser = (bid.lowercased() == defaultBid)

            if bid == "com.apple.Safari" {
                seenIds.insert(bid)
                found.append(DetectedBrowser(
                    id: bid,
                    name: "Safari",
                    appPath: "/Applications/Safari.app",
                    engine: .safari,
                    supportPath: nil,
                    tip: bid,
                    configured: true,
                    isDefault: isDefaultBrowser,
                    extStates: [:]
                ))
                continue
            }

            guard path.hasPrefix("/Applications/") || path.hasPrefix(homeApps + "/") else { continue }
            guard let engine = detectEngine(for: appUrl) else { continue }
            seenIds.insert(bid)

            let rawName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? appUrl.deletingPathExtension().lastPathComponent
            let displayName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)

            let supportPath: String?
            let tip: String
            let ok: Bool

            if engine == .chromium {
                supportPath = detectChromiumSupportPath(bundleId: bid, appName: displayName)
                ok = checkChromiumPolicies(domain: bid)
                tip = bid
            } else {
                supportPath = nil
                ok = checkGeckoPolicies(domain: bid)
                tip = bid
            }

            var extMap: [String: BrowserExtInstallState] = [:]
            if engine == .chromium {
                if let sp = supportPath {
                    func stateFor(_ extId: String) -> BrowserExtInstallState {
                        let baseUrl = URL(fileURLWithPath: sp)
                        if let items = try? fm.contentsOfDirectory(at: baseUrl, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                            for item in items where fm.fileExists(atPath: item.appendingPathComponent("Extensions/\(extId)").path) {
                                return .installed
                            }
                        }
                        if fm.fileExists(atPath: baseUrl.appendingPathComponent("External Extensions/\(extId).json").path) {
                            return .queued
                        }
                        return .missing
                    }
                    extMap["tz"] = stateFor(EXT_TIMEZONE)
                    extMap["rtc"] = stateFor(EXT_WEBRTC)
                    if !bid.lowercased().hasPrefix("com.brave.") {
                        extMap["ub"] = stateFor(EXT_UBLOCK_LITE)
                    }
                }
            } else {
                let p = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/\(bid).plist")
                if let dict = NSDictionary(contentsOf: p) as? [String: Any],
                   let exts = dict["ExtensionSettings"] as? [String: Any],
                   let ubo = exts["uBlock0@raymondhill.net"] as? [String: Any],
                   let mode = ubo["installation_mode"] as? String,
                   mode == "normal_installed" || mode == "force_installed" {
                    extMap["ub"] = .installed
                } else {
                    extMap["ub"] = .missing
                }
            }

            found.append(DetectedBrowser(
                id: bid,
                name: displayName,
                appPath: path,
                engine: engine,
                supportPath: supportPath,
                tip: tip,
                configured: ok,
                isDefault: isDefaultBrowser,
                extStates: extMap
            ))
        }

        return found.sorted { a, b in
            if a.isDefault != b.isDefault {
                return a.isDefault
            }
            let cmp = a.name.localizedCaseInsensitiveCompare(b.name)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return a.id < b.id
        }
    }

    func refreshLight(force: Bool = false) {
        if isSystemSleeping && !force { return }
        let blockSet: Set<String> = ["clash", "all", "clash_fix", "clash_apply", "lan_bypass", "watchdog", "reconnect"]
        let start = { [weak self] in
            guard let self = self else { return }
            if !force && !self.busyKeys.isDisjoint(with: blockSet) {
                return
            }
            self.refreshGen += 1
            let gen = self.refreshGen
            let cfgSnap = self.configStore.config
            let langSnap = self.lang
            let engineSnap = cfgSnap.coreEngine
            let secretSnap = cfgSnap.clashApiSecret
            let lanBypassSnap = cfgSnap.activeProfile.lanBypass
            let yamlUrlSnap = (engineSnap == .singBox) ? self.configStore.singBoxJsonUrl : self.configStore.mihomoYamlUrl
            self.refreshQueue.async {
                let fm = FileManager.default
                let luluUiNow = self.isLuluUiRunningSync()
                let sbInst = (Self.detectSingBoxPathSync() != nil)
                let mhInst = (Self.detectMihomoPathSync() != nil)
                let daemonInst = Self.isCoreDaemonReadySync()
                let cInst = (engineSnap == .singBox) ? sbInst : mhInst
                let tunIfc = self.detectTunSync()
                let apiAlive = !tunIfc.isEmpty ? self.probeMihomoApiSync(coreEngine: engineSnap, clashApiSecret: secretSnap) : false
                let ifc = tunIfc
                let coreRunning = self.isCoreChildProcessRunningSync()
                let ksNewInst = fm.fileExists(atPath: KS_PLIST)
                let ksOldInst = fm.fileExists(atPath: KS_OLD_PLIST)
                let wdInst = (ksNewInst && daemonInst) || ksOldInst
                let wdLeg: Bool = {
                    guard ksNewInst || ksOldInst else { return false }
                    if !ksNewInst && ksOldInst { return true }
                    return self.isKillswitchScriptLegacyCached()
                }()
                let wdDis: Bool = {
                    if ksNewInst {
                        if fm.fileExists(atPath: KS_DIS) { return true }
                        if let data = try? Data(contentsOf: URL(fileURLWithPath: CORE_DESIRED)),
                           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                           let dis = obj["killswitchDisabled"] as? Bool {
                            return dis
                        }
                        return false
                    }
                    return fm.fileExists(atPath: KS_OLD_DIS)
                }()
                let wdFrz = ksNewInst ? fm.fileExists(atPath: KS_FRZ) : fm.fileExists(atPath: KS_OLD_FRZ)
                let wdArm = ksNewInst ? fm.fileExists(atPath: KS_ARM) : fm.fileExists(atPath: KS_OLD_ARM)
                let capUntil = self.readCaptiveUntilSync()
                let luluPath = self.detectLuluAppPathSync()
                let luluInst = (luluPath != nil)
                let lVerLocal = luluPath.map { (Bundle(path: $0)?.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "" } ?? ""
                let luluPau = luluInst ? self.detectLuluPausedSync() : false
                let (issues, _) = self.auditClashMiSettings(lang: langSnap, lanBypass: lanBypassSnap)
                let ySync = self.computeYamlSyncState(yamlUrl: yamlUrlSnap)
                let profUpd = self.readActiveProfileUpdateDate(yamlUrl: yamlUrlSnap)
                let yamlDefs = self.readYamlDefaultRoutes(using: cfgSnap)
                let lanAddr = self.detectLanIpSync()

                DispatchQueue.main.async {
                    guard gen == self.refreshGen else { return }
                    let prevConnected = self.clashConnected
                    let prevFrozen = self.wdFrozen
                    let prevHealth = self.overallHealth
                    if self.singBoxInstalled != sbInst { self.singBoxInstalled = sbInst }
                    if self.mihomoInstalled != mhInst { self.mihomoInstalled = mhInst }
                    if self.coreDaemonInstalled != daemonInst { self.coreDaemonInstalled = daemonInst }
                    if self.clashInstalled != cInst { self.clashInstalled = cInst }
                    if self.luluCurrentVersion.isEmpty && !lVerLocal.isEmpty { self.luluCurrentVersion = lVerLocal }
                    let holdApplyingLock = self.isEngineLocked && self.isBusy("clash_apply")
                    let holdTransient = self.isEngineLocked
                        || self.isBusy("clash_apply")
                        || self.isBusy("clash")
                        || self.isBusy("reconnect")
                        || self.isBusy("ping")
                        || self.isBusy("heal")
                        || self.subRefreshRunning
                    if !holdApplyingLock || !ifc.isEmpty {
                        if self.clashTunName != ifc { self.clashTunName = ifc }
                    }
                    if capUntil != nil {
                        if self.captivePortalUntil != capUntil { self.captivePortalUntil = capUntil }
                    } else if self.captivePortalUntil != nil {
                        if !self.handleExpiredCaptiveIfNeeded() {
                            self.captivePortalUntil = nil
                        }
                    }
                    if apiAlive {
                        self.apiProbeMissCount = 0
                        if !self.apiConnected {
                            self.fetchMihomoApi()
                        }
                    } else {
                        if ifc.isEmpty && !coreRunning && !holdTransient {
                            self.apiProbeMissCount = 0
                            if self.apiConnected { self.apiConnected = false }
                            self.didAutoMeasureDelays = false
                        } else if !holdTransient {
                            self.apiProbeMissCount += 1
                            if self.apiProbeMissCount >= 2 {
                                if self.apiConnected { self.apiConnected = false }
                                self.didAutoMeasureDelays = false
                            }
                        }
                    }
                    if self.wdInstalled != wdInst { self.wdInstalled = wdInst }
                    if self.wdLegacy != wdLeg { self.wdLegacy = wdLeg }
                    if self.wdDisabled != wdDis { self.wdDisabled = wdDis }
                    if self.wdFrozen != wdFrz {
                        self.wdFrozen = wdFrz
                        let intentionalTransition = self.isEngineLocked
                            || self.isBusy("clash")
                            || self.isBusy("clash_apply")
                            || self.isBusy("reconnect")
                            || self.subRefreshRunning
                        if !prevFrozen && wdFrz && !intentionalTransition {
                            self.showToast(
                                self.tr("Kill Switch заблокировал внешний трафик после обрыва туннеля", "Kill Switch blocked external traffic after tunnel drop"),
                                importance: .critical,
                                systemNotify: true,
                                category: .killSwitchFreeze,
                                targetSection: .routes,
                                suppressDesktopDuringWake: false
                            )
                        } else if prevFrozen && !wdFrz {
                            self.clearDeliveredDesktopNotifications(categories: [.killSwitchFreeze])
                        }
                    }
                    if self.wdArmed != wdArm { self.wdArmed = wdArm }
                    if self.luluInstalled != luluInst { self.luluInstalled = luluInst }
                    if self.luluUiRunning != luluUiNow { self.luluUiRunning = luluUiNow }
                    if self.luluPaused != luluPau { self.luluPaused = luluPau }
                    if self.clashSettingsIssues != issues { self.clashSettingsIssues = issues }
                    if self.yamlSyncState != ySync { self.yamlSyncState = ySync }
                    if self.activeProfileUpdatedAt != profUpd { self.activeProfileUpdatedAt = profUpd }
                    if self.yamlDefaultRoutes != yamlDefs { self.yamlDefaultRoutes = yamlDefs }
                    if self.lanIp != lanAddr { self.lanIp = lanAddr }
                    if !self.isBusy("clash") && !self.isBusy("all") && self.pendingClashOn != nil { self.pendingClashOn = nil }
                    if !self.isBusy("watchdog") && !self.isBusy("all") && self.pendingWdOn != nil { self.pendingWdOn = nil }
                    if !self.isBusy("all") && !self.isBusy("clash") && !self.isBusy("watchdog") && self.pendingAllOn != nil { self.pendingAllOn = nil }
                    if self.overallHealth != prevHealth {
                        self.onStatusUpdated?(self.overallHealth)
                    }
                    if prevConnected != self.clashConnected {
                        self.scheduleAutoIpRefresh(delay: self.clashConnected ? 1.4 : 0.8)
                    }
                    self.syncRouteBannerState()
                }
            }
        }
        if Thread.isMainThread { start() } else { DispatchQueue.main.async(execute: start) }
    }

    func refreshAll(showSpinner: Bool = false) {
        if showSpinner { beginBusy("refresh") }
        refreshLight(force: true)
        DispatchQueue.global(qos: .userInitiated).async {
            let luluUiNow = self.isLuluUiRunningSync()
            let luluInst = (self.detectLuluAppPathSync() != nil)
            let (_, extOut) = runShell("systemextensionsctl list 2>/dev/null | grep -i lulu")
            let luluExt = extOut.lowercased().contains("activated") || extOut.lowercased().contains("enabled")
            let luluPau = luluInst ? self.detectLuluPausedSync() : false

            var sbVer = ""
            if let sbPath = Self.detectSingBoxPathSync() {
                let (_, vOut) = runExec(sbPath, ["version"], mergeStderr: false)
                let firstLine = vOut.components(separatedBy: .newlines).first ?? ""
                sbVer = firstLine.split(separator: " ").last.map(String.init) ?? ""
            }
            var mhVer = ""
            if let mhPath = Self.detectMihomoPathSync() {
                let (_, vOut) = runExec(mhPath, ["-v"], mergeStderr: false)
                let firstLine = vOut.components(separatedBy: .newlines).first ?? ""
                for tok in firstLine.split(separator: " ") where tok.hasPrefix("v1.") || tok.first?.isNumber == true {
                    mhVer = tok.hasPrefix("v") ? String(tok.dropFirst()) : String(tok)
                    break
                }
            }

            let browsers = self.scanInstalledBrowsers()
            let rtcProt = self.detectWebrtcProtectionEnabled(browsers: browsers)
            let (tzSt, ubSt, rtcSt) = self.inspectExtensionStatuses(browsers: browsers)

            DispatchQueue.main.async {
                if !sbVer.isEmpty && self.singBoxCurrentVersion.isEmpty { self.singBoxCurrentVersion = sbVer }
                if !mhVer.isEmpty && self.mihomoCurrentVersion.isEmpty { self.mihomoCurrentVersion = mhVer }
                if self.luluInstalled != luluInst { self.luluInstalled = luluInst }
                if self.luluUiRunning != luluUiNow { self.luluUiRunning = luluUiNow }
                if self.luluExtActive != luluExt { self.luluExtActive = luluExt }
                UserDefaults.standard.set(luluExt, forKey: "shytokryto.lastLuluExtActive")
                if self.luluPaused != luluPau { self.luluPaused = luluPau }
                if self.detectedBrowsers != browsers { self.detectedBrowsers = browsers }
                if self.webrtcProtectionEnabled != rtcProt { self.webrtcProtectionEnabled = rtcProt }
                for br in browsers where !self.isBusy("br_\(br.id)") {
                    if self.pendingBrowsers[br.id] != nil { self.pendingBrowsers.removeValue(forKey: br.id) }
                }
                if !self.isBusy("webrtc_prot") && self.pendingWebrtc != nil { self.pendingWebrtc = nil }
                if self.tzExtStatus != tzSt { self.tzExtStatus = tzSt }
                if self.ubExtStatus != ubSt { self.ubExtStatus = ubSt }
                if self.rtcExtStatus != rtcSt { self.rtcExtStatus = rtcSt }
                if showSpinner {
                    self.endBusy("refresh")
                    self.showToast(self.tr("Статусы обновлены", "Statuses refreshed"))
                }
                self.fetchMihomoApi()
            }
        }
    }

    func readPrefString(domain: String, key: String) -> String {
        CFPreferencesAppSynchronize(domain as CFString)
        guard let raw = CFPreferencesCopyAppValue(key as CFString, domain as CFString) else { return "" }
        if let s = raw as? String { return s }
        if let n = raw as? NSNumber { return n.stringValue }
        return String(describing: raw)
    }

    func checkChromiumPolicies(domain: String) -> Bool {
        let checks: [(String, [String])] = [
            ("DnsOverHttpsMode", ["off"]),
            ("DefaultGeolocationSetting", ["2"]),
            ("BlockThirdPartyCookies", ["1", "true"]),
            ("WebRtcIPHandling", ["disable_non_proxied_udp", "default_public_interface_only"]),
            ("QuicAllowed", ["0", "false"])
        ]
        for (k, wants) in checks {
            let val = readPrefString(domain: domain, key: k).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !wants.contains(val) { return false }
        }
        return true
    }

    func detectWebrtcProtectionEnabled(browsers: [DetectedBrowser]) -> Bool {
        for br in browsers where br.configured && br.engine != .safari {
            if br.engine == .chromium {
                let val = readPrefString(domain: br.id, key: "WebRtcIPHandling").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if val == "default_public_interface_only" { return false }
            } else if br.engine == .gecko {
                let p = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Preferences/\(br.id).plist")
                if let dict = NSDictionary(contentsOf: p) as? [String: Any],
                   let prefs = dict["Preferences"] as? [String: Any],
                   let mp = prefs["media.peerconnection.enabled"] as? [String: Any],
                   (mp["Value"] as? Bool) == true {
                    return false
                }
            }
        }
        return true
    }

    func checkGeckoPolicies(domain: String) -> Bool {
        let p = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(domain).plist")
        guard let dict = NSDictionary(contentsOf: p) as? [String: Any] else { return false }
        let enabled = (dict["EnterprisePoliciesEnabled"] as? Bool) == true
        let dohOff = ((dict["DNSOverHTTPS"] as? [String: Any])?["Enabled"] as? Bool) == false
        let http3Off = (((dict["Preferences"] as? [String: Any])?["network.http.http3.enabled"] as? [String: Any])?["Value"] as? Bool) == false
        return enabled && dohOff && http3Off
    }

    func isKillswitchScriptLegacyCached() -> Bool {
        let attrs = try? FileManager.default.attributesOfItem(atPath: KS_SH)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? -1
        metaCacheLock.lock()
        if size >= 0, cachedKsLegacy.mtime == mtime, cachedKsLegacy.size == size {
            let v = cachedKsLegacy.isLegacy
            metaCacheLock.unlock()
            return v
        }
        metaCacheLock.unlock()
        guard let txt = try? String(contentsOfFile: KS_SH, encoding: .utf8) else { return true }
        let isLeg = !txt.contains("com.apple/shytokryto")
        if size >= 0 {
            metaCacheLock.lock()
            cachedKsLegacy = CachedKsLegacyStamp(mtime: mtime, size: size, isLegacy: isLeg)
            metaCacheLock.unlock()
        }
        return isLeg
    }

    func fileMtime(_ path: String) -> TimeInterval {
        (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1
    }

    func readMihomoController(coreEngine: CoreEngine? = nil, clashApiSecret: String? = nil) -> (String, String) {
        let engineInput = (coreEngine ?? configStore.config.coreEngine).rawValue
        let secretInput = (clashApiSecret ?? configStore.config.clashApiSecret).trimmingCharacters(in: .whitespacesAndNewlines)
        let statusMtime = fileMtime(CORE_STATUS)
        let sbMtime = fileMtime(configStore.singBoxJsonUrl.path)
        let mhMtime = fileMtime(configStore.mihomoYamlUrl.path)

        metaCacheLock.lock()
        if let hit = cachedController,
           hit.activeEngine == engineInput,
           hit.statusMtime == statusMtime,
           hit.sbMtime == sbMtime,
           hit.mhMtime == mhMtime,
           hit.secretInput == secretInput {
            metaCacheLock.unlock()
            return (hit.resultCtrl, hit.resultSecret)
        }
        metaCacheLock.unlock()

        func normalizeController(_ raw: String) -> String {
            var ctrl = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            guard !ctrl.isEmpty else { return "" }
            if ctrl.hasPrefix(":") { ctrl = "127.0.0.1" + ctrl }
            ctrl = ctrl.replacingOccurrences(of: "0.0.0.0:", with: "127.0.0.1:")
            return ctrl.hasPrefix("http") ? ctrl : "http://\(ctrl)"
        }

        func readSingBoxController() -> (String, String) {
            guard let data = try? Data(contentsOf: configStore.singBoxJsonUrl),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let exp = root["experimental"] as? [String: Any],
                  let clash = exp["clash_api"] as? [String: Any] else {
                return ("", "")
            }
            let rawCtrl = (clash["external_controller"] as? String)
                ?? (clash["external-controller"] as? String)
                ?? ""
            let sec = ((clash["secret"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return (normalizeController(rawCtrl), sec)
        }

        func readMihomoYamlController() -> (String, String) {
            guard let rawYaml = try? String(contentsOf: configStore.mihomoYamlUrl, encoding: .utf8) else {
                return ("", "")
            }
            var ctrl = ""
            var sec = ""
            for lineSub in rawYaml.split(separator: "\n", omittingEmptySubsequences: false) {
                let line = String(lineSub)
                let trimmedLeading = line.trimmingCharacters(in: .whitespaces)
                if trimmedLeading.hasPrefix("#") || trimmedLeading.isEmpty { continue }
                if line.hasPrefix("external-controller:") {
                    var val = String(line.dropFirst("external-controller:".count))
                    if let hashIdx = val.firstIndex(of: "#") { val = String(val[..<hashIdx]) }
                    ctrl = normalizeController(val)
                } else if line.hasPrefix("secret:") {
                    let val = String(line.dropFirst("secret:".count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    sec = val
                }
            }
            return (ctrl, sec)
        }

        let activeEngine: String = {
            if let data = try? Data(contentsOf: URL(fileURLWithPath: CORE_STATUS)),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let eng = obj["engine"] as? String, !eng.isEmpty {
                return eng
            }
            return engineInput
        }()

        var foundCtrl = ""
        var foundSecret = ""
        let readers = (activeEngine == "mihomo")
            ? [readMihomoYamlController, readSingBoxController]
            : [readSingBoxController, readMihomoYamlController]
        for reader in readers {
            let (c, s) = reader()
            if foundCtrl.isEmpty && !c.isEmpty { foundCtrl = c }
            if foundSecret.isEmpty && !s.isEmpty { foundSecret = s }
        }

        if foundCtrl.isEmpty || foundSecret.isEmpty {
            for fname in ["service_core_patch_final.json", "service_core_setting.json"] {
                let p = CLASH_DIR.appendingPathComponent(fname)
                if let data = try? Data(contentsOf: p),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    let c = normalizeController((json["external-controller"] as? String) ?? "")
                    let s = ((json["secret"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if foundCtrl.isEmpty && !c.isEmpty { foundCtrl = c }
                    if foundSecret.isEmpty && !s.isEmpty { foundSecret = s }
                }
            }
        }

        if foundSecret.isEmpty {
            foundSecret = secretInput.isEmpty ? SecretsVault.loadPayload().clashApiSecret : secretInput
        }
        let resolvedCtrl = foundCtrl.isEmpty ? "http://127.0.0.1:9090" : foundCtrl
        metaCacheLock.lock()
        cachedController = CachedControllerStamp(
            activeEngine: engineInput,
            statusMtime: statusMtime,
            sbMtime: sbMtime,
            mhMtime: mhMtime,
            secretInput: secretInput,
            resultCtrl: resolvedCtrl,
            resultSecret: foundSecret
        )
        metaCacheLock.unlock()
        return (resolvedCtrl, foundSecret)
    }

    func isExcludedServer(_ name: String) -> Bool {
        let low = name.lowercased()
        return low.contains("ukraine")
            || low.contains("украин")
            || name.contains("🇺🇦")
            || low.contains("подписка неактивн")
            || low.contains("подписка не активн")
            || low.contains("подписка истекл")
            || low.contains("subscription inactive")
            || low.contains("subscription expired")
            || low.contains("account disabled")
    }


    func diagSafeBrowserCheckId(_ bundleId: String) -> String {
        let scalars = bundleId.unicodeScalars.map { ch -> String in
            CharacterSet.alphanumerics.contains(ch) ? String(ch) : "_"
        }
        return "browser_" + scalars.joined()
    }

    func toggleBrowser(_ browser: DetectedBrowser, enable: Bool, completion: (() -> Void)? = nil) {
        let key = "br_\(browser.id)"
        guard !isBusy(key) else {
            DispatchQueue.main.async { completion?() }
            return
        }
        let rtcSnap = webrtcProtectionEnabled
        let langSnap = lang
        beginBusy(key)
        pendingBrowsers[browser.id] = enable
        DispatchQueue.global(qos: .userInitiated).async {
            if browser.engine == .chromium {
                if enable {
                    let rtcVal = rtcSnap ? "disable_non_proxied_udp" : "default_public_interface_only"
                    _ = runExec("/usr/bin/defaults", ["write", browser.id, "DnsOverHttpsMode", "-string", "off"])
                    _ = runExec("/usr/bin/defaults", ["write", browser.id, "DefaultGeolocationSetting", "-int", "2"])
                    _ = runExec("/usr/bin/defaults", ["write", browser.id, "BlockThirdPartyCookies", "-bool", "true"])
                    _ = runExec("/usr/bin/defaults", ["write", browser.id, "WebRtcIPHandling", "-string", rtcVal])
                    _ = runExec("/usr/bin/defaults", ["write", browser.id, "QuicAllowed", "-bool", "false"])
                    self.showToast(L(langSnap, "Политики \(browser.name) включены — перезапусти (Cmd+Q)", "\(browser.name) policies enabled — restart (Cmd+Q)"))
                } else {
                    for k in ["DnsOverHttpsMode", "DefaultGeolocationSetting", "BlockThirdPartyCookies", "WebRtcIPHandling", "QuicAllowed"] {
                        _ = runExec("/usr/bin/defaults", ["delete", browser.id, k])
                    }
                    self.showToast(L(langSnap, "Политики \(browser.name) сброшены (Cmd+Q)", "\(browser.name) policies reset (Cmd+Q)"))
                }
            } else if browser.engine == .gecko {
                if enable {
                    Self.mutateGeckoPrefsPlist(bundleId: browser.id, createIfMissing: true) { d in
                        d["EnterprisePoliciesEnabled"] = true
                        d["DNSOverHTTPS"] = ["Enabled": false]
                        d["Permissions"] = ["Location": ["BlockNewRequests": true]]
                        var pr = (d["Preferences"] as? [String: Any]) ?? [:]
                        pr["network.trr.mode"] = ["Value": 5, "Status": "default"]
                        pr["network.http.http3.enabled"] = ["Value": false, "Status": "default"]
                        pr["media.peerconnection.enabled"] = ["Value": !rtcSnap, "Status": "default"]
                        pr["media.peerconnection.ice.proxy_only_if_behind_proxy"] = ["Value": true, "Status": "default"]
                        pr["geo.enabled"] = ["Value": false, "Status": "default"]
                        d["Preferences"] = pr
                    }
                    self.showToast(L(langSnap, "Политики \(browser.name) включены — перезапусти (Cmd+Q)", "\(browser.name) policies enabled — restart (Cmd+Q)"))
                } else {
                    Self.mutateGeckoPrefsPlist(bundleId: browser.id) { d in
                        for k in ["DNSOverHTTPS", "Permissions", "Preferences"] {
                            d.removeValue(forKey: k)
                        }
                        if d["ExtensionSettings"] == nil {
                            d.removeValue(forKey: "EnterprisePoliciesEnabled")
                        }
                    }
                    self.showToast(L(langSnap, "Политики \(browser.name) сброшены (Cmd+Q)", "\(browser.name) policies reset (Cmd+Q)"))
                }
            }
            self.endBusy(key)
            self.refreshAll()
            self.notifyReactiveDiagDirty([self.diagSafeBrowserCheckId(browser.id)])
            DispatchQueue.main.async { completion?() }
        }
    }

    func toggleWebrtcProtection(enable: Bool) {
        guard !isBusy("webrtc_prot") else { return }
        let targets = detectedBrowsers.filter { $0.configured && $0.engine != .safari }
        guard !targets.isEmpty else {
            showToast(tr("Сначала включи политики хотя бы для одного Chromium/Gecko браузера", "Enable policies for at least one Chromium/Gecko browser first"))
            return
        }
        let langSnap = lang
        beginBusy("webrtc_prot")
        pendingWebrtc = enable
        DispatchQueue.global(qos: .userInitiated).async {
            let rtcVal = enable ? "disable_non_proxied_udp" : "default_public_interface_only"
            for br in targets {
                if br.engine == .chromium {
                    _ = runExec("/usr/bin/defaults", ["write", br.id, "WebRtcIPHandling", "-string", rtcVal])
                } else if br.engine == .gecko {
                    Self.mutateGeckoPrefsPlist(bundleId: br.id) { d in
                        var pr = (d["Preferences"] as? [String: Any]) ?? [:]
                        pr["media.peerconnection.enabled"] = ["Value": !enable, "Status": "default"]
                        pr["media.peerconnection.ice.proxy_only_if_behind_proxy"] = ["Value": true, "Status": "default"]
                        d["Preferences"] = pr
                    }
                }
            }
            DispatchQueue.main.async {
                self.webrtcProtectionEnabled = enable
            }
            self.endBusy("webrtc_prot")
            self.showToast(enable ? L(langSnap, "Защита WebRTC включена — перезапусти браузер (Cmd+Q)", "WebRTC protection enabled — restart browser (Cmd+Q)") : L(langSnap, "Защита WebRTC ослаблена для звонков (Cmd+Q)", "WebRTC relaxed for calls (Cmd+Q)"))
            self.refreshAll()
            self.notifyReactiveDiagDirty(targets.map { self.diagSafeBrowserCheckId($0.id) })
        }
    }

    func manageExtension(extKey: String, install: Bool) {
        let busyKey = "ext_\(extKey)"
        guard !isBusy(busyKey) else { return }
        let browsersSnap = detectedBrowsers
        let langSnap = lang
        beginBusy(busyKey)
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let extId = (extKey == "tz") ? EXT_TIMEZONE : ((extKey == "rtc") ? EXT_WEBRTC : EXT_UBLOCK_LITE)
            var touched = 0

            for br in browsersSnap {
                if br.engine == .chromium {
                    if extKey == "ub" && br.id.lowercased().hasPrefix("com.brave.") { continue }
                    guard let sp = br.supportPath else { continue }
                    let extDir = URL(fileURLWithPath: sp).appendingPathComponent("External Extensions")
                    let jsonUrl = extDir.appendingPathComponent("\(extId).json")
                    if install {
                        // Skip writing manifest if already unpacked in a profile
                        var already = false
                        if let subs = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: sp), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                            for s in subs {
                                if fm.fileExists(atPath: s.appendingPathComponent("Extensions/\(extId)").path) {
                                    already = true
                                    break
                                }
                            }
                        }
                        if !already {
                            try? fm.createDirectory(at: extDir, withIntermediateDirectories: true)
                            let payload = "{\"external_update_url\":\"https://clients2.google.com/service/update2/crx\"}\n"
                            try? payload.write(to: jsonUrl, atomically: true, encoding: .utf8)
                            touched += 1
                        }
                    } else {
                        if fm.fileExists(atPath: jsonUrl.path) {
                            try? fm.removeItem(at: jsonUrl)
                            touched += 1
                        }
                    }
                } else if br.engine == .gecko && extKey == "ub" {
                    if Self.updateGeckoUBlockExtensionPlist(bundleId: br.id, install: install) {
                        touched += 1
                    }
                }
            }
            self.endBusy(busyKey)
            let label = (extKey == "tz") ? "Spoof Timezone" : ((extKey == "rtc") ? "WebRTC Leak Prevent" : "uBlock Origin / Lite")
            if install {
                self.showToast(touched > 0 ? L(langSnap, "\(label) добавлен — перезапусти браузер (Cmd+Q)", "\(label) queued — restart browser (Cmd+Q)") : L(langSnap, "\(label) уже установлен", "\(label) already installed"))
            } else {
                self.showToast(touched > 0 ? L(langSnap, "Манифест \(label) удалён (Cmd+Q)", "\(label) manifest removed (Cmd+Q)") : L(langSnap, "Внешний манифест не найден — удали в браузере", "External manifest not found — remove in browser"))
            }
            self.refreshAll()
            self.notifyReactiveDiagDirty(browsersSnap.map { self.diagSafeBrowserCheckId($0.id) })
        }
    }

    @discardableResult
    static func mutateGeckoPrefsPlist(bundleId: String, createIfMissing: Bool = false, _ transform: (inout [String: Any]) -> Void) -> Bool {
        let p = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(bundleId).plist")
        let fm = FileManager.default
        if !createIfMissing && !fm.fileExists(atPath: p.path) {
            return false
        }
        try? fm.createDirectory(at: p.deletingLastPathComponent(), withIntermediateDirectories: true)
        var dict: [String: Any] = [:]
        if let data = try? Data(contentsOf: p),
           let loaded = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            dict = loaded
        }
        transform(&dict)
        if dict.isEmpty {
            if fm.fileExists(atPath: p.path) {
                try? fm.removeItem(at: p)
                return true
            }
            return false
        }
        guard let out = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0) else {
            return false
        }
        do {
            try out.write(to: p, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    private static func updateGeckoUBlockExtensionPlist(bundleId: String, install: Bool) -> Bool {
        mutateGeckoPrefsPlist(bundleId: bundleId, createIfMissing: install) { d in
            var ex = (d["ExtensionSettings"] as? [String: Any]) ?? [:]
            if install {
                d["EnterprisePoliciesEnabled"] = true
                ex["uBlock0@raymondhill.net"] = [
                    "installation_mode": "normal_installed",
                    "install_url": "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi",
                    "private_browsing": true
                ]
                d["ExtensionSettings"] = ex
            } else {
                ex.removeValue(forKey: "uBlock0@raymondhill.net")
                if !ex.isEmpty {
                    d["ExtensionSettings"] = ex
                } else {
                    d.removeValue(forKey: "ExtensionSettings")
                }
                if d["DNSOverHTTPS"] == nil && d["Preferences"] == nil {
                    d.removeValue(forKey: "EnterprisePoliciesEnabled")
                }
            }
        }
    }

    func resolveCliPyPath() -> String? {
        let fm = FileManager.default
        let candidates = [
            SUPPORT_DIR.appendingPathComponent("cli.py").path,
            Bundle.main.resourceURL?.appendingPathComponent("cli.py").path ?? "",
            WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/cli/shytokryto.py")
        ].filter { !$0.isEmpty }
        return candidates.first(where: { fm.fileExists(atPath: $0) })
    }

    func cliExecEnv(lang langOverride: AppLang? = nil) -> [String: String] {
        var env: [String: String] = ["SHYTOKRYTO_LANG": (langOverride ?? lang).rawValue]
        if let sb = SecretsVault.sandboxRootUrl?.path {
            env["SHYTOKRYTO_SANDBOX_DIR"] = sb
        }
        return env
    }

    private static func decodeCliStatusJson(_ rawOut: String) -> CliInstallStatus? {
        let candidates: [String] = {
            var arr = [rawOut]
            if let open = rawOut.firstIndex(of: "{"), let close = rawOut.lastIndex(of: "}"), open <= close {
                arr.append(String(rawOut[open...close]))
            }
            return arr
        }()
        for s in candidates {
            if let data = s.data(using: .utf8),
               let decoded = try? JSONDecoder().decode(CliInstallStatus.self, from: data) {
                return decoded
            }
        }
        return nil
    }

    func refreshCliAndMcpStatus(completion: (() -> Void)? = nil) {
        guard let cliPath = resolveCliPyPath() else {
            DispatchQueue.main.async { completion?() }
            return
        }
        let env = cliExecEnv()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let (rc, out) = runExec(resolvePython3Path(), [cliPath, "mcp", "clients", "--json"], env: env, mergeStderr: false)
            let parsed = (rc == 0) ? Self.decodeCliStatusJson(out) : nil
            DispatchQueue.main.async {
                if let parsed = parsed {
                    self?.cliMcpStatus = parsed
                }
                completion?()
            }
        }
    }

    func installCliFromApp(completion: ((Bool) -> Void)? = nil) {
        guard !isInstallingCli, let cliPath = resolveCliPyPath() else {
            DispatchQueue.main.async { completion?(false) }
            return
        }
        let langSnap = lang
        let env = cliExecEnv(lang: langSnap)
        if Thread.isMainThread {
            self.isInstallingCli = true
        } else {
            DispatchQueue.main.async { self.isInstallingCli = true }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async { completion?(false) }
                return
            }
            let (rc, _) = runExec(resolvePython3Path(), [cliPath, "diag", "--fix", "fix_cli_mcp", "--json"], env: env, mergeStderr: false)
            self.refreshCliAndMcpStatus {
                self.isInstallingCli = false
                if rc == 0 {
                    self.notifyReactiveDiagDirty(["cli_mcp"])
                    self.showToast(L(langSnap, "CLI shytokryto и PATH настроены", "shytokryto CLI & PATH installed"))
                } else {
                    self.showToast(L(langSnap, "Не удалось установить CLI shytokryto", "Failed to install shytokryto CLI"))
                }
                completion?(rc == 0)
            }
        }
    }

    func toggleMcpClient(_ clientId: String, connect: Bool) {
        guard mcpBusyClientId == nil, let cliPath = resolveCliPyPath() else { return }
        let langSnap = lang
        let env = cliExecEnv(lang: langSnap)
        let action = connect ? "connect" : "disconnect"
        let displayName = cliMcpStatus?.clients.first(where: { $0.id == clientId })?.name ?? clientId
        if Thread.isMainThread {
            self.mcpBusyClientId = clientId
        } else {
            DispatchQueue.main.async { self.mcpBusyClientId = clientId }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let (rc, _) = runExec(resolvePython3Path(), [cliPath, "mcp", action, clientId, "--json"], env: env, mergeStderr: false)
            self.refreshCliAndMcpStatus {
                self.mcpBusyClientId = nil
                if rc == 0 {
                    self.notifyReactiveDiagDirty(["cli_mcp"])
                    self.showToast(connect
                        ? L(langSnap, "MCP подключён для \(displayName)", "MCP connected for \(displayName)")
                        : L(langSnap, "MCP отключён для \(displayName)", "MCP disconnected for \(displayName)"))
                } else {
                    self.showToast(L(langSnap, "Не удалось обновить MCP для \(displayName)", "Failed to update MCP for \(displayName)"))
                }
            }
        }
    }
}
