// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import Foundation
import UniformTypeIdentifiers

struct GameEntry: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var domains: [String]
    var enabled: Bool = true

    enum CodingKeys: String, CodingKey {
        case id, name, domains, enabled
    }

    init(id: UUID = UUID(), name: String, domains: [String], enabled: Bool = true) {
        self.id = id
        self.name = name
        self.domains = domains
        self.enabled = enabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        domains = (try? c.decodeIfPresent([String].self, forKey: .domains)) ?? []
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
    }
}

struct CustomRuleEntry: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var matchType: String // DOMAIN-SUFFIX, DOMAIN, DOMAIN-KEYWORD, DOMAIN-REGEX, IP-CIDR, PROCESS-NAME
    var value: String
    var target: String    // ⭐ Исключения, 🇷🇺 РФ, 🇧🇾 РБ, 🇦🇿 АЗ, DIRECT, VPS, VPN Авто, REJECT
    var note: String
    var enabled: Bool = true

    enum CodingKeys: String, CodingKey {
        case id, matchType, value, target, note, enabled
    }

    init(id: UUID = UUID(), matchType: String, value: String, target: String, note: String, enabled: Bool = true) {
        self.id = id
        self.matchType = matchType
        self.value = value
        self.target = target
        self.note = note
        self.enabled = enabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        matchType = (try? c.decodeIfPresent(String.self, forKey: .matchType)) ?? "DOMAIN-SUFFIX"
        value = (try? c.decodeIfPresent(String.self, forKey: .value)) ?? ""
        target = (try? c.decodeIfPresent(String.self, forKey: .target)) ?? "⭐ Исключения"
        note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? ""
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
    }
}

struct VPNSubscriptionEntry: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String = ""
    var url: String = ""
    var enabled: Bool = true

    enum CodingKeys: String, CodingKey {
        case id, name, enabled
    }

    init(id: UUID = UUID(), name: String = "", url: String = "", enabled: Bool = true) {
        self.id = id
        self.name = name
        self.url = url
        self.enabled = enabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        // Fallback: if decoding a raw JSON container that included `url` directly (e.g. legacy backup), capture it
        if let rawC = try? decoder.container(keyedBy: RawFallbackKey.self),
           let rawUrl = try? rawC.decodeIfPresent(String.self, forKey: .url) {
            url = rawUrl
        } else {
            url = ""
        }
    }

    private enum RawFallbackKey: String, CodingKey {
        case url
    }
}

struct DefaultRoutesConfig: Codable, Equatable {
    var world: String = "VPN Авто → VPS"
    var ru: String = "VPN РФ Авто"
    var by: String = "VPN РБ Авто"
    var az: String = "VPS"
    var calls: String = "Звонки Авто"
    var games: String = "VPN Игры Авто"
    var push: String = "VPN Авто"
    var torrents: String = "VPN Торренты Авто"
    var exceptions: String = "VPN Авто"

    enum CodingKeys: String, CodingKey {
        case world, ru, by, az, calls, games, push, torrents, exceptions
    }

    init(
        world: String = "VPN Авто → VPS",
        ru: String = "VPN РФ Авто",
        by: String = "VPN РБ Авто",
        az: String = "VPS",
        calls: String = "Звонки Авто",
        games: String = "VPN Игры Авто",
        push: String = "VPN Авто",
        torrents: String = "VPN Торренты Авто",
        exceptions: String = "VPN Авто"
    ) {
        self.world = world
        self.ru = ru
        self.by = by
        self.az = az
        self.calls = calls
        self.games = games
        self.push = push
        self.torrents = torrents
        self.exceptions = exceptions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DefaultRoutesConfig()
        world = ConfigStore.normalizeLegacyRoute((try? c.decodeIfPresent(String.self, forKey: .world)) ?? d.world)
        ru = ConfigStore.normalizeLegacyRoute((try? c.decodeIfPresent(String.self, forKey: .ru)) ?? d.ru)
        by = ConfigStore.normalizeLegacyRoute((try? c.decodeIfPresent(String.self, forKey: .by)) ?? d.by)
        az = ConfigStore.normalizeLegacyRoute((try? c.decodeIfPresent(String.self, forKey: .az)) ?? d.az)
        calls = ConfigStore.normalizeLegacyRoute((try? c.decodeIfPresent(String.self, forKey: .calls)) ?? d.calls)
        games = ConfigStore.normalizeLegacyRoute((try? c.decodeIfPresent(String.self, forKey: .games)) ?? d.games)
        push = ConfigStore.normalizeLegacyRoute((try? c.decodeIfPresent(String.self, forKey: .push)) ?? d.push)
        torrents = ConfigStore.normalizeLegacyRoute((try? c.decodeIfPresent(String.self, forKey: .torrents)) ?? d.torrents)
        exceptions = ConfigStore.normalizeLegacyRoute((try? c.decodeIfPresent(String.self, forKey: .exceptions)) ?? d.exceptions)
    }

    func route(for categoryTag: String) -> String {
        switch categoryTag {
        case "🌍 Мир": return world
        case "🇷🇺 РФ": return ru
        case "🇧🇾 РБ": return by
        case "🇦🇿 АЗ": return az
        case "📞 Звонки": return calls
        case "🎮 Игры": return games
        case "🔔 Push": return push
        case "🧲 Торренты": return torrents
        case "⭐ Исключения": return exceptions
        default: return world
        }
    }

    mutating func setRoute(_ value: String, for categoryTag: String) {
        let norm = ConfigStore.normalizeLegacyRoute(value)
        switch categoryTag {
        case "🌍 Мир": world = norm
        case "🇷🇺 РФ": ru = norm
        case "🇧🇾 РБ": by = norm
        case "🇦🇿 АЗ": az = norm
        case "📞 Звонки": calls = norm
        case "🎮 Игры": games = norm
        case "🔔 Push": push = norm
        case "🧲 Торренты": torrents = norm
        case "⭐ Исключения": exceptions = norm
        default: break
        }
    }
}

struct ProfileImportSections: Equatable {
    var directionsAndForbidDirect: Bool = true
    var defaults: Bool = true
    var games: Bool = true
    var rules: Bool = true
    var resilienceAndLan: Bool = true

    var allSelected: Bool {
        directionsAndForbidDirect && defaults && games && rules && resilienceAndLan
    }

    mutating func setAll(_ v: Bool) {
        directionsAndForbidDirect = v
        defaults = v
        games = v
        rules = v
        resilienceAndLan = v
    }
}

enum CoreEngine: String, Codable, CaseIterable, Identifiable {
    case mihomo = "mihomo"
    case singBox = "sing-box"

    var id: String { rawValue }

    func title(_ lang: AppLang) -> String {
        switch self {
        case .mihomo: return L(lang, "mihomo · основной", "mihomo · Primary")
        case .singBox: return L(lang, "sing-box · альтернативный", "sing-box · Alternative")
        }
    }
}

enum RoutingMode: String, Codable, CaseIterable, Identifiable {
    case dual = "dual"
    case vpsOnly = "vps_only"
    case vpnOnly = "vpn_only"

    var id: String { rawValue }

    var usesVps: Bool { self != .vpnOnly }
    var usesVpn: Bool { self != .vpsOnly }

    func title(_ lang: AppLang) -> String {
        switch self {
        case .dual: return L(lang, "Двойной · VPN + VPS", "Dual · VPN + VPS")
        case .vpsOnly: return L(lang, "Только VPS · свой сервер", "VPS Only · Self-Hosted")
        case .vpnOnly: return L(lang, "Только VPN · подписки", "VPN Only · Subscriptions")
        }
    }
}

struct RoutingProfile: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String = "Основной"
    var remoteSubToken: String = ""
    var routingMode: RoutingMode = .dual
    var enabledSubscriptionIds: [UUID] = [] // Empty = use all enabled subscriptions
    var enabledDirections: [String] = []     // Ordered subset of ["RU", "BY", "AZ"]
    var forbidDirectByDirection: [String: Bool] = ["RU": true, "BY": true, "AZ": true]
    var autoFallback: Bool = true
    var vpnFallbackToVps: Bool = true
    var strictVpsIpLock: Bool = true
    var lanBypass: Bool = true
    var defaults: DefaultRoutesConfig = DefaultRoutesConfig()
    var games: [GameEntry] = RoutingProfile.defaultGames
    var rules: [CustomRuleEntry] = []

    static let defaultGames: [GameEntry] = [
        GameEntry(name: "Steam", domains: ["steampowered.com", "steamcommunity.com", "steamstatic.com", "steamcontent.com", "steamserver.net", "steamgames.com", "steamusercontent.com", "steam-api.com", "steam-chat.com", "valvesoftware.com", "s.team"]),
        GameEntry(name: "Roblox", domains: ["roblox.com", "rbxcdn.com", "rbxinfra.net"]),
        GameEntry(name: "MLBB", domains: ["mobilelegends.com", "moonton.com", "youngjoygame.com", "mlbb.com", "mlbb.io", "mtgames.com", "mobilelegends.net"]),
        GameEntry(name: "Riot Games", domains: ["riotgames.com", "riotcdn.net", "rgpub.io", "pvp.net", "playvalorant.com", "leagueoflegends.com", "lolesports.com", "lolstatic.com", "lolusercontent.com", "rstatic.net"]),
        GameEntry(name: "Epic Games", domains: ["epicgames.com", "epicgames.dev", "epicgamescdn.com", "fortnite.com", "unrealengine.com", "easy.ac", "easyanticheat.net", "eac-cdn.com"]),
        GameEntry(name: "Battle.net", domains: ["battle.net", "blizzard.com", "blz-contentstack.com"]),
        GameEntry(name: "EA", domains: ["ea.com", "origin.com", "eastore.com", "eaplay.com", "easports.com", "electronicarts.com", "tnt-ea.com", "playapex.com", "apexlegends.com", "frostbite.com"]),
        GameEntry(name: "Supercell", domains: ["supercell.com", "supercellid.com", "brawlstarsgame.com", "clashroyale.com", "clashofclans.com"])
    ]

    static func makeDefault(name: String = "Основной", mode: RoutingMode = .dual) -> RoutingProfile {
        RoutingProfile(
            id: UUID(),
            name: name,
            remoteSubToken: SecretsVault.generateHexSecret(byteCount: 32),
            routingMode: mode,
            enabledSubscriptionIds: [],
            enabledDirections: [],
            forbidDirectByDirection: ["RU": true, "BY": true, "AZ": true],
            autoFallback: true,
            vpnFallbackToVps: true,
            strictVpsIpLock: true,
            lanBypass: true,
            defaults: DefaultRoutesConfig(),
            games: defaultGames,
            rules: []
        )
    }

    var normalizedDirections: [String] {
        var out: [String] = []
        for raw in enabledDirections {
            let u = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if (u == "RU" || u == "BY" || u == "AZ"), !out.contains(u) {
                out.append(u)
            }
        }
        return out
    }

    func isDirectionEnabled(_ code: String) -> Bool {
        normalizedDirections.contains(code.uppercased())
    }

    func isDirectForbidden(for directionCode: String) -> Bool {
        forbidDirectByDirection[directionCode.uppercased()] ?? true
    }

    enum CodingKeys: String, CodingKey {
        case id, name, remoteSubToken, routingMode, enabledSubscriptionIds, enabledDirections,
             forbidDirectByDirection, autoFallback, vpnFallbackToVps, strictVpsIpLock,
             lanBypass, defaults, games, rules
    }

    init(
        id: UUID = UUID(),
        name: String = "Основной",
        remoteSubToken: String = "",
        routingMode: RoutingMode = .dual,
        enabledSubscriptionIds: [UUID] = [],
        enabledDirections: [String] = [],
        forbidDirectByDirection: [String: Bool] = ["RU": true, "BY": true, "AZ": true],
        autoFallback: Bool = true,
        vpnFallbackToVps: Bool = true,
        strictVpsIpLock: Bool = true,
        lanBypass: Bool = true,
        defaults: DefaultRoutesConfig = DefaultRoutesConfig(),
        games: [GameEntry] = RoutingProfile.defaultGames,
        rules: [CustomRuleEntry] = []
    ) {
        self.id = id
        self.name = name
        self.remoteSubToken = remoteSubToken.isEmpty ? SecretsVault.generateHexSecret(byteCount: 32) : remoteSubToken
        self.routingMode = routingMode
        self.enabledSubscriptionIds = enabledSubscriptionIds
        self.enabledDirections = enabledDirections
        self.forbidDirectByDirection = forbidDirectByDirection
        self.autoFallback = autoFallback
        self.vpnFallbackToVps = vpnFallbackToVps
        self.strictVpsIpLock = strictVpsIpLock
        self.lanBypass = lanBypass
        self.defaults = defaults
        self.games = games
        self.rules = rules
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = RoutingProfile.makeDefault()
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? d.id
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? d.name
        let tok = (try? c.decodeIfPresent(String.self, forKey: .remoteSubToken)) ?? ""
        remoteSubToken = tok.count >= 32 ? tok : ""
        routingMode = (try? c.decodeIfPresent(RoutingMode.self, forKey: .routingMode)) ?? d.routingMode
        enabledSubscriptionIds = (try? c.decodeIfPresent([UUID].self, forKey: .enabledSubscriptionIds)) ?? []
        enabledDirections = (try? c.decodeIfPresent([String].self, forKey: .enabledDirections)) ?? []
        forbidDirectByDirection = (try? c.decodeIfPresent([String: Bool].self, forKey: .forbidDirectByDirection)) ?? d.forbidDirectByDirection
        autoFallback = (try? c.decodeIfPresent(Bool.self, forKey: .autoFallback)) ?? true
        vpnFallbackToVps = (try? c.decodeIfPresent(Bool.self, forKey: .vpnFallbackToVps)) ?? true
        strictVpsIpLock = (try? c.decodeIfPresent(Bool.self, forKey: .strictVpsIpLock)) ?? true
        lanBypass = (try? c.decodeIfPresent(Bool.self, forKey: .lanBypass)) ?? true
        defaults = (try? c.decodeIfPresent(DefaultRoutesConfig.self, forKey: .defaults)) ?? d.defaults
        games = (try? c.decodeIfPresent([GameEntry].self, forKey: .games)) ?? d.games
        let rawRules = (try? c.decodeIfPresent([CustomRuleEntry].self, forKey: .rules)) ?? []
        rules = rawRules.map {
            var r = $0
            r.target = ConfigStore.normalizeLegacyRoute(r.target)
            return r
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        // Intentionally omit `remoteSubToken` so per-profile VPS subscription tokens stay encrypted in SecretsVault.
        try c.encode(routingMode, forKey: .routingMode)
        try c.encode(enabledSubscriptionIds, forKey: .enabledSubscriptionIds)
        try c.encode(enabledDirections, forKey: .enabledDirections)
        try c.encode(forbidDirectByDirection, forKey: .forbidDirectByDirection)
        try c.encode(autoFallback, forKey: .autoFallback)
        try c.encode(vpnFallbackToVps, forKey: .vpnFallbackToVps)
        try c.encode(strictVpsIpLock, forKey: .strictVpsIpLock)
        try c.encode(lanBypass, forKey: .lanBypass)
        try c.encode(defaults, forKey: .defaults)
        try c.encode(games, forKey: .games)
        try c.encode(rules, forKey: .rules)
    }
}

