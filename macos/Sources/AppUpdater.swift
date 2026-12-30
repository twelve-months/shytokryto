// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import CryptoKit
import Foundation

struct AppUpdateStatus: Equatable {
    var currentVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    var latestVersion: String = ""
    var rawTagName: String = ""
    var dmgAssetName: String = ""
    var releaseNotes: String = ""
    var dmgDownloadUrl: String = ""
    var dmgApiUrl: String = ""
    var sha256AssetUrl: String = ""
    var sha256ApiUrl: String = ""
    var sigAssetUrl: String = ""
    var sigApiUrl: String = ""
    var isPrivateRepo: Bool = false
    var authMethodUsed: String = ""
    var hasUpdate: Bool = false
    var lastCheckedAt: Date? = nil
    var errorMessage: String = ""
    var duplicateAppWarningPath: String = ""
}

final class AppUpdater: ObservableObject {
    @Published var status: AppUpdateStatus = AppUpdateStatus()
    @Published var isChecking: Bool = false
    @Published var isUpdating: Bool = false

    // Optional release Ed25519 public key (Base64 raw 32 bytes) when official maintainer publishes signed releases.
    private static let embeddedReleasePublicKeyB64 = ""

    private var statusFileUrl: URL {
        SecretsVault.supportDirUrl.appendingPathComponent("app_update_status.json")
    }

    init() {
        loadCachedStatus()
        detectDuplicateAppInstall()
    }

    func detectDuplicateAppInstall() {
        let fm = FileManager.default
        let sysApp = "/Applications/shytokryto.app"
        let usrApp = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/shytokryto.app").path
        let curPath = Bundle.main.bundlePath
        var dup = ""
        if curPath == usrApp && fm.fileExists(atPath: sysApp) {
            dup = sysApp
        } else if curPath == sysApp && fm.fileExists(atPath: usrApp) {
            dup = usrApp
        }
        DispatchQueue.main.async {
            self.status.duplicateAppWarningPath = dup
        }
    }

    private func loadCachedStatus() {
        guard let data = try? Data(contentsOf: statusFileUrl),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        var st = AppUpdateStatus()
        if let lv = obj["latestVersion"] as? String { st.latestVersion = lv }
        if let rt = obj["rawTagName"] as? String { st.rawTagName = rt }
        if let dn = obj["dmgAssetName"] as? String { st.dmgAssetName = dn }
        if let rn = obj["releaseNotes"] as? String { st.releaseNotes = rn }
        if let hu = obj["hasUpdate"] as? Bool { st.hasUpdate = hu }
        if let du = obj["dmgDownloadUrl"] as? String { st.dmgDownloadUrl = du }
        if let dau = obj["dmgApiUrl"] as? String { st.dmgApiUrl = dau }
        if let su = obj["sha256AssetUrl"] as? String { st.sha256AssetUrl = su }
        if let sau = obj["sha256ApiUrl"] as? String { st.sha256ApiUrl = sau }
        if let sgu = obj["sigAssetUrl"] as? String { st.sigAssetUrl = sgu }
        if let sgau = obj["sigApiUrl"] as? String { st.sigApiUrl = sgau }
        if let am = obj["authMethodUsed"] as? String { st.authMethodUsed = am }
        if let ts = obj["lastCheckedAt"] as? Double, ts > 0 {
            st.lastCheckedAt = Date(timeIntervalSince1970: ts)
        }
        st.hasUpdate = Self.isNewerVersion(st.latestVersion, than: st.currentVersion)
        self.status = st
    }

