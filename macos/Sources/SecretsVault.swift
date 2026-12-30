// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import CommonCrypto
import CryptoKit
import Darwin
import Foundation

/// Encrypted secret store (`AES-256-GCM`) backed by an isolated 256-bit key file
/// (`~/.config/shytokryto/vault.key`, mode `0600` in `0700` dir) so ad-hoc rebuilt binaries
/// never trigger macOS Keychain ACL prompts, while raw secrets stay out of `config_state.json`.
enum SecretsVault {
    struct Payload: Codable, Equatable {
        var uuid: String = ""
        var publicKey: String = ""
        var shortId: String = ""
        var hy2Password: String = ""
        var vpnSubUrl: String = ""
        var subUrlsById: [String: String] = [:]
        var remoteSubTokensByProfileId: [String: String] = [:]
        var remoteSingBoxUrl: String = ""
        var panel3xuiPath: String = ""
        var panel3xuiUsername: String = ""
        var panel3xuiPassword: String = ""
        var clashApiSecret: String = ""
        var githubUpdateToken: String = ""

        init(
            uuid: String = "",
            publicKey: String = "",
            shortId: String = "",
            hy2Password: String = "",
            vpnSubUrl: String = "",
            subUrlsById: [String: String] = [:],
            remoteSubTokensByProfileId: [String: String] = [:],
            remoteSingBoxUrl: String = "",
            panel3xuiPath: String = "",
            panel3xuiUsername: String = "",
            panel3xuiPassword: String = "",
            clashApiSecret: String = "",
            githubUpdateToken: String = ""
        ) {
            self.uuid = uuid
            self.publicKey = publicKey
            self.shortId = shortId
            self.hy2Password = hy2Password
            self.vpnSubUrl = vpnSubUrl
            self.subUrlsById = subUrlsById
            self.remoteSubTokensByProfileId = remoteSubTokensByProfileId
            self.remoteSingBoxUrl = remoteSingBoxUrl
            self.panel3xuiPath = panel3xuiPath
            self.panel3xuiUsername = panel3xuiUsername
            self.panel3xuiPassword = panel3xuiPassword
            self.clashApiSecret = clashApiSecret
            self.githubUpdateToken = githubUpdateToken
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uuid = (try? c.decodeIfPresent(String.self, forKey: .uuid)) ?? ""
            publicKey = (try? c.decodeIfPresent(String.self, forKey: .publicKey)) ?? ""
            shortId = (try? c.decodeIfPresent(String.self, forKey: .shortId)) ?? ""
            hy2Password = (try? c.decodeIfPresent(String.self, forKey: .hy2Password)) ?? ""
            vpnSubUrl = (try? c.decodeIfPresent(String.self, forKey: .vpnSubUrl)) ?? ""
            subUrlsById = (try? c.decodeIfPresent([String: String].self, forKey: .subUrlsById)) ?? [:]
            remoteSubTokensByProfileId = (try? c.decodeIfPresent([String: String].self, forKey: .remoteSubTokensByProfileId)) ?? [:]
            remoteSingBoxUrl = (try? c.decodeIfPresent(String.self, forKey: .remoteSingBoxUrl)) ?? ""
            panel3xuiPath = (try? c.decodeIfPresent(String.self, forKey: .panel3xuiPath)) ?? ""
            panel3xuiUsername = (try? c.decodeIfPresent(String.self, forKey: .panel3xuiUsername)) ?? ""
            panel3xuiPassword = (try? c.decodeIfPresent(String.self, forKey: .panel3xuiPassword)) ?? ""
            clashApiSecret = (try? c.decodeIfPresent(String.self, forKey: .clashApiSecret)) ?? ""
            githubUpdateToken = (try? c.decodeIfPresent(String.self, forKey: .githubUpdateToken)) ?? ""
        }
    }

    typealias RuntimeMirror = Payload

    struct EncryptedEnvelope: Codable {
        var encrypted: Bool = true
        var formatVersion: Int = 3
        var kdf: String = "PBKDF2-HMAC-SHA256"
        var iterations: Int = 210_000
        var saltB64: String
        var combinedB64: String
    }