struct ShytokrytoConfig: Codable, Equatable {
    var schemaVersion: Int = 2

    // Non-secret VPS & SSH infrastructure parameters
    var serverIp: String = ""
    var serverPort: String = "443"
    var visionPort: String = "443"
    var xhttpPort: String = "8443"
    var panelPort: String = "33489"
    var serverName: String = ""
    var vpsCountryCode: String = "DE"
    var fingerprint: String = "chrome"
    var transport: String = "tcp" // tcp (443 Vision) or xhttp (8443) for mihomo
    var xhttpPath: String = "/api/v2/stream"
    var sshTarget: String = ""
    var sshKeyPath: String = ""

    // Sensitive credentials kept in SecretsVault (never written raw to config_state.json)
    var uuid: String = ""
    var publicKey: String = ""
    var shortId: String = ""
    var hy2Password: String = ""
    var panel3xuiPath: String = ""
    var panel3xuiUsername: String = ""
    var panel3xuiPassword: String = ""
    var clashApiSecret: String = ""
    var githubUpdateToken: String = ""
    var remoteSingBoxUrl: String = ""

    // Core & Global Infrastructure Options
    var coreEngine: CoreEngine = .mihomo
    var strictRoute: Bool = false
    var requireBiometricAuth: Bool = true
    var rulesAutoSyncHours: Int = 6
    var autoGenerateProfileName: Bool = true
    var alwaysShowQrCodes: Bool = false
    var openWindowOnLaunch: Bool = false
    var vpsLoggingEnabled: Bool = false
    var vpsLogRetentionDays: Int = 3
    var updateRepo: String = "twelve-months/shytokryto"
    var autoCheckAppUpdatesHours: Int = 12
    var privateRepoUseGhCli: Bool = true

    // Reality SNI & Optional Fallback SNI
    var selfSniEnabled: Bool = true
    var savedCustomSniDomain: String = ""
    var foreignSniDomain: String = "www.microsoft.com"
    var sniFallbackEnabled: Bool = false
    var sniFallbackDomain: String = "dl.google.com"
    var fallbackVisionPort: String = "8444"