    private func persistStatus(_ st: AppUpdateStatus) {
        let doc: [String: Any] = [
            "currentVersion": st.currentVersion,
            "latestVersion": st.latestVersion,
            "rawTagName": st.rawTagName,
            "dmgAssetName": st.dmgAssetName,
            "releaseNotes": st.releaseNotes,
            "hasUpdate": st.hasUpdate,
            "dmgDownloadUrl": st.dmgDownloadUrl,
            "dmgApiUrl": st.dmgApiUrl,
            "sha256AssetUrl": st.sha256AssetUrl,
            "sha256ApiUrl": st.sha256ApiUrl,
            "sigAssetUrl": st.sigAssetUrl,
            "sigApiUrl": st.sigApiUrl,
            "authMethodUsed": st.authMethodUsed,
            "lastCheckedAt": st.lastCheckedAt?.timeIntervalSince1970 ?? 0,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys]) {
            _ = SecretsVault.writePrivateData(data, to: statusFileUrl, excludeFromBackup: false)
        }
    }

    static func isNewerVersion(_ candidateRaw: String, than currentRaw: String) -> Bool {
        let parse: (String) -> [Int] = { raw in
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: #"^[vV]"#, with: "", options: .regularExpression)
                .split(separator: "-").first.map(String.init) ?? "0"
            return clean.split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = parse(candidateRaw)
        let b = parse(currentRaw)
        let n = max(a.count, b.count)
        for i in 0..<n {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }

    private static func findGhBinary() -> String? {
        for p in ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"] where FileManager.default.isExecutableFile(atPath: p) {
            return p
        }
        return nil
    }

    private static func ghProcessEnv() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let curPath = env["PATH"] ?? ""
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin" + (curPath.isEmpty ? "" : ":\(curPath)")
        env["GH_PROMPT_DISABLED"] = "1"
        return env
    }

    static func isValidGitHubRepo(_ repo: String) -> Bool {
        let trimmed = repo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(".."),
              !trimmed.contains(where: { $0.isWhitespace }) else {
            return false
        }
        return trimmed.range(of: #"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil
    }

    private static func resolveGitRemoteRepo(currentRepo: String) -> String {
        let fallbackRepo = "twelve-months/shytokryto"
        let trimmed = currentRepo.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != "shytokryto/shytokryto" && trimmed != fallbackRepo {
            return isValidGitHubRepo(trimmed) ? trimmed : ""
        }
        guard !WORK_DIR_PATH.isEmpty else { return fallbackRepo }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", WORK_DIR_PATH, "remote", "get-url", "origin"]
        let outPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return fallbackRepo }
        let d = outPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0,
              let raw = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return fallbackRepo }
        if let r = raw.range(of: #"[:/]([^/\s]+/[^/\s]+?)(?:\.git)?$"#, options: .regularExpression) {
            var m = String(raw[r])
            if m.hasPrefix(":") || m.hasPrefix("/") { m.removeFirst() }
            if m.hasSuffix(".git") { m.removeLast(4) }
            if isValidGitHubRepo(m) { return m }
        }
        return fallbackRepo
    }

    private static func runGhCapture(_ ghPath: String, args: [String]) -> (Int32, Data, Data) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ghPath)
        p.arguments = args
        p.environment = ghProcessEnv()
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        guard (try? p.run()) != nil else { return (1, Data(), Data()) }
        var outData = Data()
        var errData = Data()
        let dg = DispatchGroup()
        dg.enter()
        DispatchQueue.global(qos: .utility).async {
            outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            dg.leave()
        }
        dg.enter()
        DispatchQueue.global(qos: .utility).async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            dg.leave()
        }
        dg.wait()
        p.waitUntilExit()
        return (p.terminationStatus, outData, errData)
    }

    func checkForUpdates(configStore: ConfigStore, lang: AppLang, silent: Bool = false, completion: ((Bool) -> Void)? = nil) {
        guard !SecretsVault.isCliTestMode && SecretsVault.sandboxRootUrl == nil else {
            completion?(false)
            return
        }
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.checkForUpdates(configStore: configStore, lang: lang, silent: silent, completion: completion)
            }
            return
        }
        guard !isChecking && !isUpdating else {
            completion?(false)
            return
        }
        let rawRepo = configStore.config.updateRepo
        let token = configStore.config.githubUpdateToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let useGhCli = configStore.config.privateRepoUseGhCli
        let prevDupWarning = self.status.duplicateAppWarningPath

        self.isChecking = true
        self.status.errorMessage = ""

        DispatchQueue.global(qos: .utility).async {
            defer {
                DispatchQueue.main.async { self.isChecking = false }
            }

            let repo = Self.resolveGitRemoteRepo(currentRepo: rawRepo)
            guard Self.isValidGitHubRepo(repo) else {
                DispatchQueue.main.async {
                    if !silent {
                        self.status.errorMessage = L(lang, "Не указан корректный репозиторий GitHub (owner/repo)", "Invalid GitHub repository (owner/repo)")
                    }
                    completion?(false)
                }
                return
            }

            var jsonObj: [String: Any]? = nil
            var authUsed = "public"
            var errMsg = ""

            // 1) Prefer authenticated `gh api` for private or rate-limited repos (uses existing macOS gh Keychain token)
            if useGhCli, let ghPath = Self.findGhBinary() {
                let (rc, d, _) = Self.runGhCapture(ghPath, args: ["api", "repos/\(repo)/releases/latest"])
                if rc == 0, let parsed = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                    jsonObj = parsed
                    authUsed = "gh"
                }
            }

            // 2) Fallback to GitHub REST API (with encrypted vault PAT if configured, otherwise unauthenticated public)
            if jsonObj == nil, let apiUrl = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") {
                var req = URLRequest(url: apiUrl, timeoutInterval: 12)
                req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                req.setValue("shytokryto-updater/0.1", forHTTPHeaderField: "User-Agent")
                if !token.isEmpty {
                    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    authUsed = "pat"
                }
                let sem = DispatchSemaphore(value: 0)
                let lock = NSLock()
                var fetched: Data? = nil
                var statusCode = 0
                URLSession.shared.dataTask(with: req) { data, resp, _ in
                    lock.lock()
                    statusCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    fetched = data
                    lock.unlock()
                    sem.signal()
                }.resume()
                _ = sem.wait(timeout: .now() + 14)

                lock.lock()
                let codeSnap = statusCode
                let fetchedSnap = fetched
                lock.unlock()

                if codeSnap == 200, let d = fetchedSnap,
                   let parsed = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                    jsonObj = parsed
                } else if codeSnap == 404 && (repo == "twelve-months/shytokryto" || repo == "shytokryto/shytokryto") && silent {
                    errMsg = ""
                } else if codeSnap == 404 || codeSnap == 401 || codeSnap == 403 {
                    errMsg = L(
                        lang,
                        "Релиз не найден или репозиторий приватный — авторизуй `gh auth login` или укажи Read-Only токен",
                        "Release not found or private repo — sign in via `gh auth login` or provide a Read-Only token"
                    )
                } else if codeSnap == 0 {
                    errMsg = L(lang, "Нет связи с api.github.com", "Could not reach api.github.com")
                } else {
                    errMsg = "GitHub HTTP \(codeSnap)"
                }
            }

            guard let rel = jsonObj else {
                DispatchQueue.main.async {
                    var st = self.status
                    st.lastCheckedAt = Date()
                    st.errorMessage = errMsg
                    self.status = st
                    self.persistStatus(st)
                    completion?(false)
                }
                return
            }

            let rawTag = (rel["tag_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let tag = rawTag.replacingOccurrences(of: #"^[vV]"#, with: "", options: .regularExpression)
            let bodyTxt = (rel["body"] as? String) ?? ""
            let assets = (rel["assets"] as? [[String: Any]]) ?? []
            var dmgUrl = ""
            var dmgApiUrl = ""
            var dmgAssetName = ""
            var shaUrl = ""
            var shaApiUrl = ""
            var sigUrl = ""
            var sigApiUrl = ""
            for a in assets {
                let name = (a["name"] as? String) ?? ""
                let browserDl = (a["browser_download_url"] as? String) ?? ""
                let apiDl = (a["url"] as? String) ?? ""
                let dl = !browserDl.isEmpty ? browserDl : apiDl
                if name == "shytokryto.dmg" || (dmgUrl.isEmpty && name.hasSuffix(".dmg")) {
                    dmgUrl = dl
                    dmgApiUrl = apiDl
                    dmgAssetName = URL(fileURLWithPath: name).lastPathComponent
                } else if name == "SHA256SUMS" {
                    shaUrl = dl
                    shaApiUrl = apiDl
                } else if name == "SHA256SUMS.sig" {
                    sigUrl = dl
                    sigApiUrl = apiDl
                }
            }

            let curVer = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
            let hasNew = Self.isNewerVersion(tag, than: curVer)
            let next = AppUpdateStatus(
                currentVersion: curVer,
                latestVersion: tag,
                rawTagName: rawTag,
                dmgAssetName: dmgAssetName,
                releaseNotes: bodyTxt,
                dmgDownloadUrl: dmgUrl,
                dmgApiUrl: dmgApiUrl,
                sha256AssetUrl: shaUrl,
                sha256ApiUrl: shaApiUrl,
                sigAssetUrl: sigUrl,
                sigApiUrl: sigApiUrl,
                isPrivateRepo: authUsed != "public",
                authMethodUsed: authUsed,
                hasUpdate: hasNew,
                lastCheckedAt: Date(),
                errorMessage: dmgUrl.isEmpty ? L(lang, "В релизе нет файла shytokryto.dmg", "No shytokryto.dmg asset in release") : "",
                duplicateAppWarningPath: prevDupWarning
            )
            self.persistStatus(next)
            DispatchQueue.main.async {
                self.status = next
                completion?(hasNew)
            }
        }
    }

    func applyUpdateFromGitHub(
        configStore: ConfigStore,
        appState: AppState,
        lang: AppLang,
        completion: ((Bool, String) -> Void)? = nil
    ) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.applyUpdateFromGitHub(configStore: configStore, appState: appState, lang: lang, completion: completion)
            }
            return
        }
        guard !isUpdating else {
            completion?(false, L(lang, "Обновление уже выполняется", "Update already in progress"))
            return
        }
        let stSnap = self.status
        let rawRepo = configStore.config.updateRepo
        let tagName = !stSnap.rawTagName.isEmpty
            ? stSnap.rawTagName
            : (stSnap.latestVersion.isEmpty ? "" : (stSnap.latestVersion.hasPrefix("v") ? stSnap.latestVersion : "v\(stSnap.latestVersion)"))
        let dmgName = stSnap.dmgAssetName.isEmpty ? "shytokryto.dmg" : URL(fileURLWithPath: stSnap.dmgAssetName).lastPathComponent
        let token = configStore.config.githubUpdateToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let useGhCli = configStore.config.privateRepoUseGhCli

        self.isUpdating = true
        self.status.errorMessage = ""

        DispatchQueue.global(qos: .userInitiated).async {
            let repo = Self.resolveGitRemoteRepo(currentRepo: rawRepo)
            let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("shytokryto-update-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

            func finish(_ ok: Bool, _ msg: String) {
                if !ok {
                    try? FileManager.default.removeItem(at: tmpDir)
                }
                DispatchQueue.main.async {
                    self.isUpdating = false
                    if !ok { self.status.errorMessage = msg }
                    completion?(ok, msg)
                }
            }

            guard Self.isValidGitHubRepo(repo) else {
                finish(false, L(lang, "Не указан корректный репозиторий GitHub (owner/repo)", "Invalid GitHub repository (owner/repo)"))
                return
            }

            // 1. Pre-update encrypted snapshot of user config (core daemon & pf Kill Switch stay RUNNING with 0 ms leak!)
            let bdir = SecretsVault.supportDirUrl.appendingPathComponent("backups", isDirectory: true)
            let snapFile = bdir.appendingPathComponent("pre-app-update-\(Int(Date().timeIntervalSince1970)).json")
            if let curData = try? Data(contentsOf: configStore.stateFileUrl) {
                _ = SecretsVault.writePrivateData(curData, to: snapFile, excludeFromBackup: true)
            }

            // 2. Download DMG + SHA256SUMS via `gh release download` or authenticated URLSession
            var downloadedViaGh = false
            if useGhCli, let gh = Self.findGhBinary(), !tagName.isEmpty {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: gh)
                p.arguments = ["release", "download", tagName, "--repo", repo, "--dir", tmpDir.path, "--pattern", dmgName, "--pattern", "SHA256SUMS*"]
                p.environment = Self.ghProcessEnv()
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                if (try? p.run()) != nil {
                    p.waitUntilExit()
                    downloadedViaGh = (p.terminationStatus == 0)
                }
            }

            let dmgPath = tmpDir.appendingPathComponent(dmgName)
            let sumsPath = tmpDir.appendingPathComponent("SHA256SUMS")
            let sigPath = tmpDir.appendingPathComponent("SHA256SUMS.sig")
            let expectsSums = true
            let expectsSig = !stSnap.sigAssetUrl.isEmpty || !stSnap.sigApiUrl.isEmpty || !Self.embeddedReleasePublicKeyB64.isEmpty

            func downloadHttp(_ apiUrlStr: String, fallbackBrowserUrl: String, to dst: URL) -> Bool {
                let targetStr = (!token.isEmpty && !apiUrlStr.isEmpty) ? apiUrlStr : fallbackBrowserUrl
                guard let u = URL(string: targetStr) else { return false }
                var req = URLRequest(url: u, timeoutInterval: 120)
                req.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
                req.setValue("shytokryto-updater/0.1", forHTTPHeaderField: "User-Agent")
                if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
                let sem = DispatchSemaphore(value: 0)
                let dlLock = NSLock()
                var ok = false
                URLSession.shared.downloadTask(with: req) { localUrl, resp, _ in
                    defer { sem.signal() }
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    if code >= 200 && code < 300, let lu = localUrl {
                        try? FileManager.default.removeItem(at: dst)
                        if (try? FileManager.default.moveItem(at: lu, to: dst)) != nil {
                            dlLock.lock()
                            ok = true
                            dlLock.unlock()
                        }
                    }
                }.resume()
                _ = sem.wait(timeout: .now() + 130)
                dlLock.lock()
                let resOk = ok
                dlLock.unlock()
                return resOk
            }

            if !downloadedViaGh {
                let hasDmgTarget = !stSnap.dmgDownloadUrl.isEmpty || !stSnap.dmgApiUrl.isEmpty
                guard hasDmgTarget, downloadHttp(stSnap.dmgApiUrl, fallbackBrowserUrl: stSnap.dmgDownloadUrl, to: dmgPath) else {
                    finish(false, L(lang, "Не удалось скачать \(dmgName)", "Failed to download \(dmgName)"))
                    return
                }
                if expectsSums {
                    guard (!stSnap.sha256AssetUrl.isEmpty || !stSnap.sha256ApiUrl.isEmpty),
                          downloadHttp(stSnap.sha256ApiUrl, fallbackBrowserUrl: stSnap.sha256AssetUrl, to: sumsPath) else {
                        finish(false, L(lang, "Не удалось загрузить SHA256SUMS для проверки обновления", "Failed to download SHA256SUMS for integrity verification"))
                        return
                    }
                }
                if !stSnap.sigAssetUrl.isEmpty || !stSnap.sigApiUrl.isEmpty {
                    let sigOk = downloadHttp(stSnap.sigApiUrl, fallbackBrowserUrl: stSnap.sigAssetUrl, to: sigPath)
                    if !sigOk && !Self.embeddedReleasePublicKeyB64.isEmpty {
                        finish(false, L(lang, "Не удалось загрузить цифровую подпись SHA256SUMS.sig", "Failed to download SHA256SUMS.sig for signature verification"))
                        return
                    }
                }
            }

            guard FileManager.default.fileExists(atPath: dmgPath.path) else {
                finish(false, L(lang, "Файл \(dmgName) отсутствует после загрузки", "\(dmgName) missing after download"))
                return
            }

            // 3. Verify SHA256SUMS (mandatory fail-closed on download error, missing file/entry, or mismatch)
            guard !expectsSums || FileManager.default.fileExists(atPath: sumsPath.path) else {
                finish(false, L(lang, "Файл SHA256SUMS отсутствует после загрузки — обновление прервано", "SHA256SUMS missing after download — update aborted"))
                return
            }
            guard let sumsTxt = try? String(contentsOf: sumsPath, encoding: .utf8),
                  let dmgData = try? Data(contentsOf: dmgPath, options: .mappedIfSafe) else {
                finish(false, L(lang, "Не удалось прочитать SHA256SUMS или DMG для проверки", "Failed to read SHA256SUMS or DMG for verification"))
                return
            }
            let actualSha = SHA256.hash(data: dmgData).map { String(format: "%02x", $0) }.joined()
            let expectedSha: String = sumsTxt.components(separatedBy: .newlines)
                .compactMap { line -> String? in
                    let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                    guard parts.count >= 2 else { return nil }
                    let fname = parts.last?.trimmingCharacters(in: CharacterSet(charactersIn: "*")) ?? ""
                    let cleanFname = fname.hasPrefix("./") ? String(fname.dropFirst(2)) : fname
                    let baseFname = URL(fileURLWithPath: cleanFname).lastPathComponent
                    if cleanFname == dmgName || baseFname == dmgName {
                        return parts[0]
                    }
                    return nil
                }
                .first ?? ""
            guard expectedSha.count == 64 && actualSha.lowercased() == expectedSha.lowercased() else {
                finish(false, L(lang, "Контрольная сумма SHA-256 не совпала — обновление прервано", "SHA-256 verification failed — update aborted"))
                return
            }
            if !Self.embeddedReleasePublicKeyB64.isEmpty {
                guard expectsSig,
                      FileManager.default.fileExists(atPath: sumsPath.path),
                      FileManager.default.fileExists(atPath: sigPath.path),
                      let pubData = Data(base64Encoded: Self.embeddedReleasePublicKeyB64),
                      let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubData),
                      let sigData = try? Data(contentsOf: sigPath),
                      let sumsRaw = try? Data(contentsOf: sumsPath),
                      pubKey.isValidSignature(sigData, for: sumsRaw) else {
                    finish(false, L(lang, "Цифровая подпись релиза отсутствует или недействительна", "Release cryptographic signature missing or invalid"))
                    return
                }
            }

            // 4. Verify DMG image & mount read-only to extract new shytokryto.app
            let mntDir = tmpDir.appendingPathComponent("mnt", isDirectory: true)
            try? FileManager.default.createDirectory(at: mntDir, withIntermediateDirectories: true)
            let att = Process()
            att.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            att.arguments = ["attach", dmgPath.path, "-mountpoint", mntDir.path, "-nobrowse", "-readonly", "-quiet"]
            att.standardOutput = FileHandle.nullDevice
            att.standardError = FileHandle.nullDevice
            do {
                try att.run()
                att.waitUntilExit()
                guard att.terminationStatus == 0 else {
                    finish(false, L(lang, "Образ DMG повреждён (hdiutil)", "Damaged DMG image (hdiutil)"))
                    return
                }
            } catch {
                finish(false, L(lang, "Не удалось запустить hdiutil для проверки DMG", "Failed to launch hdiutil to verify DMG"))
                return
            }
            defer {
                let det = Process()
                det.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
                det.arguments = ["detach", mntDir.path, "-force", "-quiet"]
                det.standardOutput = FileHandle.nullDevice
                det.standardError = FileHandle.nullDevice
                do {
                    try det.run()
                    det.waitUntilExit()
                } catch {}
            }

            let newAppSrc = mntDir.appendingPathComponent("shytokryto.app")
            guard FileManager.default.fileExists(atPath: newAppSrc.path) else {
                finish(false, L(lang, "Внутри DMG не найден shytokryto.app", "shytokryto.app missing inside DMG"))
                return
            }

            // Verify codesign structural integrity of extracted bundle
            let cs = Process()
            cs.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            cs.arguments = ["--verify", "--deep", newAppSrc.path]
            cs.standardOutput = FileHandle.nullDevice
            cs.standardError = FileHandle.nullDevice
            do {
                try cs.run()
                cs.waitUntilExit()
                guard cs.terminationStatus == 0 else {
                    finish(false, L(lang, "Проверка целостности пакета не пройдена", "Bundle integrity check failed"))
                    return
                }
            } catch {
                finish(false, L(lang, "Не удалось запустить codesign для проверки пакета", "Failed to launch codesign for bundle verification"))
                return
            }

            // 5. Stage new app, swap bundle atomically BEFORE syncing scripts & running migration
            let currentApp = Bundle.main.bundleURL
            let stageApp = tmpDir.appendingPathComponent("shytokryto-staged.app")
            do {
                try FileManager.default.copyItem(at: newAppSrc, to: stageApp)
            } catch {
                finish(false, L(lang, "Не удалось распаковать новую версию", "Failed to unpack new version"))
                return
            }

            // Atomic replacement via shell helper so scripts/migrate only mutate after .app swap succeeds, while TUN stays active!
            let backupApp = currentApp.deletingLastPathComponent().appendingPathComponent(".shytokryto.old.app")
            let supportPath = SecretsVault.supportDirUrl.path
            let pid = ProcessInfo.processInfo.processIdentifier
            func shQuote(_ raw: String) -> String {
                "'" + raw.replacingOccurrences(of: "'", with: "'\\''") + "'"
            }
            let helperSh = """
            set -u
            STAGE=\(shQuote(stageApp.path))
            TMPD=\(shQuote(tmpDir.path))
            BACKUP=\(shQuote(backupApp.path))
            CUR=\(shQuote(currentApp.path))
            SUP=\(shQuote(supportPath))
            cleanup_fail() {
              rm -rf "$TMPD" "$0"
              if [ -d "$CUR" ]; then
                open "$CUR" >/dev/null 2>&1 || true
              elif [ -d "$BACKUP" ]; then
                mv "$BACKUP" "$CUR" >/dev/null 2>&1 && open "$CUR" >/dev/null 2>&1 || true
              fi
              exit 1
            }
            [ -d "$STAGE" ] || cleanup_fail
            waited=0
            while kill -0 \(pid) 2>/dev/null && [ "$waited" -lt 300 ]; do
              sleep 0.1
              waited=$((waited + 1))
            done
            rm -rf "$BACKUP"
            if [ -d "$CUR" ]; then
              mv "$CUR" "$BACKUP" || cleanup_fail
            fi
            if ! ditto "$STAGE" "$CUR"; then
              if [ -d "$BACKUP" ] && [ ! -d "$CUR" ]; then
                mv "$BACKUP" "$CUR" || true
              fi
              cleanup_fail
            fi
            xattr -rd com.apple.quarantine "$CUR" 2>/dev/null || true
            mkdir -p "$SUP"
            chmod 700 "$SUP" 2>/dev/null || true
            for sname in cli.py shytokryto_mcp.py apply.py diag.py subgen.py rules_sync.py; do
              if [ -f "$CUR/Contents/Resources/$sname" ]; then
                install -m 755 "$CUR/Contents/Resources/$sname" "$SUP/$sname" 2>/dev/null || cp -f "$CUR/Contents/Resources/$sname" "$SUP/$sname" || true
              fi
            done
            for cname in VERSION 99-shytokryto.conf _common.py vps_ops.py; do
              if [ -f "$CUR/Contents/Resources/$cname" ]; then
                install -m 644 "$CUR/Contents/Resources/$cname" "$SUP/$cname" 2>/dev/null || cp -f "$CUR/Contents/Resources/$cname" "$SUP/$cname" || true
              fi
            done
            mkdir -p "$HOME/.local/bin" 2>/dev/null || true
            if [ -f "$SUP/cli.py" ]; then
              PY_BIN=""
              for _py in /opt/homebrew/bin/python3 /usr/local/bin/python3 /Library/Frameworks/Python.framework/Versions/Current/bin/python3 /Library/Frameworks/Python.framework/Versions/3.*/bin/python3; do
                if [ -x "$_py" ]; then PY_BIN="$_py"; break; fi
              done
              if [ -z "$PY_BIN" ] && [ -x /usr/bin/python3 ] && (xcode-select -p >/dev/null 2>&1 || [ -d /Library/Developer/CommandLineTools/usr/bin ]); then
                PY_BIN="/usr/bin/python3"
              fi
              if [ -n "$PY_BIN" ]; then
                "$PY_BIN" "$SUP/cli.py" diag --fix fix_cli_mcp --json >/dev/null 2>&1 || true
                "$PY_BIN" "$SUP/cli.py" migrate >/dev/null 2>&1 || true
              fi
            fi
            rm -rf "$BACKUP" "$TMPD" "$0"
            open "$CUR"
            """
            let shFile = FileManager.default.temporaryDirectory.appendingPathComponent("shytokryto-relaunch-\(UUID().uuidString).sh")
            do {
                try helperSh.write(to: shFile, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shFile.path)
            } catch {
                let msg = L(lang, "Не удалось записать скрипт перезапуска обновления", "Failed to write update relaunch script")
                DispatchQueue.main.async { appState.showToast(msg) }
                finish(false, msg)
                return
            }

            DispatchQueue.main.async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/bin/bash")
                proc.arguments = [shFile.path]
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                do {
                    try proc.run()
                } catch {
                    try? FileManager.default.removeItem(at: shFile)
                    let msg = L(lang, "Не удалось запустить скрипт перезапуска обновления", "Failed to launch update relaunch script")
                    appState.showToast(msg)
                    finish(false, msg)
                    return
                }
                appState.showToast(L(lang, "Перезапуск обновлённого shytokryto (туннель продолжает работу)…", "Relaunching updated shytokryto (tunnel stays active)…"))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    NSApp.terminate(nil)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                    self?.isUpdating = false
                }
            }
        }
    }
}