    static var isCliTestMode: Bool {
        CommandLine.arguments.contains("--self-test-ui") || CommandLine.arguments.contains("--mock-screenshots")
    }

    static var sandboxRootUrl: URL? {
        if let raw = ProcessInfo.processInfo.environment["SHYTOKRYTO_SANDBOX_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            return URL(fileURLWithPath: raw, isDirectory: true)
        }
        if isCliTestMode {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("shytokryto-cli-sandbox-\(getpid())", isDirectory: true)
        }
        return nil
    }

    static var supportDirUrl: URL {
        if let sb = sandboxRootUrl {
            return sb.appendingPathComponent("support", isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/shytokryto", isDirectory: true)
    }

    static var keyDirUrl: URL {
        if let sb = sandboxRootUrl {
            return sb.appendingPathComponent("config", isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/shytokryto", isDirectory: true)
    }

    static var ctlDirUrl: URL {
        if let sb = sandboxRootUrl {
            return sb.appendingPathComponent("ctl", isDirectory: true)
        }
        return URL(fileURLWithPath: "/var/db/shytokryto/ctl", isDirectory: true)
    }

    static var vaultKeyUrl: URL {
        keyDirUrl.appendingPathComponent("vault.key")
    }

    static var instanceIdUrl: URL {
        keyDirUrl.appendingPathComponent("instance.id")
    }

    static func clientInstanceId() -> String {
        if let raw = try? String(contentsOf: instanceIdUrl, encoding: .utf8) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmed.count >= 12,
               trimmed.count <= 32,
               trimmed.allSatisfy({ ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f") }) {
                return trimmed
            }
        }
        let generated = generateHexSecret(byteCount: 8)
        _ = writePrivateData(Data((generated + "\n").utf8), to: instanceIdUrl, excludeFromBackup: true)
        return generated
    }

    static var vaultFileUrl: URL {
        supportDirUrl.appendingPathComponent("secrets.vault")
    }

    static var runtimeSecretsUrl: URL {
        supportDirUrl.appendingPathComponent("secrets_runtime.json")
    }

    static func ensureSecureDirectory(_ dir: URL) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
    }

    @discardableResult
    static func writePrivateData(
        _ data: Data,
        to url: URL,
        excludeFromBackup: Bool = true,
        secureParentDir: Bool = true
    ) -> Bool {
        let parentDir = url.deletingLastPathComponent()
        if secureParentDir {
            ensureSecureDirectory(parentDir)
        } else if !FileManager.default.fileExists(atPath: parentDir.path) {
            try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        let tmp = parentDir.appendingPathComponent("." + url.lastPathComponent + ".tmp.\(UUID().uuidString)")
        let fd = Darwin.open(tmp.path, O_WRONLY | O_CREAT | O_TRUNC, mode_t(0o600))
        guard fd >= 0 else { return false }
        let wrote = data.withUnsafeBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress else { return true }
            var total = 0
            while total < rawBuf.count {
                let n = Darwin.write(fd, base.advanced(by: total), rawBuf.count - total)
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if n == 0 { return false }
                total += n
            }
            return true
        }
        Darwin.fchmod(fd, mode_t(0o600))
        if wrote {
            _ = Darwin.fsync(fd)
        }
        Darwin.close(fd)
        guard wrote else {
            try? FileManager.default.removeItem(at: tmp)
            return false
        }
        if Darwin.rename(tmp.path, url.path) != 0 {
            try? FileManager.default.removeItem(at: tmp)
            return false
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        if excludeFromBackup {
            var mutUrl = url
            var rv = URLResourceValues()
            rv.isExcludedFromBackup = true
            try? mutUrl.setResourceValues(rv)
        }
        return true
    }

    private static func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let rc = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        if rc != errSecSuccess {
            for i in 0..<count {
                bytes[i] = UInt8.random(in: 0...255)
            }
        }
        return Data(bytes)
    }

    static func generateHexSecret(byteCount: Int = 32) -> String {
        randomBytes(count: byteCount).map { String(format: "%02x", $0) }.joined()
    }

    private enum VaultKeyError: Error {
        case existingKeyUnreadable
        case keyCreationFailed
    }

    private static func payload(from rt: RuntimeMirror) -> Payload {
        rt
    }

    private final class LockBox {
        let lock = NSRecursiveLock()
        var depth: Int = 0
    }

    private static let vaultLockBox = LockBox()
    private static var vaultLockFileUrl: URL {
        supportDirUrl.appendingPathComponent("secrets.lock")
    }

    private static let configStateLockBox = LockBox()
    private static var configStateLockFileUrl: URL {
        supportDirUrl.appendingPathComponent("config_state.lock")
    }

    private static let desiredLockBox = LockBox()
    private static var desiredLockFileUrl: URL {
        ctlDirUrl.appendingPathComponent("desired.lock")
    }

    private static func withFileLock<T>(
        url: URL,
        createParent: Bool,
        box: LockBox,
        _ body: () -> T
    ) -> T {
        box.lock.lock()
        let isOutermost = (box.depth == 0)
        var lockFd: Int32 = -1
        if isOutermost {
            if createParent {
                ensureSecureDirectory(url.deletingLastPathComponent())
            }
            let parentWritable = FileManager.default.isWritableFile(atPath: url.deletingLastPathComponent().path)
            if createParent || parentWritable {
                lockFd = Darwin.open(url.path, O_CREAT | O_RDWR, mode_t(0o600))
                if lockFd >= 0 {
                    Darwin.fchmod(lockFd, mode_t(0o600))
                } else if Darwin.errno == EACCES || Darwin.errno == EPERM {
                    lockFd = Darwin.open(url.path, O_RDONLY)
                }
            } else {
                lockFd = Darwin.open(url.path, O_RDONLY)
            }
            if lockFd >= 0 {
                while flock(lockFd, LOCK_EX) != 0 {
                    if errno == EINTR { continue }
                    break
                }
            }
        }
        box.depth += 1
        defer {
            box.depth -= 1
            if isOutermost && lockFd >= 0 {
                _ = flock(lockFd, LOCK_UN)
                Darwin.close(lockFd)
            }
            box.lock.unlock()
        }
        return body()
    }

    private static func withVaultLock<T>(_ body: () -> T) -> T {
        withFileLock(url: vaultLockFileUrl, createParent: true, box: vaultLockBox, body)
    }

    static func withConfigStateLock<T>(_ body: () -> T) -> T {
        withFileLock(url: configStateLockFileUrl, createParent: true, box: configStateLockBox, body)
    }

    static func withDesiredStateLock<T>(_ body: () -> T) -> T {
        withFileLock(url: desiredLockFileUrl, createParent: false, box: desiredLockBox, body)
    }

    private static func preserveCorruptFile(_ url: URL, name: String, timestamp: Int) {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return }
        let bdir = supportDirUrl.appendingPathComponent("backups", isDirectory: true)
        let fm = FileManager.default
        if let existing = try? fm.contentsOfDirectory(at: bdir, includingPropertiesForKeys: nil) {
            for item in existing where item.lastPathComponent.hasPrefix("corrupt-") && item.lastPathComponent.hasSuffix("-\(name)") {
                if let prev = try? Data(contentsOf: item), prev == data {
                    return
                }
            }
        }
        let dest = bdir.appendingPathComponent("corrupt-\(timestamp)-\(name)")
        _ = writePrivateData(data, to: dest, excludeFromBackup: true)
    }

    private static func loadOrCreateMasterKey() throws -> SymmetricKey {
        ensureSecureDirectory(keyDirUrl)
        let fm = FileManager.default
        if fm.fileExists(atPath: vaultKeyUrl.path) {
            let raw = try Data(contentsOf: vaultKeyUrl)
            guard raw.count == 32 else {
                throw VaultKeyError.existingKeyUnreadable
            }
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: vaultKeyUrl.path)
            return SymmetricKey(data: raw)
        }
        let raw = randomBytes(count: 32)
        guard writePrivateData(raw, to: vaultKeyUrl, excludeFromBackup: true) else {
            throw VaultKeyError.keyCreationFailed
        }
        return SymmetricKey(data: raw)
    }

    static func loadPayload() -> Payload {
        loadPayloadDetailed().payload
    }

    static func loadPayloadDetailed() -> (payload: Payload, diskCorruptOrLocked: Bool) {
        withVaultLock {
            loadPayloadDetailedUnlocked()
        }
    }

    private static func loadPayloadDetailedUnlocked() -> (payload: Payload, diskCorruptOrLocked: Bool) {
        ensureSecureDirectory(supportDirUrl)
        let fm = FileManager.default
        let vaultExists = fm.fileExists(atPath: vaultFileUrl.path)
        let rtExists = fm.fileExists(atPath: runtimeSecretsUrl.path)
        let vaultMtime = vaultExists ? ((try? fm.attributesOfItem(atPath: vaultFileUrl.path)[.modificationDate]) as? Date) : nil
        let rtMtime = rtExists ? ((try? fm.attributesOfItem(atPath: runtimeSecretsUrl.path)[.modificationDate]) as? Date) : nil

        let masterKey = try? loadOrCreateMasterKey()
        var vaultDecoded: Payload? = nil
        if vaultExists,
           let key = masterKey,
           let encData = try? Data(contentsOf: vaultFileUrl),
           let box = try? AES.GCM.SealedBox(combined: encData),
           let plain = try? AES.GCM.open(box, using: key),
           let decoded = try? JSONDecoder().decode(Payload.self, from: plain) {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: vaultFileUrl.path)
            vaultDecoded = decoded
        }

        var rtDecoded: Payload? = nil
        if rtExists,
           let rtData = try? Data(contentsOf: runtimeSecretsUrl),
           let rt = try? JSONDecoder().decode(RuntimeMirror.self, from: rtData) {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: runtimeSecretsUrl.path)
            rtDecoded = payload(from: rt)
        }

