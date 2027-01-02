// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import CryptoKit
import Network
import ObjectiveC
import QuartzCore
import ServiceManagement
import SwiftUI
import UserNotifications

// MARK: - Unified App Navigation Sections (Profile Group + Divider + System Group)
enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case routes
    case rules
    case setup
    case profileParams
    case subscriptions
    case vps
    case diagnostics
    case browsers
    case settings
    case docs

    var id: String { rawValue }

    var isProfileSection: Bool {
        switch self {
        case .routes, .rules, .setup, .profileParams: return true
        default: return false
        }
    }

    var icon: String {
        switch self {
        case .routes: return "arrow.triangle.branch"
        case .rules: return "list.bullet.rectangle"
        case .setup: return "qrcode"
        case .profileParams: return "slider.horizontal.3"
        case .subscriptions: return "globe.badge.chevron.backward"
        case .vps: return "server.rack"
        case .diagnostics: return "stethoscope"
        case .browsers: return "globe"
        case .settings: return "gearshape"
        case .docs: return "book.closed"
        }
    }

    func title(_ lang: AppLang) -> String {
        switch self {
        case .routes: return L(lang, "Маршруты", "Routes")
        case .rules: return L(lang, "Правила", "Rules")
        case .setup: return L(lang, "Установки", "Client Setup")
        case .profileParams: return L(lang, "Параметры", "Parameters")
        case .subscriptions: return L(lang, "Подписки VPN", "VPN Subs")
        case .vps: return "VPS"
        case .diagnostics: return L(lang, "Диагностика", "Diagnostics")
        case .browsers: return L(lang, "Браузеры", "Browsers")
        case .settings: return L(lang, "Настройки", "Settings")
        case .docs: return L(lang, "Справка", "Guides")
        }
    }
}

enum RulesTab: String, CaseIterable, Identifiable, Hashable {
    case games
    case otherRules
    case countries
    case direct
    case reject
    case system
    case push

    var id: String { rawValue }

    var isSystemTab: Bool {
        self == .system || self == .push
    }

    var canAddRule: Bool {
        !isSystemTab
    }

    func title(_ lang: AppLang) -> String {
        switch self {
        case .games: return L(lang, "Игры", "Games")
        case .otherRules: return L(lang, "Другие", "Other")
        case .countries: return L(lang, "Страны", "Countries")
        case .direct: return L(lang, "Напрямую", "Direct")
        case .reject: return L(lang, "Блок", "Block")
        case .system: return L(lang, "Системные", "System")
        case .push: return "Push"
        }
    }

    var icon: String {
        switch self {
        case .games: return "gamecontroller"
        case .otherRules: return "star"
        case .countries: return "globe"
        case .direct: return "arrow.forward"
        case .reject: return "hand.raised"
        case .system: return "shield.lefthalf.filled"
        case .push: return "bell"
        }
    }
}

enum DiagFilterTab: String, CaseIterable, Hashable {
    case all
    case ok
    case issues

    func title(_ lang: AppLang) -> String {
        switch self {
        case .all: return L(lang, "Все", "All")
        case .ok: return L(lang, "Успешно", "Passed")
        case .issues: return L(lang, "Проблемы", "Issues")
        }
    }

    var icon: String {
        switch self {
        case .all: return "list.bullet"
        case .ok: return "checkmark.circle"
        case .issues: return "exclamationmark.triangle"
        }
    }
}

typealias ControlCenterSection = AppSection

enum AppNavFocus: Equatable {
    case mainSidebar
    case docsList
    case other
}

enum NavResponderRole {
    case mainSidebar
    case docsList
    case content
}

final class NavResponderNSView: NSView {
    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var onArrowKey: ((Int) -> Void)?
    var onAttachedToWindow: ((NSWindow) -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 126 {
            onArrowKey?(-1)
            return
        }
        if event.keyCode == 125 {
            onArrowKey?(1)
            return
        }
        super.keyDown(with: event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let w = window {
            onAttachedToWindow?(w)
        }
    }
}

struct NavResponderAnchor: NSViewRepresentable {
    @ObservedObject var holder: MainNavHolder
    let role: NavResponderRole
    var onArrowKey: ((Int) -> Void)? = nil

    func makeNSView(context: Context) -> NavResponderNSView {
        let v = NavResponderNSView(frame: .zero)
        bind(v)
        return v
    }

    func updateNSView(_ nsView: NavResponderNSView, context: Context) {
        bind(nsView)
    }

    private func bind(_ v: NavResponderNSView) {
        v.onArrowKey = onArrowKey
        v.onAttachedToWindow = { [weak holder] win in
            holder?.attachFocusWindow(win)
        }
        switch role {
        case .mainSidebar:
            holder.mainSidebarResponder = v
        case .docsList:
            holder.docsListResponder = v
        case .content:
            holder.contentResponder = v
        }
        if let w = v.window {
            holder.attachFocusWindow(w)
        }
    }
}

struct RulesDraftSnapshot: Equatable {
    var games: [GameEntry]
    var rules: [CustomRuleEntry]
}

final class MainNavHolder: ObservableObject {
    @Published var section: AppSection = .routes
    @Published var columnVisibility: NavigationSplitViewVisibility = .all
    @Published var selectedRulesTab: RulesTab = .games
    @Published var selectedDiagTab: DiagFilterTab = .all
    @Published var stagedRulesByProfile: [UUID: RulesDraftSnapshot] = [:]
    @Published var showAddRuleSheet: Bool = false
    @Published var showCreateProfileSheet: Bool = false
    @Published var showImportProfileSheet: Bool = false
    @Published var showSubscriptionSheet: Bool = false
    @Published var editingGame: GameEntry? = nil
    @Published var editingRule: CustomRuleEntry? = nil
    @Published var editingSubscription: VPNSubscriptionEntry? = nil
    @Published var docsSelectedPageId: String? = nil
    @Published var docsSearchQuery: String = ""

    func effectiveGames(for profile: RoutingProfile) -> [GameEntry] {
        stagedRulesByProfile[profile.id]?.games ?? profile.games
    }

    func effectiveRules(for profile: RoutingProfile) -> [CustomRuleEntry] {
        stagedRulesByProfile[profile.id]?.rules ?? profile.rules
    }

    func hasUnsavedRuleChanges(for profile: RoutingProfile) -> Bool {
        guard let draft = stagedRulesByProfile[profile.id] else { return false }
        return draft.games != profile.games || draft.rules != profile.rules
    }

    func mutateStagedRules(
        for profile: RoutingProfile,
        _ block: (inout [GameEntry], inout [CustomRuleEntry]) -> Void
    ) {
        var draft = stagedRulesByProfile[profile.id] ?? RulesDraftSnapshot(games: profile.games, rules: profile.rules)
        block(&draft.games, &draft.rules)
        if draft.games == profile.games && draft.rules == profile.rules {
            stagedRulesByProfile.removeValue(forKey: profile.id)
        } else {
            stagedRulesByProfile[profile.id] = draft
        }
    }

    func pruneStagedRules(validProfileIds: Set<UUID>) {
        stagedRulesByProfile = stagedRulesByProfile.filter { validProfileIds.contains($0.key) }
    }

    func revertRuleChanges(for profileId: UUID, model: AppState) {
        guard stagedRulesByProfile[profileId] != nil else { return }
        _ = withAnimation(.snappy(duration: 0.18)) {
            stagedRulesByProfile.removeValue(forKey: profileId)
        }
        model.showToast(model.tr("Изменения правил отменены", "Rule changes reverted"))
    }

    func saveRuleChanges(for profileId: UUID, store: ConfigStore, model: AppState) {
        guard let draft = stagedRulesByProfile[profileId],
              !model.isEngineLocked,
              !model.isBusy("clash_apply"),
              let idx = store.config.profiles.firstIndex(where: { $0.id == profileId }) else { return }
        store.config.profiles[idx].games = draft.games
        store.config.profiles[idx].rules = draft.rules
        let isActive = (store.config.profiles[idx].id == store.config.activeProfile.id)
        if isActive {
            store.config.games = draft.games
            store.config.rules = draft.rules
        }
        _ = withAnimation(.snappy(duration: 0.18)) {
            stagedRulesByProfile.removeValue(forKey: profileId)
        }
        store.save()
        if isActive {
            model.autoApplyConfigToCore(
                reason: model.tr("Правила маршрутизации сохранены и применены", "Routing rules saved & applied")
            )
        } else if store.config.hasConfiguredVps {
            model.vpsMonitor.pushSubgenStateToVPS(configStore: store, appState: nil)
            model.showToast(model.tr("Правила профиля сохранены и отправлены на VPS", "Profile rules saved & synced to VPS"))
        } else {
            model.showToast(model.tr("Правила профиля сохранены", "Profile rules saved"))
        }
    }

    func openNewRuleModal() {
        editingGame = nil
        editingRule = nil
        showAddRuleSheet = true
    }

    func openEditGameModal(_ game: GameEntry) {
        editingRule = nil
        editingGame = game
        showAddRuleSheet = true
    }

    func openEditRuleModal(_ rule: CustomRuleEntry) {
        editingGame = nil
        editingRule = rule
        showAddRuleSheet = true
    }

    func openNewSubscriptionModal() {
        editingSubscription = nil
        showSubscriptionSheet = true
    }

    func openEditSubscriptionModal(_ sub: VPNSubscriptionEntry) {
        editingSubscription = sub
        showSubscriptionSheet = true
    }
    var docsScrollOffsets: [String: CGFloat] = [:]
    @Published var docsCurrentScrollOffset: CGFloat = 0
    @Published var docsScrollToTopTrigger: Int = 0
    @Published var docsPendingAnchor: DocsAnchorRequest? = nil
    @Published var docsAnchorTrigger: Int = 0
    @Published var navFocus: AppNavFocus = .mainSidebar

    func openDocs(pageId: String, anchor: DocsAnchor? = nil) {
        docsSearchQuery = ""
        docsSelectedPageId = pageId
        if let anchor = anchor {
            docsPendingAnchor = DocsAnchorRequest(pageId: pageId, anchor: anchor)
            docsScrollOffsets[pageId] = 0
            docsAnchorTrigger &+= 1
        } else {
            docsPendingAnchor = nil
            docsScrollOffsets[pageId] = 0
            docsScrollToTopTrigger &+= 1
        }
        section = .docs
    }

    weak var mainWindow: NSWindow? = nil
    weak var mainSidebarResponder: NavResponderNSView? = nil
    weak var docsListResponder: NavResponderNSView? = nil
    weak var contentResponder: NavResponderNSView? = nil
    private weak var observedFocusWindow: NSWindow? = nil
    private var responderObs: NSKeyValueObservation?

    deinit {
        responderObs?.invalidate()
    }

    func attachFocusWindow(_ win: NSWindow) {
        guard observedFocusWindow !== win else { return }
        observedFocusWindow = win
        responderObs?.invalidate()
        responderObs = win.observe(\.firstResponder, options: [.new]) { [weak self] w, _ in
            guard let self else { return }
            let fr = w.firstResponder
            if fr === w {
                if let side = self.mainSidebarResponder, side.window === w, self.navFocus == .mainSidebar {
                    DispatchQueue.main.async {
                        if w.firstResponder === w {
                            w.makeFirstResponder(side)
                        }
                    }
                    return
                }
                if let docs = self.docsListResponder, docs.window === w, self.navFocus == .docsList {
                    DispatchQueue.main.async {
                        if w.firstResponder === w {
                            w.makeFirstResponder(docs)
                        }
                    }
                    return
                }
            }
            let target: AppNavFocus = {
                if let s = self.mainSidebarResponder, fr === s { return .mainSidebar }
                if let d = self.docsListResponder, fr === d { return .docsList }
                return .other
            }()
            DispatchQueue.main.async {
                if self.navFocus != target {
                    self.navFocus = target
                }
            }
        }
    }

    func focusMainSidebar() {
        if navFocus != .mainSidebar { navFocus = .mainSidebar }
        if let v = mainSidebarResponder, let w = v.window, w.firstResponder !== v {
            w.makeFirstResponder(v)
        }
    }

    func focusDocsList() {
        if navFocus != .docsList { navFocus = .docsList }
        if let v = docsListResponder, let w = v.window, w.firstResponder !== v {
            w.makeFirstResponder(v)
        }
    }