    var effectiveServerName: String {
        if selfSniEnabled {
            let trimmed = serverName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        let foreign = foreignSniDomain.trimmingCharacters(in: .whitespacesAndNewlines)
        if !foreign.isEmpty { return foreign }
        let raw = serverName.trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "www.microsoft.com" : raw
    }

    var effectiveFallbackSni: String {
        let trimmed = sniFallbackDomain.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "dl.google.com" : trimmed
    }

    // Subscriptions & Multi-Profile State
    var subscriptions: [VPNSubscriptionEntry] = []
    var profiles: [RoutingProfile] = [RoutingProfile.makeDefault()]
    var activeProfileId: UUID = UUID()
    var selectedProfileId: UUID = UUID()

    // MARK: - Profile Access Helpers & Active Profile Forwarding
    mutating func ensureValidProfiles() {
        if profiles.isEmpty {
            profiles = [RoutingProfile.makeDefault()]
        }
        if !profiles.contains(where: { $0.id == activeProfileId }) {
            activeProfileId = profiles[0].id
        }
        if !profiles.contains(where: { $0.id == selectedProfileId }) {
            selectedProfileId = activeProfileId
        }
    }

    var activeProfileIndex: Int {
        profiles.firstIndex(where: { $0.id == activeProfileId }) ?? 0
    }

    var selectedProfileIndex: Int {
        profiles.firstIndex(where: { $0.id == selectedProfileId }) ?? activeProfileIndex
    }

    var activeProfile: RoutingProfile {
        get { profiles.isEmpty ? RoutingProfile.makeDefault() : profiles[activeProfileIndex] }
        set {
            if profiles.isEmpty {
                profiles = [newValue]
                activeProfileId = newValue.id
                selectedProfileId = newValue.id
            } else {
                profiles[activeProfileIndex] = newValue
            }
        }
    }

    var selectedProfile: RoutingProfile {
        get { profiles.isEmpty ? RoutingProfile.makeDefault() : profiles[selectedProfileIndex] }
        set {
            if profiles.isEmpty {
                profiles = [newValue]
                activeProfileId = newValue.id
                selectedProfileId = newValue.id
            } else {
                profiles[selectedProfileIndex] = newValue
            }
        }
    }

    func profile(for id: UUID?) -> RoutingProfile {
        guard let id = id, let p = profiles.first(where: { $0.id == id }) else {
            return activeProfile
        }
        return p
    }

    var vpnSubUrl: String {
        get {
            activeSubscriptions(for: activeProfileId).first?.url
                ?? subscriptions.first(where: { !$0.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.url
                ?? ""
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let linkedId: UUID
            if subscriptions.isEmpty {
                guard !trimmed.isEmpty else { return }
                let host = URL(string: trimmed)?.host ?? "VPN"
                let entry = VPNSubscriptionEntry(id: UUID(), name: Self.friendlySubName(fromHost: host), url: trimmed, enabled: true)
                subscriptions.append(entry)
                linkedId = entry.id
            } else {
                subscriptions[0].url = trimmed
                if !trimmed.isEmpty {
                    subscriptions[0].enabled = true
                    if subscriptions[0].name.isEmpty {
                        let host = URL(string: trimmed)?.host ?? "VPN"
                        subscriptions[0].name = Self.friendlySubName(fromHost: host)
                    }
                }
                linkedId = subscriptions[0].id
            }
            if !trimmed.isEmpty {
                for idx in profiles.indices where (profiles[idx].id == activeProfileId || profiles[idx].id == selectedProfileId) {
                    if !profiles[idx].enabledSubscriptionIds.isEmpty && !profiles[idx].enabledSubscriptionIds.contains(linkedId) {
                        profiles[idx].enabledSubscriptionIds.append(linkedId)
                    }
                }
            }
        }
    }

    static func friendlySubName(fromHost host: String) -> String {
        let low = host.lowercased()
        if low.contains("blanc") { return "BlancVPN" }
        if low.contains("liberty") { return "LibertyVPN" }
        if low.contains("amnezia") { return "AmneziaVPN" }
        let parts = host.split(separator: ".").map(String.init)
        if parts.count >= 2 {
            return parts[parts.count - 2].capitalized
        }
        return host.isEmpty ? "VPN" : host
    }

    func activeSubscriptions(for profileId: UUID? = nil) -> [VPNSubscriptionEntry] {
        let prof = profile(for: profileId)
        let validSubs = subscriptions.filter {
            let t = $0.url.trimmingCharacters(in: .whitespacesAndNewlines)
            return $0.enabled && !t.isEmpty && Self.isValidHttpUrl(t)
        }
        if prof.enabledSubscriptionIds.isEmpty {
            return validSubs
        }
        let allowed = Set(prof.enabledSubscriptionIds)
        return validSubs.filter { allowed.contains($0.id) }
    }

    static func isValidHttpUrl(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host, !host.isEmpty else { return false }
        return true
    }

    var routingMode: RoutingMode {
        get { activeProfile.routingMode }
        set { activeProfile.routingMode = newValue }
    }

    var lanBypass: Bool {
        get { activeProfile.lanBypass }
        set { activeProfile.lanBypass = newValue }
    }

    var defaults: DefaultRoutesConfig {
        get { activeProfile.defaults }
        set { activeProfile.defaults = newValue }
    }

    var games: [GameEntry] {
        get { activeProfile.games }
        set { activeProfile.games = newValue }
    }

    var rules: [CustomRuleEntry] {
        get { activeProfile.rules }
        set { activeProfile.rules = newValue }
    }

    var enabledDirections: [String] {
        get { activeProfile.normalizedDirections }
        set { activeProfile.enabledDirections = newValue }
    }

    var secondaryCountryCode: String {
        get {
            let dirs = activeProfile.normalizedDirections
            if dirs.contains("RU") { return "RU" }
            if dirs.contains("BY") { return "BY" }
            return "NONE"
        }
        set {
            let u = newValue.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            var dirs = activeProfile.normalizedDirections
            dirs.removeAll { $0 == "RU" || $0 == "BY" }
            if u == "RU" || u == "BY" {
                dirs.insert(u, at: 0)
            }
            activeProfile.enabledDirections = dirs
        }
    }

    var normalizedSecondaryCountryCode: String {
        secondaryCountryCode
    }

    var hasConfiguredVps: Bool {
        !serverIp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !uuid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !publicKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasValidVpnUrlFormat: Bool {
        subscriptions.contains { Self.isValidHttpUrl($0.url) && $0.enabled }
    }

    func hasValidVpnUrlFormat(for profileId: UUID?) -> Bool {
        !activeSubscriptions(for: profileId).isEmpty
    }

    func availableRoutingModes(for profileId: UUID? = nil) -> [RoutingMode] {
        let vpsOk = hasConfiguredVps
        let vpnOk = hasValidVpnUrlFormat(for: profileId)
        if vpsOk && vpnOk { return [.dual, .vpsOnly, .vpnOnly] }
        if !vpsOk && vpnOk { return [.vpnOnly] }
        if vpsOk && !vpnOk { return [.vpsOnly] }
        return [.dual, .vpsOnly, .vpnOnly]
    }

    func effectiveRoutingMode(for requested: RoutingMode? = nil, profileId: UUID? = nil) -> RoutingMode {
        let target = requested ?? profile(for: profileId).routingMode
        let avail = availableRoutingModes(for: profileId)
        if avail.contains(target) { return target }
        return avail.first ?? target
    }

    func remoteProfileBaseUrl() -> String {
        guard selfSniEnabled else { return "" }
        let domain = serverName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !domain.isEmpty && domain != serverIp {
            return "https://\(domain)"
        }
        if let u = URL(string: remoteSingBoxUrl), let scheme = u.scheme, let host = u.host {
            return "\(scheme)://\(host)"
        }
        return ""
    }

    func remoteSingBoxUrl(for profileId: UUID? = nil) -> String {
        guard selfSniEnabled else { return "" }
        let prof = profile(for: profileId)
        let base = remoteProfileBaseUrl()
        if !base.isEmpty && !prof.remoteSubToken.isEmpty {
            return "\(base)/sub-\(prof.remoteSubToken)/sing-box.json"
        }
        if prof.id == activeProfile.id {
            return remoteSingBoxUrl
        }
        return ""
    }

    func remoteSingBoxIosUrl(for profileId: UUID? = nil) -> String {
        guard selfSniEnabled else { return "" }
        let prof = profile(for: profileId)
        let base = remoteProfileBaseUrl()
        if !base.isEmpty && !prof.remoteSubToken.isEmpty {
            return "\(base)/sub-\(prof.remoteSubToken)/sing-box-ios.json"
        }
        return ""
    }

    func remoteMihomoUrl(for profileId: UUID? = nil) -> String {
        let prof = profile(for: profileId)
        let base = remoteProfileBaseUrl()
        if !base.isEmpty && !prof.remoteSubToken.isEmpty {
            return "\(base)/sub-\(prof.remoteSubToken)/mihomo.yaml"
        }
        return ""
    }

    func remoteMihomoIosUrl(for profileId: UUID? = nil) -> String {
        let prof = profile(for: profileId)
        let base = remoteProfileBaseUrl()
        if !base.isEmpty && !prof.remoteSubToken.isEmpty {
            return "\(base)/sub-\(prof.remoteSubToken)/mihomo-ios.yaml"
        }
        return ""
    }

    func clampedRoute(
        _ route: String,
        for mode: RoutingMode,
        directionCode: String? = nil,
        forbidDirect: Bool? = nil,
        profileId: UUID? = nil,
        availableAutoDirs: [String]? = nil
    ) -> String {
        let pid = profileId ?? activeProfileId
        let prof = profile(for: pid)
        let dirs = prof.normalizedDirections
        let allowed = ConfigStore.routeOptions(
            for: mode,
            hasHy2: selfSniEnabled && !hy2Password.isEmpty && hasConfiguredVps,
            enabledDirections: dirs,
            forbidDirect: forbidDirect ?? (directionCode.map { prof.isDirectForbidden(for: $0) } ?? false),
            vpsCountryCode: vpsCountryCode,
            directionCode: directionCode,
            includeGamesAuto: true,
            availableAutoDirs: availableAutoDirs,
            hasWhitelistNodes: true
        )
        let norm = ConfigStore.normalizeLegacyRoute(route)
        if allowed.contains(norm) { return norm }
        switch mode {
        case .vpsOnly: return allowed.contains("VPS") ? "VPS" : (allowed.first ?? "DIRECT")
        case .vpnOnly:
            if let dc = directionCode {
                if let autoTag = ConfigStore.vpnAutoPoolTag(forDirection: dc), allowed.contains(autoTag) {
                    return autoTag
                }
                if let dirTag = ConfigStore.vpnGroupTag(forDirection: dc), allowed.contains(dirTag) {
                    return dirTag
                }
            }
            return allowed.contains("VPN Авто") ? "VPN Авто" : (allowed.first ?? "DIRECT")
        case .dual:
            if let dc = directionCode {
                if let autoTag = ConfigStore.vpnAutoPoolTag(forDirection: dc), allowed.contains(autoTag) {
                    return autoTag
                }
                if dc.uppercased() == vpsCountryCode.uppercased(), allowed.contains("VPS") {
                    return "VPS"
                }
                if let dirTag = ConfigStore.vpnGroupTag(forDirection: dc), allowed.contains(dirTag) {
                    return dirTag
                }
            }
            if allowed.contains("VPN Авто") { return "VPN Авто" }
            return allowed.first ?? "DIRECT"
        }
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case serverIp, serverPort, visionPort, xhttpPort, panelPort, serverName, vpsCountryCode
        case fingerprint, transport, xhttpPath, sshTarget, sshKeyPath
        case coreEngine, strictRoute, requireBiometricAuth, rulesAutoSyncHours, autoGenerateProfileName, alwaysShowQrCodes, openWindowOnLaunch
        case vpsLoggingEnabled, vpsLogRetentionDays
        case updateRepo, autoCheckAppUpdatesHours, privateRepoUseGhCli
        case selfSniEnabled, savedCustomSniDomain, foreignSniDomain, sniFallbackEnabled, sniFallbackDomain, fallbackVisionPort
        case subscriptions, profiles, activeProfileId, selectedProfileId
    }

    // Extra keys decoded only from legacy v1 `config_state.json` or unencrypted backups
    private enum LegacyCodingKeys: String, CodingKey {
        case uuid, publicKey, shortId, hy2Password, vpnSubUrl, panel3xuiPath
        case remoteSingBoxUrl, routingMode, secondaryCountryCode, lanBypass, defaults, games, rules
    }

    init() {
        let def = RoutingProfile.makeDefault()
        self.profiles = [def]
        self.activeProfileId = def.id
        self.selectedProfileId = def.id
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ShytokrytoConfig()

        schemaVersion = (try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 1
        serverIp = (try? c.decodeIfPresent(String.self, forKey: .serverIp)) ?? d.serverIp
        serverPort = (try? c.decodeIfPresent(String.self, forKey: .serverPort)) ?? d.serverPort
        visionPort = (try? c.decodeIfPresent(String.self, forKey: .visionPort)) ?? serverPort
        xhttpPort = (try? c.decodeIfPresent(String.self, forKey: .xhttpPort)) ?? d.xhttpPort
        panelPort = (try? c.decodeIfPresent(String.self, forKey: .panelPort)) ?? d.panelPort
        serverName = (try? c.decodeIfPresent(String.self, forKey: .serverName)) ?? d.serverName
        vpsCountryCode = ((try? c.decodeIfPresent(String.self, forKey: .vpsCountryCode)) ?? d.vpsCountryCode).uppercased()
        fingerprint = (try? c.decodeIfPresent(String.self, forKey: .fingerprint)) ?? d.fingerprint
        transport = (try? c.decodeIfPresent(String.self, forKey: .transport)) ?? d.transport
        xhttpPath = (try? c.decodeIfPresent(String.self, forKey: .xhttpPath)) ?? d.xhttpPath
        sshTarget = (try? c.decodeIfPresent(String.self, forKey: .sshTarget)) ?? d.sshTarget
        sshKeyPath = (try? c.decodeIfPresent(String.self, forKey: .sshKeyPath)) ?? d.sshKeyPath

        coreEngine = (try? c.decodeIfPresent(CoreEngine.self, forKey: .coreEngine)) ?? d.coreEngine
        strictRoute = (try? c.decodeIfPresent(Bool.self, forKey: .strictRoute)) ?? d.strictRoute
        requireBiometricAuth = (try? c.decodeIfPresent(Bool.self, forKey: .requireBiometricAuth)) ?? true
        rulesAutoSyncHours = (try? c.decodeIfPresent(Int.self, forKey: .rulesAutoSyncHours)) ?? 6
        autoGenerateProfileName = (try? c.decodeIfPresent(Bool.self, forKey: .autoGenerateProfileName)) ?? true
        alwaysShowQrCodes = (try? c.decodeIfPresent(Bool.self, forKey: .alwaysShowQrCodes)) ?? false
        openWindowOnLaunch = (try? c.decodeIfPresent(Bool.self, forKey: .openWindowOnLaunch)) ?? false
        vpsLoggingEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .vpsLoggingEnabled)) ?? false
        vpsLogRetentionDays = (try? c.decodeIfPresent(Int.self, forKey: .vpsLogRetentionDays)) ?? 3
        updateRepo = (try? c.decodeIfPresent(String.self, forKey: .updateRepo)) ?? "twelve-months/shytokryto"
        autoCheckAppUpdatesHours = (try? c.decodeIfPresent(Int.self, forKey: .autoCheckAppUpdatesHours)) ?? 12
        privateRepoUseGhCli = (try? c.decodeIfPresent(Bool.self, forKey: .privateRepoUseGhCli)) ?? true

        let decodedSelfSni = try? c.decodeIfPresent(Bool.self, forKey: .selfSniEnabled)
        let foreignSuffixes = [
            "microsoft.com", "apple.com", "icloud.com", "cloudflare.com",
            "yahoo.com", "google.com", "gstatic.com", "amazon.com", "amazonaws.com",
            "mozilla.org", "amd.com"
        ]
        let snLow = serverName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ipLow = serverIp.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let looksForeignSni = !snLow.isEmpty && (snLow == ipLow || foreignSuffixes.contains { snLow == $0 || snLow.hasSuffix("." + $0) })
        if let explicitSelfSni = decodedSelfSni {
            selfSniEnabled = explicitSelfSni
        } else {
            selfSniEnabled = !looksForeignSni
        }
        savedCustomSniDomain = (try? c.decodeIfPresent(String.self, forKey: .savedCustomSniDomain)) ?? (looksForeignSni ? "" : serverName)
        foreignSniDomain = (try? c.decodeIfPresent(String.self, forKey: .foreignSniDomain)) ?? (looksForeignSni ? serverName : "www.microsoft.com")
        sniFallbackEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .sniFallbackEnabled)) ?? false
        sniFallbackDomain = (try? c.decodeIfPresent(String.self, forKey: .sniFallbackDomain)) ?? "dl.google.com"
        fallbackVisionPort = (try? c.decodeIfPresent(String.self, forKey: .fallbackVisionPort)) ?? "8444"

        subscriptions = (try? c.decodeIfPresent([VPNSubscriptionEntry].self, forKey: .subscriptions)) ?? []
        let decodedProfiles = (try? c.decodeIfPresent([RoutingProfile].self, forKey: .profiles)) ?? []

        // Decode legacy v1 fields if present
        let lc = try? decoder.container(keyedBy: LegacyCodingKeys.self)
        uuid = (try? lc?.decodeIfPresent(String.self, forKey: .uuid)) ?? ""
        publicKey = (try? lc?.decodeIfPresent(String.self, forKey: .publicKey)) ?? ""
        shortId = (try? lc?.decodeIfPresent(String.self, forKey: .shortId)) ?? ""
        hy2Password = (try? lc?.decodeIfPresent(String.self, forKey: .hy2Password)) ?? ""
        panel3xuiPath = (try? lc?.decodeIfPresent(String.self, forKey: .panel3xuiPath)) ?? ""
        remoteSingBoxUrl = (try? lc?.decodeIfPresent(String.self, forKey: .remoteSingBoxUrl)) ?? ""
        let legacySubUrl = ((try? lc?.decodeIfPresent(String.self, forKey: .vpnSubUrl)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if !decodedProfiles.isEmpty {
            profiles = decodedProfiles
            activeProfileId = (try? c.decodeIfPresent(UUID.self, forKey: .activeProfileId)) ?? decodedProfiles[0].id
            selectedProfileId = (try? c.decodeIfPresent(UUID.self, forKey: .selectedProfileId)) ?? activeProfileId
        } else {
            // Migrate v1 top-level settings into initial "Основной" profile
            let legMode = (try? lc?.decodeIfPresent(RoutingMode.self, forKey: .routingMode)) ?? .dual
            let legLan = (try? lc?.decodeIfPresent(Bool.self, forKey: .lanBypass)) ?? true
            let legDefaults = (try? lc?.decodeIfPresent(DefaultRoutesConfig.self, forKey: .defaults)) ?? DefaultRoutesConfig()
            let legGames = (try? lc?.decodeIfPresent([GameEntry].self, forKey: .games)) ?? RoutingProfile.defaultGames
            let legRules = ((try? lc?.decodeIfPresent([CustomRuleEntry].self, forKey: .rules)) ?? []).map {
                var r = $0
                r.target = ConfigStore.normalizeLegacyRoute(r.target)
                return r
            }
            var dirs: [String] = []
            if let explicitSec = try? lc?.decodeIfPresent(String.self, forKey: .secondaryCountryCode) {
                let norm = explicitSec.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                if norm == "RU" || norm == "BY" { dirs.append(norm) }
            } else if !serverIp.isEmpty || !legacySubUrl.isEmpty {
                dirs.append("RU")
            }
            if vpsCountryCode == "AZ" && !serverIp.isEmpty {
                dirs.append("AZ")
            }

            // Preserve token if remoteSingBoxUrl had `/sub-<token>/`
            var token = SecretsVault.generateHexSecret(byteCount: 32)
            if let r = remoteSingBoxUrl.range(of: #"/sub-([A-Fa-f0-9]{16,128})/"#, options: .regularExpression) {
                let sub = String(remoteSingBoxUrl[r])
                let trimmedTok = sub.replacingOccurrences(of: "/sub-", with: "").replacingOccurrences(of: "/", with: "")
                if !trimmedTok.isEmpty { token = trimmedTok }
            }

            let prof = RoutingProfile(
                id: UUID(),
                name: "Основной",
                remoteSubToken: token,
                routingMode: legMode,
                enabledSubscriptionIds: [],
                enabledDirections: dirs,
                forbidDirectByDirection: ["RU": true, "BY": true, "AZ": true],
                autoFallback: true,
                vpnFallbackToVps: true,
                strictVpsIpLock: true,
                lanBypass: legLan,
                defaults: legDefaults,
                games: legGames,
                rules: legRules
            )
            profiles = [prof]
            activeProfileId = prof.id
            selectedProfileId = prof.id
        }

        if subscriptions.isEmpty && !legacySubUrl.isEmpty {
            let host = URL(string: legacySubUrl)?.host ?? "VPN"
            subscriptions = [VPNSubscriptionEntry(id: UUID(), name: Self.friendlySubName(fromHost: host), url: legacySubUrl, enabled: true)]
        }

        schemaVersion = 2
        ensureValidProfiles()
    }
}

final class ConfigStore: ObservableObject {
    static let supportedDirections: [String] = ["RU", "BY", "AZ"]

    static func normalizeLegacyRoute(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "Proxy AZ": return "VPS"
        case "Proxy AZ (Hysteria2)": return "VPS (Hysteria2)"
        case "VPN Авто → Proxy AZ": return "VPN Авто → VPS"
        case "VPN Ручной → Proxy AZ": return "VPN Ручной → VPS"
        case "VPN Авто (AZ)": return "VPN Авто (VPS)"
        case "VPN Белые списки Авто": return "VPN (БС) Авто"
        case "VPN (БС) → VPS": return "VPN (БС) Авто → VPS"
        default: return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static func categoryTag(forDirection code: String) -> String? {
        switch code.uppercased() {
        case "RU": return "🇷🇺 РФ"
        case "BY": return "🇧🇾 РБ"
        case "AZ": return "🇦🇿 АЗ"
        default: return nil
        }
    }

    static func directionCode(forCategoryTag tag: String) -> String? {
        switch tag {
        case "🇷🇺 РФ": return "RU"
        case "🇧🇾 РБ": return "BY"
        case "🇦🇿 АЗ": return "AZ"
        default: return nil
        }
    }

    static func vpnGroupTag(forDirection code: String) -> String? {
        switch code.uppercased() {
        case "RU": return "VPN РФ"
        case "BY": return "VPN РБ"
        case "AZ": return "VPN АЗ"
        default: return nil
        }
    }

    static func vpnAutoPoolTag(forDirection code: String) -> String? {
        switch code.uppercased() {
        case "RU": return "VPN РФ Авто"
        case "BY": return "VPN РБ Авто"
        case "AZ": return "VPN АЗ Авто"
        default: return nil
        }
    }

    static func countryNodeRegexPattern(for rawCode: String) -> String? {
        switch rawCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "RU":
            return #"(?i)Россия|Russia|Москва|Moscow|Санкт-Петербург|Saint[\s-]?Petersburg|\bSPB\b|Новосибирск|Екатеринбург|Казань|俄罗斯|🇷🇺|\bRU\b"#
        case "BY":
            return #"(?i)Беларус|Белорусс|Belarus|Минск|Minsk|🇧🇾|\bBY\b"#
        case "AZ":
            return #"(?i)Азербайджан|Azerbaijan|Баку|Baku|Bakı|🇦🇿|\bAZ\b"#
        default:
            return nil
        }
    }

    static func routeOptions(
        for mode: RoutingMode,
        hasHy2: Bool = true,
        enabledDirections: [String] = ["RU"],
        forbidDirect: Bool = false,
        vpsCountryCode: String = "DE",
        directionCode: String? = nil,
        includeGamesAuto: Bool = true,
        availableAutoDirs: [String]? = nil,
        hasWhitelistNodes: Bool = false
    ) -> [String] {
        var opts: [String] = []
        if mode == .dual {
            opts.append("VPN Авто → VPS")
            if hasWhitelistNodes {
                opts.append("VPN (БС) Авто → VPS")
            }
        }
        if mode.usesVpn {
            opts.append("VPN Авто")
            if hasWhitelistNodes {
                opts.append("VPN (БС) Авто")
            }
        }
        if mode.usesVps {
            opts.append("VPS")
            if hasHy2 { opts.append("VPS (Hysteria2)") }
        }
        if mode == .dual {
            opts.append("VPN Ручной → VPS")
        }
        if mode.usesVpn {
            if includeGamesAuto {
                opts.append("VPN Игры Авто")
            }
            let autoDirs = availableAutoDirs ?? enabledDirections
            for dc in enabledDirections where autoDirs.contains(dc) {
                if let autoTag = vpnAutoPoolTag(forDirection: dc) {
                    opts.append(autoTag)
                }
            }
            opts.append("VPN Ручной")
            opts.append("VPN Игры")
            for dc in enabledDirections {
                if let tag = vpnGroupTag(forDirection: dc) {
                    opts.append(tag)
                }
            }
        }
        if let dc = directionCode?.uppercased(), forbidDirect {
            // Prioritize encrypted national route / matching VPS; hide DIRECT completely
            let vpsMatchesDir = mode.usesVps && vpsCountryCode.uppercased() == dc
            if !vpsMatchesDir && opts.isEmpty {
                return ["VPN Авто"]
            }
            return opts
        }
        if !forbidDirect {
            opts.append("DIRECT")
        }
        return opts.isEmpty ? ["DIRECT"] : opts
    }

    static func routeOptions(for mode: RoutingMode, hasHy2: Bool = true, hasSecondaryCountry: Bool = true) -> [String] {
        routeOptions(for: mode, hasHy2: hasHy2, enabledDirections: hasSecondaryCountry ? ["RU"] : [])
    }

    static func torrentRouteOptions(usesVpn: Bool, hasTorrentNodes: Bool) -> [String] {
        var opts: [String] = []
        if usesVpn && hasTorrentNodes {
            opts.append("VPN Торренты Авто")
            opts.append("VPN Торренты")
        }
        opts.append("REJECT")
        opts.append("DIRECT")
        return opts
    }

    static func clampedTorrentRoute(
        _ raw: String,
        usesVpn: Bool,
        hasTorrentNodes: Bool,
        hasAnyProxy: Bool
    ) -> String {
        let norm = normalizeLegacyRoute(raw)
        let allowed = torrentRouteOptions(usesVpn: usesVpn, hasTorrentNodes: hasTorrentNodes)
        if allowed.contains(norm) { return norm }
        if usesVpn && hasTorrentNodes { return "VPN Торренты Авто" }
        return hasAnyProxy ? "REJECT" : "DIRECT"
    }

    static let ruleMatchTypes: [String] = [
        "DOMAIN-SUFFIX",
        "DOMAIN",
        "DOMAIN-KEYWORD",
        "DOMAIN-REGEX",
        "IP-CIDR",
        "PROCESS-NAME"
    ]

    static func ruleTargets(for profile: RoutingProfile, usesVps: Bool, usesVpn: Bool) -> [String] {
        var out: [String] = ["⭐ Исключения"]
        for dc in profile.normalizedDirections {
            if let cat = categoryTag(forDirection: dc) {
                out.append(cat)
            }
        }
        out.append("DIRECT")
        if usesVps { out.append("VPS") }
        if usesVpn { out.append("VPN Авто") }
        out.append("REJECT")
        return out
    }

    @Published var config: ShytokrytoConfig = ShytokrytoConfig()

    private let runtimeWriteQueue = DispatchQueue(label: "local.shytokryto.config.runtime-write")

    let supportDirUrl: URL = SecretsVault.supportDirUrl

    var stateFileUrl: URL { supportDirUrl.appendingPathComponent("config_state.json") }
    var singBoxJsonUrl: URL { supportDirUrl.appendingPathComponent("sing-box.json") }
    var mihomoYamlUrl: URL { supportDirUrl.appendingPathComponent("mihomo.yaml") }
    var providerCacheUrl: URL { supportDirUrl.appendingPathComponent("provider_cache.json") }
    var providerStatusUrl: URL { supportDirUrl.appendingPathComponent("provider_status.json") }
    var rulesStatusUrl: URL { supportDirUrl.appendingPathComponent("rules_status.json") }
    var rulesDirUrl: URL { supportDirUrl.appendingPathComponent("rules", isDirectory: true) }

    init() {
        SecretsVault.hardenSupportPermissions()
        load()
    }

    private func preserveCorruptConfig(_ data: Data) {
        guard !data.isEmpty else { return }
        let bdir = supportDirUrl.appendingPathComponent("backups", isDirectory: true)
        let fm = FileManager.default
        if let existing = try? fm.contentsOfDirectory(at: bdir, includingPropertiesForKeys: nil) {
            for item in existing where item.lastPathComponent.hasPrefix("corrupt-config-") && item.pathExtension == "json" {
                if let prev = try? Data(contentsOf: item), prev == data {
                    return
                }
            }
        }
        let ts = Int(Date().timeIntervalSince1970)
        let snapUrl = bdir.appendingPathComponent("corrupt-config-\(ts).json")
        _ = SecretsVault.writePrivateData(data, to: snapUrl, excludeFromBackup: true)
    }

    func load() {
        let fm = FileManager.default
        SecretsVault.ensureSecureDirectory(supportDirUrl)
        let vaultRes = SecretsVault.loadPayloadDetailed()
        let loadedVault = vaultRes.payload
        var vault = loadedVault
        var stateExists = false
        var loadedStateData: Data? = nil
        SecretsVault.withConfigStateLock {
            stateExists = fm.fileExists(atPath: stateFileUrl.path)
            if stateExists {
                loadedStateData = try? Data(contentsOf: stateFileUrl)
            }
        }

        if stateExists {
            if let data = loadedStateData {
                let rawObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                let oldVersion = (rawObj?["schemaVersion"] as? Int) ?? 1
                if let decoded = try? JSONDecoder().decode(ShytokrytoConfig.self, from: data) {
                    if oldVersion < 2 {
                        // Save pre-migration snapshot once before converting v1 -> v2
                        let bdir = supportDirUrl.appendingPathComponent("backups", isDirectory: true)
                        let snapUrl = bdir.appendingPathComponent("pre-v2-migration.json")
                        if !fm.fileExists(atPath: snapUrl.path) {
                            _ = SecretsVault.writePrivateData(data, to: snapUrl, excludeFromBackup: true)
                        }
                    }
                    var cfg = decoded
                    cfg.sshKeyPath = VPSMonitor.normalizePortableSshKeyPath(cfg.sshKeyPath)
                    mergeVaultIntoConfig(&cfg, vault: &vault)
                    hydrateMissingUpdateRepoFromGit(&cfg)
                    cfg.ensureValidProfiles()
                    _ = Self.reconcileRoutingMode(&cfg)
                    self.config = cfg

                    if !vaultRes.diskCorruptOrLocked && Self.vaultPayload(from: cfg) != loadedVault {
                        saveVaultFromConfig(cfg)
                    }

                    let enc = JSONEncoder()
                    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                    if let encoded = try? enc.encode(cfg), encoded != data {
                        SecretsVault.withConfigStateLock {
                            _ = SecretsVault.writePrivateData(encoded, to: stateFileUrl, excludeFromBackup: false)
                        }
                    }
                    return
                } else {
                    preserveCorruptConfig(data)
                }
            }
        }

        var fresh = ShytokrytoConfig()
        mergeVaultIntoConfig(&fresh, vault: &vault)
        hydrateMissingUpdateRepoFromGit(&fresh)
        fresh.ensureValidProfiles()
        _ = Self.reconcileRoutingMode(&fresh)
        self.config = fresh
        if !stateExists {
            if !vaultRes.diskCorruptOrLocked {
                saveVaultFromConfig(fresh)
            }
            persistSnapshot(fresh)
        }
    }

    private func replaceVaultIntoConfig(_ cfg: inout ShytokrytoConfig, from sec: SecretsVault.Payload) {
        cfg.uuid = sec.uuid
        cfg.publicKey = sec.publicKey
        cfg.shortId = sec.shortId
        cfg.hy2Password = sec.hy2Password
        cfg.panel3xuiPath = sec.panel3xuiPath
        cfg.panel3xuiUsername = sec.panel3xuiUsername
        cfg.panel3xuiPassword = sec.panel3xuiPassword
        cfg.clashApiSecret = sec.clashApiSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? SecretsVault.generateHexSecret(byteCount: 32)
            : sec.clashApiSecret
        cfg.githubUpdateToken = sec.githubUpdateToken
        cfg.remoteSingBoxUrl = sec.remoteSingBoxUrl

        for idx in cfg.subscriptions.indices {
            let sid = cfg.subscriptions[idx].id.uuidString
            cfg.subscriptions[idx].url = sec.subUrlsById[sid] ?? ""
        }
        if cfg.subscriptions.isEmpty, !sec.vpnSubUrl.isEmpty {
            let host = URL(string: sec.vpnSubUrl)?.host ?? "VPN"
            cfg.subscriptions = [VPNSubscriptionEntry(id: UUID(), name: ShytokrytoConfig.friendlySubName(fromHost: host), url: sec.vpnSubUrl, enabled: true)]
        }
        for idx in cfg.profiles.indices {
            let pid = cfg.profiles[idx].id.uuidString
            if let tok = sec.remoteSubTokensByProfileId[pid], tok.count >= 32 {
                cfg.profiles[idx].remoteSubToken = tok
            } else if cfg.profiles[idx].remoteSubToken.count < 32 {
                cfg.profiles[idx].remoteSubToken = SecretsVault.generateHexSecret(byteCount: 32)
            }
        }
    }

    private func mergeVaultIntoConfig(_ cfg: inout ShytokrytoConfig, vault: inout SecretsVault.Payload) {
        if cfg.uuid.isEmpty { cfg.uuid = vault.uuid } else { vault.uuid = cfg.uuid }
        if cfg.publicKey.isEmpty { cfg.publicKey = vault.publicKey } else { vault.publicKey = cfg.publicKey }
        if cfg.shortId.isEmpty { cfg.shortId = vault.shortId } else { vault.shortId = cfg.shortId }
        if cfg.hy2Password.isEmpty { cfg.hy2Password = vault.hy2Password } else { vault.hy2Password = cfg.hy2Password }
        if cfg.panel3xuiPath.isEmpty { cfg.panel3xuiPath = vault.panel3xuiPath } else { vault.panel3xuiPath = cfg.panel3xuiPath }
        if cfg.panel3xuiUsername.isEmpty { cfg.panel3xuiUsername = vault.panel3xuiUsername } else { vault.panel3xuiUsername = cfg.panel3xuiUsername }
        if cfg.panel3xuiPassword.isEmpty { cfg.panel3xuiPassword = vault.panel3xuiPassword } else { vault.panel3xuiPassword = cfg.panel3xuiPassword }
        if cfg.clashApiSecret.isEmpty { cfg.clashApiSecret = vault.clashApiSecret } else { vault.clashApiSecret = cfg.clashApiSecret }
        if cfg.githubUpdateToken.isEmpty { cfg.githubUpdateToken = vault.githubUpdateToken } else { vault.githubUpdateToken = cfg.githubUpdateToken }
        if cfg.remoteSingBoxUrl.isEmpty { cfg.remoteSingBoxUrl = vault.remoteSingBoxUrl } else { vault.remoteSingBoxUrl = cfg.remoteSingBoxUrl }

        for idx in cfg.subscriptions.indices {
            let sid = cfg.subscriptions[idx].id.uuidString
            if cfg.subscriptions[idx].url.isEmpty, let vUrl = vault.subUrlsById[sid], !vUrl.isEmpty {
                cfg.subscriptions[idx].url = vUrl
            } else if !cfg.subscriptions[idx].url.isEmpty {
                vault.subUrlsById[sid] = cfg.subscriptions[idx].url
            }
        }
        if cfg.subscriptions.isEmpty, !vault.vpnSubUrl.isEmpty {
            let host = URL(string: vault.vpnSubUrl)?.host ?? "VPN"
            let entry = VPNSubscriptionEntry(id: UUID(), name: ShytokrytoConfig.friendlySubName(fromHost: host), url: vault.vpnSubUrl, enabled: true)
            cfg.subscriptions = [entry]
            vault.subUrlsById[entry.id.uuidString] = vault.vpnSubUrl
        }
        for idx in cfg.profiles.indices {
            let pid = cfg.profiles[idx].id.uuidString
            let cfgTok = cfg.profiles[idx].remoteSubToken.trimmingCharacters(in: .whitespacesAndNewlines)
            let vTok = (vault.remoteSubTokensByProfileId[pid] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if cfgTok.count >= 32 {
                vault.remoteSubTokensByProfileId[pid] = cfgTok
                cfg.profiles[idx].remoteSubToken = cfgTok
            } else if vTok.count >= 32 {
                cfg.profiles[idx].remoteSubToken = vTok
            } else {
                let fresh = SecretsVault.generateHexSecret(byteCount: 32)
                cfg.profiles[idx].remoteSubToken = fresh
                vault.remoteSubTokensByProfileId[pid] = fresh
            }
        }
    }

    private func hydrateMissingUpdateRepoFromGit(_ cfg: inout ShytokrytoConfig) {
        guard SecretsVault.sandboxRootUrl == nil,
              cfg.updateRepo == "twelve-months/shytokryto" || cfg.updateRepo == "shytokryto/shytokryto" || cfg.updateRepo.isEmpty,
              !WORK_DIR_PATH.isEmpty else { return }
        let gitConfig = URL(fileURLWithPath: WORK_DIR_PATH).appendingPathComponent(".git/config")
        guard let txt = try? String(contentsOf: gitConfig, encoding: .utf8) else { return }
        for line in txt.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("url = ") else { continue }
            let rawUrl = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            if let r = rawUrl.range(of: #"github\.com[:/]([^/\s]+/[^/\s]+?)(?:\.git)?$"#, options: .regularExpression) {
                let matched = String(rawUrl[r])
                    .replacingOccurrences(of: "github.com/", with: "")
                    .replacingOccurrences(of: "github.com:", with: "")
                    .replacingOccurrences(of: ".git", with: "")
                if matched.contains("/") {
                    cfg.updateRepo = matched
                    break
                }
            }
        }
    }

    private static func vaultPayload(from snapshot: ShytokrytoConfig) -> SecretsVault.Payload {
        var subMap: [String: String] = [:]
        var firstUrl = ""
        for sub in snapshot.subscriptions {
            let u = sub.url.trimmingCharacters(in: .whitespacesAndNewlines)
            if !u.isEmpty {
                subMap[sub.id.uuidString] = u
                if sub.enabled && firstUrl.isEmpty { firstUrl = u }
            }
        }
        if firstUrl.isEmpty { firstUrl = subMap.values.first ?? "" }
        var tokenMap: [String: String] = [:]
        for p in snapshot.profiles {
            let t = p.remoteSubToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.count >= 32 {
                tokenMap[p.id.uuidString] = t
            }
        }
        return SecretsVault.Payload(
            uuid: snapshot.uuid.trimmingCharacters(in: .whitespacesAndNewlines),
            publicKey: snapshot.publicKey.trimmingCharacters(in: .whitespacesAndNewlines),
            shortId: snapshot.shortId.trimmingCharacters(in: .whitespacesAndNewlines),
            hy2Password: snapshot.hy2Password.trimmingCharacters(in: .whitespacesAndNewlines),
            vpnSubUrl: firstUrl,
            subUrlsById: subMap,
            remoteSubTokensByProfileId: tokenMap,
            remoteSingBoxUrl: snapshot.remoteSingBoxUrl(for: snapshot.activeProfileId),
            panel3xuiPath: snapshot.panel3xuiPath.trimmingCharacters(in: .whitespacesAndNewlines),
            panel3xuiUsername: snapshot.panel3xuiUsername.trimmingCharacters(in: .whitespacesAndNewlines),
            panel3xuiPassword: snapshot.panel3xuiPassword,
            clashApiSecret: snapshot.clashApiSecret.trimmingCharacters(in: .whitespacesAndNewlines),
            githubUpdateToken: snapshot.githubUpdateToken.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    func saveVaultFromConfig(_ snapshot: ShytokrytoConfig) {
        SecretsVault.savePayload(Self.vaultPayload(from: snapshot))
    }

    @discardableResult
    static func reconcileRoutingMode(_ cfg: inout ShytokrytoConfig) -> Bool {
        var changed = false
        for idx in cfg.profiles.indices {
            let pid = cfg.profiles[idx].id
            guard cfg.hasConfiguredVps || cfg.hasValidVpnUrlFormat(for: pid) else { continue }
            let avail = cfg.availableRoutingModes(for: pid)
            if !avail.isEmpty && !avail.contains(cfg.profiles[idx].routingMode) {
                cfg.profiles[idx].routingMode = avail[0]
                changed = true
            }
        }
        return changed
    }

    @discardableResult
    func reconcileRoutingMode() -> Bool {
        let changed = Self.reconcileRoutingMode(&config)
        if changed { save() }
        return changed
    }

    func save() {
        _ = saveAndSnapshot()
    }

    @discardableResult
    private func saveAndSnapshot() -> ShytokrytoConfig {
        let snap: ShytokrytoConfig
        if Thread.isMainThread {
            config.ensureValidProfiles()
            snap = config
        } else {
            snap = DispatchQueue.main.sync {
                self.config.ensureValidProfiles()
                return self.config
            }
        }
        saveVaultFromConfig(snap)
        persistSnapshot(snap)
        return snap
    }

    private func persistSnapshot(_ snapshot: ShytokrytoConfig) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(snapshot) {
            SecretsVault.withConfigStateLock {
                _ = SecretsVault.writePrivateData(data, to: stateFileUrl, excludeFromBackup: false)
            }
        }
    }

    // MARK: - YAML Generator & Runtime Writers (using Active Profile & Schema v2)
    @discardableResult
    func createProfile(
        name: String,
        routingMode: RoutingMode,
        enabledSubscriptionIds: [UUID] = [],
        importFromId: UUID? = nil,
        sections: ProfileImportSections = ProfileImportSections(),
        lang: AppLang? = nil
    ) -> RoutingProfile {
        let resolvedLang: AppLang = {
            if let lang = lang { return lang }
            let envRaw = (ProcessInfo.processInfo.environment["SHYTOKRYTO_LANG"] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let savedRaw = (UserDefaults.standard.string(forKey: "shytokryto.lang")
                ?? UserDefaults.standard.string(forKey: "appLanguage")
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            return (envRaw == "en" || (envRaw.isEmpty && savedRaw == "en")) ? .en : .ru
        }()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName: String = {
            if !trimmed.isEmpty { return trimmed }
            if config.autoGenerateProfileName { return suggestShortProfileName(lang: resolvedLang) }
            return (resolvedLang == .en ? "Profile " : "Профиль ") + "\(config.profiles.count + 1)"
        }()
        var p = RoutingProfile.makeDefault(name: finalName, mode: routingMode)
        p.enabledSubscriptionIds = enabledSubscriptionIds
        config.profiles.append(p)
        if let srcId = importFromId {
            importProfileSettings(from: srcId, to: p.id, sections: sections)
            if let updated = config.profiles.first(where: { $0.id == p.id }) { p = updated }
        }
        config.selectedProfileId = p.id
        save()
        return p
    }

    func importProfileSettings(from sourceId: UUID, to targetId: UUID, sections: ProfileImportSections) {
        guard sourceId != targetId,
              let src = config.profiles.first(where: { $0.id == sourceId }),
              let dstIdx = config.profiles.firstIndex(where: { $0.id == targetId }) else { return }
        var dst = config.profiles[dstIdx]
        let dstMode = dst.routingMode

        if sections.directionsAndForbidDirect {
            dst.enabledDirections = src.normalizedDirections
            dst.forbidDirectByDirection = src.forbidDirectByDirection
        }

        let dstAutoDirs = availableAutoDirections(for: dst.id, dirsOverride: dst.normalizedDirections)
        let dstHasWl = hasCachedWhitelistNodes(for: dst.id)

        func clampTarget(_ raw: String, directionCode: String? = nil) -> String {
            let norm = Self.normalizeLegacyRoute(raw)
            let avail = Self.routeOptions(
                for: dstMode,
                hasHy2: config.selfSniEnabled && !config.hy2Password.isEmpty && config.hasConfiguredVps,
                enabledDirections: dst.normalizedDirections,
                forbidDirect: directionCode.map { dst.isDirectForbidden(for: $0) } ?? false,
                vpsCountryCode: config.vpsCountryCode,
                directionCode: directionCode,
                includeGamesAuto: true,
                availableAutoDirs: dstAutoDirs,
                hasWhitelistNodes: dstHasWl
            )
            if avail.contains(norm) { return norm }
            if dstMode == .vpnOnly && norm.contains("VPS") {
                if let dc = directionCode {
                    if let autoTag = Self.vpnAutoPoolTag(forDirection: dc), avail.contains(autoTag) { return autoTag }
                    if let tag = Self.vpnGroupTag(forDirection: dc), avail.contains(tag) { return tag }
                }
                return avail.contains("VPN Авто") ? "VPN Авто" : (avail.first ?? "DIRECT")
            }
            if dstMode == .vpsOnly && norm.hasPrefix("VPN ") {
                return avail.contains("VPS") ? "VPS" : (avail.first ?? "DIRECT")
            }
            return avail.first ?? "DIRECT"
        }
        if sections.defaults {
            let dstUsesVpn = dstMode.usesVpn && !config.activeSubscriptions(for: dst.id).isEmpty
            let dstHasTorrents = hasCachedTorrentNodes(for: dst.id)
            let dstHasProxy = dstUsesVpn || (dstMode.usesVps && config.hasConfiguredVps)
            dst.defaults = DefaultRoutesConfig(
                world: clampTarget(src.defaults.world),
                ru: clampTarget(src.defaults.ru, directionCode: "RU"),
                by: clampTarget(src.defaults.by, directionCode: "BY"),
                az: clampTarget(src.defaults.az, directionCode: "AZ"),
                calls: "Звонки Авто",
                games: clampTarget(src.defaults.games),
                push: clampTarget(src.defaults.push),
                torrents: Self.clampedTorrentRoute(
                    src.defaults.torrents,
                    usesVpn: dstUsesVpn,
                    hasTorrentNodes: dstHasTorrents,
                    hasAnyProxy: dstHasProxy
                ),
                exceptions: clampTarget(src.defaults.exceptions)
            )
        }
        if sections.games {
            dst.games = src.games
        }
        if sections.rules {
            let dstDirs = Set(dst.normalizedDirections)
            dst.rules = src.rules.map { rule in
                var r = rule
                r.id = UUID()
                if r.target != "REJECT" && r.target != "DIRECT" && r.target != "⭐ Исключения" {
                    if let dc = Self.directionCode(forCategoryTag: r.target), !dstDirs.contains(dc) {
                        r.target = "⭐ Исключения"
                    } else if dstMode == .vpnOnly && r.target == "VPS" {
                        r.target = "VPN Авто"
                    } else if dstMode == .vpsOnly && r.target == "VPN Авто" {
                        r.target = "VPS"
                    }
                }
                return r
            }
        }
        if sections.resilienceAndLan {
            dst.autoFallback = src.autoFallback
            dst.vpnFallbackToVps = src.vpnFallbackToVps
            dst.strictVpsIpLock = src.strictVpsIpLock
            dst.lanBypass = src.lanBypass
        }
        config.profiles[dstIdx] = dst
        save()
    }

    func includeNewSubscriptionInUnrestrictedProfiles(newSubId: UUID, previousEnabledIds: Set<UUID>) {
        guard !previousEnabledIds.isEmpty else { return }
        for i in config.profiles.indices {
            let cur = config.profiles[i].enabledSubscriptionIds
            if !cur.isEmpty && Set(cur).isSuperset(of: previousEnabledIds) {
                config.profiles[i].enabledSubscriptionIds = []
            }
        }
    }

    static let shortCosmosNamesRu: [String] = [
        "Вега", "Сириус", "Альтаир", "Полярис", "Орион", "Лира",
        "Зенит", "Комета", "Пульсар", "Ригель", "Капелла", "Антарес"
    ]

    static let shortCosmosNamesEn: [String] = [
        "Vega", "Sirius", "Altair", "Polaris", "Orion", "Lyra",
        "Zenith", "Comet", "Pulsar", "Rigel", "Capella", "Antares"
    ]

    func suggestShortProfileName(lang: AppLang) -> String {
        let existing = Set(config.profiles.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        let pool = (lang == .en) ? Self.shortCosmosNamesEn : Self.shortCosmosNamesRu
        if let free = pool.first(where: { !existing.contains($0.lowercased()) }) {
            return free
        }
        return (lang == .en ? "Profile " : "Профиль ") + "\(config.profiles.count + 1)"
    }

    @discardableResult
    func deleteProfile(id: UUID) -> String? {
        guard config.profiles.count > 1,
              let idx = config.profiles.firstIndex(where: { $0.id == id }) else { return nil }
        let removedToken = config.profiles[idx].remoteSubToken
        config.profiles.remove(at: idx)
        if config.activeProfileId == id {
            config.activeProfileId = config.profiles[0].id
        }
        if config.selectedProfileId == id {
            config.selectedProfileId = config.activeProfileId
        }
        save()
        return removedToken
    }

    func rotateProfileSubToken(id: UUID) -> String {
        guard let idx = config.profiles.firstIndex(where: { $0.id == id }) else { return "" }
        let oldToken = config.profiles[idx].remoteSubToken
        config.profiles[idx].remoteSubToken = SecretsVault.generateHexSecret(byteCount: 32)
        save()
        return oldToken
    }

    private static let strictQueryValueAllowed: CharacterSet = {
        var cs = CharacterSet.urlQueryAllowed
        cs.remove(charactersIn: ":/?#[]@!$&'()*+,;=")
        return cs
    }()

    func remoteSingBoxImportDeepLink(for profileId: UUID? = nil, ios: Bool = false) -> String? {
        let iosUrl = config.remoteSingBoxIosUrl(for: profileId).trimmingCharacters(in: .whitespacesAndNewlines)
        let stdUrl = config.remoteSingBoxUrl(for: profileId).trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = (ios && !iosUrl.isEmpty) ? iosUrl : stdUrl
        guard !raw.isEmpty,
              let encoded = raw.addingPercentEncoding(withAllowedCharacters: Self.strictQueryValueAllowed) else { return nil }
        let prof = config.profile(for: profileId)
        let slug = Self.fileSlug(for: prof.name)
        let cc = prof.routingMode.usesVps ? config.vpsCountryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() : "VPN"
        let label = slug == "profile" ? "shytokryto-\(cc)" : "shytokryto-\(slug)"
        return "sing-box://import-remote-profile?url=\(encoded)#\(label)"
    }

    func clashMiRemoteImportDeepLink(for profileId: UUID? = nil, ios: Bool = false) -> String? {
        let raw = (ios ? config.remoteMihomoIosUrl(for: profileId) : config.remoteMihomoUrl(for: profileId))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty,
              let encoded = raw.addingPercentEncoding(withAllowedCharacters: Self.strictQueryValueAllowed) else { return nil }
        let prof = config.profile(for: profileId)
        let slug = Self.fileSlug(for: prof.name)
        let cc = prof.routingMode.usesVps ? config.vpsCountryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() : "VPN"
        let label = slug == "profile" ? "shytokryto-\(cc)" : "shytokryto-\(slug)"
        let encodedLabel = label.addingPercentEncoding(withAllowedCharacters: Self.strictQueryValueAllowed) ?? label
        return "clashmi://install-config?url=\(encoded)&name=\(encodedLabel)&overwrite=false"
    }

    func rabbitHoleRemoteImportDeepLink(for profileId: UUID? = nil, ios: Bool = true) -> String? {
        let raw = (ios ? config.remoteMihomoIosUrl(for: profileId) : config.remoteMihomoUrl(for: profileId))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        return "rabbithole://add/\(raw)"
    }

    func providerRefreshStatus() -> (ok: Bool, usedCacheFallback: Bool, count: Int) {
        guard let data = try? Data(contentsOf: providerStatusUrl),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let cached = providerCacheStats().count
            return (ok: cached > 0, usedCacheFallback: false, count: cached)
        }
        let ok = (dict["ok"] as? Bool) ?? true
        let usedCache = (dict["usedCacheFallback"] as? Bool) ?? false
        let cnt = (dict["nodeCount"] as? Int) ?? providerCacheStats().count
        return (ok: ok, usedCacheFallback: usedCache, count: cnt)
    }

    func subscriptionStatusMap() -> [String: [String: Any]] {
        guard let data = try? Data(contentsOf: providerStatusUrl),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let subs = dict["subscriptions"] as? [String: [String: Any]] else {
            return [:]
        }
        return subs
    }

    private func resolveSubgenScriptPath() -> String? {
        let fm = FileManager.default
        let candidates: [String] = [
            Bundle.main.resourceURL?.appendingPathComponent("subgen.py").path ?? "",
            WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/vps/shytokryto-subgen.py"),
            supportDirUrl.appendingPathComponent("subgen.py").path
        ]
        return candidates.first { !$0.isEmpty && fm.fileExists(atPath: $0) }
    }

    private func resolveRulesSyncScriptPath() -> String? {
        let fm = FileManager.default
        let candidates: [String] = [
            Bundle.main.resourceURL?.appendingPathComponent("rules_sync.py").path ?? "",
            Bundle.main.resourceURL?.appendingPathComponent("cli/rules_sync.py").path ?? "",
            WORK_DIR_PATH.isEmpty ? "" : (WORK_DIR_PATH + "/cli/rules_sync.py"),
            supportDirUrl.appendingPathComponent("rules_sync.py").path
        ]
        return candidates.first { !$0.isEmpty && fm.fileExists(atPath: $0) }
    }

    private func ensureOfflineRulesBootstrapped() {
        guard !SecretsVault.isCliTestMode else { return }
        let sentinel = rulesDirUrl.appendingPathComponent("ru-blocked.yaml")
        guard !FileManager.default.fileExists(atPath: sentinel.path),
              let rsPath = resolveRulesSyncScriptPath() else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: resolvePython3Path())
        p.arguments = [rsPath, "--offline", "--out-dir", rulesDirUrl.path, "--status", rulesStatusUrl.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }

    private struct CachedProviderNames {
        let mtime: TimeInterval
        let size: Int64
        let names: [String]
    }

    private static let providerCacheLock = NSLock()
    private static var providerNamesByPath: [String: CachedProviderNames] = [:]
    private static var compiledCountryRegex: [String: NSRegularExpression] = [:]

    private static let providerCountryExclRe = try? NSRegularExpression(
        pattern: #"(?i)Ukraine|Украин|Киев|Kyiv|Kiev|Україн|Київ|乌克兰|🇺🇦|\bUA\b|подписка\s+не\s*активн|подписка\s+истекл|subscription\s+inactive|subscription\s+expired|account\s+disabled"#
    )
    private static let providerExclRe = try? NSRegularExpression(
        pattern: #"(?i)Ukraine|Украин|Киев|Kyiv|Kiev|Україн|Київ|乌克兰|🇺🇦|\bUA\b|Осталось\s*:|Истекает\s*:|Тариф\s*:|Подписка\s*:|Traffic\s*:|Expire\s*:|Remaining\s*:|t\.me/|https?://|网站|剩余|过期|подписка\s+не\s*активн|подписка\s+истекл|subscription\s+inactive|subscription\s+expired|account\s+disabled"#
    )
    private static let providerTorRe = try? NSRegularExpression(pattern: #"(?i)\b(?:torrent|p2p)\b|торрент"#)
    private static let providerWlRe = try? NSRegularExpression(pattern: #"(?i)\bwhite[\s_-]?list\d*\b|бел[ыо][ейх]\s*спис|\bбс\d*\b|\bwl\d*\b|\bобход\b|\bcdn[\s_-]?обход"#)
    private static let providerRuRe = try? NSRegularExpression(pattern: #"(?i)(?:🇷🇺|\b(?:ru|rus|russia|moscow|spb)\b|росси|москв|питер|санкт-петербург|новосибирск|екатеринбург|казань|俄罗斯)"#)

    private static func countryRegex(for pattern: String) -> NSRegularExpression? {
        providerCacheLock.lock()
        defer { providerCacheLock.unlock() }
        if let hit = compiledCountryRegex[pattern] {
            return hit
        }
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        compiledCountryRegex[pattern] = re
        return re
    }

    private static func cachedCleanedProviderNames(at url: URL) -> [String] {
        let path = url.path
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? -1

        providerCacheLock.lock()
        if let hit = providerNamesByPath[path], hit.mtime == mtime, hit.size == size, size >= 0 {
            providerCacheLock.unlock()
            return hit.names
        }
        providerCacheLock.unlock()

        guard let data = try? Data(contentsOf: url),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        var names: [String] = []
        names.reserveCapacity(arr.count)
        for item in arr {
            guard let n = item["name"] as? String else { continue }
            let clean = n.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            let rng = NSRange(clean.startIndex..., in: clean)
            if Self.providerExclRe?.firstMatch(in: clean, range: rng) != nil { continue }
            names.append(clean)
        }

        if size >= 0 {
            providerCacheLock.lock()
            if providerNamesByPath.count > 64 { providerNamesByPath.removeAll() }
            providerNamesByPath[path] = CachedProviderNames(mtime: mtime, size: size, names: names)
            providerCacheLock.unlock()
        }
        return names
    }

    private func cachedProviderCacheUrls(using snapshot: ShytokrytoConfig? = nil, profileId: UUID? = nil) -> ([URL], ShytokrytoConfig, UUID)? {
        let cfg = snapshot ?? (Thread.isMainThread ? self.config : DispatchQueue.main.sync { self.config })
        let pid = profileId ?? cfg.activeProfileId
        let subs = cfg.activeSubscriptions(for: pid)
        guard !subs.isEmpty else { return nil }
        let fm = FileManager.default
        var cacheFiles: [URL] = []
        for sub in subs {
            let perSub = supportDirUrl.appendingPathComponent("provider_cache_\(sub.id.uuidString).json")
            if fm.fileExists(atPath: perSub.path) {
                cacheFiles.append(perSub)
            }
        }
        if cacheFiles.isEmpty && fm.fileExists(atPath: providerCacheUrl.path) {
            cacheFiles.append(providerCacheUrl)
        }
        return (cacheFiles, cfg, pid)
    }

    func countNodesForCountry(_ rawCode: String, in nodeNames: [String]) -> Int {
        guard let pat = Self.countryNodeRegexPattern(for: rawCode),
              let re = Self.countryRegex(for: pat) else { return 0 }
        var count = 0
        for n in nodeNames {
            let rng = NSRange(n.startIndex..., in: n)
            if Self.providerCountryExclRe?.firstMatch(in: n, range: rng) != nil { continue }
            if re.firstMatch(in: n, range: rng) != nil { count += 1 }
        }
        return count
    }

    private func cachedProviderHasNodes(for rawCode: String, using snapshot: ShytokrytoConfig? = nil, profileId: UUID? = nil) -> Bool {
        guard let pat = Self.countryNodeRegexPattern(for: rawCode),
              let re = Self.countryRegex(for: pat),
              let (cacheFiles, _, _) = cachedProviderCacheUrls(using: snapshot, profileId: profileId) else {
            return false
        }
        guard !cacheFiles.isEmpty else { return true }
        var allNames: [String] = []
        for url in cacheFiles {
            allNames.append(contentsOf: Self.cachedCleanedProviderNames(at: url))
        }
        guard !allNames.isEmpty else { return true }
        let hasNonTorrent = allNames.contains { n in
            Self.providerTorRe?.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)) == nil
        }
        for clean in allNames {
            let rng = NSRange(clean.startIndex..., in: clean)
            if hasNonTorrent && Self.providerTorRe?.firstMatch(in: clean, range: rng) != nil { continue }
            if re.firstMatch(in: clean, range: rng) != nil {
                return true
            }
        }
        return false
    }

    func availableAutoDirections(for profileId: UUID? = nil, using snapshot: ShytokrytoConfig? = nil, dirsOverride: [String]? = nil) -> [String] {
        let cfg = snapshot ?? (Thread.isMainThread ? self.config : DispatchQueue.main.sync { self.config })
        let prof = cfg.profile(for: profileId ?? cfg.activeProfileId)
        let dirs = dirsOverride ?? prof.normalizedDirections
        let usesVpn = cfg.effectiveRoutingMode(for: prof.routingMode, profileId: prof.id).usesVpn && !cfg.activeSubscriptions(for: prof.id).isEmpty
        guard usesVpn else { return [] }
        return dirs.filter { cachedProviderHasNodes(for: $0, using: cfg, profileId: prof.id) }
    }

    func hasCachedTorrentNodes(for profileId: UUID? = nil, using snapshot: ShytokrytoConfig? = nil) -> Bool {
        guard let (cacheFiles, _, _) = cachedProviderCacheUrls(using: snapshot, profileId: profileId),
              !cacheFiles.isEmpty,
              let torRe = Self.providerTorRe else {
            return false
        }
        for url in cacheFiles {
            for clean in Self.cachedCleanedProviderNames(at: url) {
                let rng = NSRange(clean.startIndex..., in: clean)
                if torRe.firstMatch(in: clean, range: rng) != nil {
                    return true
                }
            }
        }
        return false
    }

    func hasCachedWhitelistNodes(for profileId: UUID? = nil, using snapshot: ShytokrytoConfig? = nil) -> Bool {
        guard let (cacheFiles, _, _) = cachedProviderCacheUrls(using: snapshot, profileId: profileId),
              !cacheFiles.isEmpty,
              let wlRe = Self.providerWlRe,
              let ruRe = Self.providerRuRe else {
            return false
        }
        for url in cacheFiles {
            for clean in Self.cachedCleanedProviderNames(at: url) {
                let rng = NSRange(clean.startIndex..., in: clean)
                if Self.providerTorRe?.firstMatch(in: clean, range: rng) != nil { continue }
                if ruRe.firstMatch(in: clean, range: rng) != nil { continue }
                if wlRe.firstMatch(in: clean, range: rng) != nil {
                    return true
                }
            }
        }
        return false
    }

    /// Copies local `.mrs`/`.yaml` rule files into `ctlDir/rules/` when non-sandboxed so `mihomo -d /var/db/shytokryto` resolves `./ctl/rules/*`.
    private func stageCtlRulesDirectory() -> Bool {
        let fm = FileManager.default
        let ctlDir = SecretsVault.ctlDirUrl
        guard SecretsVault.sandboxRootUrl == nil, fm.isWritableFile(atPath: ctlDir.path) else {
            return false
        }
        let srcRulesDir = supportDirUrl.appendingPathComponent("rules", isDirectory: true)
        guard let items = try? fm.contentsOfDirectory(at: srcRulesDir, includingPropertiesForKeys: nil) else {
            return false
        }
        let ruleFiles = items.filter { url in
            let ext = url.pathExtension.lowercased()
            return ext == "mrs" || ext == "yaml"
        }
        guard !ruleFiles.isEmpty else { return false }
        let dstRulesDir = ctlDir.appendingPathComponent("rules", isDirectory: true)
        try? fm.createDirectory(at: dstRulesDir, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dstRulesDir.path)
        for src in ruleFiles {
            let dst = dstRulesDir.appendingPathComponent(src.lastPathComponent)
            if let data = try? Data(contentsOf: src) {
                try? data.write(to: dst, options: .atomic)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dst.path)
            }
        }
        return true
    }

    /// Generates Mihomo YAML for a specific profile via the canonical `shytokryto-subgen.py` engine.
    func generateMihomoYamlViaSubgen(
        profileId: UUID,
        mobile: Bool,
        offlineCacheOnly: Bool,
        mihomoRulesPrefix: String = "./rules",
        localRulesOnly: Bool = false,
        clashApiSecret: String? = nil,
        ios: Bool = false
    ) -> String? {
        guard let subgenPath = resolveSubgenScriptPath() else { return nil }
        let tmpYaml = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("shytokryto-mh-\(UUID().uuidString).yaml")
        defer { try? FileManager.default.removeItem(at: tmpYaml) }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: resolvePython3Path())
        var args = [
            subgenPath,
            "--config", stateFileUrl.path,
            "--profile", profileId.uuidString,
            "--out-mihomo", tmpYaml.path,
            "--cache", providerCacheUrl.path,
            "--mihomo-rules-prefix", mihomoRulesPrefix,
        ]
        if mobile {
            args.append("--mobile")
            if ios {
                args.append("--ios")
            }
        }
        if localRulesOnly {
            args.append("--local-rules")
        }
        if offlineCacheOnly {
            args.append("--offline-cache")
        } else if mobile {
            args.append(contentsOf: ["--reuse-recent-cache", "3600"])
        }
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
        } catch {
            return nil
        }
        guard p.terminationStatus == 0,
              let txt = try? String(contentsOf: tmpYaml, encoding: .utf8),
              !txt.isEmpty else {
            return nil
        }
        return txt
    }

    @discardableResult
    func writeRuntimeConfigs(refreshSubscription: Bool = false) -> Bool {
        let snap = saveAndSnapshot()
        return runtimeWriteQueue.sync {
            let fm = FileManager.default
            SecretsVault.ensureSecureDirectory(supportDirUrl)
            ensureOfflineRulesBootstrapped()

            let stagedCtlRules = stageCtlRulesDirectory()
            let mhRulesPrefix = stagedCtlRules ? "./ctl/rules" : "./rules"

            var sbOk = false
            var mihomoOk = false
            if let subgenPath = resolveSubgenScriptPath() {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: resolvePython3Path())
                var args = [
                    subgenPath,
                    "--config", stateFileUrl.path,
                    "--out", singBoxJsonUrl.path,
                    "--out-mihomo", mihomoYamlUrl.path,
                    "--cache", providerCacheUrl.path,
                    "--mihomo-rules-prefix", mhRulesPrefix,
                ]
                if refreshSubscription {
                    args.append("--refresh-all-subs")
                } else if fm.fileExists(atPath: providerCacheUrl.path) {
                    args.append("--offline-cache")
                }
                p.arguments = args
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                do {
                    try p.run()
                    p.waitUntilExit()
                    sbOk = (p.terminationStatus == 0 && fm.fileExists(atPath: singBoxJsonUrl.path))
                    mihomoOk = (p.terminationStatus == 0 && fm.fileExists(atPath: mihomoYamlUrl.path))
                } catch {
                    sbOk = false
                    mihomoOk = false
                }
            }

            let ctlDir = SecretsVault.ctlDirUrl
            if SecretsVault.sandboxRootUrl == nil && fm.isWritableFile(atPath: ctlDir.path) {
                if sbOk, let d = try? Data(contentsOf: singBoxJsonUrl) {
                    let dstSb = ctlDir.appendingPathComponent("sing-box.json")
                    _ = SecretsVault.writePrivateData(d, to: dstSb, excludeFromBackup: false, secureParentDir: false)
                }
                if mihomoOk, let d = try? Data(contentsOf: mihomoYamlUrl) {
                    let dstMh = ctlDir.appendingPathComponent("mihomo.yaml")
                    _ = SecretsVault.writePrivateData(d, to: dstMh, excludeFromBackup: false, secureParentDir: false)
                }
            }

            return (snap.coreEngine == .singBox) ? sbOk : mihomoOk
        }
    }

    static func fileSlug(for name: String) -> String {
        let map: [Character: String] = [
            "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e", "ж": "zh",
            "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o",
            "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "h", "ц": "ts",
            "ч": "ch", "ш": "sh", "щ": "sch", "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya"
        ]
        var out = ""
        for ch in name.lowercased() {
            if let t = map[ch] {
                out.append(t)
            } else if ch.isASCII && (ch.isLetter || ch.isNumber) {
                out.append(ch)
            } else if ch == " " || ch == "-" || ch == "_" {
                if !out.isEmpty && out.last != "-" { out.append("-") }
            }
        }
        let cleaned = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return cleaned.isEmpty ? "profile" : String(cleaned.prefix(24))
    }

    func exportMobileSingBoxProfile(appState: AppState, profileId: UUID? = nil, ios: Bool = true) {
        let snap = saveAndSnapshot()
        guard let subgenPath = resolveSubgenScriptPath() else {
            appState.showToast(appState.tr("Встроенный генератор профилей не найден", "Built-in profile generator not found"))
            return
        }
        let targetProfileId = profileId ?? snap.selectedProfileId
        let prof = snap.profile(for: targetProfileId)
        let panel = NSSavePanel()
        let slug = Self.fileSlug(for: prof.name)
        let cc = prof.routingMode.usesVps ? snap.vpsCountryCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : "vpn"
        let platTag = ios ? "ios" : "android"
        panel.nameFieldStringValue = cc.isEmpty ? "shytokryto-\(slug)-\(platTag).json" : "shytokryto-\(slug)-\(cc)-\(platTag).json"
        panel.allowedContentTypes = [.json]
        panel.title = ios
            ? L(appState.lang, "Сохранить единый файл sing-box для iPhone / iPad (SFI)", "Save sing-box Profile for iPhone / iPad (SFI)")
            : L(appState.lang, "Сохранить единый файл sing-box для Android / TV / Роутеров", "Save sing-box Profile for Android / TV / Routers")
        guard panel.runModal() == .OK, let destUrl = panel.url else { return }

        let statePath = stateFileUrl.path
        let cachePath = providerCacheUrl.path
        let usesVpn = prof.routingMode.usesVpn
        appState.showToast(appState.tr("Собираю профиль sing-box…", "Building sing-box profile…"))
        DispatchQueue.global(qos: .utility).async {
            let tmpDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("shytokryto-mobile-export-\(UUID().uuidString)", isDirectory: true)
            SecretsVault.ensureSecureDirectory(tmpDir)
            let tmpOut = tmpDir.appendingPathComponent("profile.json")
            defer { try? FileManager.default.removeItem(at: tmpDir) }

            let p = Process()
            p.executableURL = URL(fileURLWithPath: resolvePython3Path())
            var args = [
                subgenPath,
                "--config", statePath,
                "--profile-id", targetProfileId.uuidString,
                "--out", tmpOut.path,
                "--cache", cachePath,
                "--mobile"
            ]
            if ios {
                args.append("--ios")
            }
            if usesVpn {
                args.append(contentsOf: ["--reuse-recent-cache", "3600"])
            }
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do {
                try p.run()
                p.waitUntilExit()
            } catch {
                DispatchQueue.main.async {
                    appState.showToast(appState.tr("Ошибка генерации профиля sing-box", "Failed to generate sing-box profile"))
                }
                return
            }
            guard p.terminationStatus == 0, let data = try? Data(contentsOf: tmpOut) else {
                DispatchQueue.main.async {
                    appState.showToast(appState.tr("Не удалось собрать профиль sing-box", "Could not build sing-box profile"))
                }
                return
            }
            let wrote = SecretsVault.writePrivateData(data, to: destUrl, excludeFromBackup: false, secureParentDir: false)
            DispatchQueue.main.async {
                appState.showToast(wrote
                    ? (ios
                        ? appState.tr("Профиль sing-box (iOS) сохранён — отправь через AirDrop в SFI", "iOS sing-box profile saved — send via AirDrop to SFI")
                        : appState.tr("Профиль sing-box (Android / TV) сохранён", "Android / TV sing-box profile saved"))
                    : appState.tr("Не удалось записать файл профиля sing-box", "Failed to write sing-box profile file"))
            }
        }
    }

    func providerCacheStats() -> (count: Int, updatedAt: Date?) {
        let fm = FileManager.default
        var latestDate: Date? = nil
        func consider(_ d: Date?) {
            guard let d = d else { return }
            if let cur = latestDate {
                if d > cur { latestDate = d }
            } else {
                latestDate = d
            }
        }

        if let sData = try? Data(contentsOf: providerStatusUrl),
           let sObj = try? JSONSerialization.jsonObject(with: sData) as? [String: Any] {
            if let liveTs = sObj["lastLiveSuccessAt"] as? Double, liveTs > 0 {
                consider(Date(timeIntervalSince1970: liveTs))
            } else if let liveInt = sObj["lastLiveSuccessAt"] as? Int, liveInt > 0 {
                consider(Date(timeIntervalSince1970: TimeInterval(liveInt)))
            }
        }

        guard fm.fileExists(atPath: providerCacheUrl.path),
              let data = try? Data(contentsOf: providerCacheUrl),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return (0, latestDate)
        }
        let attrs = try? fm.attributesOfItem(atPath: providerCacheUrl.path)
        consider(attrs?[.modificationDate] as? Date)
        return (arr.count, latestDate)
    }

    func exportYamlWithSavePanel(appState: AppState, profileId: UUID? = nil, ios: Bool = false) {
        let snap = saveAndSnapshot()
        let pid = profileId ?? snap.selectedProfileId
        let prof = snap.profile(for: pid)
        let slug = Self.fileSlug(for: prof.name)
        let suffix = ios ? "-ios" : ""
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "shytokryto-\(slug)\(suffix)-mihomo.yaml"
        panel.title = L(appState.lang, "Сохранить профиль Mihomo (.yaml)", "Export Mihomo Profile (.yaml)")
        guard panel.runModal() == .OK, let destUrl = panel.url else { return }

        appState.showToast(appState.tr("Собираю профиль Mihomo (.yaml)…", "Building Mihomo (.yaml) profile…"))
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let yaml = self.generateMihomoYamlViaSubgen(
                profileId: pid,
                mobile: true,
                offlineCacheOnly: false,
                clashApiSecret: snap.clashApiSecret,
                ios: ios
            )
            let ok = yaml.flatMap { $0.data(using: .utf8) }.map {
                SecretsVault.writePrivateData($0, to: destUrl, excludeFromBackup: false, secureParentDir: false)
            } ?? false
            DispatchQueue.main.async {
                appState.showToast(ok
                    ? appState.tr("Профиль Mihomo (.yaml) сохранён", "Mihomo (.yaml) profile saved")
                    : appState.tr("Не удалось сохранить профиль Mihomo (.yaml)", "Failed to save Mihomo (.yaml) profile"))
            }
        }
    }

    func exportClashMiBackupZip(appState: AppState, profileId: UUID? = nil, ios: Bool = false) {
        let snap = saveAndSnapshot()
        let pid = profileId ?? snap.selectedProfileId
        let prof = snap.profile(for: pid)
        let slug = Self.fileSlug(for: prof.name)
        let cc = prof.routingMode.usesVps ? snap.vpsCountryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() : "VPN"
        let profileDisplayName = (slug == "profile") ? "shytokryto-\(cc)" : "shytokryto-\(slug)"
        let remoteUrl = (ios ? snap.remoteMihomoIosUrl(for: pid) : snap.remoteMihomoUrl(for: pid))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rulesPath = rulesDirUrl.path

        appState.showToast(appState.tr("Собираю архив Clash Mi (.zip)…", "Building Clash Mi backup (.zip)…"))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            guard let yaml = self.generateMihomoYamlViaSubgen(
                profileId: pid,
                mobile: true,
                offlineCacheOnly: true,
                mihomoRulesPrefix: "./rules",
                localRulesOnly: true,
                ios: ios
            ) else {
                DispatchQueue.main.async {
                    appState.showToast(appState.tr("Не удалось собрать архив Clash Mi", "Failed to build Clash Mi archive"))
                }
                return
            }

            let tmpDir = self.supportDirUrl.appendingPathComponent("tmp-clashmi-\(UUID().uuidString)", isDirectory: true)
            SecretsVault.ensureSecureDirectory(tmpDir)
            let tmpZip = tmpDir.appendingPathComponent("backup.zip")
            let tmpYaml = tmpDir.appendingPathComponent("profile.yaml")
            try? yaml.write(to: tmpYaml, atomically: true, encoding: .utf8)

            let py = #"""
import json, pathlib, re, sys, time, zipfile

yaml_path = pathlib.Path(sys.argv[1])
zip_path = pathlib.Path(sys.argv[2])
profile_title = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] else "shytokryto"
rules_dir = pathlib.Path(sys.argv[4]) if len(sys.argv) > 4 and sys.argv[4] else None
is_ios = len(sys.argv) > 5 and sys.argv[5] == "1"
remote_url = sys.argv[6].strip() if len(sys.argv) > 6 else ""
lan_bypass = len(sys.argv) <= 7 or sys.argv[7] != "0"
yaml_text = yaml_path.read_text(encoding="utf-8")
now_str = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())

profile_id = re.sub(r"[^a-z0-9_]", "_", profile_title.lower()).strip("_") or "shytokryto_profile"

profiles_meta = {
    "current_id": profile_id,
    "profiles": [
        {
            "id": profile_id,
            "type": "remote" if remote_url else "local",
            "url": remote_url,
            "remark": profile_title,
            "site": "",
            "update_interval": 10800,
            "update": now_str,
            "patch": "profile_patch_buildin_no_overwrite",
            "user_agent": "",
            "x_hwid": False,
            "proxy_groups_overwrite_method": "noOverwrite",
            "rules_overwrite_method": "noOverwrite",
            "append_apple_push_rules": False,
        }
    ],
}
profile_patchs_meta = {
    "current_id": "profile_patch_buildin_no_overwrite",
    "profile_patchs": [],
}
setting_meta = {
    "auto_connect_after_launch": True,
    "auto_connect_at_boot": True,
    "ignore_bad_certificate": False,
    "delay_test_url": "http://captive.apple.com/hotspot-detect.html",
    "delay_test_url_timeout": 5000,
}
route_excl = (
    [
        "10.0.0.0/8",
        "100.64.0.0/10",
        "127.0.0.0/8",
        "169.254.0.0/16",
        "172.16.0.0/15",
        "172.18.0.0/16",
        "172.20.0.0/14",
        "172.24.0.0/13",
        "192.168.0.0/16",
        "224.0.0.0/4",
    ]
    if lan_bypass
    else ["127.0.0.0/8", "169.254.0.0/16", "224.0.0.0/4"]
)
if is_ios:
    route_excl.append("255.255.255.255/32")
route_excl.extend(["fe80::/10", "fc00::/7", "ff00::/8"])

tun_cfg = {
    "overwrite": True,
    "enable": True,
    "stack": "mips" if is_ios else "gvisor",
    "mtu": 1280 if is_ios else 1400,
    "auto-route": True,
    "strict-route": False,
    "auto-detect-interface": False if is_ios else True,
    "endpoint-independent-nat": True,
    "dns-hijack": ["0.0.0.0:53", "any:53", "tcp://any:53"],
    "inet4-address": ["172.19.0.1/30"],
    "route-exclude-address": route_excl,
}

service_core_setting = {
    "mode": "rule",
    "mixed-port": 7890,
    "log-level": "error",
    "external-controller": "127.0.0.1:9090",
    "ipv6": False,
    "unified-delay": True,
    "tcp-concurrent": False if is_ios else True,
    "keep-alive-idle": 30,
    "keep-alive-interval": 10,
    "disable-keep-alive": False,
    "find-process-mode": "off" if is_ios else "always",
    "global-client-fingerprint": "chrome",
    **({"geodata-loader": "memconservative"} if is_ios else {}),
    "dns": {
        "overwrite": False,
    },
    "ntp": {
        "overwrite": False,
    },
    "sniffer": {
        "overwrite": False,
    },
    "tls": {
        "overwrite": False,
    },
    "tun": tun_cfg,
    "extension": {
        "tun": {
            "http_proxy": {"enable": False, "server": "127.0.0.1", "server_port": 7890},
            "per_app": {"enable": False, "package_ids": []},
            "include_all_networks": False,
            "exclude_local_networks": lan_bypass,
            "exclude_cellular_services": True,
            "exclude_apns": True,
            "exclude_device_communication": True,
            "enforce_routes": False,
        },
        "geo-rule-set": {
            "geosite_url": "",
            "geoip_url": "",
            "asn_url": "",
            "update-interval": 172800,
            "enable-proxy": True,
        },
        "pprof-addr": "",
    },
}

with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
    zf.writestr(f"profiles/{profile_id}", yaml_text)
    zf.writestr("profiles.json", json.dumps(profiles_meta, indent=2, ensure_ascii=False))
    zf.writestr("profile_patchs.json", json.dumps(profile_patchs_meta, indent=2, ensure_ascii=False))
    zf.writestr("setting.json", json.dumps(setting_meta, indent=2, ensure_ascii=False))
    zf.writestr("service_core_setting.json", json.dumps(service_core_setting, indent=2, ensure_ascii=False))
    if rules_dir and rules_dir.is_dir():
        for rf in sorted(rules_dir.iterdir()):
            if rf.is_file() and rf.suffix.lower() in (".mrs", ".yaml"):
                zf.write(rf, f"rules/{rf.name}")
"""#
            let p = Process()
            p.executableURL = URL(fileURLWithPath: resolvePython3Path())
            p.arguments = ["-c", py, tmpYaml.path, tmpZip.path, profileDisplayName, rulesPath, ios ? "1" : "0", remoteUrl, prof.lanBypass ? "1" : "0"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            var zipData: Data? = nil
            if (try? p.run()) != nil {
                p.waitUntilExit()
                if p.terminationStatus == 0 {
                    zipData = try? Data(contentsOf: tmpZip)
                }
            }
            try? FileManager.default.removeItem(at: tmpDir)

            DispatchQueue.main.async {
                guard let data = zipData else {
                    appState.showToast(appState.tr("Не удалось собрать архив Clash Mi", "Failed to build Clash Mi archive"))
                    return
                }
                let panel = NSSavePanel()
                let suffix = ios ? "-ios" : ""
                panel.nameFieldStringValue = "shytokryto-\(slug)\(suffix)-clashmi.backup.zip"
                panel.allowedContentTypes = [.zip]
                panel.title = L(appState.lang, "Сохранить архив профиля для Clash Mi (.zip)", "Export Clash Mi Backup Archive (.zip)")
                if panel.runModal() == .OK, let url = panel.url {
                    _ = SecretsVault.writePrivateData(data, to: url, excludeFromBackup: false, secureParentDir: false)
                    appState.showToast(appState.tr("Архив для Clash Mi (.zip) сохранён", "Clash Mi backup (.zip) saved"))
                }
            }
        }
    }

    struct FullSystemBackup: Codable {
        var formatVersion: Int = 3
        var exportedAt: String = ""
        var config: ShytokrytoConfig
        var secrets: SecretsVault.Payload? = nil
        var appSettings: [String: String]? = nil

        init(
            formatVersion: Int = 3,
            exportedAt: String = "",
            config: ShytokrytoConfig,
            secrets: SecretsVault.Payload? = nil,
            appSettings: [String: String]? = nil
        ) {
            self.formatVersion = formatVersion
            self.exportedAt = exportedAt
            self.config = config
            self.secrets = secrets
            self.appSettings = appSettings
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            formatVersion = (try? c.decodeIfPresent(Int.self, forKey: .formatVersion)) ?? 2
            exportedAt = (try? c.decodeIfPresent(String.self, forKey: .exportedAt)) ?? ""
            config = try c.decode(ShytokrytoConfig.self, forKey: .config)
            secrets = try? c.decodeIfPresent(SecretsVault.Payload.self, forKey: .secrets)
            appSettings = try? c.decodeIfPresent([String: String].self, forKey: .appSettings)
        }
    }

    func exportFullSystemBackup(appState: AppState, password: String? = nil) {
        save()
        let df = ISO8601DateFormatter()
        let settings: [String: String] = [
            "lang": appState.lang.rawValue,
            "appearance": appState.appearanceMode.rawValue,
            "presenceMode": appState.presenceMode.rawValue,
            "menubarTintMode": appState.menubarTintMode.rawValue,
            "openWindowOnLaunch": appState.openWindowOnLaunch ? "true" : "false",
            "desktopNotificationLevel": appState.desktopNotificationLevel.rawValue,
            "inAppToastLevel": appState.inAppToastLevel.rawValue,
            "desktopNotifications": appState.desktopNotificationLevel != .off ? "true" : "false",
            "pingOnRoutesOpen": appState.pingOnRoutesOpen ? "true" : "false",
            "livePing": appState.autoPingEnabled ? "true" : "false",
            "livePingInterval": "\(appState.autoPingInterval)",
            "autoFallback": appState.autoFallbackEnabled ? "true" : "false",
            "vpnFallbackToVps": appState.vpnFallbackToVps ? "true" : "false",
            "proxyAzIpLock": appState.proxyAzIpLock ? "true" : "false",
            "autoRefreshSub": appState.autoRefreshSubEnabled ? "true" : "false",
            "launchAtLogin": appState.launchAtLoginEnabled ? "true" : "false",
            "autoGenerateProfileName": config.autoGenerateProfileName ? "true" : "false",
            "alwaysShowQrCodes": config.alwaysShowQrCodes ? "true" : "false"
        ]
        let vaultPayload = SecretsVault.loadPayload()
        var exportConfig = config
        exportConfig.sshKeyPath = VPSMonitor.normalizePortableSshKeyPath(exportConfig.sshKeyPath)
        let bundle = FullSystemBackup(
            formatVersion: 3,
            exportedAt: df.string(from: Date()),
            config: exportConfig,
            secrets: vaultPayload,
            appSettings: settings
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let plainData = try? enc.encode(bundle) else { return }

        var finalData = plainData
        var defaultName = "shytokryto-full-backup.shytokryto.json"
        if let pw = password?.trimmingCharacters(in: .whitespacesAndNewlines), !pw.isEmpty {
            guard let encrypted = SecretsVault.encryptBackup(data: plainData, password: pw) else {
                appState.showToast(appState.tr("Ошибка шифрования бэкапа", "Failed to encrypt backup"))
                return
            }
            finalData = encrypted
            defaultName = "shytokryto-encrypted-backup.shytokryto.json"
        }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultName
        panel.title = L(appState.lang, "Экспорт всех профилей, подписок и ключей", "Export All Profiles, Subscriptions & Keys")
        if panel.runModal() == .OK, let url = panel.url {
            _ = SecretsVault.writePrivateData(finalData, to: url, excludeFromBackup: false, secureParentDir: false)
            appState.showToast(appState.tr("Резервная копия всей системы сохранена", "Full system backup saved"))
        }
    }

    @discardableResult
    func importFullSystemBackup(appState: AppState, passwordProvider: (() -> String?)? = nil) -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = L(appState.lang, "Восстановление shytokryto (.json)", "Restore shytokryto Backup (.json)")
        guard panel.runModal() == .OK, let url = panel.url,
              let rawData = try? Data(contentsOf: url) else { return false }

        var payloadData = rawData
        if SecretsVault.isEncryptedBackupEnvelope(rawData) {
            guard let pw = passwordProvider?()?.trimmingCharacters(in: .whitespacesAndNewlines), !pw.isEmpty else {
                appState.showToast(appState.tr("Восстановление отменено", "Restore cancelled"))
                return false
            }
            guard let decrypted = SecretsVault.decryptBackup(data: rawData, password: pw) else {
                appState.showToast(appState.tr("Неверный пароль или повреждённый файл", "Wrong password or corrupted backup"))
                return false
            }
            payloadData = decrypted
        }

        if let bundle = try? JSONDecoder().decode(FullSystemBackup.self, from: payloadData) {
            var restored = bundle.config
            if let sec = bundle.secrets {
                replaceVaultIntoConfig(&restored, from: sec)
            }
            restored.sshKeyPath = VPSMonitor.normalizePortableSshKeyPath(restored.sshKeyPath)
            restored.ensureValidProfiles()
            self.config = restored
            _ = reconcileRoutingMode()
            if self.config.hasConfiguredVps {
                VPSMonitor.ensureSshConfigAlias(configStore: self)
            }
            save()
            appState.authLock.setProtectionEnabled(self.config.requireBiometricAuth)
            let sMap = bundle.appSettings ?? [:]
            if let lRaw = sMap["lang"], let l = AppLang(rawValue: lRaw) { appState.setLang(l) }
            if let aRaw = sMap["appearance"], let ap = AppAppearanceMode(rawValue: aRaw) { appState.setAppearanceMode(ap) }
            if let pRaw = sMap["presenceMode"], let pm = AppPresenceMode(rawValue: pRaw) { appState.setPresenceMode(pm) }
            if let mtRaw = sMap["menubarTintMode"], let tm = MenubarTintMode(rawValue: mtRaw) { appState.setMenubarTintMode(tm) }
            if let v = sMap["openWindowOnLaunch"] {
                appState.setOpenWindowOnLaunch(v == "true")
            } else {
                appState.setOpenWindowOnLaunch(restored.openWindowOnLaunch)
            }
            if let dnRaw = sMap["desktopNotificationLevel"], let dn = DesktopNotificationLevel(rawValue: dnRaw) {
                appState.setDesktopNotificationLevel(dn)
            } else if let v = sMap["desktopNotifications"] {
                appState.setDesktopNotificationLevel((v == "true") ? .important : .off)
            }
            if let inRaw = sMap["inAppToastLevel"], let inL = InAppToastLevel(rawValue: inRaw) {
                appState.setInAppToastLevel(inL)
            }
            if let v = sMap["pingOnRoutesOpen"] { appState.setPingOnRoutesOpen(v == "true") }
            if let v = sMap["livePing"] { appState.setAutoPingEnabled(v == "true") }
            if let v = sMap["livePingInterval"], let secs = Int(v) { appState.setAutoPingInterval(secs) }
            if let v = sMap["autoFallback"] { appState.setAutoFallbackEnabled(v == "true") }
            if let v = sMap["vpnFallbackToVps"] {
                appState.setVpnFallbackToVps(v == "true")
            } else if let v1 = sMap["chainFallbackToDirectAz"] {
                appState.setVpnFallbackToVps(v1 == "true")
            }
            if let v = sMap["proxyAzIpLock"] { appState.setProxyAzIpLock(v == "true") }
            if let v = sMap["autoRefreshSub"] { appState.setAutoRefreshSubEnabled(v == "true") }
            if let v = sMap["launchAtLogin"] { appState.setLaunchAtLogin(v == "true") }
            if let v = sMap["autoGenerateProfileName"] { self.config.autoGenerateProfileName = (v == "true") }
            if let v = sMap["alwaysShowQrCodes"] { self.config.alwaysShowQrCodes = (v == "true") }
            save()
            NotificationCenter.default.post(name: Notification.Name("shytokryto.fullBackupImported"), object: nil)
            UserDefaults.standard.removeObject(forKey: "shytokryto.lastSyncedSubgenSha256")
            appState.completeOnboarding()
            appState.syncActiveProfileTogglesFromConfig()
            appState.autoApplyConfigToCore(reason: appState.tr("Все профили и ключи импортированы и применены", "All profiles & keys imported and applied"))
            return true
        } else {
            appState.showToast(appState.tr("Неверный формат файла бэкапа", "Invalid backup file format"))
            return false
        }
    }
}