        if let rtOut = rtDecoded {
            let rtIsStrictlyNewer: Bool = {
                guard vaultExists else { return true }
                guard let rM = rtMtime, let vM = vaultMtime else { return vaultDecoded == nil }
                return rM > vM
            }()
            let shouldAdoptRt = (vaultDecoded == nil) || (rtIsStrictlyNewer && rtOut != vaultDecoded)
            if shouldAdoptRt {
                var out = rtOut
                if out.clashApiSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if let prevSec = vaultDecoded?.clashApiSecret,
                       !prevSec.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        out.clashApiSecret = prevSec
                    } else {
                        out.clashApiSecret = generateHexSecret(byteCount: 32)
                    }
                }
                if vaultExists && vaultDecoded == nil && masterKey != nil {
                    let ts = Int(Date().timeIntervalSince1970)
                    preserveCorruptFile(vaultFileUrl, name: "secrets.vault", timestamp: ts)
                }
                if masterKey != nil {
                    savePayloadUnlocked(out)
                }
                return (out, vaultExists && masterKey == nil)
            }
        }

        if var out = vaultDecoded {
            let needsSecret = out.clashApiSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if needsSecret {
                out.clashApiSecret = generateHexSecret(byteCount: 32)
            }
            if rtExists && rtDecoded == nil {
                let ts = Int(Date().timeIntervalSince1970)
                preserveCorruptFile(runtimeSecretsUrl, name: "secrets_runtime.json", timestamp: ts)
            }
            if needsSecret || !rtExists || rtDecoded == nil || rtDecoded != out {
                savePayloadUnlocked(out)
            }
            return (out, false)
        }

        if vaultExists || rtExists {
            let ts = Int(Date().timeIntervalSince1970)
            if vaultExists && masterKey != nil {
                preserveCorruptFile(vaultFileUrl, name: "secrets.vault", timestamp: ts)
            }
            if rtExists {
                preserveCorruptFile(runtimeSecretsUrl, name: "secrets_runtime.json", timestamp: ts)
            }
            return (Payload(), true)
        }

        var fresh = Payload()
        fresh.clashApiSecret = generateHexSecret(byteCount: 32)
        savePayloadUnlocked(fresh)
        return (fresh, false)
    }

    static func savePayload(_ payload: Payload) {
        withVaultLock {
            savePayloadUnlocked(payload)
        }
    }

    private static func savePayloadUnlocked(_ payload: Payload) {
        var normalized = payload
        if normalized.clashApiSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            normalized.clashApiSecret = generateHexSecret(byteCount: 32)
        }
        let prettyEnc = JSONEncoder()
        prettyEnc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let rtData = try? prettyEnc.encode(normalized) {
            _ = writePrivateData(rtData, to: runtimeSecretsUrl, excludeFromBackup: true)
        }
        guard let key = try? loadOrCreateMasterKey() else { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        if let plain = try? enc.encode(normalized),
           let sealed = try? AES.GCM.seal(plain, using: key),
           let combined = sealed.combined {
            _ = writePrivateData(combined, to: vaultFileUrl, excludeFromBackup: true)
        }
    }

    static func hardenSupportPermissions() {
        ensureSecureDirectory(supportDirUrl)
        ensureSecureDirectory(keyDirUrl)
        let fm = FileManager.default
        let names = [
            "config_state.json",
            "secrets.vault",
            "secrets_runtime.json",
            "sing-box.json",
            "mihomo.yaml",
            "provider_cache.json",
            "provider_status.json",
            "rules_status.json",
            "vps_health.json",
            "dep_updates_status.json",
            "app_update_status.json",
            "ui_state.json",
            "ui_nav_request.json",
            "v2fly_index_cache.json",
            "cache.db",
        ]
        for n in names {
            let p = supportDirUrl.appendingPathComponent(n).path
            if fm.fileExists(atPath: p) {
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: p)
            }
        }
        if let items = try? fm.contentsOfDirectory(at: supportDirUrl, includingPropertiesForKeys: nil) {
            for item in items where item.lastPathComponent.hasPrefix("provider_cache") && item.pathExtension == "json" {
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: item.path)
            }
        }
    }

    private static func deriveKey(password: String, salt: Data, iterations: Int) -> SymmetricKey? {
        guard !password.isEmpty, let pwData = password.data(using: .utf8) else { return nil }
        var derived = [UInt8](repeating: 0, count: 32)
        let status = pwData.withUnsafeBytes { pwBytes in
            salt.withUnsafeBytes { saltBytes in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    pwBytes.bindMemory(to: Int8.self).baseAddress,
                    pwBytes.count,
                    saltBytes.bindMemory(to: UInt8.self).baseAddress,
                    saltBytes.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(min(max(100_000, iterations), 2_000_000)),
                    &derived,
                    derived.count
                )
            }
        }
        guard status == kCCSuccess else { return nil }
        return SymmetricKey(data: Data(derived))
    }

    static func encryptBackup(data: Data, password: String) -> Data? {
        let salt = randomBytes(count: 16)
        let iterations = 210_000
        guard let key = deriveKey(password: password, salt: salt, iterations: iterations),
              let sealed = try? AES.GCM.seal(data, using: key),
              let combined = sealed.combined else { return nil }
        let env = EncryptedEnvelope(
            encrypted: true,
            formatVersion: 3,
            kdf: "PBKDF2-HMAC-SHA256",
            iterations: iterations,
            saltB64: salt.base64EncodedString(),
            combinedB64: combined.base64EncodedString()
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? enc.encode(env)
    }

    static func decryptBackup(data: Data, password: String) -> Data? {
        guard let env = try? JSONDecoder().decode(EncryptedEnvelope.self, from: data),
              env.encrypted,
              let salt = Data(base64Encoded: env.saltB64),
              let combined = Data(base64Encoded: env.combinedB64) else {
            return nil
        }
        let cappedIterations = Int(UInt32(min(max(100_000, env.iterations), 2_000_000)))
        guard let key = deriveKey(password: password, salt: salt, iterations: cappedIterations),
              let box = try? AES.GCM.SealedBox(combined: combined),
              let plain = try? AES.GCM.open(box, using: key) else {
            return nil
        }
        return plain
    }

    static func isEncryptedBackupEnvelope(_ data: Data) -> Bool {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return (obj["encrypted"] as? Bool) == true && (obj["combinedB64"] as? String) != nil
    }
}