    func focusContent() {
        if navFocus != .other { navFocus = .other }
        if let v = contentResponder, let w = v.window {
            if w.firstResponder !== v {
                w.makeFirstResponder(v)
            }
        } else if let w = mainSidebarResponder?.window ?? mainWindow {
            w.makeFirstResponder(nil)
        }
    }
}

struct DiagFixAction: Identifiable, Equatable {
    let id: String
    let label: String
}

struct DiagCheckItem: Identifiable, Equatable {
    let id = UUID()
    let checkId: String
    let group: String
    let groupTitle: String
    var status: String
    let title: String
    var detail: String
    var hint: String
    var action: String
    var fixActions: [DiagFixAction] = []
}

struct DiagSummary: Equatable {
    var ok: Int = 0
    var warn: Int = 0
    var err: Int = 0
    var info: Int = 0
    var scenario: String = ""
}

// MARK: - Reusable Native macOS 26 Tahoe Primitives (Peel & Apple Passwords Style)
/// Unified symmetric padded & vertically centered row inside Form(.grouped) cards.
struct CardRow<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    private var hasTrailing: Bool { Trailing.self != EmptyView.self }

    init(@ViewBuilder leading: @escaping () -> Leading, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.leading = leading
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            leading()
                .frame(maxWidth: hasTrailing ? nil : .infinity, alignment: .leading)
            if hasTrailing {
                Spacer(minLength: 12)
                trailing()
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
    }
}

extension CardRow where Trailing == EmptyView {
    init(@ViewBuilder leading: @escaping () -> Leading) {
        self.leading = leading
        self.trailing = { EmptyView() }
    }
}

/// Aligns grouped Form section headers flush with CardRow text (+4 pt horizontal inset).
struct SectionHeaderText: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title)
            .padding(.leading, 4)
    }
}

/// Aligns grouped Form section footers flush with CardRow text (+4 pt horizontal inset).
struct SectionFooterText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .padding(.leading, 4)
    }
}

/// Renders multi-line bullet (`• `/` - `) and numbered (`1. `) descriptions with hanging indents
/// so wrapped lines align beneath the text column instead of sliding under numbers or bullets.
struct StructuredSubtitleText: View {
    let text: String
    var font: Font = .subheadline
    var color: Color = .secondary
    var lineSpacing: CGFloat = 1.5
    var itemSpacing: CGFloat = 4

    private enum LineKind {
        case bullet(String)
        case numbered(String, String)
        case paragraph(String, extraTopGap: Bool)
    }

    private static func parseNumberPrefix(_ line: String) -> (String, String)? {
        var idx = line.startIndex
        var digits = ""
        while idx < line.endIndex, line[idx].isNumber {
            digits.append(line[idx])
            idx = line.index(after: idx)
        }
        guard !digits.isEmpty, idx < line.endIndex, line[idx] == "." else { return nil }
        let afterDot = line.index(after: idx)
        guard afterDot < line.endIndex, line[afterDot] == " " else { return nil }
        return (digits, String(line[line.index(after: afterDot)...]))
    }

    private static let parseCacheLock = NSLock()
    private static var parseCache: [String: [LineKind]] = [:]

    private var parsedBlocks: [LineKind]? {
        Self.parseCacheLock.lock()
        if let cached = Self.parseCache[text] {
            Self.parseCacheLock.unlock()
            return cached.isEmpty ? nil : cached
        }
        Self.parseCacheLock.unlock()

        let rawLines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let hasMarker = rawLines.contains { line in
            line.hasPrefix("• ") || line.hasPrefix("- ") || Self.parseNumberPrefix(line) != nil
        }
        guard hasMarker else {
            Self.parseCacheLock.lock()
            if Self.parseCache.count > 256 { Self.parseCache.removeAll() }
            Self.parseCache[text] = []
            Self.parseCacheLock.unlock()
            return nil
        }

        var blocks: [LineKind] = []
        var pendingGap = false
        var sawListItem = false
        for line in rawLines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                pendingGap = !blocks.isEmpty
                continue
            }
            if line.hasPrefix("• ") || line.hasPrefix("- ") {
                blocks.append(.bullet(String(line.dropFirst(2))))
                sawListItem = true
                pendingGap = false
            } else if let (num, body) = Self.parseNumberPrefix(line) {
                blocks.append(.numbered(num, body))
                sawListItem = true
                pendingGap = false
            } else {
                blocks.append(.paragraph(line, extraTopGap: pendingGap || sawListItem))
                sawListItem = false
                pendingGap = false
            }
        }
        Self.parseCacheLock.lock()
        if Self.parseCache.count > 256 { Self.parseCache.removeAll() }
        Self.parseCache[text] = blocks
        Self.parseCacheLock.unlock()
        return blocks
    }

    var body: some View {
        if let blocks = parsedBlocks {
            let hasTwoDigitNumbers = blocks.contains {
                if case .numbered(let n, _) = $0 { return n.count >= 2 }
                return false
            }
            VStack(alignment: .leading, spacing: itemSpacing) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    switch block {
                    case .bullet(let content):
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("•")
                                .font(font.weight(.semibold))
                                .foregroundStyle(color)
                                .frame(minWidth: 10, alignment: .leading)
                            Text(content)
                                .font(font)
                                .foregroundStyle(color)
                                .lineSpacing(lineSpacing)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    case .numbered(let num, let content):
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(num).")
                                .font(font.weight(.semibold).monospacedDigit())
                                .foregroundStyle(color)
                                .frame(minWidth: hasTwoDigitNumbers ? 22 : 15, alignment: .leading)
                            Text(content)
                                .font(font)
                                .foregroundStyle(color)
                                .lineSpacing(lineSpacing)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    case .paragraph(let content, let extraTopGap):
                        Text(content)
                            .font(font)
                            .foregroundStyle(color)
                            .lineSpacing(lineSpacing)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, extraTopGap ? 3 : 0)
                    }
                }
            }
        } else {
            Text(text)
                .font(font)
                .foregroundStyle(color)
                .lineSpacing(lineSpacing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Peel-style info popover content with bold section-style header and regular body description.
struct PeelInfoPopoverContent: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
            StructuredSubtitleText(text: message, font: .body, color: .secondary, lineSpacing: 2, itemSpacing: 5)
        }
        .padding(16)
        .frame(width: 308, alignment: .leading)
    }
}

/// Peel-style clickable `ⓘ` icon button that presents a contextual popover.
struct PeelInfoButton: View {
    let title: String
    let message: String
    var icon: String = "info.circle"
    var activeColor: Color = .accentColor

    @State private var isPresented: Bool = false
    @State private var isHovered: Bool = false
    @State private var closedAt: Date = .distantPast

    var body: some View {
        Button {
            if isPresented {
                isPresented = false
            } else if Date().timeIntervalSince(closedAt) > 0.25 {
                isPresented = true
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isPresented ? activeColor : (isHovered ? .primary : .secondary))
                .padding(4)
                .contentShape(Rectangle())
                .padding(-4)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
        .onChange(of: isPresented) { oldVal, newVal in
            if oldVal && !newVal {
                closedAt = Date()
            }
        }
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            PeelInfoPopoverContent(title: title, message: message)
        }
    }
}

struct StatusRowLabel: View {
    let title: String
    var subtitle: String? = nil
    var infoMessage: String? = nil
    var statusColor: Color? = nil
    var statusIcon: String? = nil
    var statusIconColor: Color? = nil
    var reserveTwoLines: Bool = false

    var body: some View {
        HStack(spacing: 10) {
            if let color = statusColor {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 5) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(.primary)
                    if let info = infoMessage, !info.isEmpty {
                        PeelInfoButton(title: title, message: info)
                    }
                }
                if let sub = subtitle, !sub.isEmpty {
                    let multiline = sub.contains("\n")
                    HStack(alignment: (reserveTwoLines || multiline) ? .top : .center, spacing: 5) {
                        if let icon = statusIcon {
                            Image(systemName: icon)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(statusIconColor ?? .secondary)
                                .frame(width: 15, height: 15, alignment: .center)
                                .padding(.top, (reserveTwoLines || multiline) ? 1.0 : 0)
                                .accessibilityHidden(true)
                        }
                        if reserveTwoLines {
                            Text(sub)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(2, reservesSpace: true)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            StructuredSubtitleText(text: sub, font: .subheadline, color: .secondary, lineSpacing: 1.5, itemSpacing: 4)
                        }
                    }
                }
            }
        }
    }
}

/// High-contrast subtle hover-pill icon button for rows (Trash, Store link, Export/Import).
struct ActionIconButton: View {
    let systemImage: String
    let helpText: String
    var disabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(disabled ? Color.secondary.opacity(0.4) : Color.primary.opacity(isHovered ? 0.95 : 0.72))
                .frame(width: 28, height: 28)
                .background {
                    if isHovered && !disabled {
                        Circle()
                            .fill(Color.primary.opacity(0.08))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
        .pointerStyle(.link)
        .help(helpText)
        .accessibilityLabel(helpText)
    }
}

/// Native Apple Passwords-style click-to-copy value: reliable Form Button, zero height jump on copy.
struct CopyableValue: View {
    let value: String
    var displayText: String? = nil
    let lang: AppLang
    var font: Font = .callout.monospacedDigit()
    var alignment: Alignment = .leading
    var flushLeading: Bool = false
    var flushTrailing: Bool = false

    @State private var isHovered = false
    @State private var isCopied = false
    @State private var resetTask: DispatchWorkItem? = nil

    var body: some View {
        if value.isEmpty {
            Text("—")
                .font(font)
                .foregroundStyle(.secondary)
                .frame(height: 20)
        } else {
            Button(action: copyNow) {
                ZStack(alignment: alignment) {
                    if isCopied {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.on.doc.fill")
                                .font(.caption)
                            Text(L(lang, "Скопировано", "Copied"))
                                .font(.callout)
                        }
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .transition(.opacity)
                    } else {
                        Text(displayText ?? value)
                            .font(font)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .transition(.opacity)
                    }
                }
                .frame(height: 20)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(
                    Capsule(style: .continuous)
                        .fill((isHovered || isCopied) ? Color.primary.opacity(0.08) : Color.clear)
                )
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.leading, flushLeading ? -8 : 0)
            .padding(.trailing, flushTrailing ? -8 : 0)
            .animation(.easeInOut(duration: 0.16), value: isHovered)
            .animation(.easeInOut(duration: 0.18), value: isCopied)
            .onHover { isHovered = $0 }
            .pointerStyle(.link)
            .help(L(lang, "Нажми, чтобы скопировать", "Click to copy"))
        }
    }

    private func copyNow() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        resetTask?.cancel()
        isCopied = true
        let task = DispatchWorkItem {
            isCopied = false
        }
        resetTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.35, execute: task)
    }
}

// MARK: - Fixed-Width Split View Column Lock (Peel Pattern)
extension View {
    /// Holds the split view column around this view at a static width: divider drags cannot resize it.
    func fixedSplitViewColumn(width: CGFloat, collapsible: Bool) -> some View {
        navigationSplitViewColumnWidth(width)
            .background(FixedColumnLock(width: width, collapsible: collapsible))
    }
}

private struct FixedColumnLock: NSViewRepresentable {
    let width: CGFloat
    let collapsible: Bool

    func makeNSView(context: Context) -> Probe {
        Probe(width: width, collapsible: collapsible)
    }

    func updateNSView(_ nsView: Probe, context: Context) {
        nsView.width = width
        nsView.collapsible = collapsible
    }

    final class Probe: NSView {
        var width: CGFloat {
            didSet { if width != oldValue { needsLayout = true } }
        }
        var collapsible: Bool {
            didSet { if collapsible != oldValue { needsLayout = true } }
        }

        private static var installedDividerCursorHook = false
        nonisolated(unsafe) private static var lockedFirstDividerKey: UInt8 = 0

