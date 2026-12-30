// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import CryptoKit
import Darwin
import SwiftUI

enum VPSInspectionState: Equatable {
    case unchecked
    case checking
    case unreachable(String)
    case cleanServer(String)
    case needsRepair(String)
    case healthy(String)
}

enum VPSIssueActionKind: String, Equatable {
    case updateStack
    case cleanDisk
    case rebootVps
    case openVpsTab
}

struct VPSPersistentIssue: Identifiable, Equatable {
    let id: String
    let severity: String // "err" | "warn"
    let icon: String
    let title: String
    let detail: String
    let actionKind: VPSIssueActionKind
    let actionLabel: String
}

struct VPSHealthSnapshot: Codable, Equatable {
    var serverKeyHash: String
    var fetchedAt: Double
    var osPrettyName: String
    var cpuCores: Int
    var load1: Double
    var load5: Double
    var load15: Double
    var memTotalMb: Int
    var memUsedPct: Int
    var swapUsedPct: Int
    var diskTotalGb: Double
    var diskFreeGb: Double
    var diskUsedPct: Int
    var uptimeSeconds: Int
    var rebootRequired: Bool
    var aptUpgradable: Int
    var aptSecurity: Int
    var svcXuiActive: Bool
    var svcCaddyActive: Bool
    var svcHy2Active: Bool
    var svcSubgenActive: Bool
    var subgenFailed: Bool = false
    var subgenUsingCache: Bool = false
    var subgenStale: Bool = false
    var subgenUpdatedAt: Int? = nil
    var xuiVersion: String
    var xuiLatestVersion: String
    var hy2Version: String
    var hy2LatestVersion: String
    var caddyVersion: String
    var sniCertDays: Int? = nil
    var servicesAutoHealed: [String]? = nil

    var cpuLoadPct: Int {
        Int(round((load1 / Double(max(1, cpuCores))) * 100.0))
    }

    var cpuSustainedPct: Int {
        Int(round((load5 / Double(max(1, cpuCores))) * 100.0))
    }

    var xuiUpdateAvailable: Bool {
        Self.isNewerVersion(installed: xuiVersion, latest: xuiLatestVersion)
    }

    var hy2UpdateAvailable: Bool {
        Self.isNewerVersion(installed: hy2Version, latest: hy2LatestVersion)
    }

    var hasAnyUpdates: Bool {
        aptUpgradable > 0 || xuiUpdateAvailable || hy2UpdateAvailable
    }

    static func parseVersionParts(_ raw: String) -> [Int] {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let slashIdx = cleaned.lastIndex(of: "/") {
            cleaned = String(cleaned[cleaned.index(after: slashIdx)...])
        }
        if cleaned.hasPrefix("v") {
            cleaned.removeFirst()
        }
        if let dashIdx = cleaned.firstIndex(of: "-") {
            cleaned = String(cleaned[..<dashIdx])
        }
        let nums = cleaned.split(separator: ".").compactMap { Int($0) }
        return nums
    }

    static func isNewerVersion(installed: String, latest: String) -> Bool {
        let a = parseVersionParts(installed)
        let b = parseVersionParts(latest)
        guard !a.isEmpty, !b.isEmpty else { return false }
        let count = max(a.count, b.count)
        for idx in 0..<count {
            let av = idx < a.count ? a[idx] : 0
            let bv = idx < b.count ? b[idx] : 0
            if bv != av { return bv > av }
        }
        return false
    }
}

/// Manages 1-click SSH key sync, background Remote Profile sync (`shytokryto-subgen`),
/// localhost SSH port-forwarding for the isolated 3x-ui panel, live server health/update telemetry,
/// 1-click zero-leak VPS stack updates, and safe VPS reboot coordination (keeps Kill Switch & EngineLock active).
final class VPSMonitor: ObservableObject {
    private static let udUptimeKey = "shytokryto.vpsUptimeSeconds"
    private static let udUptimeFetchedAtKey = "shytokryto.vpsUptimeFetchedAt"
    private static var healthFileUrl: URL {
        SecretsVault.supportDirUrl.appendingPathComponent("vps_health.json")
    }
    @Published var isProvisioningVPS = false
    @Published var isCheckingHealth = false
    @Published var isUpdatingStack = false
    @Published var updateStageText: String = ""
    @Published var health: VPSHealthSnapshot? = nil
    @Published var isCheckingDns = false
    @Published var dnsCheckOk: Bool? = nil
    @Published var dnsCheckMessage: String = ""

    private let sshSerialQueue = DispatchQueue(label: "local.shytokryto.ssh.serial")
    private static let sshControlDir: String = {
        let candidate = "/tmp/shytokryto-ssh-\(getuid())"
        let fm = FileManager.default
        var st = stat()
        if Darwin.lstat(candidate, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFDIR && st.st_uid == getuid() {
                _ = Darwin.chmod(candidate, mode_t(0o700))
                return candidate
            }
        } else if (try? fm.createDirectory(atPath: candidate, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil {
            if Darwin.lstat(candidate, &st) == 0,
               (st.st_mode & S_IFMT) == S_IFDIR,
               st.st_uid == getuid() {
                _ = Darwin.chmod(candidate, mode_t(0o700))
                return candidate
            }
        }
        var tmpl = (NSTemporaryDirectory() + "shytokryto-ssh-XXXXXX").utf8CString
        return tmpl.withUnsafeMutableBufferPointer { buf -> String in
            guard let base = buf.baseAddress, Darwin.mkdtemp(base) != nil else {
                return NSTemporaryDirectory()
            }
            _ = Darwin.chmod(base, mode_t(0o700))
            return String(cString: base)
        }
    }()

    static func isSafeSshToken(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.hasPrefix("-") else { return false }
        for u in s.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(u) || CharacterSet.controlCharacters.contains(u) {
                return false
            }
        }
        return true
    }

    static func isSafeSshKeyPath(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.hasPrefix("-") else { return false }
        for u in s.unicodeScalars {
            if u == "\r" || u == "\n" || CharacterSet.controlCharacters.contains(u) {
                return false
            }
        }
        return true
    }

    static let curatedForeignSniDomains: [String] = [
        "dl.google.com",
        "www.microsoft.com",
        "addons.mozilla.org",
        "www.amd.com"
    ]

    private static let timestampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "dd.MM.yyyy, HH:mm"
        return df
    }()

    static func formatTimestamp(_ epochSeconds: TimeInterval) -> String {
        guard epochSeconds > 0 else { return "" }
        return timestampFormatter.string(from: Date(timeIntervalSince1970: epochSeconds))
    }

    static func isForeignOrMissingSni(_ rawSni: String, serverIp: String) -> Bool {
        let sni = rawSni.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ip = serverIp.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if sni.isEmpty || sni == ip { return true }
        let foreignSuffixes = [
            "microsoft.com", "apple.com", "icloud.com", "cloudflare.com",
            "yahoo.com", "google.com", "gstatic.com", "amazon.com", "amazonaws.com",
            "mozilla.org", "amd.com"
        ]
        return foreignSuffixes.contains { sni == $0 || sni.hasSuffix("." + $0) }
    }

    static func friendlySshError(_ rawErr: String, target: String, lang: AppLang) -> String {
        let low = rawErr.lowercased()
        let hostOnly = target.contains("@") ? String(target.split(separator: "@").last ?? Substring(target)) : target
        if low.contains("permission denied") {
            return L(
                lang,
                "Сервер не принял локальный SSH-ключ (Permission denied). Проверь файл ключа (без парольной фразы, chmod 600) или выполни: ssh-copy-id \(target)",
                "Local SSH key rejected (Permission denied). Check your passphrase-less key file (chmod 600) or run: ssh-copy-id \(target)")
        }
        if low.contains("remote host identification has changed") {
            return L(
                lang,
                "Изменился отпечаток переустановленного сервера. Выполни: ssh-keygen -R \(hostOnly)",
                "Server host key changed after reinstall. Run: ssh-keygen -R \(hostOnly)")
        }
        if low.contains("timed out") || low.contains("connection refused") || low.contains("no route to host") {
            return L(
                lang,
                "Сервер не отвечает по порту 22 (SSH). Проверь IP-адрес и открыт ли порт 22 в панели хостинга.",
                "Server unreachable on SSH port 22. Check the IP address and hosting cloud firewall.")
        }
        if low.contains("connection closed") {
            return L(
                lang,
                "Сервер закрыл SSH-соединение (часто при частых запросах ufw limit 22/tcp). Повтори попытку через пару секунд.",
                "Server closed SSH connection (often ufw limit 22/tcp rate-limit). Retry in a few seconds.")
        }
        let shortErr = rawErr.split(separator: "\n").last.map(String.init) ?? ""
        let suffix = shortErr.isEmpty ? "" : " (\(String(shortErr.prefix(90))))"
        return L(
            lang,
            "Не удалось подключиться к VPS по SSH\(suffix)",
            "Failed to connect to VPS over SSH\(suffix)")
    }

    private static func isLikelyCloudflareProxyIp(_ ip: String) -> Bool {
        let prefixes = [
            "104.16.", "104.17.", "104.18.", "104.19.", "104.20.", "104.21.", "104.22.", "104.23.",
            "104.24.", "104.25.", "104.26.", "104.27.", "172.64.", "172.65.", "172.66.", "172.67.",
            "188.114.", "162.158.", "162.159.", "198.41."
        ]
        return prefixes.contains { ip.hasPrefix($0) }
    }

    /// Resolves the `A` record of `rawDomain` via Control D DNS (`76.76.2.0`) and checks that it matches `expectedIp` (DNS Only / gray cloud).
    func verifyCustomSniDns(domain rawDomain: String, expectedServerIp: String, lang: AppLang, completion: ((Bool, String) -> Void)? = nil) {
        let dom = rawDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let expIp = expectedServerIp.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !dom.isEmpty, dom.contains("."), !dom.contains(" "),
              !Self.isForeignOrMissingSni(dom, serverIp: expIp) else {
            let msg = L(
                lang,
                "Укажи собственный домен или поддомен (например, edge.example.com)",
                "Enter your own domain or subdomain (e.g. edge.example.com)")
            dnsCheckOk = false
            dnsCheckMessage = msg
            completion?(false, msg)
            return
        }

        isCheckingDns = true
        dnsCheckOk = nil
        dnsCheckMessage = L(lang, "Проверяю DNS-запись A…", "Checking DNS A record…")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            var resolvedIps: [String] = []
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/dig")
            task.arguments = ["+short", "+time=3", "+tries=1", "A", dom, "@76.76.2.0"]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            if (try? task.run()) != nil {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                let out = String(data: data, encoding: .utf8) ?? ""
                resolvedIps = out.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { $0.range(of: #"^\d{1,3}(\.\d{1,3}){3}$"#, options: .regularExpression) != nil }
            }
            if resolvedIps.isEmpty {
                let task2 = Process()
                task2.executableURL = URL(fileURLWithPath: "/usr/bin/dig")
                task2.arguments = ["+short", "+time=3", "+tries=1", "A", dom]
                let p2 = Pipe()
                task2.standardOutput = p2
                task2.standardError = FileHandle.nullDevice
                if (try? task2.run()) != nil {
                    let d2 = p2.fileHandleForReading.readDataToEndOfFile()
                    task2.waitUntilExit()
                    let o2 = String(data: d2, encoding: .utf8) ?? ""
                    resolvedIps = o2.components(separatedBy: .newlines)
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { $0.range(of: #"^\d{1,3}(\.\d{1,3}){3}$"#, options: .regularExpression) != nil }
                }
            }

            DispatchQueue.main.async {
                self.isCheckingDns = false
                if resolvedIps.isEmpty {
                    let msg = L(
                        lang,
                        "Запись A для \(dom) ещё не найдена. Добавь запись A → \(expIp.isEmpty ? "IP сервера" : expIp) (DNS Only / серое облако).",
                        "No A record found for \(dom) yet. Add an A record → \(expIp.isEmpty ? "your VPS IP" : expIp) (DNS Only / gray cloud).")
                    self.dnsCheckOk = false
                    self.dnsCheckMessage = msg
                    completion?(false, msg)
                    return
                }
                if !expIp.isEmpty {
                    if resolvedIps.contains(expIp) {
                        let msg = L(
                            lang,
                            "DNS готов: \(dom) указывает прямо на твой VPS (\(expIp)). Можно прописывать на сервере!",
                            "DNS verified: \(dom) points directly to your VPS (\(expIp)). Ready to apply on server!")
                        self.dnsCheckOk = true
                        self.dnsCheckMessage = msg
                        completion?(true, msg)
                    } else if resolvedIps.contains(where: { Self.isLikelyCloudflareProxyIp($0) }) {
                        let cfIp = resolvedIps[0]
                        let msg = L(
                            lang,
                            "В Cloudflare включено оранжевое облако (\(cfIp) вместо \(expIp)). Переключи запись A в режим DNS Only (серое облако)!",
                            "Cloudflare proxy (orange cloud) is active (\(cfIp) != \(expIp)). Switch the A record to DNS Only (gray cloud)!")
                        self.dnsCheckOk = false
                        self.dnsCheckMessage = msg
                        completion?(false, msg)
                    } else {
                        let got = resolvedIps.joined(separator: ", ")
                        let msg = L(
                            lang,
                            "Домен \(dom) сейчас указывает на \(got), а IP твоего VPS — \(expIp). Проверь запись A.",
                            "Domain \(dom) resolves to \(got), expected VPS IP \(expIp). Check your A record.")
                        self.dnsCheckOk = false
                        self.dnsCheckMessage = msg
                        completion?(false, msg)
                    }
                } else {
                    let got = resolvedIps[0]
                    if Self.isLikelyCloudflareProxyIp(got) {
                        let msg = L(
                            lang,
                            "Похоже, в Cloudflare включено оранжевое облако (\(got)). Обязательно переключи запись A в режим DNS Only (серое облако)!",
                            "Cloudflare proxy (orange cloud) detected (\(got)). Switch the A record to DNS Only (gray cloud)!")
                        self.dnsCheckOk = false
                        self.dnsCheckMessage = msg
                        completion?(false, msg)
                    } else {
                        let msg = L(
                            lang,
                            "DNS-запись найдена (\(dom) → \(got)).",
                            "DNS A record found (\(dom) → \(got)).")
                        self.dnsCheckOk = true
                        self.dnsCheckMessage = msg
                        completion?(true, msg)
                    }
                }
            }
        }
    }

    /// Runs `setup-vps.sh` over SSH on a fresh VPS (or upgrades a foreign-SNI server to a real Self-SNI domain) and imports all keys.
    func provisionOrUpdateDomainOnVPS(customDomain: String, configStore: ConfigStore, appState: AppState, completion: ((Bool, String) -> Void)? = nil) {
        guard !isProvisioningVPS, !isSyncingKeys else { return }
        let cfgSnapshot = configStore.config
        let targetLabel = resolvedSshTarget(config: cfgSnapshot)
        guard !targetLabel.isEmpty else {
            let msg = L(appState.lang, "Укажи SSH-адрес сервера", "Specify server SSH address")
            completion?(false, msg)
            return
        }

        let setupCandidates: [String] = [
            Bundle.main.url(forResource: "setup-vps", withExtension: "sh")?.path,
            !WORK_DIR_PATH.isEmpty ? (WORK_DIR_PATH + "/vps/setup-vps.sh") : nil
        ].compactMap { $0 }
        let subgenCandidates: [String] = [
            Bundle.main.url(forResource: "subgen", withExtension: "py")?.path,
            !WORK_DIR_PATH.isEmpty ? (WORK_DIR_PATH + "/vps/shytokryto-subgen.py") : nil,
            SecretsVault.supportDirUrl.appendingPathComponent("subgen.py").path
        ].compactMap { $0 }
        let rulesSyncCandidates: [String] = [
            Bundle.main.url(forResource: "rules_sync", withExtension: "py")?.path,
            !WORK_DIR_PATH.isEmpty ? (WORK_DIR_PATH + "/cli/rules_sync.py") : nil,
            SecretsVault.supportDirUrl.appendingPathComponent("rules_sync.py").path
        ].compactMap { $0 }
        let sysctlCandidates: [String] = [
            Bundle.main.url(forResource: "99-shytokryto", withExtension: "conf")?.path,
            !WORK_DIR_PATH.isEmpty ? (WORK_DIR_PATH + "/vps/99-shytokryto.conf") : nil
        ].compactMap { $0 }

        guard let setupPath = setupCandidates.first(where: { FileManager.default.fileExists(atPath: $0) }),
              let setupScript = try? String(contentsOfFile: setupPath, encoding: .utf8) else {
            let msg = L(appState.lang, "Скрипт setup-vps.sh не найден в ресурсах приложения", "setup-vps.sh not found in app resources")
            completion?(false, msg)
            return
        }
        let subgenScript = subgenCandidates.lazy.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }.first ?? ""
        let rulesSyncScript = rulesSyncCandidates.lazy.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }.first ?? ""
        let sysctlConf = sysctlCandidates.lazy.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }.first ?? ""
        let cleanDom = customDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))

        struct ProvisionBundle: Encodable {
            let domain: String
            let setupScript: String
            let subgenScript: String
            let rulesSyncScript: String
            let sysctlConf: String
        }
        guard let stdinData = try? JSONEncoder().encode(
            ProvisionBundle(
                domain: cleanDom,
                setupScript: setupScript,
                subgenScript: subgenScript,
                rulesSyncScript: rulesSyncScript,
                sysctlConf: sysctlConf
            )
        ) else {
            return
        }

        isProvisioningVPS = true
        lastError = nil
        statusNote = L(
            appState.lang,
            "Настраиваю сервер по SSH (это может занять 1–2 минуты на чистом VPS)…",
            "Provisioning server over SSH (may take 1–2 min on a fresh VPS)…")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let remoteCmd = #"""
/usr/bin/python3 -c '
import json, os, pathlib, subprocess, sys
d = json.loads(sys.stdin.read())
w = pathlib.Path("/root/shytokryto-setup")
w.mkdir(parents=True, exist_ok=True)
(w / "setup-vps.sh").write_text(d["setupScript"], encoding="utf-8")
os.chmod(w / "setup-vps.sh", 0o700)
if d.get("subgenScript"):
    (w / "shytokryto-subgen.py").write_text(d["subgenScript"], encoding="utf-8")
    os.chmod(w / "shytokryto-subgen.py", 0o755)
if d.get("rulesSyncScript"):
    (w / "rules_sync.py").write_text(d["rulesSyncScript"], encoding="utf-8")
    os.chmod(w / "rules_sync.py", 0o755)
if d.get("sysctlConf"):
    (w / "99-shytokryto.conf").write_text(d["sysctlConf"], encoding="utf-8")
    os.chmod(w / "99-shytokryto.conf", 0o644)
cmd = ["/bin/bash", str(w / "setup-vps.sh")]
dom = d.get("domain", "").strip()
if dom:
    cmd += ["--domain", dom]
p = subprocess.run(cmd)
sys.exit(p.returncode)
'
"""#
            let (rc, _, errOut) = self.runSsh(config: cfgSnapshot, timeout: 240, remoteCmd: remoteCmd, stdinData: stdinData)
            DispatchQueue.main.async {
                self.isProvisioningVPS = false
                if rc == 0 {
                    self.pullKeysFromVPS(configStore: configStore, appState: appState, completion: completion)
                } else {
                    let msg = Self.friendlySshError(errOut, target: targetLabel, lang: appState.lang)
                    self.lastError = msg
                    self.statusNote = ""
                    completion?(false, msg)
                }
            }
        }
    }

    /// Toggles Self-SNI mode on the VPS (`enabled == true` re-provisions user's own domain with Caddy + Hy2;
    /// `enabled == false` configures Reality masquerade to `domainOrForeign` and stops Caddy/Hy2 cleanly).
    func setSelfSniModeOnVPS(enabled: Bool, domainOrForeign: String, configStore: ConfigStore, appState: AppState, completion: ((Bool, String) -> Void)? = nil) {
        let cfgSnapshot = configStore.config
        let targetLabel = resolvedSshTarget(config: cfgSnapshot)
        let cleanDom = domainOrForeign.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))

        if enabled {
            if !Self.isForeignOrMissingSni(cleanDom, serverIp: cfgSnapshot.serverIp) && cleanDom.contains(".") {
                configStore.config.selfSniEnabled = true
                configStore.config.savedCustomSniDomain = cleanDom
                configStore.config.serverName = cleanDom
                configStore.save()
                provisionOrUpdateDomainOnVPS(customDomain: cleanDom, configStore: configStore, appState: appState, completion: completion)
            } else {
                let msg = L(appState.lang, "Укажи свой домен для включения Self-SNI", "Enter your own domain to enable Self-SNI")
                completion?(false, msg)
            }
            return
        }

        guard !isProvisioningVPS, !isSyncingKeys else { return }
        let foreignDom = cleanDom.isEmpty ? (Self.curatedForeignSniDomains.first ?? "www.microsoft.com") : cleanDom
        guard !targetLabel.isEmpty else {
            let msg = L(appState.lang, "Укажи SSH-адрес сервера", "Specify server SSH address")
            completion?(false, msg)
            return
        }

        let visionPort = Int(cfgSnapshot.visionPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 443
        let xhttpPort = Int(cfgSnapshot.xhttpPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 8443
        let fallbackPort = Int(cfgSnapshot.fallbackVisionPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 8444

        struct ForeignSniBundle: Encodable {
            let domain: String
            let visionPort: Int
            let xhttpPort: Int
            let fallbackPort: Int
        }
        guard let stdinData = try? JSONEncoder().encode(ForeignSniBundle(domain: foreignDom, visionPort: visionPort, xhttpPort: xhttpPort, fallbackPort: fallbackPort)) else {
            return
        }

        isProvisioningVPS = true
        lastError = nil
        statusNote = L(appState.lang, "Переключаю VPS на маскировку \(foreignDom)…", "Switching VPS Reality SNI to \(foreignDom)…")

        let foreignPy = #"""
import json, os, shutil, socket, sqlite3, subprocess, sys, time

cfg = json.loads(sys.stdin.read() or "{}")
dom = str(cfg.get("domain") or "www.microsoft.com").strip()
vp = int(cfg.get("visionPort") or 443)
xp = int(cfg.get("xhttpPort") or 8443)
fbp = int(cfg.get("fallbackPort") or 8444)