        private static func installDividerCursorHookIfNeeded(on controller: NSSplitViewController) {
            guard !installedDividerCursorHook else { return }
            installedDividerCursorHook = true
            let cls: AnyClass = type(of: controller)
            let sel = #selector(NSSplitViewDelegate.splitView(_:effectiveRect:forDrawnRect:ofDividerAt:))
            guard let method = class_getInstanceMethod(cls, sel) else { return }
            typealias OrigFn = @convention(c) (AnyObject, Selector, NSSplitView, NSRect, NSRect, Int) -> NSRect
            let origImp = method_getImplementation(method)
            let orig = unsafeBitCast(origImp, to: OrigFn.self)
            let block: @convention(block) (AnyObject, NSSplitView, NSRect, NSRect, Int) -> NSRect = { obj, split, prop, drawn, idx in
                if idx == 0, (objc_getAssociatedObject(split, &Self.lockedFirstDividerKey) as? Bool) == true {
                    return .zero
                }
                return orig(obj, sel, split, prop, drawn, idx)
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }

        private var canCollapseObs: NSKeyValueObservation?
        private var isCollapsedObs: NSKeyValueObservation?
        private weak var observedItem: NSSplitViewItem?
        private var isEnforcing = false

        init(width: CGFloat, collapsible: Bool) {
            self.width = width
            self.collapsible = collapsible
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) {
            nil
        }

        deinit {
            canCollapseObs?.invalidate()
            isCollapsedObs?.invalidate()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyLock()
        }

        override func layout() {
            super.layout()
            applyLock()
        }

        private func applyLock() {
            guard let item = enclosingSplitViewItem else { return }
            if let sv = enclosingSplitViewInstance, let svc = sv.delegate as? NSSplitViewController {
                Self.installDividerCursorHookIfNeeded(on: svc)
                if (objc_getAssociatedObject(sv, &Self.lockedFirstDividerKey) as? Bool) != true {
                    objc_setAssociatedObject(sv, &Self.lockedFirstDividerKey, true, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                    sv.discardCursorRects()
                    sv.window?.invalidateCursorRects(for: sv)
                }
            }
            enforce(item)

            if observedItem !== item {
                observedItem = item
                canCollapseObs?.invalidate()
                isCollapsedObs?.invalidate()
                canCollapseObs = item.observe(\.canCollapse, options: [.new]) { [weak self, weak item] _, _ in
                    guard let self = self, let item = item else { return }
                    DispatchQueue.main.async { self.enforce(item) }
                }
                isCollapsedObs = item.observe(\.isCollapsed, options: [.new]) { [weak self, weak item] _, _ in
                    guard let self = self, let item = item else { return }
                    DispatchQueue.main.async { self.enforce(item) }
                }
            }

            func disableScroll(_ view: NSView) {
                if let sv = view as? NSScrollView {
                    sv.hasVerticalScroller = false
                    sv.hasHorizontalScroller = false
                    sv.verticalScrollElasticity = .none
                    sv.horizontalScrollElasticity = .none
                }
                for child in view.subviews { disableScroll(child) }
            }
            disableScroll(item.viewController.view)
        }

        private func enforce(_ item: NSSplitViewItem) {
            guard !isEnforcing else { return }
            isEnforcing = true
            defer { isEnforcing = false }

            if item.canCollapse != collapsible { item.canCollapse = collapsible }
            if item.canCollapseFromWindowResize { item.canCollapseFromWindowResize = false }
            if item.isSpringLoaded { item.isSpringLoaded = false }
            if item.minimumThickness != width { item.minimumThickness = width }
            if item.maximumThickness != width { item.maximumThickness = width }
            if item.automaticMaximumThickness != width { item.automaticMaximumThickness = width }
            let desiredPriority = NSLayoutConstraint.Priority(999)
            if item.holdingPriority != desiredPriority { item.holdingPriority = desiredPriority }
            if !collapsible && item.isCollapsed {
                item.isCollapsed = false
            }
        }
    }
}

private extension NSView {
    var enclosingSplitViewInstance: NSSplitView? {
        var view = superview
        while let current = view {
            if let sv = current as? NSSplitView, sv.delegate is NSSplitViewController {
                return sv
            }
            view = current.superview
        }
        return nil
    }

    var enclosingSplitViewItem: NSSplitViewItem? {
        var view = superview
        while let current = view {
            if let controller = (current as? NSSplitView)?.delegate as? NSSplitViewController {
                return controller.splitViewItems.first { isDescendant(of: $0.viewController.view) }
            }
            view = current.superview
        }
        return nil
    }
}

struct SmallSpinnerView: NSViewRepresentable {
    var size: CGFloat = 14
    var controlSize: NSControl.ControlSize = .small

    func makeNSView(context: Context) -> NSProgressIndicator {
        let ind = NSProgressIndicator()
        ind.style = .spinning
        ind.controlSize = controlSize
        ind.isIndeterminate = true
        ind.minValue = 0.0
        ind.maxValue = 1.0
        ind.isDisplayedWhenStopped = true
        ind.startAnimation(nil)
        return ind
    }

    func updateNSView(_ nsView: NSProgressIndicator, context: Context) {
        if nsView.controlSize != controlSize { nsView.controlSize = controlSize }
        if nsView.minValue != 0.0 { nsView.minValue = 0.0 }
        if nsView.maxValue != 1.0 { nsView.maxValue = 1.0 }
        nsView.startAnimation(nil)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSProgressIndicator, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }
}

// MARK: - Peel Quiet Titlebar Separators & Full-Window Child Lightbox
extension View {
    func quietTitlebarSeparators(section: AppSection? = nil) -> some View {
        background(TitlebarSeparators(section: section))
    }
}

private struct TitlebarSeparators: NSViewRepresentable {
    var section: AppSection? = nil

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ nsView: Anchor, context: Context) {
        nsView.apply()
        DispatchQueue.main.async { [weak nsView] in
            nsView?.apply()
        }
    }

    final class Anchor: NSView {
        private var windowSepObs: NSKeyValueObservation?
        private weak var observedWindow: NSWindow?
        private var itemSepObs: [ObjectIdentifier: NSKeyValueObservation] = [:]
        private var isApplying = false

        deinit {
            windowSepObs?.invalidate()
            itemSepObs.values.forEach { $0.invalidate() }
        }

        override func layout() {
            super.layout()
            apply()
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }
        func apply() {
            guard !isApplying else { return }
            isApplying = true
            defer { isApplying = false }

            if let window {
                if observedWindow !== window {
                    observedWindow = window
                    windowSepObs?.invalidate()
                    windowSepObs = window.observe(\.titlebarSeparatorStyle, options: [.new]) { [weak window] w, _ in
                        guard w.titlebarSeparatorStyle != .none else { return }
                        window?.titlebarSeparatorStyle = .none
                    }
                }
                if window.titlebarSeparatorStyle != .none {
                    window.titlebarSeparatorStyle = .none
                }
            }
            guard let content = window?.contentView else { return }
            func walkContent(_ view: NSView) {
                let clsName = String(describing: type(of: view))
                if clsName.contains("TitlebarSeparator") || clsName.contains("NSHardPocketView") {
                    if !view.isHidden { view.isHidden = true }
                    if view.alphaValue != 0 { view.alphaValue = 0 }
                }
                if let controller = (view as? NSSplitView)?.delegate as? NSSplitViewController {
                    for item in controller.splitViewItems {
                        if item.titlebarSeparatorStyle != .none {
                            item.titlebarSeparatorStyle = .none
                        }
                        let oid = ObjectIdentifier(item)
                        if itemSepObs[oid] == nil {
                            itemSepObs[oid] = item.observe(\.titlebarSeparatorStyle, options: [.new]) { [weak item] it, _ in
                                guard it.titlebarSeparatorStyle != .none else { return }
                                item?.titlebarSeparatorStyle = .none
                            }
                        }
                    }
                }
                for child in view.subviews { walkContent(child) }
            }
            walkContent(content)
            if let themeFrame = content.superview {
                func walkTitlebar(_ view: NSView) {
                    guard view !== content else { return }
                    let clsName = String(describing: type(of: view))
                    if clsName.contains("TitlebarSeparator") || clsName.contains("NSHardPocketView") {
                        if !view.isHidden { view.isHidden = true }
                        if view.alphaValue != 0 { view.alphaValue = 0 }
                    }
                    for child in view.subviews { walkTitlebar(child) }
                }
                for sub in themeFrame.subviews where sub !== content {
                    walkTitlebar(sub)
                }
            }
        }
    }
}

func resolvedWindowCornerRadius(_ win: NSWindow) -> CGFloat {
    if let r = win.contentView?.superview?.layer?.cornerRadius, r > 4 {
        return r
    }
    return ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 ? 26 : 16
}

private struct EngineLockOverlayContent: View {
    let lock: EngineLockState

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .opacity(1.0)

            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(.quaternary)
                        .frame(width: 56, height: 56)
                    SmallSpinnerView(size: 24, controlSize: .regular)
                }
                VStack(spacing: 6) {
                    Text(lock.title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                    if lock.steps.isEmpty {
                        Text(lock.stage)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 380)
                    }
                }
                if !lock.steps.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(lock.steps.enumerated()), id: \.offset) { _, step in
                            HStack(spacing: 10) {
                                Group {
                                    switch step.status {
                                    case .done:
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(.green)
                                    case .active:
                                        SmallSpinnerView(size: 14, controlSize: .small)
                                    case .pending:
                                        Image(systemName: "circle")
                                            .font(.system(size: 15))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .frame(width: 18, height: 18)

                                Text(step.title)
                                    .font(.subheadline.weight(step.status == .active ? .medium : .regular))
                                    .foregroundStyle(step.status == .pending ? .tertiary : .primary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 420, alignment: .leading)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct WindowEngineLockHost: NSViewRepresentable {
    let lock: EngineLockState?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let v = NSView(frame: .zero)
        context.coordinator.currentLock = lock
        DispatchQueue.main.async {
            context.coordinator.sync(hostView: v, lock: context.coordinator.currentLock)
        }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.currentLock = lock
        if lock != nil && nsView.window != nil {
            context.coordinator.sync(hostView: nsView, lock: lock)
        } else {
            DispatchQueue.main.async {
                context.coordinator.sync(hostView: nsView, lock: context.coordinator.currentLock)
            }
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class Coordinator {
        var currentLock: EngineLockState? = nil
        private var overlayWindow: NSWindow?
        private weak var observedParentWin: NSWindow?
        private var resizeObserver: NSObjectProtocol?
        private var moveObserver: NSObjectProtocol?
        private var teardownGen: Int = 0
        private var isTearingDown: Bool = false

        private func removeObservers() {
            if let obs = resizeObserver {
                NotificationCenter.default.removeObserver(obs)
                resizeObserver = nil
            }
            if let obs = moveObserver {
                NotificationCenter.default.removeObserver(obs)
                moveObserver = nil
            }
            observedParentWin = nil
        }

        private func ensureObservers(overlay: NSWindow, parentWin: NSWindow) {
            if observedParentWin === parentWin, resizeObserver != nil, moveObserver != nil {
                return
            }
            removeObservers()
            observedParentWin = parentWin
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
                overlay.setFrame(parentWin.frame, display: true)
            }
        }

        func sync(hostView: NSView, lock: EngineLockState?) {
            guard let lock = lock, let parentWin = hostView.window else {
                teardown()
                return
            }

            teardownGen += 1
            let root = EngineLockOverlayContent(lock: lock)
            if let overlay = overlayWindow {
                if overlay.appearance != parentWin.appearance {
                    overlay.appearance = parentWin.appearance
                }
                overlay.setFrame(parentWin.frame, display: true)
                if let eff = overlay.contentView as? NSVisualEffectView,
                   let hv = eff.subviews.first as? NSHostingView<EngineLockOverlayContent> {
                    hv.rootView = root
                }
                if overlay.parent !== parentWin {
                    parentWin.addChildWindow(overlay, ordered: .above)
                }
                ensureObservers(overlay: overlay, parentWin: parentWin)
                overlay.orderFront(nil)
                if isTearingDown {
                    isTearingDown = false
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0
                        overlay.animator().alphaValue = 1
                    }
                } else if overlay.alphaValue < 0.99 {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.16
                        overlay.animator().alphaValue = 1
                    }
                }
            } else {
                isTearingDown = false
                let overlay = NSWindow(
                    contentRect: parentWin.frame,
                    styleMask: [.borderless],
                    backing: .buffered,
                    defer: false
                )
                overlay.appearance = parentWin.appearance
                overlay.isOpaque = false
                overlay.backgroundColor = .clear
                overlay.hasShadow = false
                overlay.ignoresMouseEvents = false
                overlay.isReleasedWhenClosed = false
                overlay.alphaValue = 0

                let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: parentWin.frame.size))
                effect.blendingMode = .withinWindow
                effect.state = .active
                effect.material = .windowBackground
                effect.wantsLayer = true
                let cornerR = resolvedWindowCornerRadius(parentWin)
                effect.layer?.cornerRadius = cornerR
                effect.layer?.masksToBounds = true
                effect.autoresizingMask = [.width, .height]

                let hv = NSHostingView(rootView: root)
                hv.translatesAutoresizingMaskIntoConstraints = false
                effect.addSubview(hv)
                NSLayoutConstraint.activate([
                    hv.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
                    hv.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
                    hv.topAnchor.constraint(equalTo: effect.topAnchor),
                    hv.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
                ])

                overlay.contentView = effect
                parentWin.addChildWindow(overlay, ordered: .above)
                overlay.orderFront(nil)
                self.overlayWindow = overlay
                ensureObservers(overlay: overlay, parentWin: parentWin)

                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.16
                    overlay.animator().alphaValue = 1
                }
            }
        }

        func teardown() {
            removeObservers()
            guard let overlay = overlayWindow else { return }
            teardownGen += 1
            let gen = teardownGen
            isTearingDown = true
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.16
                overlay.animator().alphaValue = 0
            }, completionHandler: { [weak self, weak overlay] in
                DispatchQueue.main.async {
                    guard let self = self, self.teardownGen == gen, let overlay = overlay else { return }
                    self.isTearingDown = false
                    overlay.parent?.removeChildWindow(overlay)
                    overlay.orderOut(nil)
                    overlay.close()
                    if self.overlayWindow === overlay {
                        self.overlayWindow = nil
                    }
                }
            })
        }
    }
}

/// Runs long-running tasks (diag.py, zero-leak updates, Kill Switch install) inside the app — zero Terminal.app windows!
final class InAppTaskRunner: ObservableObject {
    @Published var isRunning: Bool = false
    @Published var currentTitle: String = ""
    @Published var outputLog: String = ""
    @Published var diagItems: [DiagCheckItem] = []
    @Published var diagSummary: DiagSummary? = nil
    @Published var diagRunning: Bool = false
    var onDiagnosticsFinished: ((DiagSummary?, Bool) -> Void)? = nil

    func runDiagnostics(lang: AppLang, silent: Bool = false) {
        guard !diagRunning else { return }
        diagRunning = true
        if !silent {
            diagItems = []
            diagSummary = nil
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let paths = [DIAG_PY_PATH] + (WORK_DIR_PATH.isEmpty ? [] : [WORK_DIR_PATH + "/cli/diag.py"])
            guard let diagPath = paths.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
                DispatchQueue.main.async {
                    self.diagItems = [DiagCheckItem(checkId: "missing", group: "mac_system", groupTitle: "System", status: "err", title: "Diagnostics", detail: "Diagnostics runner missing", hint: "Reinstall app", action: "")]
                    self.diagRunning = false
                }
                return
            }
            var diagEnv: [String: String] = ["SHYTOKRYTO_LANG": lang.rawValue]
            if let sb = SecretsVault.sandboxRootUrl?.path {
                diagEnv["SHYTOKRYTO_SANDBOX_DIR"] = sb
            }
            let (rc, rawOut) = runExec(
                resolvePython3Path(),
                [diagPath, "--lang", lang.rawValue, "--json"],
                env: diagEnv,
                timeout: 75,
                mergeStderr: false
            )
            let summary: DiagSummary?
            let parsed: [DiagCheckItem]
            if rc == 124 {
                summary = DiagSummary(ok: 0, warn: 0, err: 1, info: 0, scenario: "")
                parsed = [DiagCheckItem(
                    checkId: "diag_timeout",
                    group: "mac_system",
                    groupTitle: L(lang, "Система", "System"),
                    status: "err",
                    title: L(lang, "Таймаут диагностики", "Diagnostics Timed Out"),
                    detail: L(lang, "Проверка превысила 75 с (SSH/сеть не ответили вовремя).", "Diagnostics exceeded 75s (SSH/network did not respond in time)."),
                    hint: L(lang, "Повтори проверку или проверь подключение SSH/VPN.", "Re-run diagnostics or inspect SSH/VPN connectivity."),
                    action: ""
                )]
            } else {
                (summary, parsed) = Self.parseDiagJsonOutput(rawOut)
            }
            DispatchQueue.main.async {
                withAnimation(.snappy(duration: 0.2)) {
                    self.diagSummary = summary
                    self.diagItems = parsed
                    self.diagRunning = false
                }
                self.onDiagnosticsFinished?(summary, silent)
            }
        }
    }

    func markChecksOk(ids: [String]) {
        let targetSet = Set(ids)
        guard !diagItems.isEmpty, !targetSet.isEmpty else { return }
        var changed = false
        var updated = diagItems
        for i in updated.indices {
            if targetSet.contains(updated[i].checkId) || targetSet.contains(updated[i].action) {
                if updated[i].status != "ok" {
                    updated[i].status = "ok"
                    updated[i].hint = ""
                    updated[i].fixActions = []
                    changed = true
                }
            }
        }
        if changed {
            diagItems = updated
            if let prev = diagSummary {
                diagSummary = DiagSummary(
                    ok: updated.filter { $0.status == "ok" }.count,
                    warn: updated.filter { $0.status == "warn" }.count,
                    err: updated.filter { $0.status == "err" }.count,
                    info: updated.filter { $0.status == "info" }.count,
                    scenario: prev.scenario
                )
            }
        }
    }

    @Published var fixingDiagActionId: String? = nil
    @Published var fixingCheckIds: Set<String> = []
    @Published var isFixingAll: Bool = false

    static let autoFixableActions: Set<String> = [
        "fix_core", "fix_routes", "heal_routes", "rules_sync",
        "refresh_subs", "subs", "browser_policies", "browsers",
        "harden_perms", "fix_permissions", "fix_guard_agent", "fix_cli_mcp",
        "vps_sync", "vps_update", "flush_dns", "ks_on",
        "enable_tunnel", "fix_tun"
    ]

    func primaryFixActionId(for item: DiagCheckItem) -> String {
        if let first = item.fixActions.first, !first.id.isEmpty {
            return first.id
        }
        return item.action
    }

    func isItemAutoFixable(_ item: DiagCheckItem, model: AppState, store: ConfigStore) -> Bool {
        let act = primaryFixActionId(for: item)
        guard Self.autoFixableActions.contains(act) else { return false }
        if act == "ks_on" && !model.clashConnected { return false }
        if (act == "vps_sync" || act == "vps_update") && !store.config.hasConfiguredVps { return false }
        if (act == "subs" || act == "refresh_subs") && store.config.subscriptions.isEmpty && !store.config.hasValidVpnUrlFormat { return false }
        if act == "browsers" && !model.detectedBrowsers.contains(where: { $0.engine != .safari }) { return false }
        return true
    }

    func applyDiagFix(
        actionId: String,
        itemCheckId: String? = nil,
        matchingCheckIds: [String]? = nil,
        model: AppState,
        store: ConfigStore,
        holder: MainNavHolder,
        fromFixAll: Bool = false,
        silentRefreshAfter: Bool = true,
        completion: (() -> Void)? = nil
    ) {
        guard fromFixAll || (!isFixingAll && fixingDiagActionId == nil) else {
            completion?()
            return
        }
        var targetIds = Set(matchingCheckIds ?? [])
        if let cid = itemCheckId, !cid.isEmpty {
            targetIds.insert(cid)
        }
        fixingCheckIds.formUnion(targetIds)
        if !fromFixAll {
            fixingDiagActionId = actionId
        }

        func finishFix(markIds: [String] = []) {
            let applyDone = {
                self.fixingCheckIds.subtract(targetIds)
                if !fromFixAll && self.fixingDiagActionId == actionId {
                    self.fixingDiagActionId = nil
                }
                if !markIds.isEmpty {
                    self.markChecksOk(ids: markIds)
                }
                if silentRefreshAfter {
                    self.runDiagnostics(lang: model.lang, silent: true)
                }
                completion?()
            }
            if Thread.isMainThread { applyDone() } else { DispatchQueue.main.async(execute: applyDone) }
        }

        switch actionId {
        case "fix_core":
            model.fixOrApplyClashMi(applyYaml: false) {
                finishFix(markIds: Array(targetIds) + ["fix_core", "core_configs"])
            }
        case "fix_routes", "heal_routes":
            if !model.apiConnected && model.clashConnected {
                model.fetchMihomoApi {
                    model.healNow(silent: fromFixAll) {
                        finishFix(markIds: Array(targetIds) + ["fix_routes"])
                    }
                }
            } else {
                model.healNow(silent: fromFixAll) {
                    finishFix(markIds: Array(targetIds) + ["fix_routes"])
                }
            }
        case "install_ks", "install_daemons":
            model.installSystemDaemonsInApp {
                finishFix()
            }
        case "enable_tunnel", "fix_tun":
            model.toggleClash(enable: true) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    finishFix(markIds: model.clashConnected ? Array(targetIds) : [])
                }
            }
        case "ks_on":
            model.toggleWatchdog(enable: true) {
                finishFix(markIds: model.clashConnected ? Array(targetIds) : [])
            }
        case "ks_off":
            model.toggleWatchdog(enable: false) {
                finishFix(markIds: Array(targetIds))
            }
        case "rules_sync":
            model.syncRulesNow(silent: fromFixAll) { ok in
                finishFix(markIds: ok ? (Array(targetIds) + ["rules_sync"]) : [])
            }
        case "refresh_subs":
            model.refreshAllSubscriptionsNow(silent: fromFixAll) {
                finishFix(markIds: Array(targetIds) + ["subs_list"])
            }
        case "subs", "subscriptions":
            if store.config.subscriptions.isEmpty && !store.config.hasValidVpnUrlFormat {
                holder.section = .subscriptions
                finishFix()
            } else {
                model.refreshAllSubscriptionsNow(silent: fromFixAll) {
                    finishFix(markIds: Array(targetIds) + ["subs_list"])
                }
            }
        case "browser_policies":
            model.enablePoliciesForAllBrowsers {
                finishFix(markIds: Array(targetIds))
            }
        case "browsers":
            if model.detectedBrowsers.contains(where: { $0.engine != .safari }) {
                model.enablePoliciesForAllBrowsers {
                    finishFix(markIds: Array(targetIds))
                }
            } else {
                holder.section = .browsers
                finishFix()
            }
        case "vps_sync":
            if store.config.hasConfiguredVps {
                model.vpsMonitor.pushSubgenStateToVPS(configStore: store, appState: model) { ok in
                    if ok && !fromFixAll {
                        model.showToast(model.tr("Мобильный профиль синхронизирован с VPS", "Mobile profile synced to VPS"))
                    }
                    finishFix(markIds: ok ? (Array(targetIds) + ["vps_remote_profile", "vps_sync"]) : [])
                }
            } else {
                holder.section = .vps
                finishFix()
            }
        case "vps_update":
            if store.config.hasConfiguredVps {
                model.vpsMonitor.updateServerStackOnVPS(configStore: store, appState: model, cleanOnly: false) { ok in
                    finishFix(markIds: ok ? Array(targetIds) : [])
                }
            } else {
                holder.section = .vps
                finishFix()
            }
        case "harden_perms", "fix_permissions":
            DispatchQueue.global(qos: .userInitiated).async {
                SecretsVault.hardenSupportPermissions()
                _ = store.writeRuntimeConfigs()
                DispatchQueue.main.async {
                    model.fixOrApplyClashMi(applyYaml: true) {
                        if !fromFixAll {
                            model.showToast(model.tr("Права файлов и SecretsVault исправлены", "File permissions & SecretsVault hardened"))
                        }
                        finishFix(markIds: Array(targetIds) + ["file_security", "file_perms", "clash_auth", "fix_permissions"])
                    }
                }
            }
        case "vps":
            holder.section = .vps
            finishFix()
        case "settings":
            holder.section = .settings
            finishFix()
        case "setup":
            holder.section = .setup
            finishFix()
        case "flush_dns":
            model.flushDns {
                finishFix(markIds: Array(targetIds))
            }
        case "fix_cli_mcp":
            model.installCliFromApp { ok in
                finishFix(markIds: ok ? (Array(targetIds) + ["cli_mcp"]) : [])
            }
        default:
            DispatchQueue.global(qos: .userInitiated).async {
                guard let cliPath = model.resolveCliPyPath() else {
                    finishFix()
                    return
                }
                let (rc, _) = runExec(
                    resolvePython3Path(),
                    [cliPath, "diag", "--fix", actionId, "--json"],
                    env: model.cliExecEnv(lang: model.lang),
                    mergeStderr: false
                )
                if actionId == "fix_guard_agent" && rc == 0 {
                    SecretsVault.hardenSupportPermissions()
                }
                finishFix(markIds: rc == 0 ? Array(targetIds) : [])
            }
        }
    }

    private func diagFixDependencyOrder(_ actionId: String) -> Int {
        switch actionId {
        case "install_daemons", "install_ks": return 0
        case "harden_perms", "fix_permissions", "fix_guard_agent": return 1
        case "rules_sync": return 2
        case "refresh_subs", "subs", "subscriptions": return 3
        case "fix_core": return 4
        case "enable_tunnel", "fix_tun": return 5
        case "fix_routes", "heal_routes": return 6
        case "vps_update": return 7
        case "vps_sync": return 8
        case "ks_on": return 9
        case "browser_policies", "browsers": return 10
        case "fix_cli_mcp": return 11
        case "flush_dns": return 12
        default: return 99
        }
    }

    func fixAllDiagnosticIssues(model: AppState, store: ConfigStore, holder: MainNavHolder) {
        guard !isFixingAll, fixingDiagActionId == nil else { return }
        let fixable = diagItems.filter {
            ($0.status == "err" || $0.status == "warn") && isItemAutoFixable($0, model: model, store: store)
        }
        guard !fixable.isEmpty else { return }

        var actionOrder: [String] = []
        var checkIdsByAction: [String: [String]] = [:]
        var allTargetCheckIds: Set<String> = []
        for it in fixable {
            let act = primaryFixActionId(for: it)
            guard !act.isEmpty else { continue }
            if checkIdsByAction[act] == nil {
                actionOrder.append(act)
                checkIdsByAction[act] = []
            }
            checkIdsByAction[act]?.append(it.checkId)
            allTargetCheckIds.insert(it.checkId)
        }
        guard !actionOrder.isEmpty else { return }

        let orderedActions = actionOrder.enumerated().sorted { lhs, rhs in
            let rl = diagFixDependencyOrder(lhs.element)
            let rr = diagFixDependencyOrder(rhs.element)
            return rl != rr ? rl < rr : lhs.offset < rhs.offset
        }.map { $0.element }

        isFixingAll = true
        fixingCheckIds = allTargetCheckIds

        func runStep(at index: Int) {
            guard index < orderedActions.count else {
                self.fixingCheckIds.removeAll()
                self.fixingDiagActionId = nil
                self.isFixingAll = false
                self.runDiagnostics(lang: model.lang, silent: true)
                return
            }
            let act = orderedActions[index]
            let cids = checkIdsByAction[act] ?? []
            self.fixingDiagActionId = act
            self.applyDiagFix(
                actionId: act,
                itemCheckId: cids.first,
                matchingCheckIds: cids,
                model: model,
                store: store,
                holder: holder,
                fromFixAll: true,
                silentRefreshAfter: false
            ) { [weak self] in
                DispatchQueue.main.async {
                    guard self != nil else { return }
                    runStep(at: index + 1)
                }
            }
        }
        runStep(at: 0)
    }

    func runBackgroundCommand(title: String, shellCommand: String, onOutputLine: ((String) -> Void)? = nil, onDone: ((Int32) -> Void)? = nil) {
        guard !isRunning else { return }
        isRunning = true
        currentTitle = title
        outputLog = ""
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
            proc.arguments = ["-lc", "export PYTHONUNBUFFERED=1 PATH=\"$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/Library/Frameworks/Python.framework/Versions/Current/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH\"; " + shellCommand]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            let lineQueue = DispatchQueue(label: "shytokryto.task.lines")
            var lineBuf = ""
            let emitChunk: (String, Bool) -> Void = { chunk, flushTail in
                lineQueue.async {
                    lineBuf += chunk
                    let parts = lineBuf.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
                    if parts.count > 1 {
                        lineBuf = parts.last ?? ""
                        for raw in parts.dropLast() {
                            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                DispatchQueue.main.async { onOutputLine?(trimmed) }
                            }
                        }
                    }
                    if flushTail {
                        let tailLine = lineBuf.trimmingCharacters(in: .whitespacesAndNewlines)
                        lineBuf = ""
                        if !tailLine.isEmpty {
                            DispatchQueue.main.async { onOutputLine?(tailLine) }
                        }
                    }
                }
            }
            pipe.fileHandleForReading.readabilityHandler = { fh in
                let data = fh.availableData
                if data.isEmpty {
                    fh.readabilityHandler = nil
                    return
                }
                if let chunk = String(data: data, encoding: .utf8) {
                    emitChunk(chunk, false)
                    DispatchQueue.main.async {
                        self?.outputLog += chunk
                    }
                }
            }
            var rc: Int32 = -1
            do {
                try proc.run()
                proc.waitUntilExit()
                rc = proc.terminationStatus
            } catch {
                try? pipe.fileHandleForWriting.close()
                DispatchQueue.main.async {
                    self?.outputLog += "\n[ERR] \(error.localizedDescription)\n"
                }
            }
            pipe.fileHandleForReading.readabilityHandler = nil
            let tail = pipe.fileHandleForReading.readDataToEndOfFile()
            let tailChunk = String(data: tail, encoding: .utf8) ?? ""
            emitChunk(tailChunk, true)
            lineQueue.sync {}
            if !tailChunk.isEmpty {
                DispatchQueue.main.async {
                    self?.outputLog += tailChunk
                }
            }
            DispatchQueue.main.async {
                self?.isRunning = false
                onDone?(rc)
            }
        }
    }

    private static func parseDiagJsonOutput(_ raw: String) -> (DiagSummary?, [DiagCheckItem]) {
        guard let startIdx = raw.firstIndex(of: "{"),
              let data = String(raw[startIdx...]).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, [DiagCheckItem(checkId: "parse_err", group: "mac_system", groupTitle: "Diagnostics", status: "err", title: "Parse Error", detail: String(raw.prefix(160)), hint: "", action: "")])
        }
        var summary: DiagSummary? = nil
        if let sm = obj["summary"] as? [String: Any] {
            summary = DiagSummary(
                ok: (sm["ok"] as? Int) ?? 0,
                warn: (sm["warn"] as? Int) ?? 0,
                err: (sm["err"] as? Int) ?? 0,
                info: (sm["info"] as? Int) ?? 0,
                scenario: (sm["scenario"] as? String) ?? ""
            )
        }
        var items: [DiagCheckItem] = []
        if let arr = obj["items"] as? [[String: Any]] {
            for it in arr {
                let rawFixes = (it["fixActions"] as? [[String: Any]]) ?? (it["fix_actions"] as? [[String: Any]]) ?? []
                let fixes = rawFixes.compactMap { fd -> DiagFixAction? in
                    guard let fid = fd["id"] as? String, !fid.isEmpty else { return nil }
                    let lbl = (fd["label"] as? String) ?? fid
                    return DiagFixAction(id: fid, label: lbl)
                }
                items.append(DiagCheckItem(
                    checkId: (it["id"] as? String) ?? (it["title"] as? String) ?? UUID().uuidString,
                    group: (it["group"] as? String) ?? "mac_system",
                    groupTitle: (it["group_title"] as? String) ?? "",
                    status: (it["status"] as? String) ?? "info",
                    title: (it["title"] as? String) ?? "",
                    detail: (it["detail"] as? String) ?? "",
                    hint: (it["hint"] as? String) ?? "",
                    action: (it["action"] as? String) ?? "",
                    fixActions: fixes
                ))
            }
        }
        return (summary, items)
    }
}