db = "/etc/x-ui/x-ui.db"
if os.path.exists(db):
    subprocess.run(["systemctl", "stop", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    con = None
    try:
        con = sqlite3.connect(db)
        rows = con.execute("SELECT id, port, stream_settings FROM inbounds WHERE protocol = 'vless'").fetchall()
        for rid, port, ss_raw in rows:
            if port not in (vp, xp) or port == fbp:
                continue
            try:
                ss = json.loads(ss_raw or "{}")
                rs = ss.get("realitySettings")
                if isinstance(rs, dict):
                    rs["dest"] = f"{dom}:443"
                    rs["target"] = f"{dom}:443"
                    rs["serverNames"] = [dom]
                    st = rs.get("settings")
                    if isinstance(st, dict):
                        st["serverName"] = dom
                    ss["realitySettings"] = rs
                    con.execute("UPDATE inbounds SET stream_settings = ? WHERE id = ?", (json.dumps(ss, ensure_ascii=False), rid))
            except Exception:
                pass
        con.commit()
    finally:
        if con is not None:
            try:
                con.close()
            except Exception:
                pass
        subprocess.run(["systemctl", "start", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(25):
        try:
            with socket.create_connection(("127.0.0.1", vp), timeout=0.4):
                break
        except Exception:
            time.sleep(0.3)

for svc in ("caddy", "hysteria-server", "sync-hy2-cert.path", "sync-hy2-cert.timer"):
    subprocess.run(["systemctl", "disable", "--now", svc], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

for jp in ("/root/shytokryto-server-export.json", "/etc/shytokryto/subgen.json"):
    if os.path.exists(jp):
        try:
            j_obj = json.load(open(jp, encoding="utf-8"))
            if isinstance(j_obj, dict):
                j_obj["serverName"] = dom
                if jp.endswith("subgen.json"):
                    j_obj["selfSniEnabled"] = False
                    j_obj["foreignSniDomain"] = dom
                open(jp + ".tmp", "w", encoding="utf-8").write(json.dumps(j_obj, indent=2, ensure_ascii=False) + "\n")
                os.chmod(jp + ".tmp", 0o600)
                os.replace(jp + ".tmp", jp)
        except Exception:
            pass
print("OK")
"""#
        let b64 = Data(foreignPy.utf8).base64EncodedString()
        let cmd = "python3 -c \"$(echo '\(b64)' | base64 -d)\""

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let (rc, _, errOut) = self.runSsh(config: cfgSnapshot, timeout: 15, remoteCmd: cmd, stdinData: stdinData)
            DispatchQueue.main.async {
                self.isProvisioningVPS = false
                if rc == 0 {
                    let prevCustom = configStore.config.serverName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !prevCustom.isEmpty && !Self.isForeignOrMissingSni(prevCustom, serverIp: configStore.config.serverIp) {
                        configStore.config.savedCustomSniDomain = prevCustom
                    }
                    configStore.config.selfSniEnabled = false
                    configStore.config.foreignSniDomain = foreignDom
                    configStore.config.serverName = foreignDom
                    configStore.save()
                    self.statusNote = L(appState.lang, "Включён чужой SNI (\(foreignDom)) без Self-SNI.", "Foreign SNI (\(foreignDom)) enabled without Self-SNI.")
                    self.pushSubgenStateToVPS(configStore: configStore, appState: nil)
                    appState.autoApplyConfigToCore()
                    completion?(true, self.statusNote)
                } else {
                    let msg = Self.friendlySshError(errOut, target: targetLabel, lang: appState.lang)
                    self.lastError = msg
                    self.statusNote = ""
                    completion?(false, msg)
                }
            }
        }
    }

    /// Provisions or removes the optional secondary VLESS+Reality+Vision fallback inbound (`8444/tcp`) on the VPS.
    func setSniFallbackOnVPS(enabled: Bool, fallbackDomain: String, fallbackPort: Int = 8444, configStore: ConfigStore, appState: AppState, completion: ((Bool, String) -> Void)? = nil) {
        guard !isProvisioningVPS, !isSyncingKeys else { return }
        let cfgSnapshot = configStore.config
        let targetLabel = resolvedSshTarget(config: cfgSnapshot)
        let fbDom = fallbackDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let chosenFbDom = fbDom.isEmpty ? "dl.google.com" : fbDom

        guard !targetLabel.isEmpty else {
            let msg = L(appState.lang, "Укажи SSH-адрес сервера", "Specify server SSH address")
            completion?(false, msg)
            return
        }

        let visionPort = Int(cfgSnapshot.visionPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 443
        struct FallbackBundle: Encodable {
            let enabled: Bool
            let domain: String
            let fallbackPort: Int
            let primaryPort: Int
        }
        guard let stdinData = try? JSONEncoder().encode(FallbackBundle(enabled: enabled, domain: chosenFbDom, fallbackPort: fallbackPort, primaryPort: visionPort)) else {
            return
        }

        isProvisioningVPS = true
        lastError = nil
        statusNote = enabled
            ? L(appState.lang, "Поднимаю резервный порт \(fallbackPort)/tcp (\(chosenFbDom)) на VPS…", "Enabling fallback SNI inbound \(fallbackPort)/tcp (\(chosenFbDom)) on VPS…")
            : L(appState.lang, "Отключаю резервный порт \(fallbackPort)/tcp на VPS…", "Disabling fallback SNI inbound \(fallbackPort)/tcp on VPS…")

        let fbPy = #"""
import copy, json, os, secrets, shutil, socket, sqlite3, subprocess, sys, time

cfg = json.loads(sys.stdin.read() or "{}")
enabled = bool(cfg.get("enabled", False))
dom = str(cfg.get("domain") or "dl.google.com").strip()
fb_port = int(cfg.get("fallbackPort") or 8444)
prim_port = int(cfg.get("primaryPort") or 443)

db = "/etc/x-ui/x-ui.db"
if not os.path.exists(db):
    print("NO_XUI_DB", file=sys.stderr)
    sys.exit(2)

subprocess.run(["systemctl", "stop", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
con = None
try:
    con = sqlite3.connect(db)
    tbls = {r[0] for r in con.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
    cols = [r[1] for r in con.execute("PRAGMA table_info(inbounds)").fetchall()]
    con.execute("DELETE FROM inbounds WHERE port = ? OR remark = ?", (fb_port, "shytokryto-fallback-vision"))
    if "client_inbounds" in tbls:
        con.execute("DELETE FROM client_inbounds WHERE inbound_id NOT IN (SELECT id FROM inbounds)")

    c_uuid = ""
    if "clients" in tbls:
        try:
            crow = con.execute("SELECT uuid FROM clients WHERE enable=1 AND uuid IS NOT NULL AND uuid != '' ORDER BY id ASC LIMIT 1").fetchone()
            if crow and crow[0]:
                c_uuid = str(crow[0]).strip()
        except Exception:
            pass

    if enabled:
        src = con.execute("SELECT user_id, settings, stream_settings, sniffing FROM inbounds WHERE port = ? AND protocol = 'vless' LIMIT 1", (prim_port,)).fetchone()
        if src is None:
            src = con.execute("SELECT user_id, settings, stream_settings, sniffing FROM inbounds WHERE protocol = 'vless' LIMIT 1").fetchone()
        if src is None:
            print("NO_PRIMARY_VLESS", file=sys.stderr)
            sys.exit(3)
        user_id, settings_s, stream_s, sniff_s = src
        sj = json.loads(settings_s or "{}")
        existing_emails = set()
        for em_row in con.execute("SELECT settings FROM inbounds WHERE protocol='vless'"):
            try:
                for cl in ((json.loads(em_row[0] or "{}")).get("clients") or []):
                    if isinstance(cl, dict) and cl.get("email"):
                        existing_emails.add(str(cl["email"]).strip())
            except Exception:
                pass
        if not c_uuid:
            for cl in (sj.get("clients") or []):
                if isinstance(cl, dict) and cl.get("id"):
                    c_uuid = str(cl["id"]).strip()
                    break
        fb_email = f"shytokryto-fallback-vision-{fb_port}"
        if fb_email in existing_emails:
            fb_email = f"shytokryto-fallback-vision-{fb_port}-{secrets.token_hex(3)}"
        if c_uuid:
            sj["clients"] = [{"id": c_uuid, "flow": "xtls-rprx-vision", "email": fb_email, "enable": True}]
            sj.setdefault("decryption", "none")
            sj.setdefault("fallbacks", [])
        settings_s = json.dumps(sj, ensure_ascii=False)
        ss = json.loads(stream_s or "{}")
        ss["network"] = "tcp"
        ss["security"] = "reality"
        ss.pop("xhttpSettings", None)
        ss.pop("splithttpSettings", None)
        if not isinstance(ss.get("tcpSettings"), dict):
            ss["tcpSettings"] = {"acceptProxyProtocol": False, "header": {"type": "none"}}
        rs = copy.deepcopy(ss.get("realitySettings") or {})
        rs["dest"] = f"{dom}:443"
        rs.pop("target", None)
        rs["serverNames"] = [dom]
        st = rs.get("settings")
        if isinstance(st, dict):
            st["serverName"] = ""
        ss["realitySettings"] = rs
        ss["sockopt"] = {"tcpKeepAliveIdle": 60, "tcpKeepAliveInterval": 15, "tcpNoDelay": True}
        try:
            sn_obj = json.loads(sniff_s or '{"enabled":true,"destOverride":["http","tls","quic","fakedns"]}')
        except Exception:
            sn_obj = {"enabled": True, "destOverride": ["http", "tls", "quic", "fakedns"]}
        if not isinstance(sn_obj, dict):
            sn_obj = {"enabled": True, "destOverride": ["http", "tls", "quic", "fakedns"]}
        sn_obj["enabled"] = True
        sn_obj["routeOnly"] = True
        sniff_out_s = json.dumps(sn_obj, ensure_ascii=False)
        row_vals = {
            "user_id": user_id or 1,
            "up": 0,
            "down": 0,
            "total": 0,
            "remark": "shytokryto-fallback-vision",
            "enable": 1,
            "expiry_time": 0,
            "listen": "",
            "port": fb_port,
            "protocol": "vless",
            "settings": settings_s,
            "stream_settings": json.dumps(ss, ensure_ascii=False),
            "tag": f"inbound-{fb_port}",
            "sniffing": sniff_out_s,
            "allocate": '{"strategy":"always","refresh":5,"concurrency":3}',
        }
        insert_cols = [c for c in cols if c != "id" and c in row_vals]
        placeholders = ", ".join("?" for _ in insert_cols)
        con.execute(f"INSERT INTO inbounds ({', '.join(insert_cols)}) VALUES ({placeholders})", tuple(row_vals[c] for c in insert_cols))
        if shutil.which("ufw"):
            subprocess.run(["ufw", "allow", f"{fb_port}/tcp"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        if shutil.which("ufw"):
            subprocess.run(["ufw", "delete", "allow", f"{fb_port}/tcp"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    # Ensure 3x-ui 3.12+ normalized clients & client_inbounds remain synchronized for all VLESS inbounds (443/8443/8444)
    if "clients" in tbls and "client_inbounds" in tbls:
        now_ms = int(time.time() * 1000)
        cl_row = con.execute("SELECT id FROM clients WHERE enable=1 ORDER BY id ASC LIMIT 1").fetchone()
        if cl_row is None:
            cl_row = con.execute("SELECT id FROM clients ORDER BY id ASC LIMIT 1").fetchone()
        if cl_row is None and c_uuid:
            cl_cols = [r[1] for r in con.execute("PRAGMA table_info(clients)").fetchall()]
            new_cl = {
                "email": "shytokryto-vision",
                "sub_id": secrets.token_hex(8),
                "uuid": c_uuid,
                "flow": "",
                "enable": 1,
                "total_gb": 0,
                "expiry_time": 0,
                "limit_ip": 0,
                "created_at": now_ms,
                "updated_at": now_ms,
                "snapshot_revision": "",
            }
            ins_cl_cols = [c for c in cl_cols if c != "id" and c in new_cl]
            con.execute(
                f"INSERT INTO clients ({', '.join(ins_cl_cols)}) VALUES ({', '.join('?' for _ in ins_cl_cols)})",
                tuple(new_cl[c] for c in ins_cl_cols),
            )
            cid = int(con.execute("SELECT last_insert_rowid()").fetchone()[0])
        else:
            cid = int(cl_row[0]) if cl_row else None
        if cid is not None:
            con.execute("UPDATE clients SET flow='', enable=1 WHERE id=?", (cid,))
            con.execute("DELETE FROM client_inbounds WHERE inbound_id NOT IN (SELECT id FROM inbounds)")
            for ib_id, ib_st_raw in con.execute("SELECT id, stream_settings FROM inbounds WHERE protocol='vless' AND enable=1 ORDER BY id ASC").fetchall():
                try:
                    ib_net = str((json.loads(ib_st_raw or "{}")).get("network") or "tcp").lower()
                except Exception:
                    ib_net = "tcp"
                ib_flow = "" if ib_net in ("xhttp", "splithttp", "ws", "grpc", "httpupgrade") else "xtls-rprx-vision"
                con.execute(
                    "INSERT OR REPLACE INTO client_inbounds (client_id, inbound_id, flow_override, created_at) VALUES (?, ?, ?, ?)",
                    (cid, int(ib_id), ib_flow, now_ms),
                )

    con.commit()
finally:
    if con is not None:
        try:
            con.close()
        except Exception:
            pass
    subprocess.run(["systemctl", "start", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
for _ in range(25):
    try:
        with socket.create_connection(("127.0.0.1", prim_port), timeout=0.4):
            break
    except Exception:
        time.sleep(0.3)
print("OK")
"""#
        let b64 = Data(fbPy.utf8).base64EncodedString()
        let cmd = "python3 -c \"$(echo '\(b64)' | base64 -d)\""

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let (rc, _, errOut) = self.runSsh(config: cfgSnapshot, timeout: 15, remoteCmd: cmd, stdinData: stdinData)
            DispatchQueue.main.async {
                self.isProvisioningVPS = false
                if rc == 0 {
                    configStore.config.sniFallbackEnabled = enabled
                    configStore.config.sniFallbackDomain = chosenFbDom
                    configStore.config.fallbackVisionPort = String(fallbackPort)
                    configStore.save()
                    self.statusNote = enabled
                        ? L(appState.lang, "Резервный SNI (\(chosenFbDom) · \(fallbackPort)/tcp) активирован", "Fallback SNI (\(chosenFbDom) · \(fallbackPort)/tcp) enabled")
                        : L(appState.lang, "Резервный SNI отключён", "Fallback SNI disabled")
                    self.pushSubgenStateToVPS(configStore: configStore, appState: nil)
                    appState.autoApplyConfigToCore()
                    completion?(true, self.statusNote)
                } else {
                    let msg = Self.friendlySshError(errOut, target: targetLabel, lang: appState.lang)
                    self.lastError = msg
                    self.statusNote = ""
                    completion?(false, msg)
                }
            }
        }
    }
    private static let udRebootRequiredKey = "shytokryto.vpsRebootRequired"

    @Published var isSyncingKeys: Bool = false
    @Published var isSyncingRemoteSub: Bool = false
    @Published var isOpeningPanelTunnel: Bool = false
    @Published var isRebootingVPS: Bool = false
    @Published var isRotatingKeys: Bool = false
    @Published var isCleaningRemoteProfiles: Bool = false
    @Published var vpsUptimeSeconds: Int? = nil
    @Published var vpsRebootRequired: Bool = false
    @Published var statusNote: String = ""
    @Published var lastError: String? = nil

    private var vpsUptimeFetchedAt: TimeInterval? = nil
    private var panelTunnelProcess: Process? = nil
    private var panelTunnelLocalPort: Int = 0
    private var panelTunnelTargetKey: String = ""
    private var panelTunnelGeneration: UInt64 = 0
    private var panelTunnelConsecutiveFailures: Int = 0
    private var pendingResyncConfigStore: ConfigStore? = nil
    private var pendingResyncAppState: AppState? = nil
    private var pendingResyncCompletions: [(Bool) -> Void] = []

    init() {
        let fetchedAt = UserDefaults.standard.double(forKey: Self.udUptimeFetchedAtKey)
        if fetchedAt > 0 {
            vpsUptimeSeconds = UserDefaults.standard.integer(forKey: Self.udUptimeKey)
            vpsUptimeFetchedAt = fetchedAt
            vpsRebootRequired = UserDefaults.standard.bool(forKey: Self.udRebootRequiredKey)
        }
        if let rawData = try? Data(contentsOf: Self.healthFileUrl),
           let decoded = try? JSONDecoder().decode(VPSHealthSnapshot.self, from: rawData) {
            health = decoded
        }
    }

    func serverKeyHash(for config: ShytokrytoConfig) -> String {
        let target = resolvedSshTarget(config: config).lowercased()
        guard !target.isEmpty else { return "" }
        return SHA256.hash(data: Data(target.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    func reloadHealthFromDisk() {
        guard let rawData = try? Data(contentsOf: Self.healthFileUrl),
              let decoded = try? JSONDecoder().decode(VPSHealthSnapshot.self, from: rawData) else { return }
        DispatchQueue.main.async {
            if self.health != decoded {
                self.health = decoded
                self.vpsUptimeSeconds = decoded.uptimeSeconds
                self.vpsUptimeFetchedAt = decoded.fetchedAt
                self.vpsRebootRequired = decoded.rebootRequired
            }
        }
    }

    func currentHealth(for config: ShytokrytoConfig) -> VPSHealthSnapshot? {
        guard let h = health else { return nil }
        let expected = serverKeyHash(for: config)
        guard !expected.isEmpty, h.serverKeyHash == expected else { return nil }
        return h
    }

    private func persistHealthSnapshot(_ snap: VPSHealthSnapshot) {
        health = snap
        vpsUptimeSeconds = snap.uptimeSeconds
        vpsUptimeFetchedAt = snap.fetchedAt
        vpsRebootRequired = snap.rebootRequired
        persistUptimeState()
        let url = Self.healthFileUrl
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    /// Returns persistent, non-dismissible server issues that remain visible until the underlying metric/daemon recovers.
    func activePersistentIssues(config: ShytokrytoConfig, lang: AppLang) -> [VPSPersistentIssue] {
        let anyProfileUsesVps = config.hasConfiguredVps || config.profiles.contains {
            config.effectiveRoutingMode(for: $0.routingMode, profileId: $0.id).usesVps
        }
        guard config.hasConfiguredVps, anyProfileUsesVps,
              let h = currentHealth(for: config) else { return [] }
        let usesCustomSni = config.selfSniEnabled && !Self.isForeignOrMissingSni(config.effectiveServerName, serverIp: config.serverIp)
        var list: [VPSPersistentIssue] = []

        // 1. Stopped VPS daemons
        var stoppedSvcs: [String] = []
        if !h.svcXuiActive { stoppedSvcs.append("x-ui (Vision / XHTTP)") }
        if usesCustomSni {
            if !h.svcCaddyActive { stoppedSvcs.append("Caddy (Self-SNI)") }
            if !h.svcHy2Active { stoppedSvcs.append("Hysteria2 (UDP)") }
            if !h.svcSubgenActive || h.subgenFailed || h.subgenStale { stoppedSvcs.append("subgen (QR-профиль)") }
        }
        if !stoppedSvcs.isEmpty {
            list.append(VPSPersistentIssue(
                id: "vps_stopped_services",
                severity: "err",
                icon: "exclamationmark.octagon.fill",
                title: L(
                    lang,
                    "На VPS остановлены службы: \(stoppedSvcs.joined(separator: ", "))",
                    "VPS services stopped: \(stoppedSvcs.joined(separator: ", "))"),
                detail: L(
                    lang,
                    "Антифрод и Kill Switch удерживают трафик от утечки в открытую сеть. Нажми «Обновить и поднять стек» во вкладке VPS — приложение перезапустит службы и проверит порты.",
                    "Anti-fraud and Kill Switch prevent traffic leaks. Click “Update & Restart Stack” in the VPS tab to bring all daemons back up safely."),
                actionKind: .updateStack,
                actionLabel: L(lang, "Поднять стек", "Repair Stack")
            ))
        }

        // 1b. Expiring Self-SNI TLS Certificate
        if usesCustomSni, let certDays = h.sniCertDays, certDays <= 7 {
            list.append(VPSPersistentIssue(
                id: "vps_cert_expiring",
                severity: certDays <= 2 ? "err" : "warn",
                icon: "lock.trianglebadge.exclamationmark",
                title: L(
                    lang,
                    "Истекает TLS-сертификат Self-SNI (осталось \(max(0, certDays)) дн.)",
                    "Self-SNI TLS certificate expiring (\(max(0, certDays)) d left)"),
                detail: L(
                    lang,
                    "Проверь DNS-запись A (DNS Only, без оранжевого облака) и порт 80/tcp для автопродления Let's Encrypt через Caddy.",
                    "Verify DNS A record (DNS Only) and port 80/tcp so Caddy can renew the Let's Encrypt certificate."),
                actionKind: .updateStack,
                actionLabel: L(lang, "Проверить Caddy", "Repair Caddy")
            ))
        }

        // 2. Low Disk Space on VPS
        if h.diskUsedPct >= 85 {
            let isCrit = h.diskUsedPct >= 92
            let freeStr = String(format: "%.1f", h.diskFreeGb)
            list.append(VPSPersistentIssue(
                id: "vps_disk_pressure",
                severity: isCrit ? "err" : "warn",
                icon: "externaldrive.fill.badge.exclamationmark",
                title: L(
                    lang,
                    "Заканчивается место на диске VPS (\(h.diskUsedPct)% · свободно \(freeStr) ГБ)",
                    "Low Disk Space on VPS (\(h.diskUsedPct)% · \(freeStr) GB free)"),
                detail: L(
                    lang,
                    "При заполнении диска перестают записываться база 3x-ui и продлеваться TLS-сертификаты Let's Encrypt. Нажми «Очистить логи и кэш», чтобы безопасно освободить место.",
                    "A full disk breaks 3x-ui SQLite writes and Let's Encrypt TLS renewals. Click “Clean Logs & Cache” to reclaim disk space safely."),
                actionKind: .cleanDisk,
                actionLabel: L(lang, "Очистить диск", "Clean Disk")
            ))
        }

        // 3. High CPU or RAM Load on VPS
        let highCpu = (h.cpuLoadPct >= 100 && h.cpuSustainedPct >= 85)
        let highRam = (h.memUsedPct >= 90)
        if highCpu || highRam {
            let isCrit = h.cpuSustainedPct >= 135 || h.memUsedPct >= 95
            list.append(VPSPersistentIssue(
                id: "vps_high_load",
                severity: isCrit ? "err" : "warn",
                icon: "cpu.fill",
                title: L(
                    lang,
                    "Высокая нагрузка на VPS (CPU \(h.cpuLoadPct)% · RAM \(h.memUsedPct)%)",
                    "High Load on VPS (CPU \(h.cpuLoadPct)% · RAM \(h.memUsedPct)%)"),
                detail: L(
                    lang,
                    "Перегрузка процессора или памяти замедляет рукопожатия TLS 1.3 / QUIC (защита от утечек при этом работает штатно). Выполни безопасную перезагрузку VPS; если нагрузка держится постоянно — проверь фоновые процессы или тариф у хостера.",
                    "CPU or RAM contention slows TLS 1.3 / QUIC handshakes while leak protection stays intact. Safely reboot your VPS, or upgrade your hosting plan if high load persists."),
                actionKind: .rebootVps,
                actionLabel: L(lang, "Перезагрузить VPS", "Reboot VPS")
            ))
        }

        // 4. Security / Stack Updates or Pending Kernel Reboot
        var pendingParts: [String] = []
        if h.aptSecurity > 0 {
            pendingParts.append(L(lang, "Ubuntu security: \(h.aptSecurity)", "Ubuntu security: \(h.aptSecurity)"))
        }
        if h.xuiUpdateAvailable {
            pendingParts.append("3x-ui \(h.xuiVersion) → \(h.xuiLatestVersion)")
        }
        if usesCustomSni && h.hy2UpdateAvailable {
            pendingParts.append("Hysteria2 \(h.hy2Version) → \(h.hy2LatestVersion)")
        }
        if !pendingParts.isEmpty {
            list.append(VPSPersistentIssue(
                id: "vps_stack_updates",
                severity: "warn",
                icon: "arrow.triangle.2.circlepath.circle.fill",
                title: L(
                    lang,
                    "Доступны важные обновления на VPS (\(pendingParts.joined(separator: " · ")))",
                    "Important VPS Updates Available (\(pendingParts.joined(separator: " · ")))"),
                detail: L(
                    lang,
                    "Нажми «Обновить стек VPS»: приложение сделает резервную копию ключей, обновит пакеты и ядра под защитой Kill Switch без утечки трафика.",
                    "Click “Update VPS Stack”: backs up keys and upgrades packages & proxy cores under Kill Switch protection with zero traffic leaks."),
                actionKind: .updateStack,
                actionLabel: L(lang, "Обновить стек", "Update Stack")
            ))
        } else if h.rebootRequired {
            list.append(VPSPersistentIssue(
                id: "vps_kernel_reboot",
                severity: "warn",
                icon: "power.circle.fill",
                title: L(
                    lang,
                    "Требуется перезагрузка VPS для применения обновления ядра Linux",
                    "VPS Reboot Required to Apply Linux Kernel Update"),
                detail: L(
                    lang,
                    "На сервере установлено системное обновление ядра Ubuntu/Debian. Нажми «Перезагрузить VPS» — на время ребута (~45 с) Kill Switch удержит трафик от утечек и сам восстановит маршруты.",
                    "A kernel update was installed on your server. Click “Reboot VPS” — Kill Switch prevents any leaks during the ~45s reboot and restores routes automatically."),
                actionKind: .rebootVps,
                actionLabel: L(lang, "Перезагрузить VPS", "Reboot VPS")
            ))
        }

        if usesCustomSni && config.routingMode.usesVpn && h.subgenUsingCache {
            list.append(VPSPersistentIssue(
                id: "vps_subgen_cache_fallback",
                severity: "warn",
                icon: "iphone.radiowaves.left.and.right",
                title: L(
                    lang,
                    "На VPS ссылка подписки не ответила — мобильный QR-профиль работает на кэше",
                    "Subscription Unreachable from VPS — Mobile QR Profile Running on Cache"),
                detail: L(
                    lang,
                    "Некоторые VPN-провайдеры ограничивают запросы с IP дата-центров или истёк срок ссылки. Телефоны и ТВ защищены сохранённым кэшем узлов с твоего Mac без утечек; при необходимости проверь ссылку подписки в «Настройках».",
                    "Some VPN providers block datacenter IPs or your link expired. Phones and TVs stay protected via cached nodes synced from your Mac; verify your URL in Settings if needed."),
                actionKind: .updateStack,
                actionLabel: L(lang, "Обновить на VPS", "Sync on VPS")
            ))
        }

        return list
    }

    private static let telemetryPythonCollector = #"""
def _collect_telemetry(res, check_remote_releases=True, refresh_apt_lists=False):
    import datetime as _dt, json as _j, os as _o, re as _r, shutil as _sh, ssl as _ssl, subprocess as _sp, urllib.request as _ur
    if _o.path.exists("/etc/os-release"):
        for ln in open("/etc/os-release", encoding="utf-8", errors="ignore"):
            if ln.startswith("PRETTY_NAME="):
                res["osPrettyName"] = ln.split("=", 1)[1].strip().strip('"')
                break
    res["cpuCores"] = str(_o.cpu_count() or 1)
    try:
        la = open("/proc/loadavg", encoding="utf-8").read().split()
        res["load1"], res["load5"], res["load15"] = la[0], la[1], la[2]
    except Exception:
        pass
    try:
        mi = {}
        for ln in open("/proc/meminfo", encoding="utf-8"):
            p = ln.split(":")
            if len(p) == 2:
                mi[p[0].strip()] = int(p[1].strip().split()[0])
        mt = max(1, mi.get("MemTotal", 0))
        ma = mi.get("MemAvailable", mi.get("MemFree", 0))
        res["memTotalMb"] = str(mt // 1024)
        res["memUsedPct"] = str(max(0, min(100, int(round((mt - ma) * 100.0 / mt)))))
        st = mi.get("SwapTotal", 0)
        sf = mi.get("SwapFree", 0)
        res["swapUsedPct"] = str(max(0, min(100, int(round((st - sf) * 100.0 / st))))) if st > 0 else "0"
    except Exception:
        pass
    try:
        sv = _o.statvfs("/")
        tot = sv.f_frsize * sv.f_blocks
        avail = sv.f_frsize * sv.f_bavail
        used_pct = int(round((tot - avail) * 100.0 / max(1, tot)))
        res["diskTotalGb"] = f"{tot / (1024**3):.1f}"
        res["diskFreeGb"] = f"{avail / (1024**3):.1f}"
        res["diskUsedPct"] = str(max(0, min(100, used_pct)))
    except Exception:
        pass
    try:
        res["uptimeSeconds"] = str(int(float(open("/proc/uptime", encoding="utf-8").read().split()[0])))
    except Exception:
        pass
    res["rebootRequired"] = "1" if _o.path.exists("/var/run/reboot-required") else "0"
    def _is_act(n):
        try:
            return "1" if _sp.run(["systemctl", "is-active", n], text=True, capture_output=True, timeout=3).stdout.strip() == "active" else "0"
        except Exception:
            return "0"
    def _is_en(n):
        try:
            return _sp.run(["systemctl", "is-enabled", n], text=True, capture_output=True, timeout=3).stdout.strip() == "enabled"
        except Exception:
            return False
    res["svcXuiActive"] = _is_act("x-ui")
    res["svcCaddyActive"] = _is_act("caddy")
    res["svcHy2Active"] = _is_act("hysteria-server")
    res["svcSubgenActive"] = _is_act("shytokryto-subgen.timer")
    healed = []
    if _o.path.exists("/etc/caddy/Caddyfile") and res["svcCaddyActive"] == "0" and _is_en("caddy"):
        _sp.run(["systemctl", "restart", "caddy"], stdout=_sp.DEVNULL, stderr=_sp.DEVNULL, timeout=8)
        res["svcCaddyActive"] = _is_act("caddy")
        if res["svcCaddyActive"] == "1":
            healed.append("caddy")
    if _o.path.exists("/etc/hysteria/config.yaml") and res["svcHy2Active"] == "0" and _is_en("hysteria-server"):
        _sp.run(["systemctl", "restart", "hysteria-server"], stdout=_sp.DEVNULL, stderr=_sp.DEVNULL, timeout=8)
        res["svcHy2Active"] = _is_act("hysteria-server")
        if res["svcHy2Active"] == "1":
            healed.append("hysteria-server")
    try:
        import glob as _gl_m
        _pf_jsons = _gl_m.glob("/etc/shytokryto/profiles/*.json")
        _sp_bin = "/usr/local/bin/shytokryto-subgen.py"
        _missing_any = False
        for _pfp in _pf_jsons:
            try:
                _po = _j.loads(open(_pfp, encoding="utf-8").read())
                _op = str(_po.get("outputPath") or "")
                _om = str(_po.get("outputMihomoPath") or "")
                _need_gen = (_op and (not _o.path.exists(_op) or _o.path.getsize(_op) < 64)) or (_om and (not _o.path.exists(_om) or _o.path.getsize(_om) < 64))
                if _need_gen and _o.path.exists(_sp_bin) and _o.path.exists("/etc/shytokryto/provider_cache.json"):
                    _sp.run(["/usr/bin/python3", _sp_bin, "--config", _pfp, "--cache", "/etc/shytokryto/provider_cache.json", "--offline-cache", "--mobile"], stdout=_sp.DEVNULL, stderr=_sp.DEVNULL, timeout=15)
                if (_op and (not _o.path.exists(_op) or _o.path.getsize(_op) < 64)) or (_om and (not _o.path.exists(_om) or _o.path.getsize(_om) < 64)):
                    _missing_any = True
            except Exception:
                pass
        res["missingRemoteProfiles"] = "1" if _missing_any else "0"
    except Exception:
        res["missingRemoteProfiles"] = "0"
    if healed:
        res["servicesAutoHealed"] = ",".join(healed)
    try:
        import glob as _gl_c
        certs = _gl_c.glob("/var/lib/caddy/.local/share/caddy/certificates/*/*/*.crt")
        if certs:
            active_dom = ""
            for _jp in ("/etc/shytokryto/subgen.json", "/root/shytokryto-server-export.json"):
                if _o.path.exists(_jp):
                    try:
                        _jo = _j.loads(open(_jp, encoding="utf-8").read())
                        _sn = str(_jo.get("serverName") or "").strip().lower()
                        if _sn:
                            active_dom = _sn
                            break
                    except Exception:
                        pass
            if not active_dom and _o.path.exists("/etc/caddy/Caddyfile"):
                try:
                    _cm = _r.search(r"https://([^\s:]+):(?:8443|9443)", open("/etc/caddy/Caddyfile", encoding="utf-8", errors="ignore").read())
                    if _cm:
                        active_dom = _cm.group(1).strip().lower()
                except Exception:
                    pass
            dom_certs = [c for c in certs if active_dom and _o.path.basename(c).lower() == f"{active_dom}.crt"] if active_dom else []
            cand_certs = dom_certs if dom_certs else certs
            cand_certs.sort(key=lambda c: _o.path.getmtime(c), reverse=True)
            _cp = _sp.run(["openssl", "x509", "-enddate", "-noout", "-in", cand_certs[0]], text=True, capture_output=True, timeout=3)
            na = ""
            if _cp.returncode == 0:
                for _ln in _cp.stdout.splitlines():
                    if _ln.strip().lower().startswith("notafter="):
                        na = _ln.split("=", 1)[1].strip()
                        break
            if na:
                exp = _dt.datetime.strptime(na, "%b %d %H:%M:%S %Y %Z").replace(tzinfo=_dt.timezone.utc)
                res["sniCertDays"] = str((exp - _dt.datetime.now(_dt.timezone.utc)).days)
    except Exception:
        pass
    try:
        s_res = _sp.run(["systemctl", "show", "-p", "Result", "--value", "shytokryto-subgen.service"], text=True, capture_output=True, timeout=3).stdout.strip()
        res["subgenFailed"] = "1" if (s_res and s_res not in ("success", "")) else "0"
    except Exception:
        res["subgenFailed"] = "0"
    try:
        import glob as _gl, time as _tm
        def _systemd_ts(unit, prop):
            try:
                raw = _sp.run(["systemctl", "show", "-p", prop, "--value", unit], text=True, capture_output=True, timeout=3).stdout.strip()
                if not raw or raw in ("0", "n/a"):
                    return 0
                if raw.isdigit():
                    v = int(raw)
                    return v // 1_000_000 if v > 10_000_000_000 else v
                ep = _sp.run(["date", "-d", raw, "+%s"], text=True, capture_output=True, timeout=2).stdout.strip()
                return int(ep) if ep.isdigit() else 0
            except Exception:
                return 0
        ps_p = "/etc/shytokryto/provider_status.json"
        sub_ts = 0
        if _o.path.exists(ps_p):
            ps_j = _j.loads(open(ps_p, encoding="utf-8").read())
            res["subgenUsingCache"] = "1" if ps_j.get("usedCacheFallback") else "0"
            sub_ts = max(
                sub_ts,
                int(ps_j.get("lastLiveSuccessAt") or 0),
                int(ps_j.get("updatedAt") or 0),
                int(_o.path.getmtime(ps_p)),
            )
        for _prop in ("ExecMainExitTimestampRealtime", "ExecMainExitTimestamp", "StateChangeTimestamp"):
            sub_ts = max(sub_ts, _systemd_ts("shytokryto-subgen.service", _prop))
        outs = _gl.glob("/var/www/shytokryto/sub-*/sing-box.json")
        if outs:
            max_mt = max(int(_o.path.getmtime(p)) for p in outs)
            sub_ts = max(sub_ts, max_mt)
        tmr_exists = _o.path.exists("/etc/systemd/system/shytokryto-subgen.timer")
        tmr_active = (res.get("svcSubgenActive") == "1") if tmr_exists else True
        if sub_ts > 0:
            age = int(_tm.time() - sub_ts)
            res["subgenStale"] = "1" if ((tmr_exists and not tmr_active) or age > 10800) else "0"
            res["subgenUpdatedAt"] = str(sub_ts)
        elif tmr_exists:
            res["subgenStale"] = "1"
    except Exception:
        pass
    if _sh.which("apt-get"):
        try:
            if refresh_apt_lists:
                _sp.run(
                    ["apt-get", "update", "-o", "DPkg::Lock::Timeout=60", "-y"],
                    env=dict(_o.environ, DEBIAN_FRONTEND="noninteractive"),
                    stdout=_sp.DEVNULL,
                    stderr=_sp.DEVNULL,
                    timeout=45,
                )
            ao = _sp.run(["apt-get", "-s", "-o", "Debug::NoLocking=true", "upgrade"], text=True, capture_output=True, timeout=6).stdout
            inst = [ln for ln in ao.splitlines() if ln.startswith("Inst ")]
            sec = [ln for ln in inst if "security" in ln.lower()]
            res["aptUpgradable"] = str(len(inst))
            res["aptSecurity"] = str(len(sec))
        except Exception:
            pass
    for xp in ("/usr/local/x-ui/x-ui", _sh.which("x-ui") or ""):
        if xp and _o.path.exists(xp):
            try:
                xo = _sp.run([xp, "-v"], text=True, capture_output=True, timeout=3).stdout.strip()
                m = _r.search(r"(\d+\.\d+(?:\.\d+)?)", xo)
                if m:
                    res["xuiVersion"] = m.group(1)
                    break
            except Exception:
                pass
    for hp in ("/usr/local/bin/hysteria", _sh.which("hysteria") or ""):
        if hp and _o.path.exists(hp):
            try:
                ho = _sp.run([hp, "version"], text=True, capture_output=True, timeout=3).stdout
                m = _r.search(r"v?(\d+\.\d+\.\d+)", ho)
                if m:
                    res["hy2Version"] = m.group(1)
                    break
            except Exception:
                pass
    if _sh.which("caddy"):
        try:
            co = _sp.run(["caddy", "version"], text=True, capture_output=True, timeout=3).stdout
            m = _r.search(r"v?(\d+\.\d+\.\d+)", co)
            if m:
                res["caddyVersion"] = m.group(1)
        except Exception:
            pass
    if check_remote_releases:
        def _gh_tag(repo):
            try:
                rq = _ur.Request(f"https://api.github.com/repos/{repo}/releases/latest", headers={"User-Agent": "shytokryto/0.1.0", "Accept": "application/vnd.github+json"})
                with _ur.urlopen(rq, timeout=3.0) as rp:
                    tg = str(_j.loads(rp.read().decode("utf-8", errors="ignore")).get("tag_name") or "").strip()
                    m = _r.search(r"(\d+\.\d+(?:\.\d+)?)", tg)
                    return m.group(1) if m else ""
            except Exception:
                return ""
        if res.get("xuiVersion"):
            res["xuiLatestVersion"] = _gh_tag("MHSanaei/3x-ui")
        if res.get("hy2Version"):
            res["hy2LatestVersion"] = _gh_tag("apernet/hysteria")
"""#

    private func parseAndPersistTelemetry(from obj: [String: String], config: ShytokrytoConfig) {
        let keyHash = serverKeyHash(for: config)
        guard !keyHash.isEmpty, obj["cpuCores"] != nil else { return }
        let prev = currentHealth(for: config)
        let subTs = Int(obj["subgenUpdatedAt"] ?? "0") ?? 0
        let snap = VPSHealthSnapshot(
            serverKeyHash: keyHash,
            fetchedAt: Date().timeIntervalSince1970,
            osPrettyName: obj["osPrettyName"] ?? prev?.osPrettyName ?? "Ubuntu / Debian",
            cpuCores: max(1, Int(obj["cpuCores"] ?? "1") ?? 1),
            load1: Double(obj["load1"] ?? "0") ?? 0,
            load5: Double(obj["load5"] ?? "0") ?? 0,
            load15: Double(obj["load15"] ?? "0") ?? 0,
            memTotalMb: Int(obj["memTotalMb"] ?? "0") ?? 0,
            memUsedPct: Int(obj["memUsedPct"] ?? "0") ?? 0,
            swapUsedPct: Int(obj["swapUsedPct"] ?? "0") ?? 0,
            diskTotalGb: Double(obj["diskTotalGb"] ?? "0") ?? 0,
            diskFreeGb: Double(obj["diskFreeGb"] ?? "0") ?? 0,
            diskUsedPct: Int(obj["diskUsedPct"] ?? "0") ?? 0,
            uptimeSeconds: Int(obj["uptimeSeconds"] ?? "0") ?? (prev?.uptimeSeconds ?? 0),
            rebootRequired: obj["rebootRequired"] == "1",
            aptUpgradable: Int(obj["aptUpgradable"] ?? "0") ?? 0,
            aptSecurity: Int(obj["aptSecurity"] ?? "0") ?? 0,
            svcXuiActive: obj["svcXuiActive"] != "0",
            svcCaddyActive: obj["svcCaddyActive"] != "0",
            svcHy2Active: obj["svcHy2Active"] != "0",
            svcSubgenActive: obj["svcSubgenActive"] != "0",
            subgenFailed: obj["subgenFailed"] == "1",
            subgenUsingCache: obj["subgenUsingCache"] == "1",
            subgenStale: obj["subgenStale"] == "1",
            subgenUpdatedAt: subTs > 0 ? subTs : prev?.subgenUpdatedAt,
            xuiVersion: obj["xuiVersion"] ?? prev?.xuiVersion ?? "",
            xuiLatestVersion: (obj["xuiLatestVersion"]?.isEmpty == false) ? (obj["xuiLatestVersion"] ?? "") : (prev?.xuiLatestVersion ?? ""),
            hy2Version: obj["hy2Version"] ?? prev?.hy2Version ?? "",
            hy2LatestVersion: (obj["hy2LatestVersion"]?.isEmpty == false) ? (obj["hy2LatestVersion"] ?? "") : (prev?.hy2LatestVersion ?? ""),
            caddyVersion: obj["caddyVersion"] ?? prev?.caddyVersion ?? "",
            sniCertDays: Int(obj["sniCertDays"] ?? ""),
            servicesAutoHealed: (obj["servicesAutoHealed"] ?? "").split(separator: ",").map(String.init).filter { !$0.isEmpty }
        )
        persistHealthSnapshot(snap)
    }

    deinit {
        stopPanelTunnel()
    }

    func stopPanelTunnel() {
        panelTunnelGeneration &+= 1
        panelTunnelConsecutiveFailures = 0
        if let p = panelTunnelProcess {
            p.terminationHandler = nil
            if p.isRunning { p.terminate() }
        }
        panelTunnelProcess = nil
        panelTunnelLocalPort = 0
        panelTunnelTargetKey = ""
    }

    private func scheduleTunnelRespawn(args: [String], gen: UInt64, backoff: TimeInterval) {
        let clampedDelay = min(30.0, max(1.0, backoff))
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + clampedDelay) { [weak self] in
            guard let self = self else { return }
            DispatchQueue.main.async {
                guard self.panelTunnelGeneration == gen, self.panelTunnelConsecutiveFailures <= 6 else { return }
                let nextProc = Process()
                nextProc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
                nextProc.environment = Self.sshProcessEnvironment()
                nextProc.arguments = args
                nextProc.standardOutput = FileHandle.nullDevice
                nextProc.standardError = FileHandle.nullDevice
                do {
                    let startedAt = Date()
                    try nextProc.run()
                    self.panelTunnelProcess = nextProc
                    self.attachTunnelSupervisor(to: nextProc, args: args, gen: gen, startedAt: startedAt, backoff: min(30.0, clampedDelay * 2.0))
                } catch {
                    self.panelTunnelConsecutiveFailures += 1
                    if self.panelTunnelConsecutiveFailures <= 6 {
                        self.scheduleTunnelRespawn(args: args, gen: gen, backoff: min(30.0, clampedDelay * 2.0))
                    } else {
                        self.panelTunnelProcess = nil
                        self.panelTunnelLocalPort = 0
                        self.panelTunnelTargetKey = ""
                        self.panelTunnelGeneration &+= 1
                    }
                }
            }
        }
    }

    private func attachTunnelSupervisor(to proc: Process, args: [String], gen: UInt64, startedAt: Date = Date(), backoff: TimeInterval) {
        proc.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self, self.panelTunnelGeneration == gen else { return }
                if Date().timeIntervalSince(startedAt) > 12.0 {
                    self.panelTunnelConsecutiveFailures = 0
                    self.scheduleTunnelRespawn(args: args, gen: gen, backoff: 1.0)
                } else {
                    self.panelTunnelConsecutiveFailures += 1
                    if self.panelTunnelConsecutiveFailures <= 6 {
                        self.scheduleTunnelRespawn(args: args, gen: gen, backoff: min(30.0, max(1.0, backoff)))
                    } else {
                        self.panelTunnelProcess = nil
                        self.panelTunnelLocalPort = 0
                        self.panelTunnelTargetKey = ""
                        self.panelTunnelGeneration &+= 1
                    }
                }
            }
        }
    }

    var currentUptimeSeconds: Int? {
        guard let base = vpsUptimeSeconds else { return nil }
        if let fetchedAt = vpsUptimeFetchedAt {
            let elapsed = max(0, Int(Date().timeIntervalSince1970 - fetchedAt))
            return base + elapsed
        }
        return base
    }

    private func persistUptimeState() {
        let ud = UserDefaults.standard
        if let secs = vpsUptimeSeconds, let fetchedAt = vpsUptimeFetchedAt {
            ud.set(secs, forKey: Self.udUptimeKey)
            ud.set(fetchedAt, forKey: Self.udUptimeFetchedAtKey)
            ud.set(vpsRebootRequired, forKey: Self.udRebootRequiredKey)
        } else {
            ud.removeObject(forKey: Self.udUptimeKey)
            ud.removeObject(forKey: Self.udUptimeFetchedAtKey)
            ud.removeObject(forKey: Self.udRebootRequiredKey)
        }
    }

    func formattedUptime(lang: AppLang) -> String? {
        guard let secs = currentUptimeSeconds, secs >= 0 else { return nil }
        let days = secs / 86400
        let hours = (secs % 86400) / 3600
        let mins = (secs % 3600) / 60
        if days > 0 {
            return L(lang, "\(days) дн. \(hours) ч", "\(days)d \(hours)h")
        }
        if hours > 0 {
            return L(lang, "\(hours) ч \(mins) мин", "\(hours)h \(mins)m")
        }
        return L(lang, "\(max(1, mins)) мин", "\(max(1, mins))m")
    }

    func rebootRecommendation(lang: AppLang) -> (text: String, status: String) {
        if isRebootingVPS {
            return (L(lang, "Перезагрузка VPS…", "Rebooting VPS…"), "warn")
        }
        guard let secs = currentUptimeSeconds else {
            return (
                L(lang, "Аптайм неизвестен — нажми «Подтянуть ключи»", "Uptime unknown — click Pull Keys"),
                "info"
            )
        }
        let upStr = formattedUptime(lang: lang) ?? "—"
        if vpsRebootRequired {
            return (
                L(lang, "\(upStr) · Рекомендуется перезагрузка (обновление ядра Ubuntu)", "\(upStr) · Reboot recommended (Ubuntu kernel update)"),
                "warn"
            )
        }
        if secs >= 30 * 86400 {
            return (
                L(lang, "\(upStr) · Аптайм ≥ 30 дней — стоит перезагрузить", "\(upStr) · Uptime ≥ 30 days — reboot advised"),
                "warn"
            )
        }
        return (
            L(lang, "\(upStr) · Перезагрузка не требуется", "\(upStr) · Reboot not needed"),
            "ok"
        )
    }

    struct EffectiveSshAuthInfo {
        let displayValue: String
        let promptPlaceholder: String
        let infoDetail: String
        let hasLocalKey: Bool
    }

    private static func sshProcessEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "SSH_AUTH_SOCK")
        env.removeValue(forKey: "SSH_AGENT_PID")
        return env
    }

    static func normalizePortableSshKeyPath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let curHome = FileManager.default.homeDirectoryForCurrentUser.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let curPrefix = curHome.isEmpty ? "" : ("/" + curHome)
        if !curPrefix.isEmpty {
            if trimmed == curPrefix { return "~" }
            if trimmed.hasPrefix(curPrefix + "/") {
                return "~/" + String(trimmed.dropFirst(curPrefix.count + 1))
            }
        }
        if trimmed.hasPrefix("/Users/") {
            let parts = trimmed.split(separator: "/", omittingEmptySubsequences: true)
            if parts.count >= 3 {
                return "~/" + parts.dropFirst(2).joined(separator: "/")
            }
            if parts.count == 2 {
                return "~"
            }
        }
        return trimmed
    }

    private static func hasDefinedSshHostAlias(_ alias: String) -> Bool {
        let cfgUrl = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")
        guard let rawCfg = try? String(contentsOf: cfgUrl, encoding: .utf8) else { return false }
        let lowAlias = alias.lowercased()
        for rawLine in rawCfg.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let parts = trimmed.replacingOccurrences(of: "=", with: " ")
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
            guard parts.count >= 2, parts[0].lowercased() == "host" else { continue }
            for pat in parts.dropFirst() {
                let p = pat.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                if !p.contains("*"), !p.contains("?"), !p.hasPrefix("!"), p.lowercased() == lowAlias {
                    return true
                }
            }
        }
        return false
    }

    static func resolveLocalSshKeyPath(sshTarget: String, explicitKeyPath: String) -> (portable: String, expanded: String, source: String) {
        let fm = FileManager.default
        let manual = normalizePortableSshKeyPath(explicitKeyPath)
        if !manual.isEmpty, Self.isSafeSshKeyPath(manual) {
            let expanded = NSString(string: manual).expandingTildeInPath
            if fm.fileExists(atPath: expanded) {
                return (manual, expanded, "explicit")
            }
        }

        let targetTrim = sshTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        var targetHost = targetTrim
        if let at = targetHost.lastIndex(of: "@") {
            targetHost = String(targetHost[targetHost.index(after: at)...])
        }
        if let colon = targetHost.firstIndex(of: ":") {
            targetHost = String(targetHost[..<colon])
        }

        let sshDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        let cfgUrl = sshDir.appendingPathComponent("config")
        if let rawCfg = try? String(contentsOf: cfgUrl, encoding: .utf8) {
            var blockMatches = targetHost.isEmpty
            for rawLine in rawCfg.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.isEmpty || line.hasPrefix("#") { continue }
                let norm = line.replacingOccurrences(of: "=", with: " ")
                let parts = norm.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
                guard parts.count == 2 else { continue }
                let key = parts[0].lowercased()
                let rest = parts[1].trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                if key == "host" {
                    let patterns = rest.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                    if targetHost.isEmpty {
                        blockMatches = patterns.contains("*")
                    } else {
                        var positives: [String] = []
                        var negated = false
                        for p in patterns {
                            if p.hasPrefix("!") {
                                let pat = String(p.dropFirst())
                                if fnmatch(pat, targetHost, 0) == 0 { negated = true }
                            } else {
                                positives.append(p)
                            }
                        }
                        blockMatches = !negated && positives.contains(where: { fnmatch($0, targetHost, 0) == 0 })
                    }
                } else if key == "match" {
                    blockMatches = false
                } else if blockMatches && key == "identityfile" && !rest.isEmpty {
                    let expanded = NSString(string: rest).expandingTildeInPath
                    if fm.fileExists(atPath: expanded) {
                        return (normalizePortableSshKeyPath(rest), expanded, "ssh_config")
                    }
                }
            }
        }

        for candidate in ["~/.ssh/id_ed25519", "~/.ssh/id_rsa", "~/.ssh/id_ecdsa"] {
            let expanded = NSString(string: candidate).expandingTildeInPath
            if fm.fileExists(atPath: expanded) {
                return (candidate, expanded, "default")
            }
        }
        return ("", "", "missing")
    }

    static func describeEffectiveSshAuth(sshTarget: String, explicitKeyPath: String, lang: AppLang) -> EffectiveSshAuthInfo {
        let manual = normalizePortableSshKeyPath(explicitKeyPath)
        let resolved = resolveLocalSshKeyPath(sshTarget: sshTarget, explicitKeyPath: explicitKeyPath)

        if !manual.isEmpty {
            if resolved.source == "explicit" {
                return EffectiveSshAuthInfo(
                    displayValue: manual,
                    promptPlaceholder: manual,
                    infoDetail: L(
                        lang,
                        "Используется локальный файл SSH-ключа (без SSH-агентов).",
                        "Using local SSH key file (SSH agents disabled)."
                    ),
                    hasLocalKey: true
                )
            }
            return EffectiveSshAuthInfo(
                displayValue: L(lang, "\(manual) (не найден)", "\(manual) (not found)"),
                promptPlaceholder: manual,
                infoDetail: L(
                    lang,
                    "Указанный файл SSH-ключа не найден на диске. Проверь путь или оставь поле пустым для автопоиска (~/.ssh/id_ed25519).",
                    "Configured SSH key file was not found on disk. Check the path or leave blank to auto-detect (~/.ssh/id_ed25519)."
                ),
                hasLocalKey: false
            )
        }

        if resolved.source == "ssh_config" {
            return EffectiveSshAuthInfo(
                displayValue: "\(resolved.portable) (~/.ssh/config)",
                promptPlaceholder: resolved.portable,
                infoDetail: L(
                    lang,
                    "Используется локальный файл IdentityFile из ~/.ssh/config (SSH-агенты отключены).",
                    "Using local IdentityFile from ~/.ssh/config (SSH agents disabled)."
                ),
                hasLocalKey: true
            )
        }

        if resolved.source == "default" {
            return EffectiveSshAuthInfo(
                displayValue: L(lang, "\(resolved.portable) (авто)", "\(resolved.portable) (auto)"),
                promptPlaceholder: resolved.portable,
                infoDetail: L(
                    lang,
                    "Автоматически выбран локальный файл ключа \(resolved.portable) (без SSH-агентов).",
                    "Automatically using local key file \(resolved.portable) (SSH agents disabled)."
                ),
                hasLocalKey: true
            )
        }

        return EffectiveSshAuthInfo(
            displayValue: L(lang, "Файл ключа не найден", "Key file not found"),
            promptPlaceholder: "~/.ssh/id_ed25519",
            infoDetail: L(
                lang,
                "Локальный SSH-ключ не найден. Укажи путь к файлу ключа без парольной фразы (например, ~/.ssh/id_ed25519).",
                "Local SSH key file not found. Specify a passphrase-less key file path (e.g. ~/.ssh/id_ed25519)."
            ),
            hasLocalKey: false
        )
    }

    func resolvedSshTarget(config: ShytokrytoConfig) -> String {
        let manual = config.sshTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        let ip = config.serverIp.trimmingCharacters(in: .whitespacesAndNewlines)
        let validIp = Self.isSafeSshToken(ip)
        if !manual.isEmpty && Self.isSafeSshToken(manual) {
            let hostOnly = manual.split(separator: "@", maxSplits: 1).last.map(String.init) ?? manual
            let isBareAlias = !manual.contains("@") && !hostOnly.contains(".") && !hostOnly.contains(":")
            if isBareAlias && validIp && !Self.hasDefinedSshHostAlias(manual) {
                return "root@\(ip)"
            }
            return manual
        }
        return validIp ? "root@\(ip)" : ""
    }

    static func splitSshTargetAndPort(_ rawTarget: String) -> (hostTarget: String, port: String?) {
        var cleaned = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("ssh://") {
            cleaned = String(cleaned.dropFirst(6))
        }
        let userPrefix: String
        let hostSpec: String
        if let atIdx = cleaned.lastIndex(of: "@") {
            userPrefix = String(cleaned[...atIdx])
            hostSpec = String(cleaned[cleaned.index(after: atIdx)...])
        } else {
            userPrefix = ""
            hostSpec = cleaned
        }
        if hostSpec.hasPrefix("["), let closeBracket = hostSpec.firstIndex(of: "]") {
            let innerHost = String(hostSpec[hostSpec.index(after: hostSpec.startIndex)..<closeBracket])
            let afterBracket = hostSpec[hostSpec.index(after: closeBracket)...]
            if afterBracket.hasPrefix(":") {
                let portStr = String(afterBracket.dropFirst())
                if !portStr.isEmpty,
                   portStr.allSatisfy({ $0.isASCII && $0.isNumber }),
                   let p = Int(portStr),
                   (1...65535).contains(p) {
                    return (userPrefix + innerHost, portStr)
                }
            }
            return (userPrefix + innerHost, nil)
        }
        let colonCount = hostSpec.filter { $0 == ":" }.count
        if colonCount == 1, let colonIdx = hostSpec.lastIndex(of: ":") {
            let hostPart = String(hostSpec[..<colonIdx])
            let portStr = String(hostSpec[hostSpec.index(after: colonIdx)...])
            if !hostPart.isEmpty,
               !portStr.isEmpty,
               portStr.allSatisfy({ $0.isASCII && $0.isNumber }),
               let p = Int(portStr),
               (1...65535).contains(p) {
                return (userPrefix + hostPart, portStr)
            }
        }
        return (cleaned, nil)
    }

    private func buildSshArgs(config: ShytokrytoConfig, timeout: Int, useMux: Bool = true) -> [String]? {
        let rawTarget = resolvedSshTarget(config: config)
        guard !rawTarget.isEmpty else { return nil }
        let (target, explicitPort) = Self.splitSshTargetAndPort(rawTarget)
        guard Self.isSafeSshToken(target) else { return nil }
        var args: [String] = []
        if let p = explicitPort {
            args.append(contentsOf: ["-p", p])
        }
        args.append(contentsOf: [
            "-o", "ConnectTimeout=\(timeout)",
            "-o", "ServerAliveInterval=5",
            "-o", "BatchMode=yes",
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "IdentityAgent=none",
            "-o", "IdentitiesOnly=yes"
        ])
        if useMux {
            args.append(contentsOf: [
                "-o", "ControlMaster=auto",
                "-o", "ControlPersist=45s",
                "-o", "ControlPath=\(Self.sshControlDir)/%C"
            ])
        }
        let resolvedKey = Self.resolveLocalSshKeyPath(sshTarget: target, explicitKeyPath: config.sshKeyPath)
        if !resolvedKey.expanded.isEmpty && Self.isSafeSshKeyPath(resolvedKey.expanded) {
            args.append(contentsOf: ["-i", resolvedKey.expanded])
        }
        args.append("--")
        args.append(target)
        return args
    }

    private func resolvedControlSocketPath(target rawTarget: String) -> String? {
        let (target, explicitPort) = Self.splitSshTargetAndPort(rawTarget)
        guard Self.isSafeSshToken(target) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        p.environment = Self.sshProcessEnvironment()
        var args = ["-G"]
        if let port = explicitPort {
            args.append(contentsOf: ["-p", port])
        }
        args.append(contentsOf: ["-o", "IdentityAgent=none", "-o", "ControlPath=\(Self.sshControlDir)/%C", "--", target])
        p.arguments = args
        let outPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0,
              let txt = String(data: data, encoding: .utf8) else { return nil }
        let prefix = Self.sshControlDir + "/"
        for line in txt.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasPrefix("controlpath ") {
                let val = String(trimmed.dropFirst("controlpath ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if val.hasPrefix(prefix) {
                    return val
                }
            }
        }
        return nil
    }

    private func closeMuxMaster(config: ShytokrytoConfig) {
        let rawTarget = resolvedSshTarget(config: config)
        guard !rawTarget.isEmpty else { return }
        let (target, explicitPort) = Self.splitSshTargetAndPort(rawTarget)
        guard Self.isSafeSshToken(target) else { return }
        let exitProc = Process()
        exitProc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        exitProc.environment = Self.sshProcessEnvironment()
        var exitArgs = ["-O", "exit"]
        if let port = explicitPort {
            exitArgs.append(contentsOf: ["-p", port])
        }
        exitArgs.append(contentsOf: ["-o", "IdentityAgent=none", "-o", "ControlPath=\(Self.sshControlDir)/%C", "--", target])
        exitProc.arguments = exitArgs
        exitProc.standardOutput = FileHandle.nullDevice
        exitProc.standardError = FileHandle.nullDevice

        var timedOut = false
        var exitOk = false
        if (try? exitProc.run()) != nil {
            let stateLock = NSLock()
            let wd = DispatchWorkItem {
                stateLock.lock()
                timedOut = true
                stateLock.unlock()
                if exitProc.isRunning {
                    exitProc.terminate()
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                        if exitProc.isRunning {
                            kill(exitProc.processIdentifier, SIGKILL)
                        }
                    }
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3.0, execute: wd)
            exitProc.waitUntilExit()
            wd.cancel()
            stateLock.lock()
            let wasTimeout = timedOut
            stateLock.unlock()
            exitOk = !wasTimeout && (exitProc.terminationStatus == 0)
        }
        if !exitOk, let sockPath = resolvedControlSocketPath(target: target) {
            Darwin.unlink(sockPath)
        }
    }

    private func runSshOnce(config: ShytokrytoConfig, timeout: Int, remoteCmd: String, stdinData: Data? = nil, useMux: Bool = true) -> (Int32, String, String) {
        guard SecretsVault.sandboxRootUrl == nil else {
            return (1, "", "SSH disabled in sandbox")
        }
        guard var args = buildSshArgs(config: config, timeout: timeout, useMux: useMux) else {
            return (1, "", "Missing SSH target")
        }
        args.append(remoteCmd)

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        task.environment = Self.sshProcessEnvironment()
        task.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        task.standardOutput = outPipe
        task.standardError = errPipe
        let inPipe: Pipe? = (stdinData != nil) ? Pipe() : nil
        if let ip = inPipe {
            task.standardInput = ip
        }

        do {
            try task.run()
            let maxWaitSec = max(12, timeout + 6)
            let stateLock = NSLock()
            var timedOut = false
            let timeoutWork = DispatchWorkItem {
                stateLock.lock()
                timedOut = true
                stateLock.unlock()
                if task.isRunning {
                    task.terminate()
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) {
                        if task.isRunning {
                            kill(task.processIdentifier, SIGKILL)
                        }
                    }
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .seconds(maxWaitSec), execute: timeoutWork)

            // Write stdin AND drain stdout & stderr concurrently to prevent >64KB deadlocks & SIGPIPE
            let grp = DispatchGroup()
            if let ip = inPipe, let d = stdinData {
                grp.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    try? ip.fileHandleForWriting.write(contentsOf: d)
                    try? ip.fileHandleForWriting.close()
                    grp.leave()
                }
            }
            var outData = Data()
            var errData = Data()
            grp.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                grp.leave()
            }
            grp.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                grp.leave()
            }
            grp.wait()
            task.waitUntilExit()
            timeoutWork.cancel()

            stateLock.lock()
            let didTimeOut = timedOut
            stateLock.unlock()

            let out = (String(data: outData, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let err = (String(data: errData, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if didTimeOut {
                return (124, out, err.isEmpty ? "SSH command timed out after \(maxWaitSec)s" : err)
            }
            return (task.terminationStatus, out, err)
        } catch {
            return (1, "", error.localizedDescription)
        }
    }

    private func runSsh(
        config: ShytokrytoConfig,
        timeout: Int,
        remoteCmd: String,
        stdinData: Data? = nil,
        retryOnce: Bool = true,
        retryOnTimeout: Bool = false
    ) -> (Int32, String, String) {
        return sshSerialQueue.sync {
            let first = runSshOnce(config: config, timeout: timeout, remoteCmd: remoteCmd, stdinData: stdinData, useMux: true)
            let lowErr = first.2.lowercased()
            let isMuxErr = (first.0 == 255) && (lowErr.contains("connection closed") || lowErr.contains("mux_") || lowErr.contains("controlsocket"))
            if first.0 == 124 {
                closeMuxMaster(config: config)
                if retryOnce && retryOnTimeout {
                    Thread.sleep(forTimeInterval: 0.25)
                    return runSshOnce(config: config, timeout: timeout, remoteCmd: remoteCmd, stdinData: stdinData, useMux: false)
                }
                return first
            }
            if retryOnce && isMuxErr {
                closeMuxMaster(config: config)
                Thread.sleep(forTimeInterval: 0.25)
                return runSshOnce(config: config, timeout: timeout, remoteCmd: remoteCmd, stdinData: stdinData, useMux: false)
            }
            return first
        }
    }

    /// 1-Click Sync over SSH: pulls live export metadata + 3x-ui Vision/XHTTP + Hysteria2 + Remote Profile URL + uptime.
    func pullKeysFromVPS(configStore: ConfigStore, appState: AppState, completion: ((Bool, String) -> Void)? = nil) {
        guard !isSyncingKeys, !isRebootingVPS else { return }
        let cfgSnapshot = configStore.config
        let targetLabel = resolvedSshTarget(config: cfgSnapshot)
        guard !targetLabel.isEmpty else {
            let msg = L(appState.lang, "Укажи SSH-адрес или IP сервера", "Specify SSH host or server IP")
            lastError = msg
            completion?(false, msg)
            return
        }

        isSyncingKeys = true
        lastError = nil
        statusNote = L(appState.lang, "Подключаюсь к \(targetLabel)…", "Connecting to \(targetLabel)…")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let remotePy = #"""
import glob, json, os, re, sqlite3, subprocess, urllib.request

res = {}
exp_p = "/root/shytokryto-server-export.json"
if os.path.exists(exp_p):
    try:
        with open(exp_p, encoding="utf-8") as f:
            for k, v in json.load(f).items():
                if v is not None and str(v).strip():
                    res[k] = str(v).strip()
    except Exception:
        pass

try:
    with open("/proc/uptime", encoding="utf-8") as f:
        res["uptimeSeconds"] = str(int(float(f.read().split()[0])))
except Exception:
    pass
res["rebootRequired"] = "1" if os.path.exists("/var/run/reboot-required") else "0"

if not res.get("serverIp") or not res.get("vpsCountryCode"):
    try:
        with urllib.request.urlopen("https://ipwho.is/", timeout=5) as resp:
            geo = json.loads(resp.read().decode("utf-8", errors="ignore"))
            if geo.get("ip"): res["serverIp"] = str(geo["ip"]).strip()
            if geo.get("country_code"): res["vpsCountryCode"] = str(geo["country_code"]).strip().upper()
    except Exception:
        pass

db_p = "/etc/x-ui/x-ui.db"
if os.path.exists(db_p):
    con = sqlite3.connect(db_p)
    cur = con.cursor()
    for k, v in cur.execute("SELECT key, value FROM settings WHERE key IN ('webBasePath', 'webPort') ORDER BY id ASC"):
        if k == "webBasePath" and v and not res.get("panel3xuiPath"):
            res["panel3xuiPath"] = str(v).strip("/")
        elif k == "webPort" and v and not res.get("panelPort"):
            res["panelPort"] = str(v).strip()

    tbls = {r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
    rows = cur.execute("SELECT port, remark, settings, stream_settings FROM inbounds WHERE protocol='vless' AND enable=1 ORDER BY id ASC").fetchall()
    seen_primary_vision = None
    try:
        fb_port_hint = int(str(res.get("fallbackVisionPort") or "8444").strip())
    except Exception:
        fb_port_hint = 8444
    for port, remark, s_raw, st_raw in rows:
        try:
            sj = json.loads(s_raw or "{}")
            st = json.loads(st_raw or "{}")
            net = str(st.get("network") or "tcp").lower()
            rs = st.get("realitySettings") or {}
            snames = rs.get("serverNames") or []
            p_num = int(port)
            is_fb = (str(remark or "").strip() == "shytokryto-fallback-vision") or (
                net not in ("xhttp", "splithttp")
                and (
                    (seen_primary_vision is not None and p_num != seen_primary_vision)
                    or (p_num == fb_port_hint and p_num != 443)
                )
            )
            if is_fb:
                res["sniFallbackEnabled"] = "1"
                res["fallbackVisionPort"] = str(port)
                if snames:
                    res["sniFallbackDomain"] = str(snames[0])
                continue
            if net in ("xhttp", "splithttp"):
                res["xhttpPort"] = str(port)
                xh = st.get("xhttpSettings") or st.get("splithttpSettings") or {}
                if xh.get("path"):
                    res["xhttpPath"] = str(xh["path"])
            else:
                if seen_primary_vision is None:
                    seen_primary_vision = p_num
                res["visionPort"] = str(port)
                res["serverPort"] = str(port)
            clients = sj.get("clients") or []
            if clients and clients[0].get("id") and not res.get("uuid"):
                res["uuid"] = str(clients[0]["id"])
            if snames and not res.get("serverName"):
                res["serverName"] = str(snames[0])
            sids = rs.get("shortIds") or []
            if sids and not res.get("shortId"):
                res["shortId"] = str(sids[0])
            priv = str(rs.get("privateKey") or "").strip()
            pub = str((rs.get("settings") or {}).get("publicKey") or "").strip()
            if not pub and priv:
                xbins = sorted(glob.glob("/usr/local/x-ui/bin/xray*"))
                if xbins:
                    out = subprocess.check_output([xbins[0], "x25519", "-i", priv], text=True, timeout=4)
                    m = re.search(r"(?:Public\s*key|Password):\s*(\S+)", out, re.I)
                    if m: pub = m.group(1).strip()
            if pub:
                res["publicKey"] = pub
            fp = str((rs.get("settings") or {}).get("fingerprint") or "").strip()
            if fp:
                res["fingerprint"] = fp
        except Exception:
            continue
    if not res.get("uuid") and "clients" in tbls:
        try:
            crow = cur.execute("SELECT uuid FROM clients WHERE enable=1 AND uuid IS NOT NULL AND uuid != '' ORDER BY id ASC LIMIT 1").fetchone()
            if crow and crow[0]:
                res["uuid"] = str(crow[0]).strip()
        except Exception:
            pass
    con.close()

caddy_p = "/etc/caddy/Caddyfile"
if not res.get("serverName") and os.path.exists(caddy_p):
    ctxt = open(caddy_p, encoding="utf-8", errors="ignore").read()
    cm = re.search(r"https://([^\s:]+):(?:8443|9443)", ctxt)
    if cm:
        res["serverName"] = cm.group(1).strip()

hy_p = "/etc/hysteria/config.yaml"
if os.path.exists(hy_p) and not res.get("hy2Password"):
    txt = open(hy_p, encoding="utf-8", errors="ignore").read()
    m = re.search(r'''password:\s*["']?([^\s"'#]+)["']?''', txt)
    if m:
        res["hy2Password"] = m.group(1).strip()

subgen_p = "/etc/shytokryto/subgen.json"
if not res.get("remoteSingBoxUrl") and os.path.exists(subgen_p) and res.get("serverName"):
    try:
        tok = json.loads(open(subgen_p, encoding="utf-8").read()).get("subToken", "")
        if tok:
            res["remoteSingBoxUrl"] = f"https://{res['serverName']}/sub-{tok}/sing-box.json"
    except Exception:
        pass

if res.get("uuid") and (not res.get("panel3xuiUsername") or not res.get("panel3xuiPassword")) and os.path.exists("/usr/local/x-ui/x-ui"):
    try:
        import secrets as _sec
        pu = res.get("panel3xuiUsername") or ("adm-" + _sec.token_hex(4))
        pp = res.get("panel3xuiPassword") or _sec.token_hex(12)
        sr = subprocess.run(["/usr/local/x-ui/x-ui", "setting", "-username", pu, "-password", pp], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if sr.returncode == 0:
            res["panel3xuiUsername"] = pu
            res["panel3xuiPassword"] = pp
            try:
                cur_exp = json.loads(open(exp_p, encoding="utf-8").read()) if os.path.exists(exp_p) else {}
                cur_exp.update({"panel3xuiUsername": pu, "panel3xuiPassword": pp})
                open(exp_p + ".tmp", "w", encoding="utf-8").write(json.dumps(cur_exp, indent=2, ensure_ascii=False) + "\n")
                os.chmod(exp_p + ".tmp", 0o600)
                os.replace(exp_p + ".tmp", exp_p)
            except Exception:
                pass
    except Exception:
        pass

"""# + "\n" + Self.telemetryPythonCollector + "\n" + #"""
_collect_telemetry(res, check_remote_releases=True)
print(json.dumps(res))
"""#
            let b64 = Data(remotePy.utf8).base64EncodedString()
            let (rc, out, errOut) = self.runSsh(config: cfgSnapshot, timeout: 12, remoteCmd: "echo '\(b64)' | base64 -d | python3", retryOnTimeout: true)
            DispatchQueue.main.async {
                self.isSyncingKeys = false
                guard rc == 0,
                      let start = out.firstIndex(of: "{"),
                      let data = String(out[start...]).data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String],
                      !obj.isEmpty else {
                    let errMsg = Self.friendlySshError(errOut, target: targetLabel, lang: appState.lang)
                    self.lastError = errMsg
                    self.statusNote = ""
                    completion?(false, errMsg)
                    return
                }

                let hasCoreKeys = !(obj["uuid"] ?? "").isEmpty && !(obj["publicKey"] ?? "").isEmpty
                if !hasCoreKeys {
                    let msg = L(
                        appState.lang,
                        "SSH подключён, но серверный стек shytokryto ещё не установлен (запусти vps/setup-vps.sh на сервере).",
                        "SSH connected, but shytokryto server stack is not installed yet (run vps/setup-vps.sh on the server).")
                    self.lastError = msg
                    self.statusNote = ""
                    completion?(false, msg)
                    return
                }

                if let upStr = obj["uptimeSeconds"], let up = Int(upStr) {
                    self.vpsUptimeSeconds = up
                    self.vpsUptimeFetchedAt = Date().timeIntervalSince1970
                }
                self.vpsRebootRequired = (obj["rebootRequired"] == "1")
                self.persistUptimeState()

                var updated = 0
                func apply(_ key: String, to kp: WritableKeyPath<ShytokrytoConfig, String>) {
                    if let val = obj[key], !val.isEmpty, configStore.config[keyPath: kp] != val {
                        configStore.config[keyPath: kp] = val
                        updated += 1
                    }
                }
                apply("serverIp", to: \.serverIp)
                apply("visionPort", to: \.visionPort)
                apply("serverPort", to: \.serverPort)
                apply("xhttpPort", to: \.xhttpPort)
                apply("panelPort", to: \.panelPort)
                apply("serverName", to: \.serverName)
                apply("vpsCountryCode", to: \.vpsCountryCode)
                apply("uuid", to: \.uuid)
                apply("publicKey", to: \.publicKey)
                apply("shortId", to: \.shortId)
                apply("xhttpPath", to: \.xhttpPath)
                apply("fingerprint", to: \.fingerprint)
                apply("hy2Password", to: \.hy2Password)
                apply("panel3xuiPath", to: \.panel3xuiPath)
                apply("panel3xuiUsername", to: \.panel3xuiUsername)
                apply("panel3xuiPassword", to: \.panel3xuiPassword)
                apply("remoteSingBoxUrl", to: \.remoteSingBoxUrl)
                if obj["sniFallbackEnabled"] == "1" {
                    if !configStore.config.sniFallbackEnabled {
                        configStore.config.sniFallbackEnabled = true
                        updated += 1
                    }
                    apply("fallbackVisionPort", to: \.fallbackVisionPort)
                    apply("sniFallbackDomain", to: \.sniFallbackDomain)
                } else {
                    if configStore.config.sniFallbackEnabled {
                        configStore.config.sniFallbackEnabled = false
                        updated += 1
                    } else {
                        configStore.config.sniFallbackEnabled = false
                    }
                }

                // Preserve configured/default Vision 443/tcp transport; only use xhttp when visionPort is absent
                if (obj["visionPort"] ?? "").isEmpty && !(obj["xhttpPort"] ?? "").isEmpty {
                    configStore.config.transport = "xhttp"
                }

                let pulledSni = configStore.config.serverName.trimmingCharacters(in: .whitespacesAndNewlines)
                if Self.isForeignOrMissingSni(pulledSni, serverIp: configStore.config.serverIp) {
                    configStore.config.selfSniEnabled = false
                    if !pulledSni.isEmpty {
                        configStore.config.foreignSniDomain = pulledSni
                    }
                } else if !pulledSni.isEmpty {
                    configStore.config.selfSniEnabled = true
                    configStore.config.savedCustomSniDomain = pulledSni
                }

                self.ensureSshConfigAlias(configStore: configStore)
                configStore.save()
                self.parseAndPersistTelemetry(from: obj, config: configStore.config)
                let modeChanged = configStore.reconcileRoutingMode()
                self.pushSubgenStateToVPS(configStore: configStore, appState: nil)

                let cc = configStore.config.vpsCountryCode.isEmpty ? "DE" : configStore.config.vpsCountryCode.uppercased()
                let onboardMsg = L(
                    appState.lang,
                    "Сервер подключён (\(cc)) · ключи Vision, XHTTP и Hysteria2 загружены",
                    "Server connected (\(cc)) · Vision, XHTTP & Hysteria2 keys loaded")

                if updated > 0 || modeChanged {
                    self.statusNote = L(appState.lang, "Синхронизировано с VPS: обновлено \(updated) параметров.", "Synced from VPS: \(updated) fields updated.")
                    appState.autoApplyConfigToCore()
                } else {
                    self.statusNote = L(appState.lang, "Параметры, ключи и аптайм обновлены.", "Parameters, keys & uptime synced.")
                }
                if completion != nil {
                    completion?(true, onboardMsg)
                } else {
                    appState.showToast(self.statusNote)
                }
            }
        }
    }

    /// Inspects a VPS over SSH before offering any setup action:
    ///   - `.cleanServer`: nothing from `shytokryto` installed yet -> offer "Install Stack"
    ///   - `.needsRepair`: stack present, but a service is stopped, keys are incomplete, or SNI domain differs -> offer "Repair Server"
    ///   - `.healthy`: stack present & all services running (keys imported automatically) -> no extra install/repair button needed!
    func inspectVpsForSetup(
        customDomain: String,
        configStore: ConfigStore,
        appState: AppState,
        completion: @escaping (VPSInspectionState) -> Void
    ) {
        guard !isSyncingKeys, !isProvisioningVPS, !isRebootingVPS else { return }
        let cfgSnapshot = configStore.config
        let targetLabel = resolvedSshTarget(config: cfgSnapshot)
        guard !targetLabel.isEmpty else {
            let msg = L(appState.lang, "Укажи SSH-адрес сервера", "Enter server SSH address")
            completion(.unreachable(msg))
            return
        }

        let cleanDesiredDom = customDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))

        isSyncingKeys = true
        lastError = nil
        statusNote = L(appState.lang, "Проверяю сервер \(targetLabel) по SSH…", "Inspecting \(targetLabel) over SSH…")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let probePy = #"""
import glob, json, os, re, shutil, sqlite3, subprocess, urllib.request

res = {
    "hasApt": "1" if shutil.which("apt-get") else "0",
    "osName": "Linux",
    "hasExport": "1" if os.path.exists("/root/shytokryto-server-export.json") else "0",
    "hasXuiDb": "1" if os.path.exists("/etc/x-ui/x-ui.db") else "0",
}

if os.path.exists("/etc/os-release"):
    for ln in open("/etc/os-release", encoding="utf-8", errors="ignore"):
        if ln.startswith("PRETTY_NAME="):
            res["osName"] = ln.split("=", 1)[1].strip().strip('"')
            break

def svc_state(name):
    try:
        r = subprocess.run(["systemctl", "is-active", name], text=True, capture_output=True, timeout=3)
        return r.stdout.strip()
    except Exception:
        return "unknown"

res["svc_xui"] = svc_state("x-ui")
res["svc_caddy"] = svc_state("caddy")
res["svc_hy2"] = svc_state("hysteria-server")
res["svc_subgen"] = svc_state("shytokryto-subgen.timer")

exp_p = "/root/shytokryto-server-export.json"
if os.path.exists(exp_p):
    try:
        for k, v in json.load(open(exp_p, encoding="utf-8")).items():
            if v is not None and str(v).strip():
                res[k] = str(v).strip()
    except Exception:
        pass

try:
    res["uptimeSeconds"] = str(int(float(open("/proc/uptime", encoding="utf-8").read().split()[0])))
except Exception:
    pass
res["rebootRequired"] = "1" if os.path.exists("/var/run/reboot-required") else "0"

if not res.get("serverIp") or not res.get("vpsCountryCode"):
    try:
        with urllib.request.urlopen("https://ipwho.is/", timeout=4) as resp:
            geo = json.loads(resp.read().decode("utf-8", errors="ignore"))
            if geo.get("ip"): res["serverIp"] = str(geo["ip"]).strip()
            if geo.get("country_code"): res["vpsCountryCode"] = str(geo["country_code"]).strip().upper()
    except Exception:
        pass

db_p = "/etc/x-ui/x-ui.db"
if os.path.exists(db_p):
    try:
        con = sqlite3.connect(db_p)
        cur = con.cursor()
        for k, v in cur.execute("SELECT key, value FROM settings WHERE key IN ('webBasePath', 'webPort') ORDER BY id ASC"):
            if k == "webBasePath" and v and not res.get("panel3xuiPath"):
                res["panel3xuiPath"] = str(v).strip("/")
            elif k == "webPort" and v and not res.get("panelPort"):
                res["panelPort"] = str(v).strip()
        tbls = {r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
        rows = cur.execute("SELECT port, remark, settings, stream_settings FROM inbounds WHERE protocol='vless' AND enable=1 ORDER BY id ASC").fetchall()
        res["vlessCount"] = str(len(rows))
        seen_primary_vision = None
        try:
            fb_port_hint = int(str(res.get("fallbackVisionPort") or "8444").strip())
        except Exception:
            fb_port_hint = 8444
        for port, remark, s_raw, st_raw in rows:
            sj = json.loads(s_raw or "{}")
            st = json.loads(st_raw or "{}")
            net = str(st.get("network") or "tcp").lower()
            rs = st.get("realitySettings") or {}
            snames = rs.get("serverNames") or []
            p_num = int(port)
            is_fb = (str(remark or "").strip() == "shytokryto-fallback-vision") or (
                net not in ("xhttp", "splithttp")
                and (
                    (seen_primary_vision is not None and p_num != seen_primary_vision)
                    or (p_num == fb_port_hint and p_num != 443)
                )
            )
            if is_fb:
                res["sniFallbackEnabled"] = "1"
                res["fallbackVisionPort"] = str(port)
                if snames:
                    res["sniFallbackDomain"] = str(snames[0])
                continue
            if net in ("xhttp", "splithttp"):
                res["xhttpPort"] = str(port)
                xh = st.get("xhttpSettings") or st.get("splithttpSettings") or {}
                if xh.get("path"):
                    res["xhttpPath"] = str(xh["path"])
            else:
                if seen_primary_vision is None:
                    seen_primary_vision = p_num
                res["visionPort"] = str(port)
                res["serverPort"] = str(port)
            clients = sj.get("clients") or []
            if clients and clients[0].get("id") and not res.get("uuid"):
                res["uuid"] = str(clients[0]["id"])
            if snames and not res.get("serverName"):
                res["serverName"] = str(snames[0])
            sids = rs.get("shortIds") or []
            if sids and not res.get("shortId"):
                res["shortId"] = str(sids[0])
            priv = str(rs.get("privateKey") or "").strip()
            pub = str((rs.get("settings") or {}).get("publicKey") or "").strip()
            if not pub and priv:
                xbins = sorted(glob.glob("/usr/local/x-ui/bin/xray*"))
                if xbins:
                    out = subprocess.check_output([xbins[0], "x25519", "-i", priv], text=True, timeout=4)
                    m = re.search(r"(?:Public\s*key|Password):\s*(\S+)", out, re.I)
                    if m: pub = m.group(1).strip()
            if pub:
                res["publicKey"] = pub
            fp = str((rs.get("settings") or {}).get("fingerprint") or "").strip()
            if fp:
                res["fingerprint"] = fp
        if not res.get("uuid") and "clients" in tbls:
            try:
                crow = cur.execute("SELECT uuid FROM clients WHERE enable=1 AND uuid IS NOT NULL AND uuid != '' ORDER BY id ASC LIMIT 1").fetchone()
                if crow and crow[0]:
                    res["uuid"] = str(crow[0]).strip()
            except Exception:
                pass
        con.close()
    except Exception:
        pass

hy_p = "/etc/hysteria/config.yaml"
if os.path.exists(hy_p) and not res.get("hy2Password"):
    txt = open(hy_p, encoding="utf-8", errors="ignore").read()
    m = re.search(r'''password:\s*["']?([^\s"'#]+)["']?''', txt)
    if m:
        res["hy2Password"] = m.group(1).strip()

subgen_p = "/etc/shytokryto/subgen.json"
if not res.get("remoteSingBoxUrl") and os.path.exists(subgen_p) and res.get("serverName"):
    try:
        tok = json.loads(open(subgen_p, encoding="utf-8").read()).get("subToken", "")
        if tok:
            res["remoteSingBoxUrl"] = f"https://{res['serverName']}/sub-{tok}/sing-box.json"
    except Exception:
        pass

print(json.dumps(res))
"""#
            let b64 = Data(probePy.utf8).base64EncodedString()
            let (rc, out, errOut) = self.runSsh(config: cfgSnapshot, timeout: 8, remoteCmd: "echo '\(b64)' | base64 -d | python3", retryOnTimeout: true)
            DispatchQueue.main.async {
                self.isSyncingKeys = false
                self.statusNote = ""
                guard rc == 0,
                      let start = out.firstIndex(of: "{"),
                      let data = String(out[start...]).data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String],
                      !obj.isEmpty else {
                    let errMsg = Self.friendlySshError(errOut, target: targetLabel, lang: appState.lang)
                    self.lastError = errMsg
                    completion(.unreachable(errMsg))
                    return
                }

                let hasInstalledArtifacts = (obj["hasExport"] == "1") || (obj["hasXuiDb"] == "1" && Int(obj["vlessCount"] ?? "0") ?? 0 > 0)
                let osName = obj["osName"] ?? "Linux"
                let cc = (obj["vpsCountryCode"] ?? "").isEmpty ? "VPS" : (obj["vpsCountryCode"] ?? "VPS")

                if !hasInstalledArtifacts {
                    if obj["hasApt"] != "1" {
                        let msg = L(
                            appState.lang,
                            "На сервере обнаружена неподдерживаемая ОС (\(osName)). Нужна Ubuntu 22.04/24.04 или Debian 12.",
                            "Unsupported server OS (\(osName)). Ubuntu 22.04/24.04 or Debian 12 is required.")
                        completion(.unreachable(msg))
                        return
                    }
                    let msg = L(
                        appState.lang,
                        "SSH подключён (\(osName) · \(cc)) · стек shytokryto ещё не установлен. Нажми «Развернуть с нуля».",
                        "SSH connected (\(osName) · \(cc)) · clean server ready. Click Install Stack to set up.")
                    completion(.cleanServer(msg))
                    return
                }

                let srvDom = (obj["serverName"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let srvIp = (obj["serverIp"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let hasCoreKeys = !(obj["uuid"] ?? "").isEmpty
                    && !(obj["publicKey"] ?? "").isEmpty
                    && !(obj["visionPort"] ?? "").isEmpty
                    && !(obj["xhttpPort"] ?? "").isEmpty

                var issues: [String] = []
                if !hasCoreKeys {
                    issues.append(L(appState.lang, "неполные ключи/порты 3x-ui", "incomplete 3x-ui keys/inbounds"))
                }
                if obj["svc_xui"] != "active" {
                    issues.append("x-ui (\(obj["svc_xui"] ?? "stopped"))")
                }
                let serverUsesCustomSni = !Self.isForeignOrMissingSni(srvDom, serverIp: srvIp)
                if serverUsesCustomSni {
                    if obj["svc_caddy"] != "active" {
                        issues.append("caddy (\(obj["svc_caddy"] ?? "stopped"))")
                    }
                    if obj["svc_hy2"] != "active" || (obj["hy2Password"] ?? "").isEmpty {
                        issues.append("hysteria-server (\(obj["svc_hy2"] ?? "stopped"))")
                    }
                }
                let domainChanged = !cleanDesiredDom.isEmpty && cleanDesiredDom != srvDom.lowercased()
                if domainChanged {
                    issues.append(
                        L(
                            appState.lang,
                            "домен на сервере \(srvDom.isEmpty ? "—" : srvDom) → применить \(cleanDesiredDom)",
                            "server domain is \(srvDom.isEmpty ? "—" : srvDom) → apply \(cleanDesiredDom)")
                    )
                }

                // Import whatever valid keys & uptime exist right away
                if let upStr = obj["uptimeSeconds"], let up = Int(upStr) {
                    self.vpsUptimeSeconds = up
                    self.vpsUptimeFetchedAt = Date().timeIntervalSince1970
                }
                self.vpsRebootRequired = (obj["rebootRequired"] == "1")
                self.persistUptimeState()

                if issues.isEmpty {
                    var updated = 0
                    func apply(_ key: String, to kp: WritableKeyPath<ShytokrytoConfig, String>) {
                        if let val = obj[key], !val.isEmpty, configStore.config[keyPath: kp] != val {
                            configStore.config[keyPath: kp] = val
                            updated += 1
                        }
                    }
                    apply("serverIp", to: \.serverIp)
                    apply("visionPort", to: \.visionPort)
                    apply("serverPort", to: \.serverPort)
                    apply("xhttpPort", to: \.xhttpPort)
                    apply("panelPort", to: \.panelPort)
                    apply("serverName", to: \.serverName)
                    apply("vpsCountryCode", to: \.vpsCountryCode)
                    apply("uuid", to: \.uuid)
                    apply("publicKey", to: \.publicKey)
                    apply("shortId", to: \.shortId)
                    apply("xhttpPath", to: \.xhttpPath)
                    apply("fingerprint", to: \.fingerprint)
                    apply("hy2Password", to: \.hy2Password)
                    apply("panel3xuiPath", to: \.panel3xuiPath)
                    apply("panel3xuiUsername", to: \.panel3xuiUsername)
                    apply("panel3xuiPassword", to: \.panel3xuiPassword)
                    apply("remoteSingBoxUrl", to: \.remoteSingBoxUrl)
                    if obj["sniFallbackEnabled"] == "1" {
                        if !configStore.config.sniFallbackEnabled {
                            configStore.config.sniFallbackEnabled = true
                            updated += 1
                        }
                        apply("fallbackVisionPort", to: \.fallbackVisionPort)
                        apply("sniFallbackDomain", to: \.sniFallbackDomain)
                    } else {
                        if configStore.config.sniFallbackEnabled {
                            configStore.config.sniFallbackEnabled = false
                            updated += 1
                        } else {
                            configStore.config.sniFallbackEnabled = false
                        }
                    }
                    if (obj["visionPort"] ?? "").isEmpty && !(obj["xhttpPort"] ?? "").isEmpty {
                        if configStore.config.transport != "xhttp" {
                            configStore.config.transport = "xhttp"
                            updated += 1
                        }
                    }
                    let pulledSni = configStore.config.serverName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if Self.isForeignOrMissingSni(pulledSni, serverIp: configStore.config.serverIp) {
                        if configStore.config.selfSniEnabled {
                            configStore.config.selfSniEnabled = false
                            updated += 1
                        }
                        if !pulledSni.isEmpty && configStore.config.foreignSniDomain != pulledSni {
                            configStore.config.foreignSniDomain = pulledSni
                            updated += 1
                        }
                    } else if !pulledSni.isEmpty {
                        if !configStore.config.selfSniEnabled {
                            configStore.config.selfSniEnabled = true
                            updated += 1
                        }
                        if configStore.config.savedCustomSniDomain != pulledSni {
                            configStore.config.savedCustomSniDomain = pulledSni
                            updated += 1
                        }
                    }
                    self.ensureSshConfigAlias(configStore: configStore)
                    configStore.save()
                    let modeChanged = configStore.reconcileRoutingMode()
                    self.pushSubgenStateToVPS(configStore: configStore, appState: nil)
                    if updated > 0 || modeChanged {
                        appState.autoApplyConfigToCore()
                    }
                    let domBadge = srvDom.isEmpty ? srvIp : srvDom
                    let okMsg = L(
                        appState.lang,
                        "Сервер работает штатно (\(cc) · \(domBadge)) · все службы активны, ключи импортированы",
                        "Server healthy (\(cc) · \(domBadge)) · all services running & keys imported")
                    completion(.healthy(okMsg))
                } else {
                    let warnMsg = L(
                        appState.lang,
                        "Стек найден, но требует внимания: \(issues.joined(separator: "; ")). Нажми «Починить сервер».",
                        "Stack detected, needs attention: \(issues.joined(separator: "; ")). Click Repair Server.")
                    completion(.needsRepair(warnMsg))
                }
            }
        }
    }

    private static let udSyncedSubgenHashKey = "shytokryto.lastSyncedSubgenSha256"

    private struct SubgenProfileSyncPayload: Encodable {
        let id: String
        let name: String
        let remoteSubToken: String
        let routingMode: String
        let enabledSubscriptionIds: [String]
        let enabledDirections: [String]
        let forbidDirectByDirection: [String: Bool]
        let autoFallback: Bool
        let vpnFallbackToVps: Bool
        let strictVpsIpLock: Bool
        let lanBypass: Bool
        let defaults: DefaultRoutesConfig
        let games: [GameEntry]
        let rules: [CustomRuleEntry]
    }

    private struct SubgenSubscriptionSyncPayload: Encodable {
        let id: String
        let name: String
        let url: String
        let enabled: Bool
    }

    private struct SubgenSyncPayload: Encodable {
        let clientInstanceId: String
        let serverKey: String
        let serverIp: String
        let visionPort: String
        let xhttpPort: String
        let xhttpPath: String
        let fingerprint: String
        let serverName: String
        let savedCustomSniDomain: String
        let uuid: String
        let publicKey: String
        let shortId: String
        let hy2Password: String
        let vpnSubUrl: String
        let subscriptions: [SubgenSubscriptionSyncPayload]
        let subUrlsById: [String: String]
        let routingMode: String
        let lanBypass: Bool
        let vpsCountryCode: String
        let secondaryCountryCode: String
        let enabledDirections: [String]
        let forbidDirectByDirection: [String: Bool]
        let defaults: DefaultRoutesConfig
        let games: [GameEntry]
        let rules: [CustomRuleEntry]
        let profiles: [SubgenProfileSyncPayload]
        let activeTokens: [String]
        let activeProfileId: String
        let subgenScript: String
        let rulesSyncScript: String
        let sysctlConf: String
        let seedNodesRaw: String
        let perSubCaches: [String: String]
        let compiledSrsBase64: [String: String]
        let selfSniEnabled: Bool
        let foreignSniDomain: String
        let sniFallbackEnabled: Bool
        let sniFallbackDomain: String
        let fallbackVisionPort: String
    }

    private func buildSubgenSyncData(config cfg: ShytokrytoConfig) -> (data: Data, sha256: String)? {
        guard cfg.hasConfiguredVps, !resolvedSshTarget(config: cfg).isEmpty else { return nil }
        let localScriptCandidates: [String] = [
            Bundle.main.url(forResource: "subgen", withExtension: "py")?.path,
            !WORK_DIR_PATH.isEmpty ? (WORK_DIR_PATH + "/vps/shytokryto-subgen.py") : nil,
            SecretsVault.supportDirUrl.appendingPathComponent("subgen.py").path
        ].compactMap { $0 }
        let localScript = localScriptCandidates.lazy.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }.first ?? ""

        let localRulesSyncCandidates: [String] = [
            Bundle.main.url(forResource: "rules_sync", withExtension: "py")?.path,
            !WORK_DIR_PATH.isEmpty ? (WORK_DIR_PATH + "/cli/rules_sync.py") : nil,
            SecretsVault.supportDirUrl.appendingPathComponent("rules_sync.py").path
        ].compactMap { $0 }
        let localRulesSync = localRulesSyncCandidates.lazy.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }.first ?? ""

        let localSysctlCandidates: [String] = [
            Bundle.main.url(forResource: "99-shytokryto", withExtension: "conf")?.path,
            !WORK_DIR_PATH.isEmpty ? (WORK_DIR_PATH + "/vps/99-shytokryto.conf") : nil,
            SecretsVault.supportDirUrl.appendingPathComponent("99-shytokryto.conf").path
        ].compactMap { $0 }
        let localSysctl = localSysctlCandidates.lazy.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }.first ?? ""
        let cachePath = SecretsVault.supportDirUrl.appendingPathComponent("provider_cache.json").path
        let seedNodesRaw = (try? String(contentsOfFile: cachePath, encoding: .utf8)) ?? ""
        var perSubCaches: [String: String] = [:]
        if let files = try? FileManager.default.contentsOfDirectory(at: SecretsVault.supportDirUrl, includingPropertiesForKeys: nil) {
            for f in files where f.lastPathComponent.hasPrefix("provider_cache_") && f.pathExtension == "json" {
                if let raw = try? String(contentsOf: f, encoding: .utf8), !raw.isEmpty {
                    perSubCaches[f.lastPathComponent] = raw
                }
            }
        }
        var compiledSrsBase64: [String: String] = [:]
        let localRulesDir = SecretsVault.supportDirUrl.appendingPathComponent("rules", isDirectory: true)
        if let rfiles = try? FileManager.default.contentsOfDirectory(at: localRulesDir, includingPropertiesForKeys: nil) {
            for rf in rfiles where rf.pathExtension == "srs" || rf.pathExtension == "mrs" {
                if let rdata = try? Data(contentsOf: rf), !rdata.isEmpty {
                    compiledSrsBase64[rf.lastPathComponent] = rdata.base64EncodedString()
                }
            }
        }

        let syncProfiles: [SubgenProfileSyncPayload] = cfg.profiles.compactMap { prof in
            let mode = cfg.effectiveRoutingMode(for: prof.routingMode, profileId: prof.id)
            guard mode.usesVps || cfg.hasValidVpnUrlFormat(for: prof.id) else { return nil }
            let tok = prof.remoteSubToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tok.isEmpty else { return nil }
            return SubgenProfileSyncPayload(
                id: prof.id.uuidString,
                name: prof.name,
                remoteSubToken: tok,
                routingMode: mode.rawValue,
                enabledSubscriptionIds: prof.enabledSubscriptionIds.map(\.uuidString),
                enabledDirections: prof.enabledDirections,
                forbidDirectByDirection: prof.forbidDirectByDirection,
                autoFallback: prof.autoFallback,
                vpnFallbackToVps: prof.vpnFallbackToVps,
                strictVpsIpLock: prof.strictVpsIpLock,
                lanBypass: prof.lanBypass,
                defaults: prof.defaults,
                games: prof.games,
                rules: prof.rules
            )
        }
        var tokens = syncProfiles.map(\.remoteSubToken)
        if cfg.routingMode.usesVps,
           let legacyTok = Self.extractSubToken(from: cfg.remoteSingBoxUrl),
           !tokens.contains(legacyTok) {
            tokens.append(legacyTok)
        }

        let syncSubscriptions = cfg.subscriptions.map {
            SubgenSubscriptionSyncPayload(
                id: $0.id.uuidString,
                name: $0.name,
                url: $0.url,
                enabled: $0.enabled
            )
        }
        let syncSubUrlsById = Dictionary(uniqueKeysWithValues: cfg.subscriptions.compactMap { sub -> (String, String)? in
            let u = sub.url.trimmingCharacters(in: .whitespacesAndNewlines)
            return u.isEmpty ? nil : (sub.id.uuidString, u)
        })

        let payload = SubgenSyncPayload(
            clientInstanceId: SecretsVault.clientInstanceId(),
            serverKey: resolvedSshTarget(config: cfg),
            serverIp: cfg.serverIp,
            visionPort: cfg.visionPort,
            xhttpPort: cfg.xhttpPort,
            xhttpPath: cfg.xhttpPath,
            fingerprint: cfg.fingerprint,
            serverName: cfg.serverName,
            savedCustomSniDomain: cfg.savedCustomSniDomain,
            uuid: cfg.uuid,
            publicKey: cfg.publicKey,
            shortId: cfg.shortId,
            hy2Password: cfg.hy2Password,
            vpnSubUrl: cfg.vpnSubUrl,
            subscriptions: syncSubscriptions,
            subUrlsById: syncSubUrlsById,
            routingMode: cfg.routingMode.rawValue,
            lanBypass: cfg.lanBypass,
            vpsCountryCode: cfg.vpsCountryCode,
            secondaryCountryCode: cfg.normalizedSecondaryCountryCode,
            enabledDirections: cfg.activeProfile.enabledDirections,
            forbidDirectByDirection: cfg.activeProfile.forbidDirectByDirection,
            defaults: cfg.defaults,
            games: cfg.games,
            rules: cfg.rules,
            profiles: syncProfiles,
            activeTokens: Array(Set(tokens)).sorted(),
            activeProfileId: cfg.activeProfile.id.uuidString,
            subgenScript: localScript,
            rulesSyncScript: localRulesSync,
            sysctlConf: localSysctl,
            seedNodesRaw: seedNodesRaw,
            perSubCaches: perSubCaches,
            compiledSrsBase64: compiledSrsBase64,
            selfSniEnabled: cfg.selfSniEnabled,
            foreignSniDomain: cfg.foreignSniDomain,
            sniFallbackEnabled: cfg.sniFallbackEnabled,
            sniFallbackDomain: cfg.sniFallbackDomain,
            fallbackVisionPort: cfg.fallbackVisionPort
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        guard let jsonData = try? enc.encode(payload) else { return nil }
        let digest = SHA256.hash(data: jsonData).map { String(format: "%02x", $0) }.joined()
        return (jsonData, digest)
    }

    private static func extractSubToken(from remoteUrl: String) -> String? {
        guard let range = remoteUrl.range(of: #"/sub-([A-Za-z0-9_-]+)/"#, options: .regularExpression) else { return nil }
        let chunk = String(remoteUrl[range]).dropFirst(5).dropLast(1)
        return chunk.isEmpty ? nil : String(chunk)
    }

    /// Runs once on startup if local `subgen.py`, `99-shytokryto.conf`, or mobile state changed since last VPS sync.
    func autoSyncSubgenIfOutdated(configStore: ConfigStore) {
        guard SecretsVault.sandboxRootUrl == nil else { return }
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.autoSyncSubgenIfOutdated(configStore: configStore)
            }
            return
        }
        guard !isSyncingRemoteSub else { return }
        let cfg = configStore.config
        guard cfg.hasConfiguredVps else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self,
                  let built = self.buildSubgenSyncData(config: cfg) else { return }
            let lastHash = UserDefaults.standard.string(forKey: Self.udSyncedSubgenHashKey) ?? ""
            if built.sha256 != lastHash {
                self.pushSubgenStateToVPS(configStore: configStore, appState: nil)
            }
        }
    }

    /// Pushes subscriptions, multi-profile routing configs, `subgen.py`, and `99-shytokryto.conf`
    /// to the active VPS so mobile/TV Remote Profiles (`sing-box` & `mihomo`) stay in lockstep automatically.
    func pushSubgenStateToVPS(configStore: ConfigStore, appState: AppState? = nil, completion: ((Bool) -> Void)? = nil) {
        guard SecretsVault.sandboxRootUrl == nil else {
            completion?(false)
            return
        }
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.pushSubgenStateToVPS(configStore: configStore, appState: appState, completion: completion)
            }
            return
        }
        if isSyncingRemoteSub {
            pendingResyncConfigStore = configStore
            if let st = appState {
                pendingResyncAppState = st
            }
            if let cb = completion {
                pendingResyncCompletions.append(cb)
            }
            return
        }
        let cfg = configStore.config
        guard cfg.hasConfiguredVps else {
            completion?(false)
            return
        }

        isSyncingRemoteSub = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }

            func drainPendingResync() {
                if let nextStore = self.pendingResyncConfigStore {
                    let nextApp = self.pendingResyncAppState
                    let nextCompletions = self.pendingResyncCompletions
                    self.pendingResyncConfigStore = nil
                    self.pendingResyncAppState = nil
                    self.pendingResyncCompletions.removeAll()
                    self.pushSubgenStateToVPS(configStore: nextStore, appState: nextApp) { ok in
                        for cb in nextCompletions { cb(ok) }
                    }
                }
            }

            guard let built = self.buildSubgenSyncData(config: cfg) else {
                DispatchQueue.main.async {
                    self.isSyncingRemoteSub = false
                    completion?(false)
                    drainPendingResync()
                }
                return
            }
            let jsonData = built.data
            let targetHash = built.sha256

            let remoteCmd = #"""
/usr/bin/python3 -c '
import base64, glob, json, os, re, shutil, subprocess, sys
d = json.loads(sys.stdin.read())
d.pop("serverKey", None)
client_instance_id = "".join(c for c in str(d.pop("clientInstanceId", "") or "").lower() if c.isalnum() or c in "_-")
scr = d.pop("subgenScript", "")
rscr = d.pop("rulesSyncScript", "")
sys_c = d.pop("sysctlConf", "")
seed_raw = d.pop("seedNodesRaw", "")
per_sub_caches = d.pop("perSubCaches", {}) or {}
compiled_srs_b64 = d.pop("compiledSrsBase64", {}) or {}
profiles = d.pop("profiles", []) or []
active_tokens = set(d.pop("activeTokens", []) or [])
active_profile_id = str(d.pop("activeProfileId", "") or "")
os.makedirs("/etc/shytokryto", exist_ok=True)
sshd_dir = "/etc/ssh/sshd_config.d"
old_sshd = os.path.join(sshd_dir, "99-shytokryto.conf")
new_sshd = os.path.join(sshd_dir, "00-shytokryto.conf")
if os.path.exists(old_sshd) and os.path.exists("/root/.ssh/authorized_keys") and os.path.getsize("/root/.ssh/authorized_keys") > 0:
    try:
        old_raw = open(old_sshd, encoding="utf-8", errors="ignore").read()
        had_new = os.path.exists(new_sshd)
        prev_new = open(new_sshd, encoding="utf-8", errors="ignore").read() if had_new else ""
        if not had_new:
            open(new_sshd + ".tmp", "w", encoding="utf-8").write(old_raw)
            os.chmod(new_sshd + ".tmp", 0o644)
            os.replace(new_sshd + ".tmp", new_sshd)
        os.unlink(old_sshd)
        os.makedirs("/run/sshd", exist_ok=True)
        if subprocess.run(["sshd", "-t"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
            subprocess.run(["systemctl", "reload", "ssh"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            subprocess.run(["systemctl", "reload", "sshd"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        else:
            open(old_sshd, "w", encoding="utf-8").write(old_raw)
            if not had_new and os.path.exists(new_sshd):
                os.unlink(new_sshd)
            elif had_new:
                open(new_sshd, "w", encoding="utf-8").write(prev_new)
    except Exception:
        pass
if seed_raw:
    try:
        arr = json.loads(seed_raw)
        if isinstance(arr, list) and arr:
            cp = "/etc/shytokryto/provider_cache.json"
            open(cp + ".tmp", "w", encoding="utf-8").write(json.dumps(arr, ensure_ascii=False))
            os.chmod(cp + ".tmp", 0o600)
            os.replace(cp + ".tmp", cp)
    except Exception:
        pass
for cname, craw in per_sub_caches.items():
    safe_n = "".join(c for c in str(cname) if c.isalnum() or c in "._-")
    if safe_n.startswith("provider_cache_") and safe_n.endswith(".json") and craw:
        try:
            cp_s = os.path.join("/etc/shytokryto", safe_n)
            open(cp_s + ".tmp", "w", encoding="utf-8").write(str(craw))
            os.chmod(cp_s + ".tmp", 0o600)
            os.replace(cp_s + ".tmp", cp_s)
        except Exception:
            pass
sp = "/usr/local/bin/shytokryto-subgen.py"
if scr and (not os.path.exists(sp) or open(sp, "r", encoding="utf-8", errors="ignore").read() != scr):
    if os.path.exists(sp) and not os.path.exists(sp + ".shytokryto.bak"):
        shutil.copy2(sp, sp + ".shytokryto.bak")
    tmp = sp + ".tmp"
    open(tmp, "w", encoding="utf-8").write(scr)
    os.chmod(tmp, 0o755)
    os.replace(tmp, sp)
rsp = "/usr/local/bin/shytokryto-rules-sync.py"
if rscr and (not os.path.exists(rsp) or open(rsp, "r", encoding="utf-8", errors="ignore").read() != rscr):
    tmp_r = rsp + ".tmp"
    open(tmp_r, "w", encoding="utf-8").write(rscr)
    os.chmod(tmp_r, 0o755)
    os.replace(tmp_r, rsp)
sc = "/etc/sysctl.d/99-shytokryto.conf"
if sys_c and os.path.isdir("/etc/sysctl.d"):
    try:
        mem_raw = open("/proc/meminfo", "r", encoding="utf-8", errors="ignore").read()
        mem_m = re.search(r"(?m)^MemTotal:\s*(\d+)\s+kB", mem_raw)
        if mem_m and (int(mem_m.group(1)) // 1024) < 900:
            sys_c = sys_c.replace("16777216", "4194304")
    except Exception:
        pass
    old_sc = open(sc, "r", encoding="utf-8", errors="ignore").read() if os.path.exists(sc) else ""
    if old_sc != sys_c:
        if os.path.exists(sc) and not os.path.exists(sc + ".shytokryto.bak"):
            shutil.copy2(sc, sc + ".shytokryto.bak")
        open(sc, "w", encoding="utf-8").write(sys_c)
        subprocess.run(["sysctl", "--system"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
caddy_f = "/etc/caddy/Caddyfile"
if os.path.exists(caddy_f):
    try:
        craw = open(caddy_f, "r", encoding="utf-8", errors="ignore").read()
        new_craw = craw
        new_craw = re.sub(
            r"(?m)^(http://[^\s{]+\s*\{\n)(?!\s*header -Server\b)(\t+redir )",
            r"\1\theader -Server\n\2",
            new_craw,
            count=1,
        )
        if "|Meta)" in new_craw:
            new_craw = new_craw.replace("|Meta)", ")")
        for _old_pui in ("profile-update-interval \"1\"", "profile-update-interval \"24\""):
            if _old_pui in new_craw:
                new_craw = new_craw.replace(_old_pui, "profile-update-interval \"3\"")
        if "profile-update-interval" not in new_craw and "\t@subjson path /sub-*/*.json" in new_craw:
            if "@sub path" not in new_craw:
                sub_hdrs = (
                    "\t@sub path /sub-*/*\n"
                    "\theader @sub X-Robots-Tag \"noindex, nofollow\"\n"
                    "\theader @sub profile-update-interval \"3\"\n"
                    "\theader @sub profile-title \"shytokryto\"\n"
                    "\t@subjson path /sub-*/*.json"
                )
            else:
                sub_hdrs = (
                    "\theader @sub X-Robots-Tag \"noindex, nofollow\"\n"
                    "\theader @sub profile-update-interval \"3\"\n"
                    "\theader @sub profile-title \"shytokryto\"\n"
                    "\t@subjson path /sub-*/*.json"
                )
            new_craw = new_craw.replace("\t@subjson path /sub-*/*.json", sub_hdrs, 1)
        old_ios_matcher = (
            "\t@sb_ios {\n"
            "\t\tpath_regexp sbios ^(/sub-[A-Za-z0-9_-]+)/(?:sing-box\\.json|mihomo\\.yaml)$\n"
            "\t\theader_regexp User-Agent (?i)\\bSFI\\b\n"
            "\t\tfile {re.sbios.1}/sing-box-ios.json\n"
            "\t}\n"
            "\trewrite @sb_ios {re.sbios.1}/sing-box-ios.json\n"
        )
        ios_matcher_def = (
            "\t@sb_ios {\n"
            "\t\tpath_regexp sbios ^(/sub-[A-Za-z0-9_-]+)/(?:sing-box(?:-ios)?\\.json|mihomo(?:-ios)?\\.yaml)$\n"
            "\t\theader_regexp User-Agent (?i)\\b(?:SFI|SFT)\\b\n"
            "\t}\n"
        )
        mh_ios_matcher_def = (
            "\t@mh_ios {\n"
            "\t\tpath_regexp mhios ^(/sub-[A-Za-z0-9_-]+)/(?:mihomo(?:-ios)?\\.yaml|sing-box(?:-ios)?\\.json)$\n"
            "\t\theader_regexp User-Agent (?i)(?:Rabbit-?Hole/(?:iOS|iPadOS)|Rabbit-?Hole[^\\r\\n]*(?:iPhone|iPad|iOS|iPadOS|CFNetwork|Darwin)|Everywhere[^\\r\\n]*(?:iPhone|iPad|iOS)|ClashMi/[^\\s]+\\s+platform/ios|(?:Clash|Mihomo)[^\\r\\n]*(?:iPhone|iPad|platform/ios|\\biOS\\b))\n"
            "\t}\n"
        )
        sb_ios_route_blk = (
            "\t\troute @sb_ios {\n"
            "\t\t\ttry_files {re.sbios.1}/sing-box-ios.json {re.sbios.1}/sing-box.json\n"
            "\t\t}\n"
        )
        mh_ios_route_blk = (
            "\t\troute @mh_ios {\n"
            "\t\t\ttry_files {re.mhios.1}/mihomo-ios.yaml {re.mhios.1}/mihomo.yaml\n"
            "\t\t}\n"
        )
        old_ios_route = (
            "\troute @sb_ios {\n"
            "\t\ttry_files {re.sbios.1}/sing-box-ios.json {re.sbios.1}/sing-box.json\n"
            "\t}\n"
        )
        ios_matcher = ios_matcher_def + mh_ios_matcher_def + old_ios_route
        if old_ios_matcher in new_craw:
            new_craw = new_craw.replace(old_ios_matcher, ios_matcher, 1)
        if "@sb_ua_wrong" not in new_craw and "\troot * /var/www/shytokryto" in new_craw:
            ua_block = (
                ios_matcher
                + "\t@sb_ua_wrong {\n"
                + "\t\tpath_regexp sbpath ^(/sub-[A-Za-z0-9_-]+)/mihomo(?:-ios)?\\.yaml$\n"
                + "\t\theader_regexp User-Agent (?i)(sing-box|SFI|SFA|SFM|SFT)\n"
                + "\t}\n"
                + "\trewrite @sb_ua_wrong {re.sbpath.1}/sing-box.json\n"
                + "\t@mh_ua_wrong {\n"
                + "\t\tpath_regexp mhpath ^(/sub-[A-Za-z0-9_-]+)/sing-box(?:-ios)?\\.json$\n"
                + "\t\theader_regexp User-Agent (?i)(Clash|Mihomo|Rabbit-?Hole|FlClash)\n"
                + "\t}\n"
                + "\trewrite @mh_ua_wrong {re.mhpath.1}/mihomo.yaml\n"
                + "\troot * /var/www/shytokryto"
            )
            new_craw = new_craw.replace("\troot * /var/www/shytokryto", ua_block, 1)
        elif "@sb_ios" not in new_craw and "\t@sb_ua_wrong {" in new_craw:
            new_craw = new_craw.replace("\t@sb_ua_wrong {", ios_matcher + "\t@sb_ua_wrong {", 1)
        if "@mh_ios" not in new_craw and "\t@sb_ua_wrong {" in new_craw:
            new_craw = new_craw.replace("\t@sb_ua_wrong {", mh_ios_matcher_def + "\t@sb_ua_wrong {", 1)
        for old_rx, new_rx in (
            ("header_regexp User-Agent (?i)\\bSFI\\b", "header_regexp User-Agent (?i)\\b(?:SFI|SFT)\\b"),
            ("path_regexp sbios ^(/sub-[A-Za-z0-9_-]+)/(?:sing-box\\.json|mihomo\\.yaml)$", "path_regexp sbios ^(/sub-[A-Za-z0-9_-]+)/(?:sing-box(?:-ios)?\\.json|mihomo(?:-ios)?\\.yaml)$"),
            ("path_regexp mhios ^(/sub-[A-Za-z0-9_-]+)/(?:mihomo\\.yaml|sing-box\\.json)$", "path_regexp mhios ^(/sub-[A-Za-z0-9_-]+)/(?:mihomo(?:-ios)?\\.yaml|sing-box(?:-ios)?\\.json)$"),
            ("path_regexp sbpath ^(/sub-[A-Za-z0-9_-]+)/mihomo\\.yaml$", "path_regexp sbpath ^(/sub-[A-Za-z0-9_-]+)/mihomo(?:-ios)?\\.yaml$"),
            ("path_regexp mhpath ^(/sub-[A-Za-z0-9_-]+)/sing-box\\.json$", "path_regexp mhpath ^(/sub-[A-Za-z0-9_-]+)/sing-box(?:-ios)?\\.json$"),
            ("header_regexp User-Agent (?i)(?:Stash|ClashMi/[^\\s]+\\s+platform/ios|(?:Clash|Mihomo)[^\\r\\n]*(?:iPhone|iPad|platform/ios|\\biOS\\b))", "header_regexp User-Agent (?i)(?:Rabbit-?Hole/(?:iOS|iPadOS)|Rabbit-?Hole[^\\r\\n]*(?:iPhone|iPad|iOS|iPadOS|CFNetwork|Darwin)|Everywhere[^\\r\\n]*(?:iPhone|iPad|iOS)|ClashMi/[^\\s]+\\s+platform/ios|(?:Clash|Mihomo)[^\\r\\n]*(?:iPhone|iPad|platform/ios|\\biOS\\b))"),
            ("header_regexp User-Agent (?i)(?:Rabbit-?Hole/(?:iOS|iPadOS)|Everywhere[^\\r\\n]*(?:iPhone|iPad|iOS)|ClashMi/[^\\s]+\\s+platform/ios|(?:Clash|Mihomo)[^\\r\\n]*(?:iPhone|iPad|platform/ios|\\biOS\\b))", "header_regexp User-Agent (?i)(?:Rabbit-?Hole/(?:iOS|iPadOS)|Rabbit-?Hole[^\\r\\n]*(?:iPhone|iPad|iOS|iPadOS|CFNetwork|Darwin)|Everywhere[^\\r\\n]*(?:iPhone|iPad|iOS)|ClashMi/[^\\s]+\\s+platform/ios|(?:Clash|Mihomo)[^\\r\\n]*(?:iPhone|iPad|platform/ios|\\biOS\\b))"),
            ("header_regexp User-Agent (?i)(Clash|Mihomo|Stash|FlClash)", "header_regexp User-Agent (?i)(Clash|Mihomo|Rabbit-?Hole|FlClash)"),
        ):
            if old_rx in new_craw:
                new_craw = new_craw.replace(old_rx, new_rx)
        if "\troute {\n" not in new_craw and "\troot * /var/www/shytokryto\n\tfile_server" in new_craw and "@sb_ua_wrong" in new_craw:
            json_hdr = "\theader @subjson Content-Type \"application/json; charset=utf-8\"\n"
            yaml_hdr = "\theader @subyaml Content-Type \"text/yaml; charset=utf-8\"\n"
            sb_rw = "\trewrite @sb_ua_wrong {re.sbpath.1}/sing-box.json\n"
            mh_rw = "\trewrite @mh_ua_wrong {re.mhpath.1}/mihomo.yaml\n"
            route_body = []
            if old_ios_route in new_craw:
                new_craw = new_craw.replace(old_ios_route, "", 1)
                route_body.append(sb_ios_route_blk)
                route_body.append(mh_ios_route_blk)
            if sb_rw in new_craw:
                new_craw = new_craw.replace(sb_rw, "", 1)
                route_body.append("\t\trewrite @sb_ua_wrong {re.sbpath.1}/sing-box.json\n")
            if mh_rw in new_craw:
                new_craw = new_craw.replace(mh_rw, "", 1)
                route_body.append("\t\trewrite @mh_ua_wrong {re.mhpath.1}/mihomo.yaml\n")
            if json_hdr in new_craw or "\t@subjson " in new_craw:
                new_craw = new_craw.replace(json_hdr, "", 1)
                route_body.append("\t\theader @subjson Content-Type \"application/json; charset=utf-8\"\n")
            if yaml_hdr in new_craw or "\t@subyaml " in new_craw:
                new_craw = new_craw.replace(yaml_hdr, "", 1)
                route_body.append("\t\theader @subyaml Content-Type \"text/yaml; charset=utf-8\"\n")
            route_body.append("\t\tfile_server")
            route_block = "\troot * /var/www/shytokryto\n\troute {\n" + "".join(route_body) + "\n\t}"
            new_craw = new_craw.replace("\troot * /var/www/shytokryto\n\tfile_server", route_block, 1)
        elif "\troute {\n" in new_craw and "route @mh_ios" not in new_craw and sb_ios_route_blk in new_craw:
            new_craw = new_craw.replace(sb_ios_route_blk, sb_ios_route_blk + mh_ios_route_blk, 1)
        titles_f = "/etc/caddy/shytokryto-titles.caddy"
        if not os.path.exists(titles_f):
            open(titles_f, "w", encoding="utf-8").write("# Managed by shytokryto-subgen.py\n")
            os.chmod(titles_f, 0o644)
        if "shytokryto-titles.caddy" not in new_craw and "\theader @sub profile-title \"shytokryto\"\n" in new_craw:
            new_craw = new_craw.replace(
                "\theader @sub profile-title \"shytokryto\"\n",
                "\theader @sub profile-title \"shytokryto\"\n\timport /etc/caddy/shytokryto-titles.caddy\n",
                1,
            )
        if new_craw != craw:
            shutil.copy2(caddy_f, caddy_f + ".ua.bak")
            open(caddy_f, "w", encoding="utf-8").write(new_craw)
            val = subprocess.run(["caddy", "validate", "--config", caddy_f, "--adapter", "caddyfile"], capture_output=True)
            if val.returncode == 0:
                subprocess.run(["systemctl", "reload", "caddy"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            else:
                shutil.copy2(caddy_f + ".ua.bak", caddy_f)
    except Exception:
        pass
www_root = "/var/www/shytokryto"
base_sub_cfg = {}
for cand_path in ("/root/shytokryto-server-export.json", "/etc/shytokryto/subgen.json"):
    if os.path.exists(cand_path):
        try:
            loaded = json.load(open(cand_path, encoding="utf-8"))
            if isinstance(loaded, dict):
                for bk, bv in loaded.items():
                    if bv not in (None, ""):
                        base_sub_cfg[bk] = bv
        except Exception:
            pass
if os.path.isdir(www_root):
    www_rules = os.path.join(www_root, "rules")
    os.makedirs(www_rules, exist_ok=True)
    os.chmod(www_rules, 0o755)
    for rname, rb64 in compiled_srs_b64.items():
        safe_rn = "".join(c for c in str(rname) if c.isalnum() or c in "._-")
        if safe_rn.endswith((".srs", ".mrs")) and rb64:
            try:
                raw_srs = base64.b64decode(rb64)
                dst_srs = os.path.join(www_rules, safe_rn)
                open(dst_srs + ".tmp", "wb").write(raw_srs)
                os.chmod(dst_srs + ".tmp", 0o644)
                os.replace(dst_srs + ".tmp", dst_srs)
            except Exception:
                pass
if os.path.exists(rsp) and os.path.isdir(www_root):
    if not os.path.exists(os.path.join(www_root, "rules", "ru-blocked.yaml")) or not os.path.exists(os.path.join(www_root, "rules", "geoip-ru.mrs")):
        subprocess.run(["/usr/bin/python3", rsp, "--out-dir", os.path.join(www_root, "rules"), "--status", "/etc/shytokryto/rules_status.json", "--public"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
subgen_svc_p = "/etc/systemd/system/shytokryto-subgen.service"
hourly_p = "/usr/local/bin/shytokryto-subgen-hourly.sh"
if os.path.exists(subgen_svc_p):
    hourly_sh = (
        "#!/usr/bin/env bash\n"
        "exec 9>/run/shytokryto-subgen.lock\n"
        "flock -w 120 9 || exit 0\n"
        "FAILED=0\n"
        "link_rules_dirs() {\n"
        "  shopt -s nullglob\n"
        "  for d in /var/www/shytokryto/sub-*; do\n"
        "    if [ -d \"$d\" ]; then\n"
        "      mkdir -p \"$d/rules\"\n"
        "      for rf in \"$d/rules\"/*.srs \"$d/rules\"/*.mrs \"$d/rules\"/*.yaml; do\n"
        "        [ -e \"$rf\" ] || continue\n"
        "        [ -e \"/var/www/shytokryto/rules/$(basename \"$rf\")\" ] || rm -f \"$rf\"\n"
        "      done\n"
        "      local files=(/var/www/shytokryto/rules/*.srs /var/www/shytokryto/rules/*.mrs /var/www/shytokryto/rules/*.yaml)\n"
        "      [ \"${#files[@]}\" -gt 0 ] && ln -f \"${files[@]}\" \"$d/rules/\" 2>/dev/null || true\n"
        "    fi\n"
        "  done\n"
        "  shopt -u nullglob\n"
        "}\n"
        "NEED_RULES=0\n"
        "if [ ! -f /etc/shytokryto/rules_status.json ] || [ ! -f /var/www/shytokryto/rules/ru-blocked.yaml ] || [ ! -f /var/www/shytokryto/rules/category-ru.mrs ] || [ ! -f /var/www/shytokryto/rules/geoip-ru.srs ] || [ ! -f /var/www/shytokryto/rules/geoip-ru.mrs ] || [ ! -f /var/www/shytokryto/rules/ru-blocked-ip.srs ] || [ ! -f /var/www/shytokryto/rules/ru-blocked-ip.mrs ]; then\n"
        "  NEED_RULES=1\n"
        "else\n"
        "  NOW_TS=$(date +%s)\n"
        "  RS_TS=$(stat -c %Y /etc/shytokryto/rules_status.json 2>/dev/null || echo 0)\n"
        "  if [ $((NOW_TS - RS_TS)) -ge 72000 ]; then\n"
        "    NEED_RULES=1\n"
        "  fi\n"
        "fi\n"
        "if [ \"$NEED_RULES\" = \"1\" ] && [ -x /usr/local/bin/shytokryto-rules-sync.py ]; then\n"
        "  /usr/bin/python3 /usr/local/bin/shytokryto-rules-sync.py --out-dir /var/www/shytokryto/rules --status /etc/shytokryto/rules_status.json --public || FAILED=1\n"
        "fi\n"
        "link_rules_dirs\n"
        "if [ -f /etc/shytokryto/subgen.json ]; then\n"
        "  /usr/bin/python3 /usr/local/bin/shytokryto-subgen.py --config /etc/shytokryto/subgen.json --reuse-recent-cache 180 --mobile || FAILED=1\n"
        "fi\n"
        "for f in /etc/shytokryto/profiles/*.json; do\n"
        "  if [ -f \"$f\" ]; then\n"
        "    /usr/bin/python3 /usr/local/bin/shytokryto-subgen.py --config \"$f\" --cache /etc/shytokryto/provider_cache.json --reuse-recent-cache 180 --mobile || FAILED=1\n"
        "  fi\n"
        "done\n"
        "link_rules_dirs\n"
        "exit \"$FAILED\"\n"
    )
    if not os.path.exists(hourly_p) or open(hourly_p, "r", encoding="utf-8", errors="ignore").read() != hourly_sh:
        open(hourly_p + ".tmp", "w", encoding="utf-8").write(hourly_sh)
        os.chmod(hourly_p + ".tmp", 0o755)
        os.replace(hourly_p + ".tmp", hourly_p)
    cur_svc = open(subgen_svc_p, "r", encoding="utf-8", errors="ignore").read()
    if ("shytokryto-subgen-hourly.sh" not in cur_svc) or ("TimeoutStartSec=300" not in cur_svc):
        new_svc = (
            "[Unit]\n"
            "Description=Generate shytokryto sing-box & Mihomo Remote Profiles\n"
            "After=network-online.target\n"
            "Wants=network-online.target\n\n"
            "[Service]\n"
            "Type=oneshot\n"
            "TimeoutStartSec=300\n"
            "ExecStart=/usr/local/bin/shytokryto-subgen-hourly.sh\n"
        )
        open(subgen_svc_p + ".tmp", "w", encoding="utf-8").write(new_svc)
        os.chmod(subgen_svc_p + ".tmp", 0o644)
        os.replace(subgen_svc_p + ".tmp", subgen_svc_p)
        subprocess.run(["systemctl", "daemon-reload"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
subgen_tmr_p = "/etc/systemd/system/shytokryto-subgen.timer"
if os.path.exists(subgen_tmr_p):
    cur_tmr = open(subgen_tmr_p, "r", encoding="utf-8", errors="ignore").read()
    want_tmr = (
        "[Unit]\n"
        "Description=Hourly refresh of shytokryto sing-box & Mihomo Remote Profiles\n\n"
        "[Timer]\n"
        "OnCalendar=hourly\n"
        "RandomizedDelaySec=5m\n"
        "Persistent=true\n\n"
        "[Install]\n"
        "WantedBy=timers.target\n"
    )
    if cur_tmr != want_tmr:
        open(subgen_tmr_p + ".tmp", "w", encoding="utf-8").write(want_tmr)
        os.chmod(subgen_tmr_p + ".tmp", 0o644)
        os.replace(subgen_tmr_p + ".tmp", subgen_tmr_p)
        subprocess.run(["systemctl", "daemon-reload"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["systemctl", "restart", "shytokryto-subgen.timer"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
jconf_p = "/etc/systemd/journald.conf.d/99-shytokryto.conf"
is_nologs = os.path.exists(jconf_p) and ("Storage=volatile" in open(jconf_p, "r", encoding="utf-8", errors="ignore").read())
hy_nolog_dir = "/etc/systemd/system/hysteria-server.service.d"
hy_nolog_f = os.path.join(hy_nolog_dir, "nologs.conf")
if is_nologs and os.path.exists("/etc/hysteria/config.yaml"):
    want_dropin = "[Service]\nStandardOutput=null\nStandardError=null\nLimitNOFILE=524288\n"
    cur_dropin = open(hy_nolog_f, "r", encoding="utf-8", errors="ignore").read() if os.path.exists(hy_nolog_f) else ""
    if cur_dropin != want_dropin:
        os.makedirs(hy_nolog_dir, exist_ok=True)
        open(hy_nolog_f, "w", encoding="utf-8").write(want_dropin)
        subprocess.run(["systemctl", "daemon-reload"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["systemctl", "restart", "hysteria-server"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["journalctl", "--rotate"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["journalctl", "--vacuum-time=1s"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
want_xray_dns = {
    "hosts": {
        "sky.rethinkdns.com": "172.67.70.254",
        "p0.freedns.controld.com": "76.76.2.11",
    },
    "servers": [
        {
            "address": "https+local://p0.freedns.controld.com/p0",
            "domains": [
                "domain:instagram.com",
                "domain:instagr.am",
                "domain:ig.me",
                "domain:cdninstagram.com",
                "domain:fbcdn.net",
                "domain:facebook.com",
                "domain:facebook.net",
                "domain:fb.com",
                "domain:fb.me",
                "domain:fb.watch",
                "domain:fb.gg",
                "domain:fbsbx.com",
                "domain:m.me",
                "domain:threads.net",
                "domain:threads.com",
                "domain:messenger.com",
                "domain:meta.com",
            ],
        },
        "https+local://sky.rethinkdns.com/dns-query",
        "https+local://p0.freedns.controld.com/p0",
    ],
    "queryStrategy": "UseIPv4",
}
want_xray_log = {"loglevel": "none", "access": "none", "error": "none", "dnsLog": False}
xui_db = "/etc/x-ui/x-ui.db"
if os.path.exists(xui_db):
    import sqlite3
    con_r = None
    needs_x_update = False
    try:
        con_r = sqlite3.connect(f"file:{xui_db}?mode=ro", uri=True)
        row_r = con_r.execute("SELECT value FROM settings WHERE key=?", ("xrayTemplateConfig",)).fetchone()
        if row_r and row_r[0]:
            tpl_r = json.loads(row_r[0])
            if isinstance(tpl_r, dict):
                cur_dns_r = tpl_r.get("dns")
                cur_srv_r = cur_dns_r.get("servers") if isinstance(cur_dns_r, dict) else None
                cur_hosts_r = cur_dns_r.get("hosts") if isinstance(cur_dns_r, dict) else None
                is_leg_r = (
                    isinstance(cur_dns_r, dict)
                    and isinstance(cur_hosts_r, dict)
                    and cur_hosts_r.get("sky.rethinkdns.com") == "172.67.70.254"
                    and (
                        cur_srv_r in (
                            ["https+local://p0.freedns.controld.com/p0", "https+local://sky.rethinkdns.com/dns-query"],
                            ["https+local://sky.rethinkdns.com/dns-query", "https+local://p0.freedns.controld.com/p0"],
                        )
                        or (
                            isinstance(cur_srv_r, list)
                            and len(cur_srv_r) == 3
                            and isinstance(cur_srv_r[0], dict)
                            and cur_srv_r[0].get("address") == "https+local://p0.freedns.controld.com/p0"
                            and cur_srv_r[1:] == want_xray_dns["servers"][1:]
                            and cur_dns_r != want_xray_dns
                        )
                    )
                )
                if is_leg_r or cur_dns_r is None or (is_nologs and tpl_r.get("log") != want_xray_log):
                    needs_x_update = True
    except Exception:
        needs_x_update = False
    finally:
        if con_r is not None:
            try: con_r.close()
            except Exception: pass
    if needs_x_update:
        con_x = None
        subprocess.run(["systemctl", "stop", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            con_x = sqlite3.connect(xui_db)
            row_x = con_x.execute("SELECT value FROM settings WHERE key=?", ("xrayTemplateConfig",)).fetchone()
            if row_x and row_x[0]:
                tpl_x = json.loads(row_x[0])
                if isinstance(tpl_x, dict):
                    cur_dns = tpl_x.get("dns")
                    cur_srv = cur_dns.get("servers") if isinstance(cur_dns, dict) else None
                    cur_hosts = cur_dns.get("hosts") if isinstance(cur_dns, dict) else None
                    is_legacy_shytokryto_dns = (
                        isinstance(cur_dns, dict)
                        and isinstance(cur_hosts, dict)
                        and cur_hosts.get("sky.rethinkdns.com") == "172.67.70.254"
                        and (
                            cur_srv in (
                                ["https+local://p0.freedns.controld.com/p0", "https+local://sky.rethinkdns.com/dns-query"],
                                ["https+local://sky.rethinkdns.com/dns-query", "https+local://p0.freedns.controld.com/p0"],
                            )
                            or (
                                isinstance(cur_srv, list)
                                and len(cur_srv) == 3
                                and isinstance(cur_srv[0], dict)
                                and cur_srv[0].get("address") == "https+local://p0.freedns.controld.com/p0"
                                and cur_srv[1:] == want_xray_dns["servers"][1:]
                                and cur_dns != want_xray_dns
                            )
                        )
                    )
                    changed_x = False
                    if is_legacy_shytokryto_dns or cur_dns is None:
                        tpl_x["dns"] = want_xray_dns
                        changed_x = True
                    if is_nologs and tpl_x.get("log") != want_xray_log:
                        tpl_x["log"] = want_xray_log
                        changed_x = True
                    if changed_x:
                        new_tpl = json.dumps(tpl_x)
                        con_x.execute("DELETE FROM settings WHERE key=?", ("xrayTemplateConfig",))
                        con_x.execute("INSERT INTO settings(key, value) VALUES (?, ?)", ("xrayTemplateConfig", new_tpl))
                        con_x.commit()
        except Exception:
            pass
        finally:
            if con_x is not None:
                try: con_x.close()
                except Exception: pass
            subprocess.run(["systemctl", "start", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
hy_cfg = "/etc/hysteria/config.yaml"
if os.path.exists(hy_cfg):
    import grp, re
    try:
        hy_raw = open(hy_cfg, "r", encoding="utf-8", errors="ignore").read()
        new_hy_res = "resolver:\n  type: https\n  https:\n    addr: 76.76.2.11:443\n    sni: p0.freedns.controld.com"
        hy_new = re.sub(
            r"resolver:\s*\n\s+type:\s*https\s*\n\s+https:\s*\n\s+addr:\s*172\.67\.70\.254:443\s*\n\s+sni:\s*sky\.rethinkdns\.com",
            new_hy_res,
            hy_raw,
            count=1,
        )
        if hy_new != hy_raw:
            open(hy_cfg + ".tmp", "w", encoding="utf-8").write(hy_new)
            try:
                hy_gid = grp.getgrnam("hysteria").gr_gid
                os.chown(hy_cfg + ".tmp", 0, hy_gid)
                os.chmod(hy_cfg + ".tmp", 0o640)
            except KeyError:
                os.chown(hy_cfg + ".tmp", 0, 0)
                os.chmod(hy_cfg + ".tmp", 0o600)
            os.replace(hy_cfg + ".tmp", hy_cfg)
            subprocess.run(["systemctl", "restart", "hysteria-server"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception:
        pass
prof_dir = "/etc/shytokryto/profiles"
os.makedirs(prof_dir, exist_ok=True)
os.chmod(prof_dir, 0o700)
keep_pf = set()
my_pids = set()
def _nonempty_cache_list(p_str):
    if not os.path.exists(p_str):
        return False
    try:
        v = json.loads(open(p_str, encoding="utf-8").read())
        return isinstance(v, list) and len(v) > 0
    except Exception:
        return False

enabled_subs = [
    s for s in (d.get("subscriptions") or [])
    if isinstance(s, dict) and s.get("enabled") and str(s.get("url") or "").strip().startswith(("http://", "https://"))
]
cache_file = "/etc/shytokryto/provider_cache.json"
if enabled_subs:
    all_subs_cached = True
    for s in enabled_subs:
        sid = str(s.get("id") or "").strip()
        if sid:
            safe_id = re.sub(r"[^A-Za-z0-9._-]", "_", sid)
            sc_p = f"/etc/shytokryto/provider_cache_{safe_id}.json"
            if not _nonempty_cache_list(sc_p):
                all_subs_cached = False
                break
        elif not _nonempty_cache_list(cache_file):
            all_subs_cached = False
            break
elif str(d.get("vpnSubUrl") or "").strip().startswith(("http://", "https://")):
    all_subs_cached = _nonempty_cache_list(cache_file)
else:
    all_subs_cached = True

cache_flags = ["--cache", cache_file] + (["--offline-cache"] if all_subs_cached else ["--reuse-recent-cache", "600"])
VPS_SECRET_KEYS = ("serverIp", "serverPort", "visionPort", "xhttpPort", "panelPort", "serverName", "savedCustomSniDomain", "foreignSniDomain", "sniFallbackDomain", "fallbackVisionPort", "uuid", "publicKey", "shortId", "hy2Password", "xhttpPath", "panel3xuiPath", "panel3xuiUsername", "panel3xuiPassword", "selfSniEnabled", "sniFallbackEnabled", "remoteSingBoxUrl", "remoteMihomoUrl", "rulesBaseUrl")
if os.path.exists(sp):
    rc_all = 0
    rules_src_dir = os.path.join(www_root, "rules")
    for pr in profiles:
        pid = str(pr.get("id") or "").strip()
        tok = str(pr.get("remoteSubToken") or "").strip()
        if not pid or not tok:
            continue
        my_pids.add(pid)
        pf_name = f"{client_instance_id}__{pid}.json" if client_instance_id else f"{pid}.json"
        keep_pf.add(pf_name)
        p_cfg = dict(base_sub_cfg)
        is_vpn_only = str(pr.get("routingMode") or p_cfg.get("routingMode") or "") == "vpn_only"
        if not is_vpn_only:
            for key in ("serverIp", "visionPort", "xhttpPort", "xhttpPath", "fingerprint", "serverName", "uuid", "publicKey", "shortId", "hy2Password"):
                if str(d.get(key) or "").strip():
                    p_cfg[key] = d[key]
            if "savedCustomSniDomain" in d:
                p_cfg["savedCustomSniDomain"] = d["savedCustomSniDomain"]
        for key in ("vpnSubUrl", "subscriptions", "subUrlsById", "vpsCountryCode", "secondaryCountryCode", "selfSniEnabled", "foreignSniDomain", "sniFallbackEnabled", "sniFallbackDomain", "fallbackVisionPort"):
            if key in d:
                p_cfg[key] = d[key]
        for key in ("routingMode", "enabledSubscriptionIds", "enabledDirections", "forbidDirectByDirection", "autoFallback", "vpnFallbackToVps", "strictVpsIpLock", "lanBypass", "defaults", "games", "rules"):
            if key in pr:
                p_cfg[key] = pr[key]
        if str(p_cfg.get("routingMode") or "") == "vpn_only":
            for sk in VPS_SECRET_KEYS:
                p_cfg.pop(sk, None)
        p_cfg["subToken"] = tok
        p_cfg["remoteSubToken"] = tok
        if str(pr.get("name") or "").strip():
            p_cfg["profileName"] = str(pr.get("name") or "").strip()
        if client_instance_id:
            p_cfg["clientInstanceId"] = client_instance_id
        sub_out_dir = os.path.join(www_root, f"sub-{tok}")
        os.makedirs(sub_out_dir, exist_ok=True)
        os.chmod(sub_out_dir, 0o755)
        if os.path.isdir(rules_src_dir):
            tok_rules_dir = os.path.join(sub_out_dir, "rules")
            os.makedirs(tok_rules_dir, exist_ok=True)
            os.chmod(tok_rules_dir, 0o755)
            for rf in glob.glob(os.path.join(rules_src_dir, "*")):
                if os.path.isfile(rf) and rf.endswith((".srs", ".mrs", ".yaml")):
                    dst_rf = os.path.join(tok_rules_dir, os.path.basename(rf))
                    try:
                        if os.path.exists(dst_rf): os.unlink(dst_rf)
                        os.link(rf, dst_rf)
                    except Exception:
                        shutil.copy2(rf, dst_rf)
                    try: os.chmod(dst_rf, 0o644)
                    except Exception: pass
        p_cfg["outputPath"] = os.path.join(sub_out_dir, "sing-box.json")
        p_cfg["outputMihomoPath"] = os.path.join(sub_out_dir, "mihomo.yaml")
        pf_path = os.path.join(prof_dir, pf_name)
        open(pf_path + ".tmp", "w", encoding="utf-8").write(json.dumps(p_cfg, ensure_ascii=False, indent=2))
        os.chmod(pf_path + ".tmp", 0o600)
        os.replace(pf_path + ".tmp", pf_path)
        p = subprocess.run(["/usr/bin/python3", sp, "--config", pf_path, *cache_flags, "--mobile"])
        if p.returncode != 0:
            rc_all = p.returncode
    for old_f in glob.glob(os.path.join(prof_dir, "*.json")):
        bn = os.path.basename(old_f)
        if bn in keep_pf:
            continue
        if client_instance_id:
            if bn.startswith(f"{client_instance_id}__"):
                try: os.unlink(old_f)
                except Exception: pass
            elif "__" not in bn and bn[:-5] in my_pids:
                try: os.unlink(old_f)
                except Exception: pass
        else:
            try: os.unlink(old_f)
            except Exception: pass
    surviving_tokens = set(active_tokens)
    base_tok = str(base_sub_cfg.get("subToken") or "").strip()
    if base_tok:
        surviving_tokens.add(base_tok)
        leg_dir = os.path.join(www_root, f"sub-{base_tok}")
        if os.path.isdir(rules_src_dir) and os.path.isdir(leg_dir):
            leg_rules_dir = os.path.join(leg_dir, "rules")
            os.makedirs(leg_rules_dir, exist_ok=True)
            os.chmod(leg_rules_dir, 0o755)
            for rf in glob.glob(os.path.join(rules_src_dir, "*")):
                if os.path.isfile(rf) and rf.endswith((".srs", ".mrs", ".yaml")):
                    dst_rf = os.path.join(leg_rules_dir, os.path.basename(rf))
                    try:
                        if os.path.exists(dst_rf): os.unlink(dst_rf)
                        os.link(rf, dst_rf)
                    except Exception:
                        shutil.copy2(rf, dst_rf)
                    try: os.chmod(dst_rf, 0o644)
                    except Exception: pass
        subprocess.run(["/usr/bin/python3", sp, "--config", "/etc/shytokryto/subgen.json", *cache_flags, "--mobile"])
    for pf in glob.glob(os.path.join(prof_dir, "*.json")):
        try:
            pf_obj = json.load(open(pf, encoding="utf-8"))
            t_pf = str(pf_obj.get("subToken") or "").strip()
            if t_pf:
                surviving_tokens.add(t_pf)
        except Exception:
            pass
    if os.path.isdir(www_root):
        for sub_dir in glob.glob(os.path.join(www_root, "sub-*")):
            bn = os.path.basename(sub_dir)
            tok = bn[4:] if bn.startswith("sub-") else ""
            if tok and tok not in surviving_tokens:
                shutil.rmtree(sub_dir, ignore_errors=True)
    sys.exit(rc_all)
sys.exit(1)
' >/dev/null
"""#
            let (rc, _, _) = self.runSsh(config: cfg, timeout: 65, remoteCmd: remoteCmd, stdinData: jsonData, retryOnTimeout: true)
            DispatchQueue.main.async {
                self.isSyncingRemoteSub = false
                if rc == 0 {
                    UserDefaults.standard.set(targetHash, forKey: Self.udSyncedSubgenHashKey)
                }
                if let st = appState {
                    if rc == 0 {
                        st.showToast(st.tr("Удалённый профиль для телефона/TV обновлён на VPS", "Remote mobile/TV profile synced to VPS"))
                    } else {
                        st.showToast(st.tr("Не удалось синхронизировать профиль на VPS по SSH", "Could not sync remote profile to VPS over SSH"))
                    }
                }
                completion?(rc == 0)
                drainPendingResync()
            }
        }
    }

    /// Revokes deleted profile `/var/www/shytokryto/sub-<token>` URLs on VPS over SSH immediately.
    func deleteStaleProfileTokens(_ tokens: [String], configStore: ConfigStore, completion: (() -> Void)? = nil) {
        let clean = tokens.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !clean.isEmpty, configStore.config.hasConfiguredVps, !resolvedSshTarget(config: configStore.config).isEmpty else {
            completion?()
            return
        }
        let cfg = configStore.config
        let data = (try? JSONSerialization.data(withJSONObject: clean)) ?? Data("[]".utf8)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let cmd = "/usr/bin/python3 -c 'import json, os, shutil, sys\nfor t in json.loads(sys.stdin.read()):\n    t = \"\".join(c for c in str(t) if c.isalnum() or c in \"-_\")\n    if t: shutil.rmtree(f\"/var/www/shytokryto/sub-{t}\", ignore_errors=True)\n'"
            _ = self?.runSsh(config: cfg, timeout: 8, remoteCmd: cmd, stdinData: data, retryOnTimeout: true)
            DispatchQueue.main.async {
                self?.pushSubgenStateToVPS(configStore: configStore, appState: nil)
                completion?()
            }
        }
    }

    private static func reserveLoopbackPort() -> Int {
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { return 0 }
        defer { Darwin.close(sock) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { return 0 }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(sock, $0, &len)
            }
        }
        return Int(UInt16(bigEndian: addr.sin_port))
    }

    private enum XuiSsoResult {
        case authenticated([String])
        case invalidCredentials
        case transportOrCsrfFailure
    }

    private static func extractCsrfToken(fromHtml html: String) -> String {
        let patterns = [
            #"name=["']csrf-token["'][^>]*content=["']([^"']+)["']"#,
            #"content=["']([^"']+)["'][^>]*name=["']csrf-token["']"#
        ]
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        for pat in patterns {
            if let rx = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
               let m = rx.firstMatch(in: html, options: [], range: range),
               m.numberOfRanges > 1,
               let r = Range(m.range(at: 1), in: html) {
                let tok = String(html[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !tok.isEmpty { return tok }
            }
        }
        return ""
    }

    private func performXuiLoopbackSso(localPort: Int, panelPath: String, username: String, password: String) -> XuiSsoResult {
        let cleanPath = panelPath.trimmingCharacters(in: CharacterSet(charactersIn: " /"))
        guard !cleanPath.isEmpty, !username.isEmpty, !password.isEmpty,
              let basePageUrl = URL(string: "http://127.0.0.1:\(localPort)/\(cleanPath)/"),
              let loginUrl = URL(string: "http://127.0.0.1:\(localPort)/\(cleanPath)/login") else {
            return .transportOrCsrfFailure
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieAcceptPolicy = .always
        cfg.httpShouldSetCookies = true
        cfg.httpCookieStorage?.cookieAcceptPolicy = .always
        let cookieStorage = cfg.httpCookieStorage
        let sess = URLSession(configuration: cfg)
        defer { sess.finishTasksAndInvalidate() }
        let sem = DispatchSemaphore(value: 0)
        let outcomeLock = NSLock()
        var outcome: XuiSsoResult = .transportOrCsrfFailure

        func setOutcome(_ next: XuiSsoResult) {
            outcomeLock.lock()
            outcome = next
            outcomeLock.unlock()
        }

        let formAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func formEncode(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: formAllowed) ?? value
        }

        func performLogin(csrfToken: String) {
            var req = URLRequest(url: loginUrl, timeoutInterval: 5.0)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            req.setValue("http://127.0.0.1:\(localPort)", forHTTPHeaderField: "Origin")
            req.setValue(basePageUrl.absoluteString, forHTTPHeaderField: "Referer")
            if !csrfToken.isEmpty {
                req.setValue(csrfToken, forHTTPHeaderField: "X-CSRF-Token")
            }
            let bodyStr = "username=\(formEncode(username))&password=\(formEncode(password))"
            req.httpBody = Data(bodyStr.utf8)

            sess.dataTask(with: req) { data, resp, _ in
                guard let http = resp as? HTTPURLResponse,
                      let respUrl = http.url else {
                    sem.signal()
                    return
                }
                guard http.statusCode == 200,
                      let body = data,
                      let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                    sem.signal()
                    return
                }
                guard (obj["success"] as? Bool) == true else {
                    if (obj["success"] as? Bool) == false {
                        setOutcome(.invalidCredentials)
                    }
                    sem.signal()
                    return
                }

                var fields: [String: String] = [:]
                for (k, v) in http.allHeaderFields {
                    if let ks = k as? String, let vs = v as? String {
                        if ks.lowercased() == "set-cookie" {
                            fields["Set-Cookie"] = vs
                        } else {
                            fields[ks] = vs
                        }
                    }
                }
                let headerCookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: respUrl)
                let storageCookies = cookieStorage?.cookies(for: respUrl) ?? (cookieStorage?.cookies ?? [])
                let allCookies = storageCookies + headerCookies
                guard let sessionCookie = allCookies.last(where: {
                    ($0.name.lowercased().contains("3x-ui") || $0.name.lowercased().contains("session"))
                        && !$0.value.isEmpty
                }) ?? allCookies.last(where: { !$0.value.isEmpty }) else {
                    sem.signal()
                    return
                }

                func buildHeadersAndSucceed() {
                    let targetPath = sessionCookie.path.isEmpty ? "/" : sessionCookie.path
                    var headers: [String] = []
                    let cleanupPaths = ["/", "/\(cleanPath)", "/\(cleanPath)/", "/\(cleanPath)/panel", "/\(cleanPath)/panel/"]
                    for cp in cleanupPaths where cp != targetPath {
                        headers.append("\(sessionCookie.name)=; Path=\(cp); Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=0; HttpOnly; SameSite=Lax")
                    }
                    headers.append("\(sessionCookie.name)=\(sessionCookie.value); Path=\(targetPath); Max-Age=86400; HttpOnly; SameSite=Lax")
                    setOutcome(.authenticated(headers))
                }

                func verifyLegacyPanelHtml() {
                    guard let verifyUrl = URL(string: "http://127.0.0.1:\(localPort)/\(cleanPath)/panel/") else {
                        sem.signal()
                        return
                    }
                    var verifyReq = URLRequest(url: verifyUrl, timeoutInterval: 4.5)
                    verifyReq.httpMethod = "GET"
                    sess.dataTask(with: verifyReq) { vData, vResp, _ in
                        defer { sem.signal() }
                        guard let vHttp = vResp as? HTTPURLResponse,
                              vHttp.statusCode == 200,
                              let finalUrl = vHttp.url,
                              finalUrl.path.contains("/panel") else { return }
                        let html = vData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                        if html.contains("id=\"login\"") || html.contains("<h1>Hello</h1>") {
                            return
                        }
                        buildHeadersAndSucceed()
                    }.resume()
                }

                // Prefer 3x-ui 3.12+ JSON API session check, falling back to /panel/ HTML on older versions
                if let apiUrl = URL(string: "http://127.0.0.1:\(localPort)/\(cleanPath)/panel/api/inbounds/list") {
                    var apiReq = URLRequest(url: apiUrl, timeoutInterval: 4.5)
                    apiReq.httpMethod = "GET"
                    apiReq.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
                    sess.dataTask(with: apiReq) { aData, aResp, _ in
                        if let aHttp = aResp as? HTTPURLResponse {
                            if aHttp.statusCode == 200,
                               let aData,
                               let aObj = try? JSONSerialization.jsonObject(with: aData) as? [String: Any],
                               (aObj["success"] as? Bool) == true {
                                buildHeadersAndSucceed()
                                sem.signal()
                                return
                            }
                            if aHttp.statusCode == 404 {
                                verifyLegacyPanelHtml()
                                return
                            }
                        }
                        sem.signal()
                    }.resume()
                } else {
                    verifyLegacyPanelHtml()
                }
            }.resume()
        }

        // Step 1: GET /<panelPath>/ to collect initial cookie + <meta name="csrf-token"> for 3x-ui 3.12+
        var getReq = URLRequest(url: basePageUrl, timeoutInterval: 4.5)
        getReq.httpMethod = "GET"
        sess.dataTask(with: getReq) { gData, gResp, _ in
            let html = gData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let metaToken = Self.extractCsrfToken(fromHtml: html)
            if !metaToken.isEmpty {
                performLogin(csrfToken: metaToken)
                return
            }
            if let csrfUrl = URL(string: "http://127.0.0.1:\(localPort)/\(cleanPath)/csrf-token") {
                var cReq = URLRequest(url: csrfUrl, timeoutInterval: 3.0)
                cReq.httpMethod = "GET"
                sess.dataTask(with: cReq) { cData, cResp, _ in
                    var fallbackTok = ""
                    if let cHttp = cResp as? HTTPURLResponse, cHttp.statusCode == 200, let cData {
                        if let obj = try? JSONSerialization.jsonObject(with: cData) as? [String: Any] {
                            fallbackTok = (obj["csrfToken"] as? String) ?? (obj["token"] as? String) ?? (obj["obj"] as? String) ?? ""
                        } else {
                            fallbackTok = String(data: cData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        }
                    }
                    performLogin(csrfToken: fallbackTok)
                }.resume()
            } else {
                _ = gResp
                performLogin(csrfToken: "")
            }
        }.resume()

        _ = sem.wait(timeout: .now() + 8.0)
        outcomeLock.lock()
        let result = outcome
        outcomeLock.unlock()
        return result
    }

    private func fetchOrProvisionXuiCredentialsOverSsh(
        config: ShytokrytoConfig,
        remotePort: Int,
        forceReset: Bool
    ) -> (user: String, pass: String, panelPath: String)? {
        let script = #"""
/usr/bin/python3 -c '
import json, os, secrets, socket, sqlite3, subprocess, time

force_reset = (__FORCE_RESET__)
remote_port = int(__REMOTE_PORT__)
exp_p = "/root/shytokryto-server-export.json"
cur = {}
if os.path.exists(exp_p):
    try:
        cur = json.loads(open(exp_p, encoding="utf-8").read())
    except Exception:
        cur = {}

panel_path = str(cur.get("panel3xuiPath") or "").strip("/")
if not panel_path and os.path.exists("/etc/x-ui/x-ui.db"):
    try:
        con = sqlite3.connect("/etc/x-ui/x-ui.db")
        row = con.execute("SELECT value FROM settings WHERE key=\x27webBasePath\x27 ORDER BY id ASC LIMIT 1").fetchone()
        if row and row[0]:
            panel_path = str(row[0]).strip("/")
        con.close()
    except Exception:
        pass

u = str(cur.get("panel3xuiUsername") or "").strip()
p = str(cur.get("panel3xuiPassword") or "").strip()

if not force_reset and u and p:
    print(json.dumps({"username": u, "password": p, "panelPath": panel_path}))
    raise SystemExit(0)

if not os.path.exists("/usr/local/x-ui/x-ui"):
    raise SystemExit(1)

u = "adm-" + secrets.token_hex(4)
p = secrets.token_hex(12)
rc = subprocess.run(["/usr/local/x-ui/x-ui", "setting", "-username", u, "-password", p], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode
if rc != 0:
    raise SystemExit(rc)

subprocess.run(["systemctl", "restart", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
for _ in range(20):
    try:
        with socket.create_connection(("127.0.0.1", remote_port), timeout=0.5):
            break
    except Exception:
        time.sleep(0.2)

cur["panel3xuiUsername"] = u
cur["panel3xuiPassword"] = p
if panel_path:
    cur["panel3xuiPath"] = panel_path
open(exp_p + ".tmp", "w", encoding="utf-8").write(json.dumps(cur, indent=2, ensure_ascii=False) + "\n")
os.chmod(exp_p + ".tmp", 0o600)
os.replace(exp_p + ".tmp", exp_p)
print(json.dumps({"username": u, "password": p, "panelPath": panel_path}))
'
"""#
            .replacingOccurrences(of: "__FORCE_RESET__", with: forceReset ? "True" : "False")
            .replacingOccurrences(of: "__REMOTE_PORT__", with: String(remotePort))
        let (rc, out, _) = runSsh(config: config, timeout: 14, remoteCmd: script, retryOnTimeout: !forceReset)
        guard rc == 0,
              let idx = out.firstIndex(of: "{"),
              let data = String(out[idx...]).data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let u = dict["username"], !u.isEmpty,
              let pw = dict["password"], !pw.isEmpty else {
            return nil
        }
        return (u, pw, dict["panelPath"] ?? "")
    }

    private static func startLoopbackSsoRedirectServer(cookieHeaders: [String], targetUrl: String) -> URL? {
        let srv = socket(AF_INET, SOCK_STREAM, 0)
        guard srv >= 0 else { return nil }
        var yes: Int32 = 1
        setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(srv, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let b = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(srv, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard b == 0, Darwin.listen(srv, 8) == 0 else {
            Darwin.close(srv)
            return nil
        }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(srv, $0, &len)
            }
        }
        let ssoPort = Int(UInt16(bigEndian: addr.sin_port))
        let oneTimeToken = SecretsVault.generateHexSecret(byteCount: 16)
        let expectedPath = "/sso-\(oneTimeToken)"
        guard let launchUrl = URL(string: "http://127.0.0.1:\(ssoPort)\(expectedPath)") else {
            Darwin.close(srv)
            return nil
        }
        let setCookieLines = cookieHeaders.map { "Set-Cookie: \($0)\r\n" }.joined()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { Darwin.close(srv) }
            let deadline = Date().addingTimeInterval(30.0)
            while Date() < deadline {
                var pfd = pollfd(fd: srv, events: Int16(POLLIN), revents: 0)
                let pr = Darwin.poll(&pfd, 1, 500)
                if pr < 0 {
                    if errno == EINTR { continue }
                    break
                }
                if pr == 0 { continue }
                let cli = Darwin.accept(srv, nil, nil)
                if cli < 0 { continue }
                var noSig: Int32 = 1
                setsockopt(cli, SOL_SOCKET, SO_NOSIGPIPE, &noSig, socklen_t(MemoryLayout<Int32>.size))
                var tv = timeval(tv_sec: 2, tv_usec: 0)
                setsockopt(cli, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                var buf = [UInt8](repeating: 0, count: 4096)
                let n = Darwin.recv(cli, &buf, buf.count, 0)
                if n <= 0 {
                    Darwin.close(cli)
                    continue
                }
                let reqTxt = String(decoding: buf[0..<n], as: UTF8.self)
                let firstLine = reqTxt.components(separatedBy: "\r\n").first ?? ""
                let reqParts = firstLine.split(separator: " ", omittingEmptySubsequences: true)
                let method = reqParts.count >= 1 ? String(reqParts[0]) : ""
                let rawPath = reqParts.count >= 2 ? String(reqParts[1]) : ""
                let reqPath = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath
                let resp: String
                var shouldClose = false
                if method == "GET" && reqPath == expectedPath {
                    resp = "HTTP/1.1 302 Found\r\n\(setCookieLines)Location: \(targetUrl)\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Length: 0\r\n\r\n"
                    shouldClose = true
                } else if firstLine.hasPrefix("GET /favicon.ico") {
                    resp = "HTTP/1.1 204 No Content\r\nConnection: close\r\nContent-Length: 0\r\n\r\n"
                } else {
                    resp = "HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 0\r\n\r\n"
                }
                let raw = Array(resp.utf8)
                raw.withUnsafeBytes { ptr in
                    var sent = 0
                    guard let base = ptr.baseAddress else { return }
                    while sent < raw.count {
                        let w = Darwin.send(cli, base.advanced(by: sent), raw.count - sent, 0)
                        if w <= 0 { break }
                        sent += w
                    }
                }
                Darwin.close(cli)
                if shouldClose {
                    break
                }
            }
        }
        return launchUrl
    }

    /// Opens the localhost-isolated 3x-ui panel (`127.0.0.1:<panelPort>`) securely via an ephemeral local SSH port forward
    /// with zero TLS certificate errors and 1-click Auto-SSO (auto-provisioning SSH creds when absent).
    func open3xuiPanelViaSshTunnel(configStore: ConfigStore, appState: AppState) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.open3xuiPanelViaSshTunnel(configStore: configStore, appState: appState)
            }
            return
        }
        guard !isOpeningPanelTunnel else { return }

        let cfg = configStore.config
        let target = resolvedSshTarget(config: cfg)
        let panelPathInitial = cfg.panel3xuiPath.trimmingCharacters(in: CharacterSet(charactersIn: " /"))
        let remotePort = Int(cfg.panelPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 33489
        let pUser = cfg.panel3xuiUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        let pPass = cfg.panel3xuiPassword

        guard !target.isEmpty, !panelPathInitial.isEmpty else {
            appState.showToast(appState.tr("Сначала подтяни ключи с VPS по SSH", "Pull keys from VPS via SSH first"))
            return
        }

        // Ensure x-ui loopback listener has no stale TLS cert causing browser/SSO failures (called lazily only if SSO fails)
        let fixTlsCmd = #"""
/usr/bin/python3 -c '
import os, socket, sqlite3, subprocess, time
db = "/etc/x-ui/x-ui.db"
if os.path.exists(db):
    con_r = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
    rows = con_r.execute("SELECT key, value FROM settings WHERE key IN (\x27webCertFile\x27,\x27webKeyFile\x27)").fetchall()
    con_r.close()
    if any((v or "").strip() for _, v in rows):
        subprocess.run(["systemctl", "stop", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        con = None
        try:
            con = sqlite3.connect(db)
            con.execute("DELETE FROM settings WHERE key IN (\x27webCertFile\x27,\x27webKeyFile\x27)")
            con.commit()
        finally:
            if con is not None:
                try:
                    con.close()
                except Exception:
                    pass
            subprocess.run(["systemctl", "start", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        deadline = time.time() + 5.0
        while time.time() < deadline:
            try:
                with socket.create_connection(("127.0.0.1", __REMOTE_PORT__), timeout=0.4):
                    break
            except Exception:
                time.sleep(0.2)
' 2>/dev/null || true
"""#
            .replacingOccurrences(of: "__REMOTE_PORT__", with: String(remotePort))

        func resolveSsoCookies(localPort: Int) -> (cookies: [String], resolvedPath: String)? {
            var sawInvalidCreds = pUser.isEmpty || pPass.isEmpty
            if !pUser.isEmpty && !pPass.isEmpty {
                switch self.performXuiLoopbackSso(localPort: localPort, panelPath: panelPathInitial, username: pUser, password: pPass) {
                case .authenticated(let ck):
                    return (ck, panelPathInitial)
                case .invalidCredentials:
                    sawInvalidCreds = true
                case .transportOrCsrfFailure:
                    break
                }
            }
            _ = self.runSsh(config: cfg, timeout: 6, remoteCmd: fixTlsCmd, retryOnTimeout: true)
            if let existing = self.fetchOrProvisionXuiCredentialsOverSsh(config: cfg, remotePort: remotePort, forceReset: false) {
                let effPath = existing.panelPath.isEmpty ? panelPathInitial : existing.panelPath
                DispatchQueue.main.async {
                    configStore.config.panel3xuiUsername = existing.user
                    configStore.config.panel3xuiPassword = existing.pass
                    if !effPath.isEmpty { configStore.config.panel3xuiPath = effPath }
                    configStore.save()
                }
                switch self.performXuiLoopbackSso(localPort: localPort, panelPath: effPath, username: existing.user, password: existing.pass) {
                case .authenticated(let ck):
                    return (ck, effPath)
                case .invalidCredentials:
                    sawInvalidCreds = true
                case .transportOrCsrfFailure:
                    break
                }
            } else {
                sawInvalidCreds = true
            }
            guard sawInvalidCreds else { return nil }
            if let resetCreds = self.fetchOrProvisionXuiCredentialsOverSsh(config: cfg, remotePort: remotePort, forceReset: true) {
                let effPath = resetCreds.panelPath.isEmpty ? panelPathInitial : resetCreds.panelPath
                DispatchQueue.main.async {
                    configStore.config.panel3xuiUsername = resetCreds.user
                    configStore.config.panel3xuiPassword = resetCreds.pass
                    if !effPath.isEmpty { configStore.config.panel3xuiPath = effPath }
                    configStore.save()
                }
                if case .authenticated(let ck) = self.performXuiLoopbackSso(localPort: localPort, panelPath: effPath, username: resetCreds.user, password: resetCreds.pass) {
                    return (ck, effPath)
                }
            }
            return nil
        }

        let targetKey = "\(target):\(remotePort)"
        if let proc = panelTunnelProcess, proc.isRunning, panelTunnelLocalPort > 0, panelTunnelTargetKey == targetKey {
            let openPort = panelTunnelLocalPort
            DispatchQueue.global(qos: .userInitiated).async {
                if let sso = resolveSsoCookies(localPort: openPort),
                   let ssoUrl = Self.startLoopbackSsoRedirectServer(cookieHeaders: sso.cookies, targetUrl: "http://127.0.0.1:\(openPort)/\(sso.resolvedPath)/panel/") {
                    DispatchQueue.main.async {
                        NSWorkspace.shared.open(ssoUrl)
                        appState.showToast(appState.tr("Панель 3x-ui открыта с авто-входом через SSH-туннель", "3x-ui opened with Auto-SSO via SSH tunnel"))
                    }
                } else if let u = URL(string: "http://127.0.0.1:\(openPort)/\(panelPathInitial)/") {
                    DispatchQueue.main.async {
                        NSWorkspace.shared.open(u)
                        appState.showToast(appState.tr("Панель 3x-ui открыта через локальный SSH-туннель", "3x-ui opened via local SSH tunnel"))
                    }
                }
            }
            return
        }

        stopPanelTunnel()

        let localPort = Self.reserveLoopbackPort()
        guard localPort > 0 else { return }

        panelTunnelGeneration &+= 1
        panelTunnelConsecutiveFailures = 0
        let tunnelGen = panelTunnelGeneration
        isOpeningPanelTunnel = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }

            var args = [
                "-N",
                "-o", "ExitOnForwardFailure=yes",
                "-o", "ConnectTimeout=10",
                "-o", "ServerAliveInterval=15",
                "-o", "ServerAliveCountMax=3",
                "-o", "BatchMode=yes",
                "-o", "StrictHostKeyChecking=accept-new",
                "-o", "IdentityAgent=none",
                "-o", "IdentitiesOnly=yes",
                "-o", "ControlMaster=no",
                "-o", "ControlPath=none",
                "-L", "127.0.0.1:\(localPort):127.0.0.1:\(remotePort)"
            ]
            let resolvedKey = Self.resolveLocalSshKeyPath(sshTarget: target, explicitKeyPath: cfg.sshKeyPath)
            guard Self.isSafeSshToken(target) else {
                DispatchQueue.main.async {
                    self.isOpeningPanelTunnel = false
                    appState.showToast(appState.tr("Некорректный адрес SSH для подключения", "Invalid SSH target"))
                }
                return
            }
            if !resolvedKey.expanded.isEmpty && Self.isSafeSshKeyPath(resolvedKey.expanded) {
                args.append(contentsOf: ["-i", resolvedKey.expanded])
            }
            args.append("--")
            args.append(target)

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
            proc.environment = Self.sshProcessEnvironment()
            proc.arguments = args
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
            } catch {
                DispatchQueue.main.async {
                    self.isOpeningPanelTunnel = false
                    appState.showToast(appState.tr("Не удалось открыть SSH-туннель к панели 3x-ui", "Failed to open SSH tunnel to 3x-ui"))
                }
                return
            }

            var ready = false
            for _ in 0..<45 {
                if !proc.isRunning { break }
                let probe = socket(AF_INET, SOCK_STREAM, 0)
                if probe >= 0 {
                    var pAddr = sockaddr_in()
                    pAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                    pAddr.sin_family = sa_family_t(AF_INET)
                    pAddr.sin_port = UInt16(localPort).bigEndian
                    pAddr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
                    let cRc = withUnsafePointer(to: &pAddr) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            Darwin.connect(probe, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                    Darwin.close(probe)
                    if cRc == 0 {
                        ready = true
                        break
                    }
                }
                Thread.sleep(forTimeInterval: 0.2)
            }

            var ssoUrlToOpen: URL? = nil
            var ssoAuthed = false
            if ready && proc.isRunning {
                if let sso = resolveSsoCookies(localPort: localPort),
                   let u = Self.startLoopbackSsoRedirectServer(cookieHeaders: sso.cookies, targetUrl: "http://127.0.0.1:\(localPort)/\(sso.resolvedPath)/panel/") {
                    ssoUrlToOpen = u
                    ssoAuthed = true
                } else {
                    ssoUrlToOpen = URL(string: "http://127.0.0.1:\(localPort)/\(panelPathInitial)/")
                }
            }

            DispatchQueue.main.async {
                self.isOpeningPanelTunnel = false
                if ready && proc.isRunning && self.panelTunnelGeneration == tunnelGen {
                    self.panelTunnelProcess = proc
                    self.panelTunnelLocalPort = localPort
                    self.panelTunnelTargetKey = targetKey
                    self.panelTunnelConsecutiveFailures = 0
                    self.attachTunnelSupervisor(to: proc, args: args, gen: tunnelGen, backoff: 1.5)
                    if let u = ssoUrlToOpen {
                        NSWorkspace.shared.open(u)
                    }
                    appState.showToast(
                        ssoAuthed
                            ? appState.tr("Панель 3x-ui открыта с авто-входом через SSH-туннель", "3x-ui opened with Auto-SSO via SSH tunnel")
                            : appState.tr("Панель 3x-ui открыта через локальный SSH-туннель", "3x-ui opened via local SSH tunnel")
                    )
                } else {
                    if self.panelTunnelGeneration == tunnelGen {
                        self.panelTunnelGeneration &+= 1
                    }
                    if proc.isRunning { proc.terminate() }
                    appState.showToast(appState.tr("SSH-туннель к 3x-ui не установился — проверь SSH-ключ", "SSH tunnel to 3x-ui failed — check SSH key"))
                }
            }
        }
    }

    /// Safely reboots VPS while holding EngineLock + active Kill Switch (zero-leak guarantee),
    /// then waits for genuine post-boot x-ui/Caddy/Hysteria2 readiness and restores local tunnel & sockets cleanly.
    func safeRebootVPS(
        configStore: ConfigStore,
        appState: AppState,
        alreadyConfirmed: Bool = true,
        existingLockId: UUID? = nil
    ) {
        let canProceed = !isRebootingVPS && !isSyncingKeys && (existingLockId != nil || !appState.isEngineLocked)
        guard canProceed else {
            if let lid = existingLockId { appState.endEngineLock(lid) }
            return
        }
        let cfgSnapshot = configStore.config
        guard !resolvedSshTarget(config: cfgSnapshot).isEmpty else {
            lastError = L(appState.lang, "Укажи SSH-адрес или IP сервера", "Specify SSH host or server IP")
            if let lid = existingLockId { appState.endEngineLock(lid) }
            return
        }

        if !alreadyConfirmed {
            let ok = confirmDialog(
                title: appState.tr("Безопасно перезагрузить VPS?", "Safely Reboot VPS?"),
                message: appState.tr(
                    "Перезагрузка займёт ~30–60 сек. Kill Switch и защита маршрутов останутся включёнными — трафик не утечёт мимо прокси.",
                    "Reboot takes ~30–60s. Kill Switch & route lock stay active — zero traffic leaks past proxy."),
                confirmTitle: appState.tr("Перезагрузить", "Reboot"),
                cancelTitle: appState.tr("Отмена", "Cancel"),
                destructive: true
            )
            guard ok else {
                if let lid = existingLockId { appState.endEngineLock(lid) }
                return
            }
        }

        isRebootingVPS = true
        lastError = nil
        let wasVpnConnected = appState.clashConnected || appState.effectiveClashOn
        let prevUptime = self.vpsUptimeSeconds ?? 0
        let usesCustomSni = cfgSnapshot.selfSniEnabled && !Self.isForeignOrMissingSni(cfgSnapshot.effectiveServerName, serverIp: cfgSnapshot.serverIp)
        let visionPort = Int(cfgSnapshot.visionPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 443

        var steps = [
            EngineLockStep(title: appState.tr("Отправка команды перезагрузки VPS", "Sending VPS reboot command"), status: .active),
            EngineLockStep(title: appState.tr("Ожидание перезагрузки сервера и служб (x-ui / Caddy / Hysteria2)", "Waiting for VPS kernel & services (x-ui / Caddy / Hysteria2)"), status: .pending),
            EngineLockStep(title: appState.tr("Восстановление туннеля и проверка маршрутов", "Restoring tunnel & verifying routes"), status: .pending)
        ]
        let lockId: UUID
        if let existing = existingLockId {
            appState.extendEngineLock(existing, timeout: 180.0)
            lockId = existing
        } else {
            lockId = appState.beginEngineLock(
                title: appState.tr("Перезагрузка VPS", "Rebooting VPS"),
                stage: steps[0].title,
                icon: "server.rack",
                timeout: 170.0
            )
        }
        appState.updateEngineSteps(lockId, stage: steps[0].title, steps: steps)

        struct RebootProbePayload: Encodable {
            let prevUptime: Int
            let visionPort: Int
            let usesCustomSni: Bool
        }
        let probeStdin = try? JSONEncoder().encode(
            RebootProbePayload(prevUptime: prevUptime, visionPort: visionPort, usesCustomSni: usesCustomSni)
        )
        let probePy = #"""
import json, os, socket, subprocess, sys, time

cfg = json.loads(sys.stdin.read() or "{}")
prev_up = int(cfg.get("prevUptime") or 0)
v_port = int(cfg.get("visionPort") or 443)
uses_sni = bool(cfg.get("usesCustomSni", False))

def read_up():
    try:
        return int(float(open("/proc/uptime", encoding="utf-8").read().split()[0]))
    except Exception:
        return 0

def svc_active(name):
    try:
        return subprocess.run(["systemctl", "is-active", name], text=True, capture_output=True, timeout=2).stdout.strip() == "active"
    except Exception:
        return False

def port_open(p):
    try:
        with socket.create_connection(("127.0.0.1", p), timeout=0.6):
            return True
    except Exception:
        return False

up_now = read_up()
if prev_up > 0 and up_now >= prev_up and up_now > 180:
    print(json.dumps({"ready": False, "stillShuttingDown": True, "uptimeSeconds": up_now}))
    raise SystemExit(0)

deadline = time.time() + 10.0
ready = False
xui_ok = False
port_ok = False
while time.time() < deadline:
    xui_ok = svc_active("x-ui")
    port_ok = port_open(v_port)
    caddy_ok = (not uses_sni) or (not os.path.exists("/etc/caddy/Caddyfile")) or svc_active("caddy")
    hy2_ok = (not uses_sni) or (not os.path.exists("/etc/hysteria/config.yaml")) or svc_active("hysteria-server")
    if xui_ok and port_ok and caddy_ok and hy2_ok:
        ready = True
        break
    time.sleep(0.5)

print(json.dumps({"ready": ready, "uptimeSeconds": read_up(), "xui": xui_ok, "portReady": port_ok}))
"""#
        let probeB64 = Data(probePy.utf8).base64EncodedString()
        let probeCmd = "python3 -c 'import base64; exec(base64.b64decode(\"\(probeB64)\").decode(\"utf-8\"))'"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            self.sshSerialQueue.sync {
                self.closeMuxMaster(config: cfgSnapshot)
            }
            let (rc, _, errOut) = self.sshSerialQueue.sync {
                self.runSshOnce(
                    config: cfgSnapshot,
                    timeout: 8,
                    remoteCmd: "nohup sh -c 'sleep 1; systemctl reboot' >/dev/null 2>&1 &",
                    useMux: false
                )
            }
            self.sshSerialQueue.sync {
                self.closeMuxMaster(config: cfgSnapshot)
            }
            guard rc == 0 || rc == 255 else {
                DispatchQueue.main.async {
                    self.isRebootingVPS = false
                    appState.endEngineLock(lockId)
                    let shortErr = errOut.split(separator: "\n").last.map(String.init) ?? ""
                    self.lastError = appState.tr("Не удалось отправить reboot по SSH", "SSH reboot failed") + (shortErr.isEmpty ? "" : " (\(String(shortErr.prefix(80))))")
                }
                return
            }

            steps[0].status = .done
            steps[1].status = .active
            appState.updateEngineSteps(lockId, stage: steps[1].title, steps: steps)
            Thread.sleep(forTimeInterval: 12.0)

            var backOnline = false
            var bootedUptime = 0
            for attempt in 1...24 {
                appState.updateEngineStage(
                    lockId,
                    appState.tr(
                        "Ожидание перезагрузки сервера и служб (\(attempt)/24)…",
                        "Waiting for VPS & services (\(attempt)/24)…"
                    )
                )
                let (pRc, pOut, _) = self.sshSerialQueue.sync {
                    self.runSshOnce(
                        config: cfgSnapshot,
                        timeout: 15,
                        remoteCmd: probeCmd,
                        stdinData: probeStdin,
                        useMux: false
                    )
                }
                if pRc == 0,
                   let idx = pOut.firstIndex(of: "{"),
                   let data = String(pOut[idx...]).data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let up = obj["uptimeSeconds"] as? Int {
                        bootedUptime = up
                    }
                    if (obj["ready"] as? Bool) == true {
                        backOnline = true
                        break
                    }
                }
                Thread.sleep(forTimeInterval: 5.0)
            }

            steps[1].status = .done
            steps[2].status = .active
            appState.updateEngineSteps(lockId, stage: steps[2].title, steps: steps)
            self.sshSerialQueue.sync {
                self.closeMuxMaster(config: cfgSnapshot)
            }

            appState.recoverAfterVpsReboot(wasConnected: wasVpnConnected, lockId: lockId) {
                DispatchQueue.main.async {
                    steps[2].status = .done
                    appState.updateEngineSteps(lockId, stage: steps[2].title, steps: steps)
                    self.isRebootingVPS = false
                    appState.endEngineLock(lockId)
                    if backOnline {
                        self.vpsUptimeSeconds = bootedUptime
                        self.vpsUptimeFetchedAt = Date().timeIntervalSince1970
                        self.vpsRebootRequired = false
                        self.persistUptimeState()
                        self.statusNote = appState.tr(
                            "VPS перезагружен, туннель и маршруты восстановлены.",
                            "VPS rebooted; tunnel & routes restored."
                        )
                        appState.showToast(self.statusNote)
                        self.refreshServerHealth(configStore: configStore, appState: appState, silent: true)
                    } else {
                        self.lastError = appState.tr(
                            "VPS не ответил по SSH / x-ui за 120 с — проверь панель хостинга.",
                            "VPS did not answer SSH / x-ui within 120s — check hosting console."
                        )
                        appState.showToast(self.lastError ?? "", importance: .critical)
                    }
                }
            }
        }
    }

    /// Idempotently creates or reuses an SSH `Host` alias in `~/.ssh/config` (with `.shytokryto.bak` backup)
    /// when a VPS is connected via raw `user@IP` so `ssh vps-<cc>` works out of the box.
    func ensureSshConfigAlias(configStore: ConfigStore) {
        Self.ensureSshConfigAlias(configStore: configStore)
    }

    static func ensureSshConfigAlias(configStore: ConfigStore) {
        guard SecretsVault.sandboxRootUrl == nil else { return }
        let ip = configStore.config.serverIp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isSafeSshToken(ip) else { return }
        let normalizedKey = normalizePortableSshKeyPath(configStore.config.sshKeyPath)
        if normalizedKey != configStore.config.sshKeyPath {
            configStore.config.sshKeyPath = normalizedKey
        }
        let rawTargetInput = configStore.config.sshTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedTarget = Self.splitSshTargetAndPort(rawTargetInput)
        let rawTarget = isSafeSshToken(parsedTarget.hostTarget) ? parsedTarget.hostTarget : ""
        let targetPort = (parsedTarget.port.flatMap { isSafeSshToken($0) ? $0 : nil }) ?? ""
        let wantPortNorm = targetPort.isEmpty ? "22" : targetPort
        let keyPath = isSafeSshKeyPath(normalizedKey) ? normalizedKey : ""
        let expandedKeyPath = keyPath.isEmpty ? "" : NSString(string: keyPath).expandingTildeInPath
        let hostOnly = rawTarget.split(separator: "@", maxSplits: 1).last.map(String.init) ?? rawTarget
        let isUnconfiguredBareAlias = !rawTarget.isEmpty && !rawTarget.contains("@") && !hostOnly.contains(".") && !hostOnly.contains(":")
        let isRawIpOrUserHost = rawTarget.isEmpty || rawTarget.contains("@") || rawTarget == ip || (isUnconfiguredBareAlias && !hasDefinedSshHostAlias(rawTarget))
        let userPart: String = {
            if let at = rawTarget.firstIndex(of: "@") {
                let u = String(rawTarget[..<at]).trimmingCharacters(in: .whitespacesAndNewlines)
                return (!u.isEmpty && isSafeSshToken(u)) ? u : "root"
            }
            return "root"
        }()

        let fm = FileManager.default
        let sshDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        let cfgUrl = sshDir.appendingPathComponent("config")
        let existingText = (try? String(contentsOf: cfgUrl, encoding: .utf8)) ?? ""

        // Parse existing Host -> HostName blocks so we never duplicate an alias already pointing to `ip` on the same port
        var existingAliasForIp: String? = nil
        var takenAliases = Set<String>()
        var currentHosts: [String] = []
        var currentHostName: String = ""
        var currentPort: String = ""
        func flushBlock() {
            if !currentHosts.isEmpty {
                for h in currentHosts { takenAliases.insert(h.lowercased()) }
                let blockPortNorm = currentPort.isEmpty ? "22" : currentPort
                if currentHostName == ip,
                   blockPortNorm == wantPortNorm,
                   let first = currentHosts.first(where: { !$0.contains("*") && !$0.contains("?") }) {
                    existingAliasForIp = first
                }
            }
            currentHosts = []
            currentHostName = ""
            currentPort = ""
        }
        for line in existingText.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let parts = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count >= 2 else { continue }
            let key = parts[0].lowercased()
            if key == "host" {
                flushBlock()
                currentHosts = Array(parts.dropFirst())
            } else if key == "hostname" {
                currentHostName = parts[1]
            } else if key == "port" {
                currentPort = parts[1]
            }
        }
        flushBlock()

        if let foundAlias = existingAliasForIp {
            if isRawIpOrUserHost {
                configStore.config.sshTarget = foundAlias
            }
            return
        }

        guard isRawIpOrUserHost else {
            if existingText.contains("# shytokryto managed VPS alias") {
                var outLines: [String] = []
                var inTarget = false
                var changed = false
                for ln in existingText.components(separatedBy: .newlines) {
                    let parts = ln.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0.isWhitespace }).map(String.init)
                    if parts.count >= 2, parts[0].lowercased() == "host" {
                        inTarget = parts.dropFirst().contains(rawTarget)
                    } else if inTarget, parts.count >= 2, parts[0].lowercased() == "hostname", parts[1] != ip {
                        outLines.append("    HostName \(ip)")
                        changed = true
                        continue
                    }
                    outLines.append(ln)
                }
                if changed {
                    let bakUrl = sshDir.appendingPathComponent("config.shytokryto.bak")
                    if !fm.fileExists(atPath: bakUrl.path) {
                        try? fm.copyItem(at: cfgUrl, to: bakUrl)
                        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: bakUrl.path)
                    }
                    let txt = outLines.joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
                    try? txt.write(to: cfgUrl, atomically: true, encoding: .utf8)
                    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cfgUrl.path)
                }
            }
            return
        }

        let ccRaw = configStore.config.vpsCountryCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ccClean = (ccRaw.count == 2 && ccRaw.allSatisfy { $0.isASCII && $0.isLetter }) ? ccRaw : "main"
        let baseAlias = "vps-\(ccClean)"
        var chosenAlias = baseAlias
        var suffix = 2
        while takenAliases.contains(chosenAlias.lowercased()) {
            chosenAlias = "\(baseAlias)-\(suffix)"
            suffix += 1
        }
        guard isSafeSshToken(chosenAlias), isSafeSshToken(ip), isSafeSshToken(userPart) else { return }

        do {
            if !fm.fileExists(atPath: sshDir.path) {
                try fm.createDirectory(at: sshDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            let bakUrl = sshDir.appendingPathComponent("config.shytokryto.bak")
            if fm.fileExists(atPath: cfgUrl.path) && !fm.fileExists(atPath: bakUrl.path) {
                try? fm.copyItem(at: cfgUrl, to: bakUrl)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: bakUrl.path)
            }
            let resolvedAliasKey = resolveLocalSshKeyPath(sshTarget: rawTarget, explicitKeyPath: (!keyPath.isEmpty && fm.fileExists(atPath: expandedKeyPath)) ? keyPath : "")
            var blockLines = [
                "# shytokryto managed VPS alias",
                "Host \(chosenAlias)",
                "    HostName \(ip)",
                "    User \(userPart)",
            ]
            if !targetPort.isEmpty && targetPort != "22" {
                blockLines.append("    Port \(targetPort)")
            }
            blockLines.append(contentsOf: [
                "    ServerAliveInterval 30",
                "    ServerAliveCountMax 3",
                "    IdentityAgent none",
                "    IdentitiesOnly yes"
            ])
            if !resolvedAliasKey.portable.isEmpty && isSafeSshToken(resolvedAliasKey.portable) {
                blockLines.append("    IdentityFile \(resolvedAliasKey.portable)")
            }
            let blockText = blockLines.joined(separator: "\n")
            let rawLines = existingText.components(separatedBy: .newlines)
            var newLines: [String] = []
            if let starIdx = rawLines.firstIndex(where: { ln in
                let parts = ln.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "=", with: " ").split(whereSeparator: { $0.isWhitespace }).map(String.init)
                return parts.count >= 2 && parts[0].lowercased() == "host" && parts.dropFirst().contains("*")
            }) {
                newLines.append(contentsOf: rawLines[..<starIdx])
                if !newLines.isEmpty && !newLines.last!.trimmingCharacters(in: .whitespaces).isEmpty {
                    newLines.append("")
                }
                newLines.append(blockText)
                newLines.append("")
                newLines.append(contentsOf: rawLines[starIdx...])
            } else {
                let trimmedExisting = existingText.trimmingCharacters(in: .newlines)
                if !trimmedExisting.isEmpty {
                    newLines.append(trimmedExisting)
                    newLines.append("")
                }
                newLines.append(blockText)
            }
            let newContent = newLines.joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
            try newContent.write(to: cfgUrl, atomically: true, encoding: .utf8)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cfgUrl.path)
            configStore.config.sshTarget = chosenAlias
        } catch {
            // Keep raw user@IP if ~/.ssh/config is read-only
        }
    }

    /// Lightweight on-demand SSH check for CPU/RAM/Disk load, active services, and pending Ubuntu / 3x-ui / Hysteria2 updates.
    func refreshServerHealth(configStore: ConfigStore, appState: AppState, checkReleases: Bool = true, refreshAptLists: Bool = false, silent: Bool = false) {
        guard !isCheckingHealth, !isSyncingKeys, !isUpdatingStack, !isRebootingVPS else { return }
        let cfgSnapshot = configStore.config
        guard cfgSnapshot.routingMode.usesVps, cfgSnapshot.hasConfiguredVps else { return }
        let targetLabel = resolvedSshTarget(config: cfgSnapshot)
        guard !targetLabel.isEmpty else { return }

        isCheckingHealth = true
        if !silent {
            lastError = nil
        }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let py = "import json\nres = {}\n" + Self.telemetryPythonCollector + "\n_collect_telemetry(res, check_remote_releases=\(checkReleases ? "True" : "False"), refresh_apt_lists=\(refreshAptLists ? "True" : "False"))\nprint(json.dumps(res))\n"
            let b64 = Data(py.utf8).base64EncodedString()
            let sshTimeout = refreshAptLists ? 55 : 12
            let (rc, out, errOut) = self.runSsh(config: cfgSnapshot, timeout: sshTimeout, remoteCmd: "echo '\(b64)' | base64 -d | python3", retryOnTimeout: true)
            DispatchQueue.main.async {
                self.isCheckingHealth = false
                guard rc == 0,
                      let start = out.firstIndex(of: "{"),
                      let data = String(out[start...]).data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String],
                      !obj.isEmpty else {
                    if !silent {
                        self.lastError = Self.friendlySshError(errOut, target: targetLabel, lang: appState.lang)
                    }
                    return
                }
                self.lastError = nil
                self.parseAndPersistTelemetry(from: obj, config: configStore.config)
                appState.notifyStatusIcon()
                appState.notifyReactiveDiagDirty(["vps_ports", "vps_sni", "vps_ssh", "vps_remote_profile", "vps_configured"])
                if !silent {
                    appState.showToast(appState.tr("Состояние и обновления VPS проверены", "VPS health & updates checked"))
                }
            }
        }
    }

    func refreshServerHealthIfStale(configStore: ConfigStore, appState: AppState, maxAge: TimeInterval = 180) {
        guard !SecretsVault.isCliTestMode && SecretsVault.sandboxRootUrl == nil else { return }
        guard configStore.config.routingMode.usesVps, configStore.config.hasConfiguredVps else { return }
        if let h = currentHealth(for: configStore.config),
           Date().timeIntervalSince1970 - h.fetchedAt < maxAge {
            return
        }
        refreshServerHealth(configStore: configStore, appState: appState, checkReleases: true, silent: true)
    }

    /// Safe 1-Click VPS Stack Update (or Disk Cleanup when `cleanOnly == true`):
    /// Holds `EngineLock` so Kill Switch & anti-fraud block any leaks while VPS services restart,
    /// backs up SQLite/Caddy/Hysteria configs, upgrades Ubuntu packages + Caddy + 3x-ui + Hysteria2, and verifies all services.
    func updateServerStackOnVPS(configStore: ConfigStore, appState: AppState, cleanOnly: Bool = false, completion: ((Bool) -> Void)? = nil) {
        guard !isUpdatingStack, !isSyncingKeys, !isRebootingVPS, !appState.isEngineLocked else {
            DispatchQueue.main.async { completion?(false) }
            return
        }
        let cfgSnapshot = configStore.config
        let targetLabel = resolvedSshTarget(config: cfgSnapshot)
        guard !targetLabel.isEmpty else {
            lastError = L(appState.lang, "Укажи SSH-адрес сервера", "Specify server SSH address")
            DispatchQueue.main.async { completion?(false) }
            return
        }
        let usesCustomSni = cfgSnapshot.selfSniEnabled && !Self.isForeignOrMissingSni(cfgSnapshot.effectiveServerName, serverIp: cfgSnapshot.serverIp)

        isUpdatingStack = true
        lastError = nil
        let lockTitle = cleanOnly
            ? appState.tr("Очистка логов VPS", "Cleaning VPS Logs")
            : appState.tr("Обновление стека VPS", "Updating VPS Stack")
        let initialStage = cleanOnly
            ? appState.tr("Сбрасываю journald, файлы логов Xray/Caddy и кэш apt без обрыва туннеля…", "Purging journald, Xray/Caddy logs & apt cache without dropping the tunnel…")
            : appState.tr("Перепроверяю актуальность пакетов и служб на VPS перед обновлением (защита от утечек активна)…", "Re-checking VPS packages & daemons before updating (leak lock active)…")
        updateStageText = initialStage

        let lockId = appState.beginEngineLock(
            title: lockTitle,
            stage: initialStage,
            icon: "server.rack",
            timeout: cleanOnly ? 65.0 : 450.0
        )

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let updatePyBody = #"""
import datetime, glob, json, os, platform, re, shutil, subprocess, sys, tarfile, tempfile, time, urllib.parse, urllib.request

clean_only = __CLEAN_ONLY__
uses_custom_sni = __USES_CUSTOM_SNI__
res = {"updatedItems": "", "alreadyUpToDate": "0"}
updated_items = []
env = dict(os.environ, DEBIAN_FRONTEND="noninteractive")

mach = platform.machine().lower()
arch = "arm64" if mach in ("aarch64", "arm64") else "amd64"

def parse_ver(s):
    m = re.search(r"(\d+\.\d+(?:\.\d+)?)", s or "")
    return [int(x) for x in m.group(1).split(".")] if m else []

def is_newer(inst_s, lat_s):
    a, b = parse_ver(inst_s), parse_ver(lat_s)
    if not a or not b:
        return False
    n = max(len(a), len(b))
    for i in range(n):
        av = a[i] if i < len(a) else 0
        bv = b[i] if i < len(b) else 0
        if bv != av:
            return bv > av
    return False

def gh_release(repo):
    rq = urllib.request.Request(f"https://api.github.com/repos/{repo}/releases/latest", headers={"User-Agent": "shytokryto/0.1.0", "Accept": "application/vnd.github+json"})
    with urllib.request.urlopen(rq, timeout=6.0) as rp:
        return json.loads(rp.read().decode("utf-8", errors="ignore"))

def svc_active(name):
    try:
        return subprocess.run(["systemctl", "is-active", name], text=True, capture_output=True, timeout=3).stdout.strip() == "active"
    except Exception:
        return False

def _download_fast(url, dst):
    import concurrent.futures
    ua = "shytokryto/0.1.0"
    final_url = url
    cl = 0
    ar = ""
    try:
        hrq = urllib.request.Request(url, method="HEAD", headers={"User-Agent": ua})
        with urllib.request.urlopen(hrq, timeout=12) as hrp:
            final_url = hrp.geturl() or url
            cl = int(hrp.headers.get("Content-Length") or 0)
            ar = str(hrp.headers.get("Accept-Ranges") or "").lower()
    except Exception:
        pass
    if cl >= 2 * 1024 * 1024 and "bytes" in ar:
        chunk_sz = 2 * 1024 * 1024
        ranges = [(s, min(cl - 1, s + chunk_sz - 1)) for s in range(0, cl, chunk_sz)]
        with open(dst, "wb") as fp_pre:
            fp_pre.truncate(cl)
        fd = os.open(dst, os.O_RDWR)
        try:
            def _fetch_chunk(span):
                s, e = span
                last_err = None
                for _attempt in range(3):
                    try:
                        crq = urllib.request.Request(final_url, headers={"User-Agent": ua, "Range": f"bytes={s}-{e}"})
                        with urllib.request.urlopen(crq, timeout=60) as crp:
                            data = crp.read()
                        if len(data) != (e - s + 1):
                            raise RuntimeError(f"Short chunk {len(data)} vs {e - s + 1}")
                        os.pwrite(fd, data, s)
                        return len(data)
                    except Exception as exc:
                        last_err = exc
                raise last_err
            with concurrent.futures.ThreadPoolExecutor(max_workers=16) as pool:
                total = sum(pool.map(_fetch_chunk, ranges))
            if total == cl:
                return
        except Exception:
            pass
        finally:
            try:
                os.close(fd)
            except Exception:
                pass
    try:
        os.unlink(dst)
    except Exception:
        pass
    frq = urllib.request.Request(url, headers={"User-Agent": ua})
    with urllib.request.urlopen(frq, timeout=180) as frp, open(dst, "wb") as out_fp:
        shutil.copyfileobj(frp, out_fp)

apt_cnt = 0
xui_tag = ""
xui_need = False
hy_tag = ""
hy_need = False

if not clean_only:
    # 0. Pre-update live re-verification (in case another user/SSH console already updated the server)
    if shutil.which("apt-get"):
        subprocess.run(["apt-get", "update", "-o", "DPkg::Lock::Timeout=120", "-y"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=90)
        pre = subprocess.run(["apt-get", "-s", "-o", "Debug::NoLocking=true", "upgrade"], text=True, capture_output=True, timeout=10).stdout
        apt_cnt = sum(1 for ln in pre.splitlines() if ln.startswith("Inst "))
    if os.path.exists("/usr/local/x-ui/x-ui"):
        try:
            cur_xui = subprocess.run(["/usr/local/x-ui/x-ui", "-v"], text=True, capture_output=True, timeout=4).stdout.strip()
            rel = gh_release("MHSanaei/3x-ui")
            xui_tag = str(rel.get("tag_name") or "").strip()
            xui_need = bool(xui_tag and is_newer(cur_xui, xui_tag))
        except Exception:
            pass
    if os.path.exists("/usr/local/bin/hysteria"):
        try:
            cur_hy = subprocess.run(["/usr/local/bin/hysteria", "version"], text=True, capture_output=True, timeout=4).stdout
            rel_h = gh_release("apernet/hysteria")
            hy_tag = str(rel_h.get("tag_name") or "").strip()
            hy_need = bool(hy_tag and is_newer(cur_hy, hy_tag))
        except Exception:
            pass

    all_svcs_ok = svc_active("x-ui")
    if uses_custom_sni:
        if os.path.exists("/etc/caddy/Caddyfile") and not svc_active("caddy"):
            all_svcs_ok = False
        if os.path.exists("/etc/hysteria/config.yaml") and not svc_active("hysteria-server"):
            all_svcs_ok = False
        if os.path.exists("/etc/systemd/system/shytokryto-subgen.timer"):
            if not svc_active("shytokryto-subgen.timer"):
                all_svcs_ok = False
            else:
                sr = subprocess.run(["systemctl", "show", "-p", "Result", "--value", "shytokryto-subgen.service"], text=True, capture_output=True, timeout=3).stdout.strip()
                if sr and sr not in ("success", ""):
                    all_svcs_ok = False
                else:
                    sub_ts_chk = 0
                    ps_chk = "/etc/shytokryto/provider_status.json"
                    if os.path.exists(ps_chk):
                        try:
                            ps_obj = json.load(open(ps_chk, encoding="utf-8"))
                            sub_ts_chk = max(
                                sub_ts_chk,
                                int(ps_obj.get("lastLiveSuccessAt") or 0),
                                int(ps_obj.get("updatedAt") or 0),
                                int(os.path.getmtime(ps_chk)),
                            )
                        except Exception:
                            pass
                    for _prop in ("ExecMainExitTimestampRealtime", "ExecMainExitTimestamp", "StateChangeTimestamp"):
                        try:
                            raw_t = subprocess.run(["systemctl", "show", "-p", _prop, "--value", "shytokryto-subgen.service"], text=True, capture_output=True, timeout=3).stdout.strip()
                            if raw_t and raw_t not in ("0", "n/a"):
                                if raw_t.isdigit():
                                    v_t = int(raw_t)
                                    sub_ts_chk = max(sub_ts_chk, v_t // 1_000_000 if v_t > 10_000_000_000 else v_t)
                                else:
                                    ep_t = subprocess.run(["date", "-d", raw_t, "+%s"], text=True, capture_output=True, timeout=2).stdout.strip()
                                    if ep_t.isdigit():
                                        sub_ts_chk = max(sub_ts_chk, int(ep_t))
                        except Exception:
                            pass
                    for _p in glob.glob("/var/www/shytokryto/sub-*/sing-box.json"):
                        try:
                            sub_ts_chk = max(sub_ts_chk, int(os.path.getmtime(_p)))
                        except Exception:
                            pass
                    if sub_ts_chk <= 0 or int(time.time() - sub_ts_chk) > 10800:
                        all_svcs_ok = False

    if apt_cnt == 0 and (not xui_need) and (not hy_need) and all_svcs_ok:
        res["alreadyUpToDate"] = "1"
        _skip_full_update = True
    else:
        _skip_full_update = False
else:
    _skip_full_update = False

if not _skip_full_update:
    if not clean_only:
        # 1. Timestamped config & SQLite backup (keep latest 3 snapshots)
        bk_root = "/root/shytokryto-backups"
        os.makedirs(bk_root, exist_ok=True)
        ts = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%d-%H%M%S")
        bk_dir = os.path.join(bk_root, ts)
        os.makedirs(bk_dir, exist_ok=True)
        for src in ("/etc/x-ui/x-ui.db", "/etc/caddy/Caddyfile", "/etc/hysteria/config.yaml", "/root/shytokryto-server-export.json"):
            if os.path.exists(src):
                shutil.copy2(src, os.path.join(bk_dir, os.path.basename(src)))
        snaps = sorted([d for d in os.listdir(bk_root) if os.path.isdir(os.path.join(bk_root, d))])
        for old_d in snaps[:-3]:
            shutil.rmtree(os.path.join(bk_root, old_d), ignore_errors=True)

    # 2. Reclaim disk space safely
    if clean_only:
        subprocess.run(["journalctl", "--rotate"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["journalctl", "--vacuum-time=1s"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for pat in (
            "/var/log/caddy/*.log", "/var/log/xray/*.log", "/var/log/x-ui*.log", "/usr/local/x-ui/*.log",
            "/var/log/syslog", "/var/log/auth.log", "/var/log/kern.log", "/var/log/ufw.log",
            "/var/log/btmp", "/var/log/wtmp", "/var/log/lastlog", "/var/log/dpkg.log",
            "/var/log/apt/*.log", "/var/log/fail2ban.log", "/var/log/unattended-upgrades/*.log",
        ):
            for fp in glob.glob(pat):
                if os.path.isfile(fp) and not os.path.islink(fp):
                    try:
                        open(fp, "wb").close()
                    except Exception:
                        pass
        for pat in (
            "/var/log/caddy/*.log.*", "/var/log/xray/*.log.*", "/var/log/x-ui*.log.*", "/usr/local/x-ui/*.log.*",
            "/var/log/syslog.*", "/var/log/auth.log.*", "/var/log/kern.log.*", "/var/log/ufw.log.*",
            "/var/log/btmp.*", "/var/log/wtmp.*", "/var/log/dpkg.log.*", "/var/log/apt/*.log.*",
            "/var/log/fail2ban.log.*", "/var/log/unattended-upgrades/*.log.*",
            "/var/log/*.gz", "/var/log/*.1", "/var/log/*.old",
        ):
            for fp in glob.glob(pat):
                if os.path.isfile(fp) and not os.path.islink(fp):
                    try:
                        os.unlink(fp)
                    except Exception:
                        pass
        updated_items.append("logs")
    else:
        subprocess.run(["journalctl", "--vacuum-size=50M"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if shutil.which("apt-get"):
        subprocess.run(["apt-get", "clean"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["apt-get", "-y", "-o", "DPkg::Lock::Timeout=90", "autoremove"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if clean_only:
            updated_items.append("apt-cache")

    if not clean_only:
        # 3. Safe non-interactive Ubuntu/Debian & Caddy apt upgrade
        if shutil.which("apt-get") and apt_cnt > 0:
            try:
                subprocess.run([
                    "apt-get", "-y", "-o", "DPkg::Lock::Timeout=120",
                    "-o", "Dpkg::Options::=--force-confdef",
                    "-o", "Dpkg::Options::=--force-confold",
                    "upgrade"
                ], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=240)
                subprocess.run(["apt-get", "-y", "-o", "DPkg::Lock::Timeout=90", "autoremove"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=90)
                updated_items.append(f"apt({apt_cnt})")
            except Exception:
                pass

        # 4. Update 3x-ui + bundled Xray (preserving /etc/x-ui/x-ui.db)
        if xui_need and xui_tag and os.path.exists("/usr/local/x-ui/x-ui"):
            try:
                dl_url = f"https://github.com/MHSanaei/3x-ui/releases/download/{xui_tag}/x-ui-linux-{arch}.tar.gz"
                with tempfile.TemporaryDirectory() as td:
                    tgz = os.path.join(td, "x-ui.tar.gz")
                    _download_fast(dl_url, tgz)
                    with tarfile.open(tgz, "r:gz") as tf:
                        if "filter" in __import__("inspect").signature(tf.extractall).parameters:
                            tf.extractall(td, filter="data")
                        else:
                            td_abs = os.path.abspath(td)
                            for mem in tf.getmembers():
                                mp = os.path.abspath(os.path.join(td_abs, mem.name))
                                if mp != td_abs and not mp.startswith(td_abs + os.sep):
                                    raise RuntimeError("Unsafe tar path: " + mem.name)
                            tf.extractall(td)
                    extracted = os.path.join(td, "x-ui")
                    if os.path.exists(os.path.join(extracted, "x-ui")):
                        subprocess.run(["systemctl", "stop", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                        bak_xui = "/usr/local/x-ui.shytokryto.bak"
                        shutil.rmtree(bak_xui, ignore_errors=True)
                        shutil.move("/usr/local/x-ui", bak_xui)
                        shutil.move(extracted, "/usr/local/x-ui")
                        os.chmod("/usr/local/x-ui/x-ui", 0o755)
                        if os.path.exists("/usr/local/x-ui/x-ui.sh"):
                            shutil.copy2("/usr/local/x-ui/x-ui.sh", "/usr/bin/x-ui")
                            os.chmod("/usr/bin/x-ui", 0o755)
                        for fn in os.listdir("/usr/local/x-ui/bin"):
                            if fn.startswith("xray"):
                                os.chmod(os.path.join("/usr/local/x-ui/bin", fn), 0o755)
                        xui_db_up = "/etc/x-ui/x-ui.db"
                        if os.path.exists(xui_db_up):
                            import sqlite3
                            con_up = None
                            try:
                                con_up = sqlite3.connect(xui_db_up)
                                tbls_up = {r[0] for r in con_up.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
                                if "clients" in tbls_up and "client_inbounds" in tbls_up:
                                    now_ms_up = int(time.time() * 1000)
                                    cl_row_up = con_up.execute("SELECT id FROM clients WHERE enable=1 ORDER BY id ASC LIMIT 1").fetchone()
                                    if cl_row_up is None:
                                        cl_row_up = con_up.execute("SELECT id FROM clients ORDER BY id ASC LIMIT 1").fetchone()
                                    if cl_row_up is not None:
                                        cid_up = int(cl_row_up[0])
                                        con_up.execute("UPDATE clients SET flow='', enable=1 WHERE id=?", (cid_up,))
                                        con_up.execute("DELETE FROM client_inbounds WHERE inbound_id NOT IN (SELECT id FROM inbounds)")
                                        for ib_id, ib_st_raw in con_up.execute("SELECT id, stream_settings FROM inbounds WHERE protocol='vless' AND enable=1 ORDER BY id ASC").fetchall():
                                            try:
                                                ib_net = str((json.loads(ib_st_raw or "{}")).get("network") or "tcp").lower()
                                            except Exception:
                                                ib_net = "tcp"
                                            ib_flow = "" if ib_net in ("xhttp", "splithttp", "ws", "grpc", "httpupgrade") else "xtls-rprx-vision"
                                            con_up.execute(
                                                "INSERT OR REPLACE INTO client_inbounds (client_id, inbound_id, flow_override, created_at) VALUES (?, ?, ?, ?)",
                                                (cid_up, int(ib_id), ib_flow, now_ms_up),
                                            )
                                        con_up.commit()
                            except Exception:
                                pass
                            finally:
                                if con_up is not None:
                                    try:
                                        con_up.close()
                                    except Exception:
                                        pass
                        subprocess.run(["systemctl", "start", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                        st = subprocess.run(["systemctl", "is-active", "x-ui"], text=True, capture_output=True).stdout.strip()
                        if st != "active":
                            shutil.rmtree("/usr/local/x-ui", ignore_errors=True)
                            shutil.move(bak_xui, "/usr/local/x-ui")
                            subprocess.run(["systemctl", "start", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                        else:
                            updated_items.append(f"3x-ui({xui_tag})")
            except Exception:
                pass

        # 5. Update Hysteria2 binary if installed
        if hy_need and hy_tag and os.path.exists("/usr/local/bin/hysteria"):
            try:
                enc_tag = urllib.parse.quote(hy_tag, safe="")
                hy_url = f"https://github.com/apernet/hysteria/releases/download/{enc_tag}/hysteria-linux-{arch}"
                tmp_hy = "/usr/local/bin/hysteria.new"
                _download_fast(hy_url, tmp_hy)
                os.chmod(tmp_hy, 0o755)
                if subprocess.run([tmp_hy, "version"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=4).returncode == 0:
                    shutil.copy2("/usr/local/bin/hysteria", "/usr/local/bin/hysteria.shytokryto.bak")
                    os.replace(tmp_hy, "/usr/local/bin/hysteria")
                    updated_items.append(f"hysteria({hy_tag.split('/')[-1]})")
                else:
                    os.unlink(tmp_hy)
            except Exception:
                pass

    # 6. Ensure all required daemons are running cleanly (never restart active tunnels on clean_only)
    if not clean_only:
        subprocess.run(["systemctl", "restart", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if uses_custom_sni:
            if os.path.exists("/etc/caddy/Caddyfile"):
                subprocess.run(["systemctl", "restart", "caddy"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if os.path.exists("/etc/hysteria/config.yaml"):
                subprocess.run(["systemctl", "restart", "hysteria-server"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if os.path.exists("/etc/systemd/system/shytokryto-subgen.timer"):
                subprocess.run(["systemctl", "enable", "--now", "shytokryto-subgen.timer"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                subprocess.run(["systemctl", "start", "shytokryto-subgen.service"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        if os.path.exists("/usr/local/x-ui/x-ui") and not svc_active("x-ui"):
            subprocess.run(["systemctl", "start", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if uses_custom_sni:
            if os.path.exists("/etc/caddy/Caddyfile") and not svc_active("caddy"):
                subprocess.run(["systemctl", "start", "caddy"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if os.path.exists("/etc/hysteria/config.yaml") and not svc_active("hysteria-server"):
                subprocess.run(["systemctl", "start", "hysteria-server"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if os.path.exists("/etc/systemd/system/shytokryto-subgen.timer") and not svc_active("shytokryto-subgen.timer"):
                subprocess.run(["systemctl", "enable", "--now", "shytokryto-subgen.timer"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

res["updatedItems"] = ", ".join(updated_items)
"""#
                .replacingOccurrences(of: "__CLEAN_ONLY__", with: cleanOnly ? "True" : "False")
                .replacingOccurrences(of: "__USES_CUSTOM_SNI__", with: usesCustomSni ? "True" : "False")
            let updatePy = updatePyBody + "\n" + Self.telemetryPythonCollector + "\n_collect_telemetry(res, check_remote_releases=\(cleanOnly ? "False" : "True"))\nprint(json.dumps(res))\n"

            let b64 = Data(updatePy.utf8).base64EncodedString()
            let (rc, out, errOut) = self.runSsh(config: cfgSnapshot, timeout: cleanOnly ? 50 : 420, remoteCmd: "echo '\(b64)' | base64 -d | python3")

            DispatchQueue.main.async {
                self.isUpdatingStack = false
                self.updateStageText = ""
                guard rc == 0,
                      let start = out.firstIndex(of: "{"),
                      let data = String(out[start...]).data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String],
                      !obj.isEmpty else {
                    appState.endEngineLock(lockId)
                    let errMsg = Self.friendlySshError(errOut, target: targetLabel, lang: appState.lang)
                    self.lastError = errMsg
                    appState.showToast(errMsg)
                    completion?(false)
                    return
                }
                self.lastError = nil
                self.parseAndPersistTelemetry(from: obj, config: configStore.config)
                appState.notifyStatusIcon()
                let items = (obj["updatedItems"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let alreadyUpToDate = (obj["alreadyUpToDate"] == "1")
                let needsKernelReboot = !cleanOnly && (obj["rebootRequired"] == "1")
                let msg: String
                if cleanOnly {
                    msg = appState.tr("Все логи и кэш на VPS очищены без перезапуска туннеля", "All VPS logs & cache cleared without restarting the tunnel")
                } else if alreadyUpToDate {
                    msg = appState.tr("Повторная проверка: стек VPS уже обновлён, все службы активны — перезапуск не потребовался", "Re-checked: VPS stack is already up to date and active — no restart needed")
                } else if items.isEmpty {
                    msg = appState.tr("Все пакеты и ядра на VPS уже актуальны, службы проверены", "All VPS packages & cores are already up to date")
                } else if needsKernelReboot {
                    msg = appState.tr("Стек VPS обновлён (\(items)), требуется перезагрузка ядра — запускаю безопасный ребут…", "VPS stack updated (\(items)), kernel reboot needed — starting safe reboot…")
                } else {
                    msg = appState.tr("Стек VPS обновлён (\(items)), все службы активны", "VPS stack updated (\(items)), all services active")
                }
                self.statusNote = msg
                appState.showToast(msg)
                if needsKernelReboot {
                    appState.extendEngineLock(lockId, timeout: 180.0)
                    self.safeRebootVPS(configStore: configStore, appState: appState, alreadyConfirmed: true, existingLockId: lockId)
                } else {
                    appState.endEngineLock(lockId)
                    if !cleanOnly && !alreadyUpToDate && appState.clashConnected {
                        DispatchQueue.global(qos: .userInitiated).async {
                            appState.flushActiveCoreConnectionsSync()
                            DispatchQueue.main.async {
                                appState.measureDelays(silent: true)
                                appState.scheduleAutoIpRefresh(delay: 0.8)
                            }
                        }
                    } else if appState.clashConnected {
                        appState.measureDelays()
                    }
                }
                completion?(true)
            }
        }
    }

    @Published var isApplyingLogging: Bool = false

    /// Configures server logging policy on VPS:
    ///   - `enabled == false` (No-Logs default): Caddy `log { output discard }`, Xray `loglevel: none, access: none`,
    ///     journald `MaxRetentionSec=1d` + immediate vacuum of existing logs.
    ///   - `enabled == true`: journald `MaxRetentionSec=<days>d`, Caddy file log / Xray `warning`.
    func applyServerLoggingPolicy(
        enabled: Bool,
        retentionDays: Int,
        configStore: ConfigStore,
        appState: AppState,
        completion: ((Bool, String) -> Void)? = nil
    ) {
        guard !isApplyingLogging, !isProvisioningVPS, !isSyncingKeys, !isUpdatingStack, !isRebootingVPS, !isRotatingKeys, !appState.isEngineLocked else {
            completion?(false, appState.tr("Другая операция VPS уже выполняется", "Another VPS operation is already in progress"))
            return
        }
        let cfg = configStore.config
        let target = resolvedSshTarget(config: cfg)
        guard cfg.hasConfiguredVps, !target.isEmpty else {
            completion?(false, appState.tr("VPS не настроен", "VPS not configured"))
            return
        }
        let days = [1, 3, 7, 30].contains(retentionDays) ? retentionDays : 3
        isApplyingLogging = true
        let lockId = appState.beginEngineLock(
            title: appState.tr("Политика логирования VPS", "VPS Logging Policy"),
            stage: appState.tr("Настраиваю журналы и службы на VPS…", "Updating VPS journals and services…"),
            icon: "lock.doc",
            timeout: 25.0
        )
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let cmd = #"""
/usr/bin/python3 -c '
import json, os, re, shutil, sqlite3, subprocess
enabled = __ENABLED__
days = __DAYS__

def _strip_caddy_log_blocks(src):
    pat = re.compile(r"(?m)^[ \t]*log[ \t]*\{")
    out = src
    while True:
        m = pat.search(out)
        if not m:
            break
        start = m.start()
        i = m.end() - 1
        depth = 0
        in_str = False
        esc = False
        n = len(out)
        while i < n:
            ch = out[i]
            if in_str:
                if esc:
                    esc = False
                elif ch == "\\":
                    esc = True
                elif ch == "\"":
                    in_str = False
            else:
                if ch == "#":
                    while i < n and out[i] != "\n":
                        i += 1
                    continue
                elif ch == "\"":
                    in_str = True
                elif ch == "{":
                    depth += 1
                elif ch == "}":
                    depth -= 1
                    if depth == 0:
                        i += 1
                        while i < n and out[i] in (" ", "\t"):
                            i += 1
                        if i < n and out[i] == "\r":
                            i += 1
                        if i < n and out[i] == "\n":
                            i += 1
                        break
            i += 1
        if depth != 0:
            break
        out = out[:start] + out[i:]
    return out

# 1. journald retention & Hysteria2 output drop-in
jconf = "/etc/systemd/journald.conf.d/99-shytokryto.conf"
os.makedirs("/etc/systemd/journald.conf.d", exist_ok=True)
if os.path.exists(jconf) and not os.path.exists(jconf + ".shytokryto.bak"):
    shutil.copy2(jconf, jconf + ".shytokryto.bak")
hy_d = "/etc/systemd/system/hysteria-server.service.d"
hy_nolog = os.path.join(hy_d, "nologs.conf")
if enabled:
    txt = f"[Journal]\nSystemMaxUse=100M\nMaxRetentionSec={days}day\n"
    open(jconf, "w", encoding="utf-8").write(txt)
    if os.path.exists(hy_nolog):
        os.unlink(hy_nolog)
        subprocess.run(["systemctl", "daemon-reload"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if os.path.exists("/etc/hysteria/config.yaml"):
            subprocess.run(["systemctl", "restart", "hysteria-server"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["systemctl", "restart", "systemd-journald"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
else:
    txt = "[Journal]\nStorage=volatile\nRuntimeMaxUse=16M\nMaxRetentionSec=1h\n"
    open(jconf, "w", encoding="utf-8").write(txt)
    if os.path.exists("/etc/hysteria/config.yaml"):
        os.makedirs(hy_d, exist_ok=True)
        open(hy_nolog, "w", encoding="utf-8").write("[Service]\nStandardOutput=null\nStandardError=null\nLimitNOFILE=524288\n")
        subprocess.run(["systemctl", "daemon-reload"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["systemctl", "restart", "hysteria-server"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["journalctl", "--rotate"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["journalctl", "--vacuum-time=1s"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["systemctl", "restart", "systemd-journald"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

# 2. Caddy access log policy inside top-level global options block
cf = "/etc/caddy/Caddyfile"
if os.path.exists(cf):
    raw = open(cf, encoding="utf-8", errors="ignore").read()
    if not os.path.exists(cf + ".shytokryto.bak"):
        shutil.copy2(cf, cf + ".shytokryto.bak")
    raw_clean = _strip_caddy_log_blocks(raw)
    if not enabled:
        if re.search(r"(?m)^\{[ \t]*\n", raw_clean):
            raw_clean = re.sub(r"(?m)^(\{[ \t]*\n)", r"\1\tlog {\n\t\toutput discard\n\t}\n", raw_clean, count=1)
        else:
            raw_clean = "{\n\tlog {\n\t\toutput discard\n\t}\n}\n\n" + raw_clean
        for p in ("/var/log/caddy/access.log", "/var/log/xray/access.log", "/var/log/xray/error.log"):
            if os.path.exists(p):
                try: open(p, "w").close()
                except Exception: pass
    if raw_clean != raw:
        shutil.copy2(cf, cf + ".log.bak")
        open(cf + ".tmp", "w", encoding="utf-8").write(raw_clean)
        os.chmod(cf + ".tmp", 0o644)
        os.replace(cf + ".tmp", cf)
        val = subprocess.run(["caddy", "validate", "--config", cf, "--adapter", "caddyfile"], capture_output=True)
        if val.returncode == 0:
            subprocess.run(["systemctl", "reload", "caddy"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        else:
            shutil.copy2(cf + ".log.bak", cf)
            raise SystemExit(1)

# 3. Xray templateConfig in 3x-ui SQLite (opened strictly after stop and closed before start)
db = "/etc/x-ui/x-ui.db"
if os.path.exists(db):
    subprocess.run(["systemctl", "stop", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    con = None
    try:
        con = sqlite3.connect(db)
        row = con.execute("SELECT value FROM settings WHERE key=?", ("xrayTemplateConfig",)).fetchone()
        if row and row[0]:
            tpl = json.loads(row[0])
            log_obj = tpl.setdefault("log", {})
            if enabled:
                log_obj["loglevel"] = "warning"
                log_obj.pop("access", None)
                log_obj.pop("error", None)
                log_obj.pop("dnsLog", None)
            else:
                log_obj["loglevel"] = "none"
                log_obj["access"] = "none"
                log_obj["error"] = "none"
                log_obj["dnsLog"] = False
            new_v = json.dumps(tpl, ensure_ascii=False, indent=2)
            con.execute("DELETE FROM settings WHERE key=?", ("xrayTemplateConfig",))
            con.execute("INSERT INTO settings(key, value) VALUES (?, ?)", ("xrayTemplateConfig", new_v))
            con.commit()
    finally:
        if con is not None:
            try:
                con.close()
            except Exception:
                pass
        subprocess.run(["systemctl", "start", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
print("OK")
'
"""#
                .replacingOccurrences(of: "__ENABLED__", with: enabled ? "True" : "False")
                .replacingOccurrences(of: "__DAYS__", with: String(days))

            let (rc, out, _) = self.runSsh(config: cfg, timeout: 15, remoteCmd: cmd)
            DispatchQueue.main.async {
                appState.endEngineLock(lockId)
                self.isApplyingLogging = false
                if rc == 0 && out.contains("OK") {
                    configStore.config.vpsLoggingEnabled = enabled
                    configStore.config.vpsLogRetentionDays = days
                    configStore.save()
                    appState.notifyReactiveDiagDirty(["vps_sni", "vps_ssh"])
                    let msg = enabled
                        ? appState.tr("Логирование VPS включено (хранение \(days) дн.)", "VPS logging enabled (\(days)d retention)")
                        : appState.tr("Режим без логов (No-Logs) активирован и журналы VPS очищены", "No-Logs mode enabled & VPS journals cleared")
                    appState.showToast(msg)
                    completion?(true, msg)
                } else {
                    let msg = appState.tr("Не удалось обновить политику логирования на VPS по SSH", "Failed to update VPS logging policy over SSH")
                    appState.showToast(msg)
                    completion?(false, msg)
                }
            }
        }
    }

    /// Verifies SSH target / key path over SSH first, then commits changes, pulls keys & syncs subgen.
    func updateVpsSshConnection(
        sshTarget: String,
        sshKeyPath: String,
        configStore: ConfigStore,
        appState: AppState,
        completion: ((Bool, String) -> Void)? = nil
    ) {
        let cleanSsh = sshTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanKey = sshKeyPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSsh.isEmpty else {
            completion?(false, appState.tr("Укажи SSH-адрес сервера", "Enter server SSH address"))
            return
        }
        var probeCfg = configStore.config
        probeCfg.sshTarget = cleanSsh
        probeCfg.sshKeyPath = cleanKey
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let (rc, _, errOut) = self.runSsh(config: probeCfg, timeout: 8, remoteCmd: "echo ok", retryOnTimeout: true)
            DispatchQueue.main.async {
                guard rc == 0 else {
                    let msg = Self.friendlySshError(errOut, target: cleanSsh, lang: appState.lang)
                    self.lastError = msg
                    completion?(false, msg)
                    return
                }
                configStore.config.sshTarget = cleanSsh
                configStore.config.sshKeyPath = cleanKey
                configStore.save()
                self.pullKeysFromVPS(configStore: configStore, appState: appState) { ok, msg in
                    completion?(ok, msg)
                }
            }
        }
    }

    func detectCountryFromServerIpIfNeeded(configStore: ConfigStore) {
        guard !SecretsVault.isCliTestMode && SecretsVault.sandboxRootUrl == nil else { return }
        let ip = configStore.config.serverIp.trimmingCharacters(in: .whitespacesAndNewlines)
        let existingCc = configStore.config.vpsCountryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let lastCheckedIp = UserDefaults.standard.string(forKey: "shytokryto.lastCountryCheckedIp") ?? ""
        if existingCc.count == 2 && existingCc.allSatisfy({ $0.isLetter }) && lastCheckedIp == ip {
            return
        }
        var v4 = in_addr()
        var v6 = in6_addr()
        let isValidIp = ip.withCString { cstr in
            Darwin.inet_pton(AF_INET, cstr, &v4) == 1 || Darwin.inet_pton(AF_INET6, cstr, &v6) == 1
        }
        guard isValidIp,
              let escapedIp = ip.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://ipwho.is/\(escapedIp)") else { return }
        var req = URLRequest(url: url, timeoutInterval: 5.0)
        req.setValue("shytokryto/0.1", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cc = obj["country_code"] as? String, !cc.isEmpty else { return }
            let clean = cc.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard clean.count == 2 && clean.allSatisfy({ $0.isLetter }) else { return }
            DispatchQueue.main.async {
                UserDefaults.standard.set(ip, forKey: "shytokryto.lastCountryCheckedIp")
                if configStore.config.vpsCountryCode.uppercased() != clean {
                    configStore.config.vpsCountryCode = clean
                    configStore.save()
                }
            }
        }.resume()
    }

    /// Best-effort synchronous cleanup of ONLY this Mac's namespaced profiles and unused `sub-*` folders on VPS.
    /// Leaves the VPS stack (`3x-ui`, `Caddy`, `Hysteria2`) and other Macs' profiles untouched.
    @discardableResult
    func removeThisMacProfilesFromVPS(config: ShytokrytoConfig, timeout: Int = 8) -> Bool {
        guard SecretsVault.sandboxRootUrl == nil else { return true }
        guard config.hasConfiguredVps, !resolvedSshTarget(config: config).isEmpty else { return true }
        let payloadObj: [String: Any] = [
            "clientInstanceId": SecretsVault.clientInstanceId(),
            "profileIds": config.profiles.map { $0.id.uuidString },
            "localTokens": config.profiles.map(\.remoteSubToken).filter { !$0.isEmpty }
        ]
        guard let stdinData = try? JSONSerialization.data(withJSONObject: payloadObj) else { return false }
        let remoteCmd = #"""
/usr/bin/python3 -c '
import glob, json, os, shutil, sys
d = json.loads(sys.stdin.read() or "{}")
cid = "".join(c for c in str(d.get("clientInstanceId") or "").lower() if c.isalnum() or c in "_-")
pids_low = set(str(x).strip().lower() for x in (d.get("profileIds") or []) if str(x).strip())
local_toks = set(str(x).strip() for x in (d.get("localTokens") or []) if str(x).strip())
prof_dir = "/etc/shytokryto/profiles"
www_root = "/var/www/shytokryto"
if os.path.isdir(prof_dir):
    for pf in glob.glob(os.path.join(prof_dir, "*.json")):
        bn = os.path.basename(pf)
        if (cid and bn.startswith(f"{cid}__")) or ("__" not in bn and bn[:-5].lower() in pids_low):
            try: os.unlink(pf)
            except Exception: pass
surviving = set()
for jp in ("/etc/shytokryto/subgen.json", "/root/shytokryto-server-export.json"):
    if not os.path.exists(jp):
        continue
    try:
        j_obj = json.load(open(jp, encoding="utf-8"))
        if not isinstance(j_obj, dict):
            continue
        t = str(j_obj.get("subToken") or j_obj.get("remoteSubToken") or "").strip()
        if t and t in local_toks:
            for k in ("subToken", "remoteSubToken", "outputPath", "outputMihomoPath", "remoteSingBoxUrl"):
                j_obj.pop(k, None)
            open(jp + ".tmp", "w", encoding="utf-8").write(json.dumps(j_obj, indent=2, ensure_ascii=False) + "\n")
            os.chmod(jp + ".tmp", 0o600)
            os.replace(jp + ".tmp", jp)
        elif t and jp.endswith("subgen.json"):
            surviving.add(t)
    except Exception:
        pass
if os.path.isdir(prof_dir):
    for pf in glob.glob(os.path.join(prof_dir, "*.json")):
        try:
            t = str(json.load(open(pf, encoding="utf-8")).get("subToken") or "").strip()
            if t: surviving.add(t)
        except Exception:
            pass
if os.path.isdir(www_root):
    for tok in (local_toks - surviving):
        sd = os.path.join(www_root, f"sub-{tok}")
        if os.path.isdir(sd):
            shutil.rmtree(sd, ignore_errors=True)
' >/dev/null 2>&1
"""#
        let (rc, _, _) = runSsh(config: config, timeout: timeout, remoteCmd: remoteCmd, stdinData: stdinData, retryOnce: false)
        return rc == 0
    }

    /// Removes remote profiles created by OTHER Macs from `/etc/shytokryto/profiles/` and sweeps orphan `sub-*` directories.
    func cleanOtherMacsProfilesOnVPS(
        configStore: ConfigStore,
        appState: AppState,
        alreadyConfirmed: Bool = false,
        completion: ((Bool, String) -> Void)? = nil
    ) {
        let cfgSnapshot = configStore.config
        let target = resolvedSshTarget(config: cfgSnapshot)
        guard !isCleaningRemoteProfiles, !isSyncingKeys, !appState.isEngineLocked, !target.isEmpty else { return }
        if !alreadyConfirmed {
            guard confirmDialog(
                title: appState.tr("Удалить профили других Mac с VPS?", "Remove other Macs' profiles from VPS?"),
                message: appState.tr(
                    "С сервера будут удалены клиентские профили и HTTPS-ссылки /sub-*/ (телефоны, ТВ и роутеры, подключённые с других компьютеров Mac, перестанут получать обновления подписки).\n\nПрофили этого Mac и сам VPS останутся без изменений.",
                    "Synced client profiles and /sub-*/ HTTPS links uploaded from other Macs will be revoked from your VPS (phones, TVs, and routers paired from other Macs will stop receiving subscription updates).\n\nThis Mac's profiles and the VPS itself remain untouched."
                ),
                confirmTitle: appState.tr("Очистить с VPS", "Remove from VPS"),
                cancelTitle: appState.tr("Отмена", "Cancel"),
                destructive: true
            ) else { return }
        }

        let myTokens = cfgSnapshot.profiles.map(\.remoteSubToken).filter { !$0.isEmpty }
        let activeTok = cfgSnapshot.activeProfile.remoteSubToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let payloadObj: [String: Any] = [
            "clientInstanceId": SecretsVault.clientInstanceId(),
            "profileIds": cfgSnapshot.profiles.map { $0.id.uuidString },
            "myTokens": myTokens,
            "activeToken": activeTok.isEmpty ? (myTokens.first ?? "") : activeTok
        ]
        guard let stdinData = try? JSONSerialization.data(withJSONObject: payloadObj) else { return }

        isCleaningRemoteProfiles = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let remoteCmd = #"""
/usr/bin/python3 -c '
import glob, json, os, shutil, sys
d = json.loads(sys.stdin.read() or "{}")
cid = "".join(c for c in str(d.get("clientInstanceId") or "").lower() if c.isalnum() or c in "_-")
my_pids_low = set(str(x).strip().lower() for x in (d.get("profileIds") or []) if str(x).strip())
my_toks = set(str(x).strip() for x in (d.get("myTokens") or []) if str(x).strip())
active_tok = str(d.get("activeToken") or "").strip()
prof_dir = "/etc/shytokryto/profiles"
www_root = "/var/www/shytokryto"
del_pf = 0
del_dirs = 0
if os.path.isdir(prof_dir):
    for pf in glob.glob(os.path.join(prof_dir, "*.json")):
        bn = os.path.basename(pf)
        keep = (cid and bn.startswith(f"{cid}__")) or ("__" not in bn and bn[:-5].lower() in my_pids_low)
        if not keep:
            try:
                os.unlink(pf)
                del_pf += 1
            except Exception:
                pass
surviving = set()
for jp in ("/etc/shytokryto/subgen.json", "/root/shytokryto-server-export.json"):
    if not os.path.exists(jp):
        continue
    try:
        j_obj = json.load(open(jp, encoding="utf-8"))
        if not isinstance(j_obj, dict):
            continue
        t = str(j_obj.get("subToken") or j_obj.get("remoteSubToken") or "").strip()
        if t and t not in my_toks:
            if active_tok and jp.endswith("subgen.json"):
                j_obj["subToken"] = active_tok
                j_obj["remoteSubToken"] = active_tok
                j_obj["outputPath"] = f"{www_root}/sub-{active_tok}/sing-box.json"
                j_obj["outputMihomoPath"] = f"{www_root}/sub-{active_tok}/mihomo.yaml"
                j_obj.pop("remoteSingBoxUrl", None)
                surviving.add(active_tok)
            else:
                for k in ("subToken", "remoteSubToken", "outputPath", "outputMihomoPath", "remoteSingBoxUrl"):
                    j_obj.pop(k, None)
            open(jp + ".tmp", "w", encoding="utf-8").write(json.dumps(j_obj, indent=2, ensure_ascii=False) + "\n")
            os.chmod(jp + ".tmp", 0o600)
            os.replace(jp + ".tmp", jp)
        elif t and jp.endswith("subgen.json"):
            surviving.add(t)
    except Exception:
        pass
if os.path.isdir(prof_dir):
    for pf in glob.glob(os.path.join(prof_dir, "*.json")):
        try:
            t = str(json.load(open(pf, encoding="utf-8")).get("subToken") or "").strip()
            if t: surviving.add(t)
        except Exception:
            pass
if os.path.isdir(www_root):
    for sd in glob.glob(os.path.join(www_root, "sub-*")):
        bn = os.path.basename(sd)
        tok = bn[4:] if bn.startswith("sub-") else ""
        if tok and tok not in surviving:
            try:
                shutil.rmtree(sd, ignore_errors=False)
                del_dirs += 1
            except Exception:
                shutil.rmtree(sd, ignore_errors=True)
print(json.dumps({"deletedProfiles": del_pf, "deletedDirs": del_dirs}))
'
"""#
            let (rc, out, errOut) = self.runSsh(config: cfgSnapshot, timeout: 15, remoteCmd: remoteCmd, stdinData: stdinData, retryOnTimeout: true)
            DispatchQueue.main.async {
                self.isCleaningRemoteProfiles = false
                guard rc == 0,
                      let idx = out.firstIndex(of: "{"),
                      let data = String(out[idx...]).data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Int] else {
                    let msg = Self.friendlySshError(errOut, target: target, lang: appState.lang)
                    self.lastError = msg
                    appState.showToast(msg)
                    completion?(false, msg)
                    return
                }
                let dp = obj["deletedProfiles"] ?? 0
                let dd = obj["deletedDirs"] ?? 0
                let msg = (dp == 0 && dd == 0)
                    ? appState.tr("Чужих профилей на VPS не найдено", "No other Macs' profiles found on VPS")
                    : appState.tr("Удалено профилей: \(dp), ссылок: \(dd)", "Removed profiles: \(dp), links: \(dd)")
                appState.showToast(msg)
                completion?(true, msg)
            }
        }
    }

    /// Rotates VPS VLESS UUID, Reality shortId, and Hysteria2 password on the VPS and immediately re-syncs this Mac,
    /// cutting off any previously shared mobile/desktop configs using the old VPS credentials.
    func rotateVpsAccessKeys(
        configStore: ConfigStore,
        appState: AppState,
        completion: ((Bool, String) -> Void)? = nil
    ) {
        let cfgSnapshot = configStore.config
        let target = resolvedSshTarget(config: cfgSnapshot)
        guard !isRotatingKeys, !isSyncingKeys, !appState.isEngineLocked, !target.isEmpty else { return }

        guard confirmDialog(
            title: appState.tr("Перевыпустить ключи доступа VPS?", "Rotate VPS Access Keys?"),
            message: appState.tr(
                "На сервере сменятся VLESS UUID, Reality Short ID, пароль Hysteria2 и все HTTPS-ссылки профилей /sub-<token>/, после чего твой Mac обновится автоматически.\n\nВсе ранее выданные конфиги и QR-коды перестанут работать — на телефонах, ТВ и роутерах потребуется отсканировать новые QR или импортировать свежие архивы.",
                "Rotates VLESS UUID, Reality Short ID, Hysteria2 password, and all profile /sub-<token>/ HTTPS links on your VPS and updates this Mac immediately.\n\nPreviously shared configs and QR links stop working right away — phones, TVs, and routers must re-scan the new QR or re-import updated files."
            ),
            confirmTitle: appState.tr("Перевыпустить ключи", "Rotate Keys"),
            cancelTitle: appState.tr("Отмена", "Cancel"),
            destructive: true
        ) else { return }

        func executeRotation() {
            self.isRotatingKeys = true
            let stepsInit = [
                EngineLockStep(title: appState.tr("Генерация и применение ключей на VPS", "Rotating Xray & Hysteria2 keys on VPS"), status: .active),
                EngineLockStep(title: appState.tr("Обновление локального ядра и SecretsVault", "Updating local SecretsVault & core config"), status: .pending),
                EngineLockStep(title: appState.tr("Синхронизация профилей Mac на VPS", "Syncing updated profiles to VPS"), status: .pending)
            ]
            let lockId = appState.beginEngineLock(
                title: appState.tr("Перевыпуск ключей VPS", "Rotating VPS Keys"),
                stage: stepsInit[0].title,
                icon: "key.radiowaves.forward.fill",
                timeout: 65.0
            )
            appState.updateEngineSteps(lockId, stage: stepsInit[0].title, steps: stepsInit)

            var oldTokens = cfgSnapshot.profiles.map(\.remoteSubToken).filter { !$0.isEmpty }
            if let legTok = Self.extractSubToken(from: cfgSnapshot.remoteSingBoxUrl), !legTok.isEmpty {
                oldTokens.append(legTok)
            }
            var newTokensByProfileId: [UUID: String] = [:]
            var newActiveTok = ""
            for prof in cfgSnapshot.profiles {
                let fresh = SecretsVault.generateHexSecret(byteCount: 32)
                newTokensByProfileId[prof.id] = fresh
                if prof.id == cfgSnapshot.activeProfileId || newActiveTok.isEmpty {
                    newActiveTok = fresh
                }
            }
            let rotPayloadObj: [String: Any] = [
                "oldTokens": Array(Set(oldTokens)),
                "newActiveToken": newActiveTok
            ]
            guard let rotStdinData = try? JSONSerialization.data(withJSONObject: rotPayloadObj) else {
                self.isRotatingKeys = false
                appState.endEngineLock(lockId)
                return
            }

            let remotePort = Int(cfgSnapshot.panelPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 33489
            let remoteCmd = #"""
/usr/bin/python3 -c '
import grp, json, os, re, secrets, shutil, socket, sqlite3, subprocess, sys, time, uuid as uuid_mod

req_in = json.loads(sys.stdin.read() or "{}")
old_tokens_in = set(str(x).strip() for x in (req_in.get("oldTokens") or []) if str(x).strip())
new_active_tok = str(req_in.get("newActiveToken") or "").strip()
remote_port = int(__REMOTE_PORT__)
new_uuid = str(uuid_mod.uuid4())
new_short = secrets.token_hex(4)
hy_p = "/etc/hysteria/config.yaml"
new_hy2 = secrets.token_urlsafe(24) if os.path.exists(hy_p) else ""

db = "/etc/x-ui/x-ui.db"
if not os.path.exists(db):
    raise SystemExit(1)
subprocess.run(["systemctl", "stop", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
con = None
try:
    con = sqlite3.connect(db)
    cur = con.cursor()
    tbls = {r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type=\x27table\x27").fetchall()}
    all_inbounds = cur.execute("SELECT id, remark, settings, stream_settings FROM inbounds").fetchall()
    has_sh_marked = any(str(rm or "").strip().lower().startswith("shytokryto") for _, rm, _, _ in all_inbounds)
    target_emails = set()
    old_uuids = set()
    for row_id, remark, s_raw, st_raw in all_inbounds:
        if has_sh_marked and not str(remark or "").strip().lower().startswith("shytokryto"):
            continue
        changed = False
        try:
            s_obj = json.loads(s_raw) if s_raw else {}
            clients = s_obj.get("clients")
            if isinstance(clients, list):
                for cl in clients:
                    if isinstance(cl, dict) and "id" in cl:
                        if str(cl["id"]).strip():
                            old_uuids.add(str(cl["id"]).strip())
                        if str(cl.get("email") or "").strip():
                            target_emails.add(str(cl["email"]).strip())
                        cl["id"] = new_uuid
                        changed = True
        except Exception:
            s_obj = None
        try:
            st_obj = json.loads(st_raw) if st_raw else {}
            rs = st_obj.get("realitySettings")
            if isinstance(rs, dict) and "shortIds" in rs:
                rs["shortIds"] = [new_short]
                changed = True
        except Exception:
            st_obj = None
        if changed:
            cur.execute(
                "UPDATE inbounds SET settings=?, stream_settings=? WHERE id=?",
                (json.dumps(s_obj) if s_obj is not None else s_raw, json.dumps(st_obj) if st_obj is not None else st_raw, row_id),
            )
    if "clients" in tbls:
        cl_conds = []
        cl_params = [new_uuid]
        if target_emails:
            ph = ",".join("?" for _ in target_emails)
            cl_conds.append(f"email IN ({ph})")
            cl_params.extend(sorted(target_emails))
        if old_uuids:
            ph = ",".join("?" for _ in old_uuids)
            cl_conds.append(f"uuid IN ({ph})")
            cl_params.extend(sorted(old_uuids))
        where_sql = ("(" + " OR ".join(cl_conds) + ")") if cl_conds else "email LIKE \x27shytokryto%\x27"
        cur.execute(f"UPDATE clients SET uuid=?, flow=\x27\x27, enable=1 WHERE {where_sql}", tuple(cl_params))
        if "client_inbounds" in tbls:
            now_ms = int(time.time() * 1000)
            cl_row = cur.execute("SELECT id FROM clients WHERE uuid=? ORDER BY id ASC LIMIT 1", (new_uuid,)).fetchone()
            if cl_row is None:
                cl_row = cur.execute("SELECT id FROM clients ORDER BY id ASC LIMIT 1").fetchone()
            if cl_row is not None:
                cid = int(cl_row[0])
                cur.execute("DELETE FROM client_inbounds WHERE inbound_id NOT IN (SELECT id FROM inbounds)")
                ib_sql = (
                    "SELECT id, stream_settings FROM inbounds WHERE protocol=\x27vless\x27 AND enable=1 AND remark LIKE \x27shytokryto%\x27 ORDER BY id ASC"
                    if has_sh_marked
                    else "SELECT id, stream_settings FROM inbounds WHERE protocol=\x27vless\x27 AND enable=1 ORDER BY id ASC"
                )
                for ib_id, ib_st_raw in cur.execute(ib_sql).fetchall():
                    try:
                        ib_net = str((json.loads(ib_st_raw or "{}")).get("network") or "tcp").lower()
                    except Exception:
                        ib_net = "tcp"
                    ib_flow = "" if ib_net in ("xhttp", "splithttp", "ws", "grpc", "httpupgrade") else "xtls-rprx-vision"
                    cur.execute(
                        "INSERT OR REPLACE INTO client_inbounds (client_id, inbound_id, flow_override, created_at) VALUES (?, ?, ?, ?)",
                        (cid, int(ib_id), ib_flow, now_ms),
                    )
    hy_new = None
    if os.path.exists(hy_p) and new_hy2:
        hy_raw = open(hy_p, encoding="utf-8", errors="ignore").read()
        hy_new, n_sub = re.subn(r"(^auth:\n(?:\s+.*\n)*?\s+password:\s*).+$", r"\g<1>" + new_hy2, hy_raw, count=1, flags=re.M)
        if n_sub == 0:
            raise SystemExit("HY2_PASSWORD_PATTERN_NOT_FOUND")
    con.commit()
    con.close()
    con = None
finally:
    if con is not None:
        try:
            con.close()
        except Exception:
            pass
    subprocess.run(["systemctl", "start", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

persisted_hy2 = None
if hy_new is not None and new_hy2:
    open(hy_p + ".tmp", "w", encoding="utf-8").write(hy_new)
    try:
        hy_gid = grp.getgrnam("hysteria").gr_gid
        os.chown(hy_p + ".tmp", 0, hy_gid)
        os.chmod(hy_p + ".tmp", 0o640)
    except KeyError:
        os.chmod(hy_p + ".tmp", 0o600)
    os.replace(hy_p + ".tmp", hy_p)
    subprocess.run(["systemctl", "restart", "hysteria-server"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    persisted_hy2 = new_hy2

www_root = "/var/www/shytokryto"
purge_toks = set(old_tokens_in)
for jp in ("/etc/shytokryto/subgen.json", "/root/shytokryto-server-export.json"):
    if os.path.exists(jp):
        try:
            obj = json.load(open(jp, encoding="utf-8"))
            prev_tok = str(obj.get("subToken") or obj.get("remoteSubToken") or "").strip()
            if prev_tok:
                purge_toks.add(prev_tok)
            obj["uuid"] = new_uuid
            obj["shortId"] = new_short
            if persisted_hy2:
                obj["hy2Password"] = persisted_hy2
            if new_active_tok and jp.endswith("subgen.json"):
                obj["subToken"] = new_active_tok
                obj["remoteSubToken"] = new_active_tok
                obj["outputPath"] = f"{www_root}/sub-{new_active_tok}/sing-box.json"
                obj["outputMihomoPath"] = f"{www_root}/sub-{new_active_tok}/mihomo.yaml"
                obj.pop("remoteSingBoxUrl", None)
            else:
                for k in ("subToken", "remoteSubToken", "outputPath", "outputMihomoPath", "remoteSingBoxUrl"):
                    obj.pop(k, None)
            open(jp + ".tmp", "w", encoding="utf-8").write(json.dumps(obj, indent=2, ensure_ascii=False) + "\n")
            os.chmod(jp + ".tmp", 0o600)
            os.replace(jp + ".tmp", jp)
        except Exception:
            pass
for old_tok in purge_toks:
    if old_tok and old_tok != new_active_tok:
        shutil.rmtree(os.path.join(www_root, f"sub-{old_tok}"), ignore_errors=True)

for _ in range(25):
    try:
        with socket.create_connection(("127.0.0.1", remote_port), timeout=0.5):
            break
    except Exception:
        time.sleep(0.2)

print(json.dumps({"uuid": new_uuid, "shortId": new_short, "hy2Password": (persisted_hy2 if persisted_hy2 is not None else "")}))
'
"""#
                .replacingOccurrences(of: "__REMOTE_PORT__", with: String(remotePort))

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self = self else { return }
                let (rc, out, errOut) = self.runSsh(config: cfgSnapshot, timeout: 30, remoteCmd: remoteCmd, stdinData: rotStdinData)
                DispatchQueue.main.async {
                    guard rc == 0,
                          let idx = out.firstIndex(of: "{"),
                          let data = String(out[idx...]).data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String],
                          let newUuid = obj["uuid"], !newUuid.isEmpty,
                          let newShort = obj["shortId"], !newShort.isEmpty else {
                        self.isRotatingKeys = false
                        appState.endEngineLock(lockId)
                        let msg = Self.friendlySshError(errOut, target: target, lang: appState.lang)
                        self.lastError = msg
                        appState.showToast(msg)
                        completion?(false, msg)
                        return
                    }
                    let newHy2 = obj["hy2Password"] ?? ""

                    var step2 = stepsInit
                    step2[0].status = .done
                    step2[1].status = .active
                    appState.updateEngineSteps(lockId, stage: step2[1].title, steps: step2)

                    configStore.config.uuid = newUuid
                    configStore.config.shortId = newShort
                    if !newHy2.isEmpty {
                        configStore.config.hy2Password = newHy2
                    }
                    configStore.config.remoteSingBoxUrl = ""
                    for pIdx in configStore.config.profiles.indices {
                        let pid = configStore.config.profiles[pIdx].id
                        if let freshTok = newTokensByProfileId[pid] {
                            configStore.config.profiles[pIdx].remoteSubToken = freshTok
                        } else {
                            configStore.config.profiles[pIdx].remoteSubToken = SecretsVault.generateHexSecret(byteCount: 32)
                        }
                    }
                    configStore.save()
                    UserDefaults.standard.removeObject(forKey: Self.udSyncedSubgenHashKey)

                    appState.autoApplyConfigToCore(
                        reason: appState.tr("Ключи доступа VPS и ссылки профилей обновлены", "VPS access keys & profile links rotated"),
                        existingLockId: lockId,
                        skipVpsSync: true,
                        unlockOnFinish: false
                    ) {
                        var step3 = step2
                        step3[1].status = .done
                        step3[2].status = .active
                        appState.updateEngineSteps(lockId, stage: step3[2].title, steps: step3)

                        self.pushSubgenStateToVPS(configStore: configStore, appState: nil) { syncOk in
                            self.isRotatingKeys = false
                            appState.endEngineLock(lockId)
                            let msg = syncOk
                                ? appState.tr("Ключи VPS и ссылки профилей перевыпущены, старые доступы отозваны", "VPS keys & profile links rotated; old shared configs revoked")
                                : appState.tr("Ключи VPS обновлены (проверь синхронизацию профилей)", "VPS keys rotated (check remote profile sync)")
                            appState.showToast(msg)
                            self.refreshServerHealth(configStore: configStore, appState: appState, checkReleases: false, silent: true)
                            completion?(true, msg)
                        }
                    }
                }
            }
        }

        if cfgSnapshot.requireBiometricAuth {
            appState.authLock.verifyOwnerOnce(
                reason: appState.tr("Подтверди перевыпуск ключей VPS", "Authenticate to rotate VPS keys")
            ) { ok in
                guard ok else { return }
                executeRotation()
            }
        } else {
            executeRotation()
        }
    }

    /// Removes `# shytokryto managed VPS alias` blocks created by shytokryto from `~/.ssh/config`,
    /// preserving any user-authored SSH hosts, and cleans `~/.ssh/config.shytokryto.bak`.
    static func removeManagedSshAliasesFromUserConfig(sshDirOverride: URL? = nil) {
        if SecretsVault.sandboxRootUrl != nil && sshDirOverride == nil {
            return
        }
        let fm = FileManager.default
        let sshDir = sshDirOverride ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(".ssh", isDirectory: true)
        let cfgUrl = sshDir.appendingPathComponent("config")
        let bakUrl = sshDir.appendingPathComponent("config.shytokryto.bak")

        if let raw = try? String(contentsOf: cfgUrl, encoding: .utf8) {
            let lines = raw.components(separatedBy: .newlines)
            var out: [String] = []
            var skipManaged = false
            var skipStanzaBody = false
            for ln in lines {
                let trimmed = ln.trimmingCharacters(in: .whitespaces)
                if trimmed == "# shytokryto managed VPS alias" {
                    skipManaged = true
                    skipStanzaBody = false
                    continue
                }
                if skipManaged {
                    if trimmed.lowercased().hasPrefix("host ") {
                        skipManaged = false
                        skipStanzaBody = true
                        continue
                    } else if trimmed.isEmpty {
                        continue
                    } else {
                        skipManaged = false
                    }
                }
                if skipStanzaBody {
                    if ln.hasPrefix(" ") || ln.hasPrefix("\t") || trimmed.isEmpty {
                        continue
                    }
                    skipStanzaBody = false
                }
                out.append(ln)
            }
            let cleaned = out.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if cleaned.isEmpty {
                try? fm.removeItem(at: cfgUrl)
            } else {
                try? (cleaned + "\n").write(to: cfgUrl, atomically: true, encoding: .utf8)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cfgUrl.path)
            }
        }
        if fm.fileExists(atPath: bakUrl.path) {
            try? fm.removeItem(at: bakUrl)
        }
    }
}