// MARK: - Isolated Zero-Hitch Toast, Dust Disintegrate & Titlebar SVG Wordmark
struct ToastOverlayView: View {
    let toastText: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
            if let toast = toastText {
                Text(toast)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 8.5)
                    .background(Capsule(style: .continuous).fill(Color.black.opacity(0.84)))
                    .shadow(color: Color.black.opacity(0.20), radius: 10, x: 0, y: 4)
                    .padding(.bottom, 18)
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.96)),
                        removal: .opacity.combined(with: .scale(scale: 0.96))
                    ))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(false)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: toastText)
    }
}

/// GPU-accelerated Apple-style dust disintegration particle burst (`CAEmitterLayer`, zero deprecated APIs).
enum DustDisintegrateBurst {
    private static let particleImage: CGImage? = {
        let sz = 8
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: sz,
            pixelsHigh: sz,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: 1, y: 1, width: sz - 2, height: sz - 2)).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }()

    static func triggerAtMouse(in window: NSWindow?) {
        guard let win = window ?? NSApp.keyWindow,
              let contentView = win.contentView,
              let cg = particleImage else { return }
        contentView.wantsLayer = true
        guard let hostLayer = contentView.layer else { return }

        let screenPt = NSEvent.mouseLocation
        let winPt = win.convertPoint(fromScreen: screenPt)
        let localPt = contentView.convert(winPt, from: nil)

        let isDark = contentView.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let baseColor = isDark
            ? NSColor(white: 0.88, alpha: 0.85).cgColor
            : NSColor(white: 0.36, alpha: 0.78).cgColor

        let emitter = CAEmitterLayer()
        emitter.emitterPosition = CGPoint(x: max(80, localPt.x - 90), y: localPt.y)
        emitter.emitterSize = CGSize(width: 200, height: 18)
        emitter.emitterShape = .rectangle
        emitter.renderMode = .unordered

        let cell = CAEmitterCell()
        cell.contents = cg
        cell.birthRate = 260
        cell.lifetime = 0.48
        cell.lifetimeRange = 0.16
        cell.velocity = 34
        cell.velocityRange = 24
        cell.emissionRange = .pi * 2
        cell.yAcceleration = 26
        cell.scale = 0.34
        cell.scaleRange = 0.22
        cell.scaleSpeed = -0.55
        cell.alphaSpeed = -1.9
        cell.color = baseColor

        emitter.emitterCells = [cell]
        hostLayer.addSublayer(emitter)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            emitter.birthRate = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
            emitter.removeFromSuperlayer()
        }
    }
}

final class WordmarkImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func refreshTint() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        contentTintColor = (isDark ? NSColor.white : NSColor.black).withAlphaComponent(0.32)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTint()
    }
}

/// Renders the custom `shytokryto` vector SVG wordmark at 32% black/white opacity right next to the window traffic lights.
struct SidebarTitlebarWordmarkHost: NSViewRepresentable {
    var appearanceMode: AppAppearanceMode

    private static let templateWordmark: NSImage? = {
        let svg = #"""
<svg width="81" height="17" viewBox="0 0 81 17" fill="none" xmlns="http://www.w3.org/2000/svg">
<path d="M1.71377 8.79467C2.26092 8.87022 2.69408 8.908 3.01325 8.908C3.34762 8.908 3.83398 8.88533 4.47232 8.84C5.12585 8.79467 5.60461 8.772 5.90858 8.772C6.57732 8.772 7.05608 8.88533 7.34485 9.112C7.64882 9.33867 7.69442 9.70889 7.48164 10.2227C7.36005 10.4796 7.15487 10.7289 6.86609 10.9707C6.57732 11.2124 6.28855 11.4013 5.99977 11.5373C5.7262 11.6733 5.36143 11.8396 4.90548 12.036C4.46472 12.2324 4.14555 12.3836 3.94796 12.4893C3.62879 12.6556 3.34762 12.7462 3.10444 12.7613C2.86127 12.7613 2.58009 12.6858 2.26092 12.5347C2.29132 12.4289 2.36731 12.3004 2.4889 12.1493C2.62569 11.9982 2.78527 11.8471 2.96766 11.696C3.16524 11.5449 3.37042 11.3938 3.5832 11.2427C3.81118 11.0764 4.03156 10.9253 4.24434 10.7893C4.45712 10.6533 4.6471 10.5324 4.81428 10.4267C4.98147 10.3209 5.11066 10.2302 5.20185 10.1547C5.29304 10.0791 5.33104 10.0413 5.31584 10.0413C5.05746 9.98089 4.41152 10.0187 3.37802 10.1547C2.35971 10.2907 1.77457 10.3587 1.62258 10.3587C0.999438 10.3587 0.543481 10.2302 0.254707 9.97333C-0.0188672 9.70133 -0.0720623 9.30844 0.0951222 8.79467C0.231909 8.32622 0.543481 7.88044 1.02984 7.45733C1.07543 7.39689 1.55419 7.08711 2.4661 6.528C3.37802 5.96889 4.10755 5.53822 4.6547 5.236C4.97387 5.05467 5.23224 4.92622 5.42983 4.85067C5.64261 4.77511 5.86299 4.74489 6.09097 4.76C6.31894 4.77511 6.53932 4.86578 6.7521 5.032C7.10167 5.28889 7.23846 5.53067 7.16247 5.75733C7.08647 5.984 6.8053 6.15778 6.31894 6.27867C4.6319 6.74711 3.09684 7.58578 1.71377 8.79467Z" fill="black"/>
<path d="M9.41376 6.77733C9.42896 6.36933 9.39856 5.89333 9.32257 5.34933C9.26177 4.80533 9.18578 4.33689 9.09459 3.944C9.01859 3.536 8.9806 3.11289 8.9806 2.67467C8.9806 2.23644 9.05659 1.88133 9.20858 1.60933C9.23897 1.57911 9.27697 1.57911 9.32257 1.60933C9.38336 1.63956 9.41376 1.65467 9.41376 1.65467C9.42896 1.65467 9.45935 1.67733 9.50495 1.72267L9.57334 1.79067C9.75573 1.95689 9.90771 2.16844 10.0293 2.42533C10.1509 2.68222 10.2345 3.02222 10.2801 3.44533C10.3257 3.85333 10.3485 4.17822 10.3485 4.42C10.3637 4.66178 10.3637 5.07733 10.3485 5.66667C10.3485 6.24089 10.3485 6.596 10.3485 6.732C10.3485 6.91333 10.3865 7.17778 10.4625 7.52533C10.5081 7.48 10.66 7.35911 10.9184 7.16267C11.1768 6.95111 11.344 6.81511 11.42 6.75467C11.5112 6.69422 11.6707 6.58089 11.8987 6.41467C12.1267 6.24844 12.2939 6.13511 12.4003 6.07467C12.5219 5.99911 12.6891 5.90089 12.9018 5.78C13.1146 5.65911 13.2894 5.576 13.4262 5.53067C13.5782 5.48533 13.7454 5.44 13.9277 5.39467C14.1253 5.34933 14.3077 5.32667 14.4749 5.32667C15.2804 5.32667 15.6832 5.94622 15.6832 7.18533C15.6832 7.74444 15.7212 8.52267 15.7972 9.52C15.8884 10.5022 15.934 11.0538 15.934 11.1747C15.934 11.2956 15.9871 11.4164 16.0935 11.5373C16.2151 11.6431 16.3367 11.7187 16.4583 11.764C16.5495 11.6582 16.6559 11.6204 16.7775 11.6507C16.8687 11.6658 17.0055 11.696 17.1878 11.7413C17.3854 11.7867 17.507 11.8169 17.5526 11.832C17.6134 11.832 17.697 11.8547 17.8034 11.9C17.925 11.9302 17.9934 11.968 18.0086 12.0133C18.039 12.0436 18.0846 12.0964 18.1453 12.172C18.2061 12.2324 18.2517 12.308 18.2821 12.3987C18.3125 12.4742 18.3505 12.58 18.3961 12.716L16.0479 13.2827C15.6528 13.2676 15.3412 13.1467 15.1132 12.92C14.8853 12.6782 14.7485 12.3836 14.7029 12.036C14.6573 11.6733 14.6269 11.2729 14.6117 10.8347C14.6117 10.3813 14.6269 9.93556 14.6573 9.49733C14.7029 9.044 14.7105 8.61333 14.6801 8.20533C14.6649 8.00889 14.6421 7.85022 14.6117 7.72933C14.5965 7.59333 14.5737 7.44978 14.5433 7.29867C14.5129 7.14756 14.4673 7.03422 14.4065 6.95867C14.3457 6.88311 14.2697 6.81511 14.1785 6.75467C14.0873 6.69422 13.9733 6.67156 13.8365 6.68667C13.6998 6.70178 13.5326 6.74711 13.335 6.82267C12.8334 7.004 12.3091 7.38933 11.7619 7.97867C11.23 8.568 10.8576 9.13467 10.6448 9.67867C10.5385 9.96578 10.4549 10.4871 10.3941 11.2427C10.3333 12.0284 10.0597 12.5196 9.57334 12.716C9.33017 12.2173 9.18578 11.6658 9.14018 11.0613C9.09459 10.4569 9.12499 9.656 9.23138 8.65867C9.35296 7.64622 9.41376 7.01911 9.41376 6.77733Z" fill="black"/>
<path d="M18.7463 6.46C19.2326 6.46 19.7038 6.664 20.1598 7.072C20.6157 7.46489 20.9805 7.91067 21.2541 8.40933C21.5276 8.908 21.8392 9.452 22.1888 10.0413C22.5535 10.6307 22.8499 11.0462 23.0779 11.288C23.4427 10.6684 23.9898 9.49733 24.7193 7.77467C25.4489 6.052 25.92 4.95644 26.1328 4.488C26.1784 4.54844 26.262 4.63156 26.3836 4.73733C26.5204 4.84311 26.6192 4.95644 26.68 5.07733C26.7407 5.18311 26.7711 5.31911 26.7711 5.48533C26.7711 5.75733 26.6875 6.09733 26.5204 6.50533C26.3684 6.89822 26.1632 7.344 25.9048 7.84267C25.6464 8.32622 25.4869 8.64356 25.4261 8.79467C25.2589 9.15733 24.9397 9.90533 24.4686 11.0387C23.9974 12.1569 23.5946 13.0938 23.2603 13.8493C22.9259 14.5898 22.6295 15.1716 22.3711 15.5947C21.976 16.2293 21.4896 16.6978 20.9121 17C20.7449 16.728 20.7069 16.4107 20.7981 16.048C20.8893 15.7004 21.0413 15.368 21.2541 15.0507C21.482 14.7484 21.71 14.416 21.938 14.0533C22.166 13.6756 22.3332 13.328 22.4395 13.0107C22.5459 12.6933 22.5231 12.3609 22.3711 12.0133C22.2952 11.7111 21.7556 10.9253 20.7525 9.656C20.4789 9.32356 20.3573 9.15733 20.3877 9.15733C20.3725 9.06667 20.2054 8.85511 19.8862 8.52267C19.5822 8.19022 19.301 7.82756 19.0427 7.43467C18.7843 7.04178 18.6855 6.71689 18.7463 6.46Z" fill="black"/>
<path d="M29.825 12.6253C29.0347 12.5951 28.6395 12.1493 28.6395 11.288C28.6395 11.0764 28.6547 10.6911 28.6851 10.132C28.7155 9.55778 28.7231 9.05156 28.7079 8.61333C28.7079 8.17511 28.6851 7.82756 28.6395 7.57067C28.5939 7.37422 28.4115 7.10222 28.0923 6.75467C27.7732 6.392 27.6364 6.11244 27.682 5.916C27.7124 5.81022 27.8416 5.68933 28.0695 5.55333C28.3127 5.40222 28.4343 5.22844 28.4343 5.032C28.4951 4.72978 28.4647 4.20089 28.3431 3.44533C28.2367 2.67467 28.2519 2.19111 28.3887 1.99467C28.4647 1.85867 28.6091 1.79067 28.8219 1.79067C29.293 1.79067 29.5742 2.26667 29.6654 3.21867C29.7262 4.18578 29.8022 4.72222 29.8934 4.828C29.9846 4.94889 30.1366 5.04711 30.3493 5.12267C30.5621 5.19822 30.8433 5.25867 31.1929 5.304C31.5424 5.34933 31.8312 5.38711 32.0592 5.41733C32.3024 5.44756 32.6443 5.47778 33.0851 5.508C33.5258 5.53822 33.7918 5.55333 33.883 5.55333C32.4391 5.97644 31.5956 6.21822 31.3524 6.27867C30.6837 6.41467 30.2809 6.53556 30.1442 6.64133C29.8706 6.83778 29.7338 7.19289 29.7338 7.70667C29.7338 8.53778 29.7642 9.21778 29.825 9.74667C29.901 10.2604 30.0454 10.7742 30.2581 11.288C30.4709 11.2276 30.6685 11.1747 30.8509 11.1293C31.0333 11.0689 31.1549 11.0311 31.2157 11.016C31.2916 10.9858 31.3904 10.9631 31.512 10.948C31.6488 10.9329 31.8312 10.9253 32.0592 10.9253C31.9984 11.3484 31.7324 11.7413 31.2612 12.104C30.7901 12.4516 30.3113 12.6253 29.825 12.6253Z" fill="black"/>
<path d="M35.1296 12.2853C34.628 12.6178 34.2177 12.7009 33.8985 12.5347C33.5793 12.3533 33.4197 11.9227 33.4197 11.2427C33.4197 10.3662 33.9365 9.28578 34.97 8.00133C36.0035 6.70178 36.923 5.82533 37.7285 5.372C38.1541 5.14533 38.4429 5.01689 38.5949 4.98667C38.7469 4.94133 39.0584 4.95644 39.5296 5.032C40.4719 5.15289 40.9278 5.78 40.8974 6.91333C40.8671 7.51778 40.7151 8.092 40.4415 8.636C40.1679 9.16489 39.7956 9.62578 39.3244 10.0187C38.8532 10.4116 38.3517 10.7591 37.8197 11.0613C37.303 11.3484 36.733 11.6053 36.1099 11.832C36.1099 11.832 36.0567 11.8547 35.9503 11.9C35.8591 11.9302 35.7375 11.9831 35.5855 12.0587C35.4488 12.1191 35.2968 12.1947 35.1296 12.2853ZM34.4912 11.1067C35.1296 11.152 35.8819 10.9631 36.7482 10.54C37.6298 10.1169 38.3897 9.56533 39.028 8.88533C39.6664 8.20533 39.9551 7.57067 39.8943 6.98133C39.8639 6.70933 39.8108 6.51289 39.7348 6.392C39.674 6.256 39.5448 6.188 39.3472 6.188C39.1344 6.188 38.8912 6.26356 38.6177 6.41467C38.3593 6.56578 38.0401 6.77733 37.6602 7.04933C37.2802 7.32133 37.0598 7.48 36.999 7.52533C36.5583 7.81244 36.0719 8.34133 35.54 9.112C35.008 9.86756 34.6584 10.5324 34.4912 11.1067Z" fill="black"/>
<path d="M42.8846 6.27867C42.7934 4.07244 42.5882 2.32711 42.2691 1.04267C42.2843 0.544 42.4742 0.196445 42.839 0L42.9074 0.0906668C42.953 0.136 42.991 0.166222 43.0214 0.181334C43.067 0.196445 43.1278 0.196445 43.2038 0.181334C43.3862 0.256889 43.5457 0.445778 43.6825 0.748C43.8193 1.05022 43.8953 1.33733 43.9105 1.60933C43.9561 2.244 44.0169 3.20356 44.0929 4.488C44.1689 5.75733 44.2297 6.70933 44.2753 7.344C44.4425 7.25333 44.5717 7.18533 44.6628 7.14C44.7692 7.07956 44.868 7.02667 44.9592 6.98133C45.0504 6.92089 45.134 6.86044 45.21 6.8C45.286 6.73956 45.3544 6.69422 45.4152 6.664C45.476 6.61867 45.5596 6.54311 45.666 6.43733C45.7875 6.33156 45.8787 6.24844 45.9395 6.188C46.0155 6.12756 46.1447 6.00667 46.3271 5.82533C46.5247 5.644 46.6843 5.49289 46.8058 5.372C46.9274 5.25111 47.0642 5.08489 47.2162 4.87333C47.3834 4.66178 47.5354 4.488 47.6722 4.352C47.809 4.216 47.9685 4.12533 48.1509 4.08C48.2573 4.04978 48.3561 4.12533 48.4473 4.30667C48.5537 4.47289 48.6145 4.66178 48.6297 4.87333C48.6449 4.964 48.6221 5.06222 48.5613 5.168C48.5157 5.27378 48.4625 5.372 48.4017 5.46267C48.3561 5.53822 48.2725 5.63644 48.1509 5.75733C48.0293 5.86311 47.9305 5.94622 47.8545 6.00667C47.7938 6.06711 47.7026 6.15022 47.581 6.256C47.4594 6.36178 47.3834 6.42978 47.353 6.46C46.9578 6.77733 46.6083 7.072 46.3043 7.344C46.0155 7.60089 45.8179 7.77467 45.7115 7.86533C45.6204 7.956 45.476 8.07689 45.2784 8.228C45.096 8.364 44.8224 8.55289 44.4577 8.79467C45.0656 9.14222 46.1371 9.588 47.6722 10.132C49.2224 10.6609 50.2483 11.0462 50.7499 11.288C50.9779 11.3938 51.145 11.5524 51.2514 11.764C51.3578 11.9604 51.3654 12.1418 51.2742 12.308C51.183 12.4591 51.0007 12.5498 50.7271 12.58C50.6359 12.5951 50.5143 12.58 50.3623 12.5347C50.2255 12.4893 50.0507 12.4213 49.838 12.3307C49.6404 12.24 49.5264 12.1871 49.496 12.172C49.42 12.1418 49.192 12.0511 48.8121 11.9C48.4321 11.7489 48.0825 11.6204 47.7634 11.5147C47.4594 11.3938 47.1098 11.2653 46.7147 11.1293C46.3347 10.9782 45.9851 10.8649 45.666 10.7893C45.362 10.7138 45.1188 10.676 44.9364 10.676C44.6628 10.676 44.3817 10.7062 44.0929 10.7667C44.2753 11.4618 44.2145 12.0511 43.9105 12.5347C43.3178 12.2929 42.953 11.9 42.8162 11.356C42.5882 10.3889 42.4439 9.64089 42.3831 9.112C42.4135 8.94578 42.4818 8.67378 42.5882 8.296C42.6946 7.91822 42.7706 7.57067 42.8162 7.25333C42.877 6.936 42.8998 6.61111 42.8846 6.27867Z" fill="black"/>
<path d="M53.4769 12.716C53.0209 12.6556 52.6562 12.4289 52.3826 12.036C52.1242 11.628 51.9722 11.1293 51.9266 10.54C51.8962 9.95067 51.9038 9.37644 51.9494 8.81733C51.995 8.25822 52.0862 7.71422 52.223 7.18533C52.223 7.09467 52.261 6.62622 52.337 5.78C52.4282 4.91867 52.6866 4.488 53.1121 4.488C53.2337 4.488 53.3401 4.50311 53.4313 4.53333C53.5225 4.56356 53.5909 4.61644 53.6365 4.692C53.6973 4.76756 53.7429 4.83556 53.7733 4.896C53.8189 4.95644 53.8417 5.04711 53.8417 5.168C53.8417 5.27378 53.8417 5.36444 53.8417 5.44C53.8569 5.51556 53.8493 5.62889 53.8189 5.78C53.8037 5.916 53.7885 6.01422 53.7733 6.07467C53.7733 6.13511 53.7581 6.24089 53.7277 6.392C53.6973 6.528 53.6745 6.61111 53.6593 6.64133C54.024 6.732 54.6852 6.74711 55.6427 6.68667C56.6154 6.62622 57.2765 6.664 57.6261 6.8C57.9605 6.90578 58.2569 7.08711 58.5152 7.344C58.2873 7.49511 57.8997 7.62356 57.3525 7.72933C56.8054 7.82 56.2886 7.888 55.8023 7.93333C55.3159 7.96356 54.86 8.06933 54.4344 8.25067C54.0089 8.432 53.7581 8.68889 53.6821 9.02133C53.6061 9.36889 53.5681 9.98844 53.5681 10.88C53.5681 11.7716 53.5377 12.3836 53.4769 12.716Z" fill="black"/>
<path d="M58.8474 6.46C59.3338 6.46 59.8049 6.664 60.2609 7.072C60.7168 7.46489 61.0816 7.91067 61.3552 8.40933C61.6287 8.908 61.9403 9.452 62.2899 10.0413C62.6547 10.6307 62.951 11.0462 63.179 11.288C63.5438 10.6684 64.0909 9.49733 64.8204 7.77467C65.55 6.052 66.0211 4.95644 66.2339 4.488C66.2795 4.54844 66.3631 4.63156 66.4847 4.73733C66.6215 4.84311 66.7203 4.95644 66.7811 5.07733C66.8419 5.18311 66.8723 5.31911 66.8723 5.48533C66.8723 5.75733 66.7887 6.09733 66.6215 6.50533C66.4695 6.89822 66.2643 7.344 66.0059 7.84267C65.7476 8.32622 65.588 8.64356 65.5272 8.79467C65.36 9.15733 65.0408 9.90533 64.5697 11.0387C64.0985 12.1569 63.6958 13.0938 63.3614 13.8493C63.027 14.5898 62.7306 15.1716 62.4723 15.5947C62.0771 16.2293 61.5908 16.6978 61.0132 17C60.846 16.728 60.808 16.4107 60.8992 16.048C60.9904 15.7004 61.1424 15.368 61.3552 15.0507C61.5831 14.7484 61.8111 14.416 62.0391 14.0533C62.2671 13.6756 62.4343 13.328 62.5407 13.0107C62.6471 12.6933 62.6243 12.3609 62.4723 12.0133C62.3963 11.7111 61.8567 10.9253 60.8536 9.656C60.58 9.32356 60.4585 9.15733 60.4889 9.15733C60.4737 9.06667 60.3065 8.85511 59.9873 8.52267C59.6833 8.19022 59.4022 7.82756 59.1438 7.43467C58.8854 7.04178 58.7866 6.71689 58.8474 6.46Z" fill="black"/>
<path d="M69.9261 12.6253C69.1358 12.5951 68.7406 12.1493 68.7406 11.288C68.7406 11.0764 68.7558 10.6911 68.7862 10.132C68.8166 9.55778 68.8242 9.05156 68.809 8.61333C68.809 8.17511 68.7862 7.82756 68.7406 7.57067C68.695 7.37422 68.5126 7.10222 68.1935 6.75467C67.8743 6.392 67.7375 6.11244 67.7831 5.916C67.8135 5.81022 67.9427 5.68933 68.1707 5.55333C68.4138 5.40222 68.5354 5.22844 68.5354 5.032C68.5962 4.72978 68.5658 4.20089 68.4442 3.44533C68.3379 2.67467 68.3531 2.19111 68.4898 1.99467C68.5658 1.85867 68.7102 1.79067 68.923 1.79067C69.3942 1.79067 69.6753 2.26667 69.7665 3.21867C69.8273 4.18578 69.9033 4.72222 69.9945 4.828C70.0857 4.94889 70.2377 5.04711 70.4505 5.12267C70.6632 5.19822 70.9444 5.25867 71.294 5.304C71.6435 5.34933 71.9323 5.38711 72.1603 5.41733C72.4035 5.44756 72.7454 5.47778 73.1862 5.508C73.627 5.53822 73.8929 5.55333 73.9841 5.55333C72.5403 5.97644 71.6967 6.21822 71.4536 6.27867C70.7848 6.41467 70.3821 6.53556 70.2453 6.64133C69.9717 6.83778 69.8349 7.19289 69.8349 7.70667C69.8349 8.53778 69.8653 9.21778 69.9261 9.74667C70.0021 10.2604 70.1465 10.7742 70.3593 11.288C70.5721 11.2276 70.7696 11.1747 70.952 11.1293C71.1344 11.0689 71.256 11.0311 71.3168 11.016C71.3928 10.9858 71.4916 10.9631 71.6132 10.948C71.7499 10.9329 71.9323 10.9253 72.1603 10.9253C72.0995 11.3484 71.8335 11.7413 71.3624 12.104C70.8912 12.4516 70.4125 12.6253 69.9261 12.6253Z" fill="black"/>
<path d="M75.2307 12.2853C74.7292 12.6178 74.3188 12.7009 73.9996 12.5347C73.6805 12.3533 73.5209 11.9227 73.5209 11.2427C73.5209 10.3662 74.0376 9.28578 75.0711 8.00133C76.1046 6.70178 77.0241 5.82533 77.8297 5.372C78.2552 5.14533 78.544 5.01689 78.696 4.98667C78.848 4.94133 79.1595 4.95644 79.6307 5.032C80.573 5.15289 81.029 5.78 80.9986 6.91333C80.9682 7.51778 80.8162 8.092 80.5426 8.636C80.269 9.16489 79.8967 9.62578 79.4255 10.0187C78.9544 10.4116 78.4528 10.7591 77.9209 11.0613C77.4041 11.3484 76.8342 11.6053 76.211 11.832C76.211 11.832 76.1578 11.8547 76.0514 11.9C75.9602 11.9302 75.8387 11.9831 75.6867 12.0587C75.5499 12.1191 75.3979 12.1947 75.2307 12.2853ZM74.5924 11.1067C75.2307 11.152 75.983 10.9631 76.8494 10.54C77.7309 10.1169 78.4908 9.56533 79.1292 8.88533C79.7675 8.20533 80.0563 7.57067 79.9955 6.98133C79.9651 6.70933 79.9119 6.51289 79.8359 6.392C79.7751 6.256 79.6459 6.188 79.4483 6.188C79.2355 6.188 78.9924 6.26356 78.7188 6.41467C78.4604 6.56578 78.1412 6.77733 77.7613 7.04933C77.3813 7.32133 77.1609 7.48 77.1001 7.52533C76.6594 7.81244 76.173 8.34133 75.6411 9.112C75.1091 9.86756 74.7596 10.5324 74.5924 11.1067Z" fill="black"/>
</svg>
"""#
        guard let img = NSImage(data: Data(svg.utf8)) else { return nil }
        img.size = NSSize(width: 81, height: 17)
        img.isTemplate = true
        return img
    }()

    final class WordmarkAnchorView: NSView {
        var onLayoutPass: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                self?.onLayoutPass?()
            }
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            DispatchQueue.main.async { [weak self] in
                self?.onLayoutPass?()
            }
        }

        override func layout() {
            super.layout()
            DispatchQueue.main.async { [weak self] in
                self?.onLayoutPass?()
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WordmarkAnchorView {
        let v = WordmarkAnchorView(frame: .zero)
        v.onLayoutPass = { [weak coordinator = context.coordinator, weak v] in
            guard let coordinator = coordinator, let v = v else { return }
            coordinator.attachIfNeeded(anchor: v)
        }
        DispatchQueue.main.async {
            context.coordinator.attachIfNeeded(anchor: v)
        }
        return v
    }

    func updateNSView(_ nsView: WordmarkAnchorView, context: Context) {
        nsView.onLayoutPass = { [weak coordinator = context.coordinator, weak nsView] in
            guard let coordinator = coordinator, let nsView = nsView else { return }
            coordinator.attachIfNeeded(anchor: nsView)
        }
        DispatchQueue.main.async {
            context.coordinator.attachIfNeeded(anchor: nsView)
            context.coordinator.wordmarkView?.refreshTint()
        }
    }

    static func dismantleNSView(_ nsView: WordmarkAnchorView, coordinator: Coordinator) {
        nsView.onLayoutPass = nil
        coordinator.teardown()
    }

    final class Coordinator {
        weak var wordmarkView: WordmarkImageView?
        private var resizeObserver: NSObjectProtocol?

        func attachIfNeeded(anchor: NSView) {
            guard let win = anchor.window,
                  let themeFrame = win.contentView?.superview,
                  let zoomBtn = win.standardWindowButton(.zoomButton) else { return }

            let wm: WordmarkImageView
            if let existing = wordmarkView, existing.superview === themeFrame {
                wm = existing
            } else {
                wordmarkView?.removeFromSuperview()
                let iv = WordmarkImageView(frame: NSRect(x: 0, y: 0, width: 81, height: 17))
                iv.image = SidebarTitlebarWordmarkHost.templateWordmark
                iv.imageScaling = .scaleProportionallyUpOrDown
                themeFrame.addSubview(iv, positioned: .above, relativeTo: zoomBtn)
                self.wordmarkView = iv
                wm = iv

                if let obs = resizeObserver {
                    NotificationCenter.default.removeObserver(obs)
                }
                resizeObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didResizeNotification,
                    object: win,
                    queue: .main
                ) { [weak self, weak anchor] _ in
                    guard let self = self, let anchor = anchor else { return }
                    self.positionWordmark(anchor: anchor)
                }
            }
            wm.refreshTint()
            positionWordmark(anchor: anchor)
        }

        func positionWordmark(anchor: NSView) {
            guard let wm = wordmarkView,
                  let win = anchor.window,
                  let themeFrame = win.contentView?.superview,
                  let closeBtn = win.standardWindowButton(.closeButton),
                  let zoomBtn = win.standardWindowButton(.zoomButton) else { return }
            let closeRect = themeFrame.convert(closeBtn.bounds, from: closeBtn)
            let zoomRect = themeFrame.convert(zoomBtn.bounds, from: zoomBtn)
            let anchorLeftRaw = themeFrame.convert(NSPoint(x: anchor.bounds.minX, y: 0), from: anchor).x
            let anchorRightRaw = themeFrame.convert(NSPoint(x: anchor.bounds.maxX, y: 0), from: anchor).x
            let measuredWidth = anchorRightRaw - anchorLeftRaw
            let sidebarLeftInTheme = measuredWidth >= 180 ? anchorLeftRaw : max(0, closeRect.minX - 20)
            let sidebarRightInTheme = measuredWidth >= 180 ? anchorRightRaw : (sidebarLeftInTheme + 244)
            let leftMargin = max(14, closeRect.minX - sidebarLeftInTheme)
            let w: CGFloat = 81
            let h: CGFloat = 17
            let targetX = max(zoomRect.maxX + 18, sidebarRightInTheme - leftMargin - w)
            let targetY = round(zoomRect.midY - h / 2.0 - 0.5)
            wm.frame = NSRect(x: round(targetX), y: targetY, width: w, height: h)
        }

        func teardown() {
            if let obs = resizeObserver {
                NotificationCenter.default.removeObserver(obs)
                resizeObserver = nil
            }
            wordmarkView?.removeFromSuperview()
            wordmarkView = nil
        }
    }
}

struct ProfileIdenticonView: View {
    let seed: String
    var size: CGFloat = 24
    @Environment(\.colorScheme) private var colorScheme

    private static let lightPalettes: [(bg: Color, fg: Color)] = [
        (Color(red: 0.90, green: 0.94, blue: 1.00), Color(red: 0.16, green: 0.45, blue: 0.88)),
        (Color(red: 0.92, green: 0.91, blue: 1.00), Color(red: 0.34, green: 0.28, blue: 0.82)),
        (Color(red: 0.89, green: 0.96, blue: 0.95), Color(red: 0.08, green: 0.56, blue: 0.52)),
        (Color(red: 0.90, green: 0.97, blue: 0.91), Color(red: 0.14, green: 0.57, blue: 0.28)),
        (Color(red: 1.00, green: 0.94, blue: 0.87), Color(red: 0.82, green: 0.42, blue: 0.06)),
        (Color(red: 1.00, green: 0.91, blue: 0.93), Color(red: 0.78, green: 0.22, blue: 0.36)),
        (Color(red: 0.95, green: 0.90, blue: 0.99), Color(red: 0.55, green: 0.24, blue: 0.78)),
        (Color(red: 0.88, green: 0.96, blue: 0.99), Color(red: 0.08, green: 0.50, blue: 0.72)),
    ]

    private static let darkPalettes: [(bg: Color, fg: Color)] = [
        (Color(red: 0.13, green: 0.20, blue: 0.32), Color(red: 0.44, green: 0.70, blue: 1.00)),
        (Color(red: 0.17, green: 0.16, blue: 0.30), Color(red: 0.62, green: 0.57, blue: 1.00)),
        (Color(red: 0.11, green: 0.24, blue: 0.23), Color(red: 0.32, green: 0.84, blue: 0.78)),
        (Color(red: 0.12, green: 0.24, blue: 0.15), Color(red: 0.38, green: 0.85, blue: 0.50)),
        (Color(red: 0.27, green: 0.19, blue: 0.10), Color(red: 0.98, green: 0.66, blue: 0.28)),
        (Color(red: 0.28, green: 0.14, blue: 0.18), Color(red: 0.98, green: 0.46, blue: 0.56)),
        (Color(red: 0.22, green: 0.15, blue: 0.29), Color(red: 0.80, green: 0.52, blue: 0.98)),
        (Color(red: 0.11, green: 0.22, blue: 0.29), Color(red: 0.34, green: 0.78, blue: 0.96)),
    ]

    private static let cacheLock = NSLock()
    private static var cache: [String: (paletteIdx: Int, mask: UInt32)] = [:]

    private static func metrics(for seed: String) -> (paletteIdx: Int, mask: UInt32) {
        cacheLock.lock()
        if let hit = cache[seed] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()

        let b = Array(SHA256.hash(data: Data(seed.utf8)))
        let paletteIdx = Int(b[0]) % lightPalettes.count
        var mask: UInt32 = 0
        for r in 0..<5 {
            for c in 0..<3 {
                let byteIdx = 1 + r * 3 + c
                let on = (b[byteIdx % b.count] & 1) == 1
                if on {
                    mask |= (1 << (r * 5 + c))
                    mask |= (1 << (r * 5 + (4 - c)))
                }
            }
        }
        let filled = mask.nonzeroBitCount
        if filled < 8 {
            mask |= (1 << (1 * 5 + 1)) | (1 << (1 * 5 + 3)) | (1 << (2 * 5 + 2)) | (1 << (3 * 5 + 1)) | (1 << (3 * 5 + 3))
        } else if filled > 17 {
            mask &= ~((1 << (0 * 5 + 0)) | (1 << (0 * 5 + 4)) | (1 << (4 * 5 + 0)) | (1 << (4 * 5 + 4)) | (1 << (2 * 5 + 2)))
        }

        let res = (paletteIdx, mask)
        cacheLock.lock()
        if cache.count > 64 { cache.removeAll(keepingCapacity: true) }
        cache[seed] = res
        cacheLock.unlock()
        return res
    }

    var body: some View {
        let info = Self.metrics(for: seed)
        let pal = (colorScheme == .dark) ? Self.darkPalettes[info.paletteIdx] : Self.lightPalettes[info.paletteIdx]
        let mask = info.mask
        Canvas { ctx, sz in
            let rect = CGRect(origin: .zero, size: sz)
            ctx.fill(Path(ellipseIn: rect), with: .color(pal.bg))
            let gridSpan = sz.width * 0.56
            let origin = (sz.width - gridSpan) / 2.0
            let cell = gridSpan / 5.0
            let rad = max(cell * 0.16, 0.35)
            for r in 0..<5 {
                for c in 0..<5 where ((mask >> (r * 5 + c)) & 1) == 1 {
                    let cellRect = CGRect(
                        x: origin + CGFloat(c) * cell,
                        y: origin + CGFloat(r) * cell,
                        width: cell + 0.25,
                        height: cell + 0.25
                    )
                    ctx.fill(
                        Path(roundedRect: cellRect, cornerRadius: rad),
                        with: .color(pal.fg)
                    )
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .accessibilityHidden(true)
    }
}

struct SidebarLiquidGlassButtonStyle: ButtonStyle {
    var isCircle: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        SidebarGlassButtonBody(configuration: configuration, isCircle: isCircle)
    }

    private struct SidebarGlassButtonBody: View {
        let configuration: Configuration
        let isCircle: Bool
        @State private var isHovered: Bool = false
        @Environment(\.colorScheme) private var colorScheme

        var body: some View {
            let tintColor: Color = configuration.isPressed
                ? Color.primary.opacity(0.11)
                : (isHovered ? Color.primary.opacity(0.055) : Color.clear)

            Group {
                if isCircle {
                    glassed(
                        configuration.label
                            .background(Circle().fill(tintColor))
                            .clipShape(Circle())
                            .contentShape(Circle())
                    )
                } else {
                    glassed(
                        configuration.label
                            .background(Capsule(style: .continuous).fill(tintColor))
                            .clipShape(Capsule(style: .continuous))
                            .contentShape(Capsule(style: .continuous))
                    )
                }
            }
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
        }

        @ViewBuilder
        private func glassed<V: View>(_ content: V) -> some View {
            if #available(macOS 26.0, *) {
                if isCircle {
                    content.glassEffect(.regular.interactive(), in: .circle)
                        .id(colorScheme)
                } else {
                    content.glassEffect(.regular.interactive(), in: .capsule)
                        .id(colorScheme)
                }
            } else {
                if isCircle {
                    content
                        .background(.regularMaterial, in: Circle())
                        .overlay(
                            Circle()
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.6)
                        )
                } else {
                    content
                        .background(.regularMaterial, in: Capsule(style: .continuous))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.6)
                        )
                }
            }
        }
    }
}

struct HeaderLanguageMenu: View {
    @ObservedObject var model: AppState

    var body: some View {
        Menu {
            Picker("", selection: Binding(get: { model.lang }, set: { model.setLang($0) })) {
                ForEach(AppLang.allCases, id: \.self) { l in
                    Text(l.displayName).tag(l)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "globe")
                Text(model.lang.displayName)
            }
        }
        .help(model.tr("Язык интерфейса", "Interface Language"))
        .accessibilityLabel(model.tr("Язык интерфейса", "Interface Language"))
    }
}


struct NativeTahoeSwitch: View {
    @Binding var isOn: Bool
    var disabled: Bool = false
    var controlSize: NSControl.ControlSize = .mini

    private var swiftControlSize: ControlSize {
        switch controlSize {
        case .mini: return .mini
        case .small: return .small
        case .large: return .large
        default: return .regular
        }
    }

    var body: some View {
        Toggle("", isOn: $isOn)
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(swiftControlSize)
            .disabled(disabled)
    }
}

enum SidebarCapsuleButtonMetrics {
    static let switchSize = CGSize(width: 54, height: 24)
}

struct SidebarCapsuleButton<Content: View>: View {
    var fixedWidth: CGFloat? = nil
    let disabled: Bool
    let helpText: String
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    private var fillStyle: Color {
        if colorScheme == .dark {
            return Color.white.opacity(disabled ? 0.07 : (isHovered ? 0.22 : 0.15))
        }
        return Color.white.opacity(disabled ? 0.62 : (isHovered ? 1.0 : 0.96))
    }

    private var strokeStyle: Color {
        if colorScheme == .dark {
            return Color.white.opacity(isHovered ? 0.30 : 0.20)
        }
        return Color.black.opacity(isHovered ? 0.24 : 0.16)
    }

    var body: some View {
        let targetW = fixedWidth ?? SidebarCapsuleButtonMetrics.switchSize.width
        let targetH = SidebarCapsuleButtonMetrics.switchSize.height
        Button(action: action) {
            content()
                .font(.caption.weight(.medium))
                .foregroundStyle(disabled ? .tertiary : .primary)
                .frame(width: targetW, height: targetH)
                .background(
                    Capsule(style: .continuous)
                        .fill(fillStyle)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(strokeStyle, lineWidth: 0.85)
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark || disabled ? 0 : 0.06),
                    radius: 1,
                    x: 0,
                    y: 0.5
                )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(disabled)
        .onHover { isHovered = $0 }
        .pointerStyle(.link)
        .help(helpText)
    }
}

struct SidebarTile<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        let tileFill = Color(nsColor: .quaternarySystemFill)
        let tileStroke = Color(nsColor: .separatorColor).opacity(0.28)
        let base = VStack(alignment: .leading, spacing: 8) {
            content()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)

        Group {
            if #available(macOS 26.0, *) {
                let shape = ConcentricRectangle(corners: .concentric(minimum: .fixed(8)), isUniform: true)
                base
                    .background(shape.fill(tileFill))
                    .overlay(shape.stroke(tileStroke, lineWidth: 0.6))
            } else {
                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                base
                    .background(shape.fill(tileFill))
                    .overlay(shape.strokeBorder(tileStroke, lineWidth: 0.6))
            }
        }
    }
}

// MARK: - Signal Strength & Route Picker Primitives
struct PingBarsView: View {
    let delay: Int
    var large: Bool = false

    private var activeBars: Int {
        if delay <= 260 { return 3 }
        if delay <= 500 { return 2 }
        return 1
    }

    private var barColor: Color {
        if delay <= 260 { return StatusPalette.green }
        if delay <= 500 { return StatusPalette.amber }
        return StatusPalette.red
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: large ? 2 : 1.5) {
            ForEach(1...3, id: \.self) { idx in
                RoundedRectangle(cornerRadius: large ? 1.25 : 1, style: .continuous)
                    .fill(idx <= activeBars ? barColor : Color.primary.opacity(0.16))
                    .frame(
                        width: large ? 3 : 2.5,
                        height: large ? CGFloat(idx * 4 + 1) : CGFloat(idx * 3 + 1)
                    )
            }
        }
        .frame(height: large ? 14 : 11, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

private final class FlagpackCache {
    static let shared = FlagpackCache()
    private var cache: [String: NSImage] = [:]
    private let lock = NSLock()

    func image(for code: String) -> NSImage? {
        let key = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !key.isEmpty else { return nil }
        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        var candidates: [URL] = []
        if let resUrl = Bundle.main.resourceURL?.appendingPathComponent("flags/\(key).png") {
            candidates.append(resUrl)
        }
        if !WORK_DIR_PATH.isEmpty {
            candidates.append(URL(fileURLWithPath: WORK_DIR_PATH + "/macos/Assets/Flags/\(key).png"))
        }

        for url in candidates {
            if FileManager.default.fileExists(atPath: url.path), let img = NSImage(contentsOf: url) {
                lock.lock()
                cache[key] = img
                lock.unlock()
                return img
            }
        }
        return nil
    }
}

struct FlagpackIconView: View {
    let code: String

    var body: some View {
        if let nsImg = FlagpackCache.shared.image(for: code) {
            Image(nsImage: nsImg)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: 18, height: 13.5)
                .clipShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                )
                .accessibilityHidden(true)
        }
    }
}


func askOptionalBackupPassword(lang: AppLang, forImport: Bool) -> String? {
    let alert = NSAlert()
    alert.alertStyle = .informational
    alert.messageText = forImport
        ? L(lang, "Пароль от зашифрованной резервной копии", "Encrypted Backup Password")
        : L(lang, "Шифрование резервной копии (опционально)", "Encrypt Backup with Password (Optional)")
    alert.informativeText = forImport
        ? L(lang, "Введи пароль, которым была зашифрована эта резервная копия (AES-256-GCM).", "Enter the password used to encrypt this backup (AES-256-GCM).")
        : L(lang, "Оставь поле пустым для обычного JSON или задай пароль для шифрования AES-256-GCM (PBKDF2-SHA256, 210k) перед сохранением.", "Leave blank for standard JSON or enter a password to encrypt with AES-256-GCM (PBKDF2-SHA256, 210k).")

    let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
    field.placeholderString = L(lang, "Пароль (необязательно)", "Password (optional)")
    alert.accessoryView = field
    alert.addButton(withTitle: forImport ? L(lang, "Расшифровать", "Decrypt") : L(lang, "Продолжить", "Continue"))
    alert.addButton(withTitle: L(lang, "Отмена", "Cancel"))
    if alert.runModal() == .alertFirstButtonReturn {
        return field.stringValue
    }
    return nil
}


extension View {
    @ViewBuilder
    func softTopScrollEdgeEffect() -> some View {
        if #available(macOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }
}
