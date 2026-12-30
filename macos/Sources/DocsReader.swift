// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import SwiftUI

enum DocsAnchor: String, CaseIterable, Equatable, Hashable {
    case clientDownloads
    case rabbitHoleSetup
    case clashMiSetup
    case singBoxSetup
    case mobileCalls
    case mobileBackground
}

struct DocsAnchorRequest: Equatable {
    let pageId: String
    let anchor: DocsAnchor
}

struct DocPage: Identifiable, Hashable {
    let id: String
    let filename: String
    let title: String
    let shortTitle: String
    let subtitle: String
    let content: String
    let searchableText: String
    let directoryUrl: URL?

    init(
        id: String,
        filename: String,
        title: String,
        shortTitle: String,
        subtitle: String,
        content: String,
        directoryUrl: URL? = nil
    ) {
        self.id = id
        self.filename = filename
        self.title = title
        self.shortTitle = shortTitle
        self.subtitle = subtitle
        self.content = content
        self.searchableText = "\(title)\n\(shortTitle)\n\(subtitle)\n\(content)".lowercased()
        self.directoryUrl = directoryUrl
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(title)
        hasher.combine(content)
        hasher.combine(directoryUrl)
    }

    static func == (lhs: DocPage, rhs: DocPage) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title && lhs.content == rhs.content && lhs.directoryUrl == rhs.directoryUrl
    }
}

final class DocsRepository: ObservableObject {
    @Published var pages: [DocPage] = []
    @Published var docsBaseUrl: URL? = nil
    private var loadedLang: AppLang? = nil

    init() {
        let envRaw = (ProcessInfo.processInfo.environment["SHYTOKRYTO_LANG"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let savedRaw = (UserDefaults.standard.string(forKey: "shytokryto.lang") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let initialLang: AppLang = (envRaw == "en" || (envRaw.isEmpty && savedRaw == "en")) ? .en : .ru
        reload(lang: initialLang)
    }

    func reload(lang: AppLang = .ru) {
        if loadedLang == lang && !pages.isEmpty { return }
        loadedLang = lang
        DocsMarkdownParser.clearCache()
        let fm = FileManager.default
        let candidates: [URL] = [
            Bundle.main.resourceURL?.appendingPathComponent("docs"),
            WORK_DIR_PATH.isEmpty ? nil : URL(fileURLWithPath: WORK_DIR_PATH + "/docs")
        ].compactMap { $0 }

        guard let rootDir = candidates.first(where: { fm.fileExists(atPath: $0.path) }) else {
            self.pages = []
            return
        }
        // Images always resolve relative to root docs/ (so docs/images/* is shared across RU/EN without duplication)
        self.docsBaseUrl = rootDir

        let langSubdir: URL = {
            switch lang {
            case .ru: return rootDir
            case .en:
                let d = rootDir.appendingPathComponent("en")
                return fm.fileExists(atPath: d.path) ? d : rootDir
            }
        }()

        guard let rootEntries = try? fm.contentsOfDirectory(at: rootDir, includingPropertiesForKeys: nil) else { return }
        let mdNames = rootEntries
            .filter { $0.pathExtension.lowercased() == "md" }
            .map(\.lastPathComponent)
            .sorted()

        var loaded: [DocPage] = []
        for fname in mdNames {
            let localizedFile = langSubdir.appendingPathComponent(fname)
            let fallbackFile = rootDir.appendingPathComponent(fname)
            let fileToRead = fm.fileExists(atPath: localizedFile.path) ? localizedFile : fallbackFile
            guard let raw = try? String(contentsOf: fileToRead, encoding: .utf8) else { continue }
            let firstHeading = raw.components(separatedBy: .newlines).first(where: { $0.hasPrefix("# ") })
            let title = firstHeading.map { String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
                ?? fallbackFile.deletingPathExtension().lastPathComponent
            let meta = Self.localizedTopicMeta(for: fname, fallbackTitle: title, lang: lang)
            loaded.append(DocPage(
                id: fname,
                filename: fname,
                title: title,
                shortTitle: meta.short,
                subtitle: meta.sub,
                content: raw,
                directoryUrl: fileToRead.deletingLastPathComponent()
            ))
        }
        self.pages = loaded
    }

    static func resolveAnchorBlockIndex(anchor: DocsAnchor, markdown: String) -> Int? {
        let blocks = DocsMarkdownParser.parse(markdown)
        return DocsMarkdownParser.blockIndex(for: anchor, in: blocks)
    }

    static func localizedTopicMeta(for filename: String, fallbackTitle: String, lang: AppLang) -> (short: String, sub: String) {
        if filename.hasPrefix("00-") {
            return (
                L(lang, "Как пользоваться", "How to Use"),
                L(lang, "Профили, подписки, маршруты и мобильный импорт", "Profiles, subscriptions, routes & mobile import")
            )
        }
        if filename.hasPrefix("01-") {
            return (
                L(lang, "Архитектура и DNS", "Architecture & DNS"),
                L(lang, "3 режима, sing-box + mihomo, антифрод и DoH", "3 modes, sing-box + mihomo, anti-fraud & DoH")
            )
        }
        if filename.hasPrefix("02-") {
            return (
                L(lang, "Сценарии и перенос", "Scenarios & Clean Setup"),
                L(lang, "Профили для поездок и семьи, гостевой Wi‑Fi и бэкапы", "Travel & family profiles, Captive Wi‑Fi & encrypted backups")
            )
        }
        if filename.hasPrefix("03-") {
            return (
                L(lang, "iPhone, iPad и Android", "iPhone, iPad & Android"),
                L(lang, "RabbitHole, Clash Mi и sing-box: QR-импорт и профили", "RabbitHole, Clash Mi & sing-box: QR import & profiles")
            )
        }
        if filename.hasPrefix("04-") {
            return (
                L(lang, "Apple TV, Android TV и роутеры", "Apple TV, Android TV & Routers"),
                L(lang, "sing-box на tvOS и Google TV, Flint 2, Keenetic, Cudy", "sing-box on tvOS & Google TV, Flint 2, Keenetic, Cudy")
            )
        }
        if filename.hasPrefix("05-") {
            return (
                L(lang, "3-слойная защита на Mac", "3-Layer Mac Protection"),
                L(lang, "Демон ядра, pf-якорь Kill Switch, LuLu и vault", "Core daemon, pf anchor Kill Switch, LuLu & vault")
            )
        }
        if filename.hasPrefix("06-") {
            return (
                L(lang, "Браузеры и Dev-среда", "Browsers & Dev Environment"),
                L(lang, "Политики WebRTC/DoH, 3 расширения, localhost и Docker", "WebRTC/DoH policies, 3 extensions, localhost & Docker")
            )
        }
        if filename.hasPrefix("07-") {
            return (
                L(lang, "VPS и решение проблем", "VPS & Troubleshooting"),
                L(lang, "Vision + XHTTP, Hysteria2, 3x-ui SSO и диагностика", "Vision + XHTTP, Hysteria2, 3x-ui SSO & diagnostics")
            )
        }
        if filename.hasPrefix("08-") {
            return (
                L(lang, "Внешние проверки утечек", "External Leak Tests"),
                L(lang, "DNSLeakTest, BrowserLeaks и EFF Cover Your Tracks", "DNSLeakTest, BrowserLeaks & EFF Cover Your Tracks")
            )
        }
        if filename.hasPrefix("09-") {
            return (
                L(lang, "Словарь терминов", "Glossary of Terms"),
                L(lang, "Vision, Reality, XHTTP, Hysteria2, Fake-IP и Kill Switch простыми словами", "Vision, Reality, XHTTP, Hysteria2, Fake-IP & Kill Switch in plain language")
            )
        }
        if filename.hasPrefix("10-") {
            return (
                L(lang, "Архитектурные решения", "Engineering Decisions"),
                L(lang, "Почему mihomo/sing-box, инверсный роутинг и чистые базы", "Why mihomo/sing-box, inverted routing & clean rules")
            )
        }
        if filename.hasPrefix("11-") {
            return (
                L(lang, "Выбор провайдера VPN", "Choosing a VPN Provider"),
                L(lang, "Обязательные требования к подписке, РФ/РБ/АЗ-узлы и совместимость с цепочкой", "Subscription requirements, geo nodes & VPS chain compatibility")
            )
        }
        if filename.hasPrefix("12-") {
            return (
                L(lang, "CLI, MCP и ИИ-ассистенты", "CLI, MCP & AI Assistants"),
                L(lang, "Полный справочник 34 команд CLI и 31 инструмента MCP", "Full reference for 34 CLI commands and 31 MCP tools")
            )
        }
        return (fallbackTitle, "")
    }
}

/// Pure-SwiftUI Peel-style 2-pane Help Reader: resizable persistent list + Clearly-styled native Markdown renderer.
struct InAppDocsReaderView: View {
    @ObservedObject var model: AppState
    @ObservedObject var holder: MainNavHolder

    @StateObject private var repo = DocsRepository()
    @FocusState private var isSearchFocused: Bool
    @AppStorage("shytokryto.docsColumnWidth") private var storedDocsWidth: Double = 210
    @State private var containerWidth: CGFloat = 720
    @State private var dragStartWidth: CGFloat? = nil
    @State private var isHoveringDivider: Bool = false

    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.colorScheme) private var colorScheme

    private var isWindowActive: Bool {
        controlActiveState != .inactive
    }

    private var clampedDocsWidth: CGFloat {
        let base = CGFloat(min(340, max(190, storedDocsWidth)))
        let maxAllowed = max(185, containerWidth - 440)
        return min(base, maxAllowed)
    }

    private var visiblePages: [DocPage] {
        let q = holder.docsSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return repo.pages }
        return repo.pages.filter { $0.searchableText.contains(q) }
    }

    var body: some View {
        let curPages = visiblePages
        let curSelected = curPages.first(where: { $0.id == holder.docsSelectedPageId }) ?? curPages.first

        HStack(spacing: 0) {
            docsListPane(pages: curPages, selectedPage: curSelected)
                .frame(width: clampedDocsWidth)
                .frame(maxHeight: .infinity, alignment: .top)

            draggableDivider

            docsArticlePane(selectedPage: curSelected)
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        if geo.size.width > 10 { containerWidth = geo.size.width }
                    }
                    .onChange(of: geo.size.width) { _, newW in
                        if newW > 10 { containerWidth = newW }
                    }
            }
        )
        .onAppear {
            repo.reload(lang: model.lang)
            if holder.docsSelectedPageId == nil {
                holder.docsSelectedPageId = repo.pages.first?.id
            }
            let pagesNow = visiblePages
            let selNow = pagesNow.first(where: { $0.id == holder.docsSelectedPageId }) ?? pagesNow.first
            let curId = selNow?.id ?? holder.docsSelectedPageId ?? ""
            holder.docsCurrentScrollOffset = holder.docsScrollOffsets[curId] ?? 0
        }
        .onChange(of: model.lang) { _, newLang in
            repo.reload(lang: newLang)
        }
        .onDisappear {
            if isHoveringDivider {
                NSCursor.pop()
                isHoveringDivider = false
            }
        }
    }

    @ViewBuilder
    private var docsSearchField: some View {
        let field = HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(
                "",
                text: $holder.docsSearchQuery,
                prompt: Text(model.tr("Поиск по справке", "Search guides"))
            )
            .textFieldStyle(.plain)
            .font(.callout)
            .focused($isSearchFocused)
            .accessibilityAddTraits(.isSearchField)
            .onExitCommand {
                if holder.docsSearchQuery.isEmpty {
                    holder.focusDocsList()
                } else {
                    holder.docsSearchQuery = ""
                }
            }
            if !holder.docsSearchQuery.isEmpty {
                Button {
                    holder.docsSearchQuery = ""
                    isSearchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(3)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(-3)
                .accessibilityLabel(model.tr("Очистить поиск", "Clear search"))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)

        Group {
            if #available(macOS 26.0, *) {
                field
                    .glassEffect(.regular, in: .capsule)
                    .id(colorScheme)
            } else {
                field
                    .background(.regularMaterial, in: Capsule(style: .continuous))
            }
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .opacity((isSearchFocused && isWindowActive) ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.14), value: isSearchFocused && isWindowActive)
        .contentShape(Capsule(style: .continuous))
        .onTapGesture {
            isSearchFocused = true
        }
        .padding(.horizontal, 12)
        .padding(.top, 0)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private func docsListPane(pages: [DocPage], selectedPage: DocPage?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            docsSearchField

            if pages.isEmpty {
                VStack(spacing: 8) {
                    Spacer(minLength: 24)
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 22))
                        .foregroundStyle(.tertiary)
                    Text(model.tr("Ничего не найдено", "No Results"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 12)
                .contentShape(Rectangle())
                .onTapGesture {
                    holder.focusDocsList()
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(pages) { page in
                            let meta = DocsRepository.localizedTopicMeta(for: page.filename, fallbackTitle: page.title, lang: model.lang)
                            DocListRow(
                                title: meta.short,
                                subtitle: meta.sub,
                                isSelected: selectedPage?.id == page.id,
                                isListFocused: holder.navFocus == .docsList && !isSearchFocused,
                                isWindowActive: isWindowActive
                            ) {
                                isSearchFocused = false
                                holder.docsPendingAnchor = nil
                                holder.docsSelectedPageId = page.id
                                holder.focusDocsList()
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .background(
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    holder.focusDocsList()
                }
        )
        .background(
            NavResponderAnchor(holder: holder, role: .docsList) { delta in
                moveSelection(delta: delta, pages: pages, current: selectedPage)
            }
        )
    }

    private var draggableDivider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor).opacity(0.65))
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .ignoresSafeArea(.container, edges: .top)
            .overlay {
                Color.clear
                    .frame(width: 7)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        if hovering && !isHoveringDivider {
                            NSCursor.resizeLeftRight.push()
                            isHoveringDivider = true
                        } else if !hovering && isHoveringDivider {
                            NSCursor.pop()
                            isHoveringDivider = false
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .onChanged { value in
                                if dragStartWidth == nil {
                                    dragStartWidth = clampedDocsWidth
                                }
                                let base = dragStartWidth ?? clampedDocsWidth
                                let next = min(340, max(190, min(base + value.translation.width, max(190, containerWidth - 440))))
                                storedDocsWidth = Double(next)
                            }
                            .onEnded { _ in
                                dragStartWidth = nil
                            }
                    )
            }
            .zIndex(5)
    }

    @ViewBuilder
    private func docsArticlePane(selectedPage: DocPage?) -> some View {
        Group {
            if let page = selectedPage {
                DocArticleView(
                    page: page,
                    baseUrl: repo.docsBaseUrl,
                    model: model,
                    holder: holder
                )
                .id("\(model.lang.rawValue):\(page.id)")
            } else {
                CenteredEmptyState(
                    systemImage: "magnifyingglass",
                    title: model.tr("Ничего не найдено", "No Results"),
                    subtitle: model.tr("По запросу «\(holder.docsSearchQuery)» нет статей.", "No guides match “\(holder.docsSearchQuery)”.")
                ) {
                    EmptyView()
                }
            }
        }
        .background(
            NavResponderAnchor(holder: holder, role: .content)
        )
        .simultaneousGesture(
            TapGesture().onEnded {
                holder.focusContent()
            }
        )
    }

    private func moveSelection(delta: Int, pages: [DocPage], current: DocPage?) {
        guard !pages.isEmpty else { return }
        holder.docsPendingAnchor = nil
        guard let current,
              let idx = pages.firstIndex(where: { $0.id == current.id }) else {
            holder.docsSelectedPageId = pages.first?.id
            return
        }
        let next = max(0, min(pages.count - 1, idx + delta))
        holder.docsSelectedPageId = pages[next].id
    }
}

private struct DocListRow: View {
    let title: String
    let subtitle: String
    let isSelected: Bool
    let isListFocused: Bool
    let isWindowActive: Bool
    let action: () -> Void

    private var backgroundFill: Color {
        if isSelected {
            if isWindowActive && isListFocused {
                return Color.accentColor
            }
            return Color(nsColor: .tertiarySystemFill)
        }
        return Color.clear
    }

    private var titleColor: Color {
        if isSelected {
            if isWindowActive && isListFocused {
                return Color(nsColor: .alternateSelectedControlTextColor)
            }
            return isWindowActive ? Color.accentColor : Color.accentColor.opacity(0.32)
        }
        return isWindowActive ? Color.primary : Color.primary.opacity(0.45)
    }

    private var subtitleColor: Color {
        if isSelected && isWindowActive && isListFocused {
            return Color(nsColor: .alternateSelectedControlTextColor).opacity(0.82)
        }
        return isWindowActive ? Color.secondary : Color.secondary.opacity(0.55)
    }

    private var isAlreadyActiveAndFocused: Bool {
        isSelected && isWindowActive && isListFocused
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout)
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(subtitleColor)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(backgroundFill)
            )
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!isAlreadyActiveAndFocused)
    }
}

// MARK: - Clearly-Styled Pure SwiftUI Markdown Parser & Article View
private enum DocMarkdownBlock {
    enum ListKind {
        case bullet
        case numbered(String)
    }
    enum CalloutStyle {
        case info
        case warn
        case tip
        case neutral
    }
    struct ListItem {
        let level: Int
        let kind: ListKind
        let text: String
    }

    case h1(String)
    case h2(String)
    case h3(String)
    case paragraph(String)
    case list([ListItem])
    case callout(style: CalloutStyle, text: String)
    case code(lang: String, content: String)
    case image(caption: String, relativePath: String)
    case table(headers: [String], rows: [[String]])
    case divider
}

private enum DocsMarkdownParser {
    private static var cachedBlocks: [String: [DocMarkdownBlock]] = [:]
    private static var cachedStyledAttr: [String: AttributedString] = [:]
    private static var cachedTableWeights: [Int: [CGFloat]] = [:]
    private static var cachedDiagramStages: [String: [DiagramStageModel]] = [:]
    private static let imageCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 48
        return c
    }()

    static func clearCache() {
        cachedBlocks.removeAll()
        cachedStyledAttr.removeAll()
        cachedTableWeights.removeAll()
        cachedDiagramStages.removeAll()
        imageCache.removeAllObjects()
    }

    static func styledAttributedText(_ raw: String, isHeading: Bool) -> AttributedString? {
        let key = (isHeading ? "H:" : "B:") + raw
        if let hit = cachedStyledAttr[key] {
            return hit
        }
        guard var attr = try? AttributedString(markdown: raw, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
            return nil
        }
        for run in attr.runs {
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                if isHeading {
                    attr[run.range].inlinePresentationIntent = intent.subtracting(.code)
                } else {
                    attr[run.range].font = .system(size: 13, weight: .medium, design: .monospaced)
                }
            }
        }
        if cachedStyledAttr.count > 2048 { cachedStyledAttr.removeAll() }
        cachedStyledAttr[key] = attr
        return attr
    }

    static func cachedWeights(forHeaders headers: [String], rows: [[String]], compute: () -> [CGFloat]) -> [CGFloat] {
        var h = Hasher()
        h.combine(headers)
        for r in rows { h.combine(r) }
        let key = h.finalize()
        if let hit = cachedTableWeights[key] {
            return hit
        }
        let val = compute()
        if cachedTableWeights.count > 256 { cachedTableWeights.removeAll() }
        cachedTableWeights[key] = val
        return val
    }

    static func cachedStages(for source: String, compute: () -> [DiagramStageModel]) -> [DiagramStageModel] {
        if let hit = cachedDiagramStages[source] {
            return hit
        }
        let val = compute()
        if cachedDiagramStages.count > 128 { cachedDiagramStages.removeAll() }
        cachedDiagramStages[source] = val
        return val
    }

    static func cachedImage(at url: URL) -> NSImage? {
        let key = url.path as NSString
        if let hit = imageCache.object(forKey: key) {
            return hit
        }
        guard let img = NSImage(contentsOf: url) else { return nil }
        imageCache.setObject(img, forKey: key)
        return img
    }

    static func parseCached(id: String, markdown: String) -> [DocMarkdownBlock] {
        if let hit = cachedBlocks[id] {
            return hit
        }
        let parsed = parse(markdown)
        cachedBlocks[id] = parsed
        return parsed
    }

    static func blockIndex(for anchor: DocsAnchor, in blocks: [DocMarkdownBlock]) -> Int? {
        for (idx, block) in blocks.enumerated() {
            switch (anchor, block) {
            case (.clientDownloads, .h2(let s)):
                let norm = s.replacingOccurrences(of: "`", with: "").lowercased()
                if norm.contains("где скачать") || norm.contains("download links") {
                    return idx
                }
            case (.rabbitHoleSetup, .h3(let s)):
                let norm = s.replacingOccurrences(of: "`", with: "").lowercased()
                if norm.contains("rabbithole") {
                    return idx
                }
            case (.clashMiSetup, .h3(let s)):
                let norm = s.replacingOccurrences(of: "`", with: "").lowercased()
                if norm.contains("clash mi") {
                    return idx
                }
            case (.singBoxSetup, .h3(let s)):
                let norm = s.replacingOccurrences(of: "`", with: "").lowercased()
                if norm.contains("sing-box") {
                    return idx
                }
            case (.mobileCalls, .h2(let s)):
                let norm = s.replacingOccurrences(of: "`", with: "").lowercased()
                if norm.contains("звонки") || norm.contains("calls reliability") {
                    return idx
                }
            case (.mobileBackground, .h2(let s)):
                let norm = s.replacingOccurrences(of: "`", with: "").lowercased()
                if norm.contains("пропадает сеть") || norm.contains("preventing network drops") {
                    return idx
                }
            default:
                break
            }
        }
        return nil
    }

    static func parse(_ markdown: String) -> [DocMarkdownBlock] {
        let lines = markdown.components(separatedBy: .newlines)
        var blocks: [DocMarkdownBlock] = []
        var i = 0

        while i < lines.count {
            let raw = lines[i]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            if trimmed == "---" || trimmed == "***" {
                blocks.append(.divider)
                i += 1
                continue
            }

            if trimmed.hasPrefix("```") {
                let codeLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                i += 1
                var codeLines: [String] = []
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i])
                    i += 1
                }
                if i < lines.count { i += 1 }
                blocks.append(.code(lang: codeLang, content: codeLines.joined(separator: "\n")))
                continue
            }

            if trimmed.hasPrefix("!["),
               let closeBr = trimmed.firstIndex(of: "]"),
               trimmed[trimmed.index(after: closeBr)...].hasPrefix("("),
               let closePar = trimmed.lastIndex(of: ")"),
               closePar >= trimmed.index(closeBr, offsetBy: 2) {
                let cap = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<closeBr])
                let pathStart = trimmed.index(closeBr, offsetBy: 2)
                let rel = String(trimmed[pathStart..<closePar])
                blocks.append(.image(caption: cap, relativePath: rel))
                i += 1
                continue
            }

            if trimmed.hasPrefix("|"),
               i + 1 < lines.count,
               lines[i + 1].trimmingCharacters(in: .whitespaces).hasPrefix("|"),
               lines[i + 1].contains("---") {
                let headers = splitTableRow(trimmed)
                i += 2
                var rows: [[String]] = []
                while i < lines.count && lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(splitTableRow(lines[i]))
                    i += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }

            if trimmed.hasPrefix(">") {
                var qLines: [String] = []
                while i < lines.count && lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    let s = lines[i].trimmingCharacters(in: .whitespaces)
                    let content = s.hasPrefix("> ") ? String(s.dropFirst(2)) : String(s.dropFirst(1))
                    qLines.append(content.trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                let rawJoined = qLines.joined(separator: " ").trimmingCharacters(in: .whitespaces)
                let style: DocMarkdownBlock.CalloutStyle
                if rawJoined.hasPrefix("[!WARNING]") || rawJoined.hasPrefix("[!CAUTION]") || rawJoined.lowercased().contains("важно:") || rawJoined.lowercased().contains("important:") {
                    style = .warn
                } else if rawJoined.hasPrefix("[!TIP]") {
                    style = .tip
                } else if rawJoined.hasPrefix("[!NOTE]") || rawJoined.hasPrefix("[!IMPORTANT]") || rawJoined.hasPrefix("**") {
                    style = .info
                } else {
                    style = .neutral
                }
                let cleanLine: (String) -> String = { line in
                    line
                        .replacingOccurrences(of: "[!NOTE]", with: "")
                        .replacingOccurrences(of: "[!TIP]", with: "")
                        .replacingOccurrences(of: "[!IMPORTANT]", with: "")
                        .replacingOccurrences(of: "[!WARNING]", with: "")
                        .replacingOccurrences(of: "[!CAUTION]", with: "")
                        .trimmingCharacters(in: .whitespaces)
                }
                var outLines: [String] = []
                var paraBuf: [String] = []
                let flushPara = {
                    if !paraBuf.isEmpty {
                        outLines.append(paraBuf.joined(separator: " "))
                        paraBuf.removeAll()
                    }
                }
                for (idx, q) in qLines.enumerated() {
                    let c = idx == 0 ? cleanLine(q) : q
                    if c.isEmpty {
                        flushPara()
                        if outLines.last != "" { outLines.append("") }
                    } else if c.hasPrefix("- ") || c.hasPrefix("* ") {
                        flushPara()
                        outLines.append("• " + String(c.dropFirst(2)).trimmingCharacters(in: .whitespaces))
                    } else if let dotRange = c.range(of: #"^\d+\.\s+"#, options: .regularExpression), dotRange.lowerBound == c.startIndex {
                        flushPara()
                        outLines.append(c)
                    } else {
                        paraBuf.append(c)
                    }
                }
                flushPara()
                while outLines.last == "" { outLines.removeLast() }
                let cleaned = outLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                blocks.append(.callout(style: style, text: cleaned))
                continue
            }

            if trimmed.hasPrefix("### ") {
                blocks.append(.h3(String(trimmed.dropFirst(4))))
                i += 1
                continue
            }
            if trimmed.hasPrefix("#### ") {
                blocks.append(.h3(String(trimmed.dropFirst(5))))
                i += 1
                continue
            }
            if trimmed.hasPrefix("## ") {
                blocks.append(.h2(String(trimmed.dropFirst(3))))
                i += 1
                continue
            }
            if trimmed.hasPrefix("# ") {
                blocks.append(.h1(String(trimmed.dropFirst(2))))
                i += 1
                continue
            }

            if parseListItem(raw) != nil {
                var items: [DocMarkdownBlock.ListItem] = []
                while i < lines.count, let item = parseListItem(lines[i]) {
                    let level = item.indent >= 2 ? max(1, (item.indent + 1) / 2) : 0
                    items.append(.init(level: min(level, 3), kind: item.kind, text: item.text))
                    i += 1
                }
                blocks.append(.list(items))
                continue
            }

            var paraLines: [String] = [trimmed]
            i += 1
            while i < lines.count {
                let nextRaw = lines[i]
                let nextTrim = nextRaw.trimmingCharacters(in: .whitespaces)
                if nextTrim.isEmpty
                    || nextTrim == "---" || nextTrim == "***"
                    || nextTrim.hasPrefix("#")
                    || nextTrim.hasPrefix("```")
                    || nextTrim.hasPrefix(">")
                    || nextTrim.hasPrefix("|")
                    || nextTrim.hasPrefix("![")
                    || parseListItem(nextRaw) != nil {
                    break
                }
                paraLines.append(nextTrim)
                i += 1
            }
            blocks.append(.paragraph(paraLines.joined(separator: " ")))
        }
        return blocks
    }

    private static func parseListItem(_ rawLine: String) -> (indent: Int, kind: DocMarkdownBlock.ListKind, text: String)? {
        var indent = 0
        var idx = rawLine.startIndex
        while idx < rawLine.endIndex && rawLine[idx] == " " {
            indent += 1
            idx = rawLine.index(after: idx)
        }
        let rest = String(rawLine[idx...])
        if rest.hasPrefix("- ") || rest.hasPrefix("* ") {
            return (indent, .bullet, String(rest.dropFirst(2)))
        }
        if let dot = rest.firstIndex(of: "."),
           dot > rest.startIndex,
           rest[..<dot].allSatisfy({ $0.isNumber }),
           rest[rest.index(after: dot)...].hasPrefix(" ") {
            let num = String(rest[..<dot])
            return (indent, .numbered(num), String(rest[rest.index(dot, offsetBy: 2)...]))
        }
        return nil
    }

    private static func splitTableRow(_ row: String) -> [String] {
        var s = row.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s = String(s.dropFirst()) }
        if s.hasSuffix("|") {
            var bsCount = 0
            var idx = s.index(before: s.endIndex)
            while idx > s.startIndex {
                let prev = s.index(before: idx)
                if s[prev] == "\\" {
                    bsCount += 1
                    idx = prev
                } else {
                    break
                }
            }
            if bsCount % 2 == 0 {
                s = String(s.dropLast())
            }
        }
        var cells: [String] = []
        var current = ""
        var inBackticks = false
        var backtickFenceLen = 0
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            if ch == "\\" {
                let next = s.index(after: i)
                if next < s.endIndex && s[next] == "|" {
                    current.append("|")
                    i = s.index(after: next)
                    continue
                }
                current.append(ch)
                i = next
                continue
            }
            if ch == "`" {
                var runLen = 0
                var j = i
                while j < s.endIndex && s[j] == "`" {
                    runLen += 1
                    j = s.index(after: j)
                }
                current.append(contentsOf: s[i..<j])
                if !inBackticks {
                    inBackticks = true
                    backtickFenceLen = runLen
                } else if runLen == backtickFenceLen {
                    inBackticks = false
                    backtickFenceLen = 0
                }
                i = j
                continue
            }
            if ch == "|" && !inBackticks {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                i = s.index(after: i)
                continue
            }
            current.append(ch)
            i = s.index(after: i)
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }
}

@available(macOS 15.0, *)
private struct DocArticleModernScrollView<Content: View>: View {
    let pageId: String
    @ObservedObject var holder: MainNavHolder
    let resolveAnchor: () -> Int?
    @ViewBuilder let content: () -> Content

    @State private var scrollPosition = ScrollPosition(edge: .top)
    @State private var hasRestoredScroll = false
    @State private var latestMeasuredY: CGFloat = 0

    private func performAnchorJump(using proxy: ScrollViewProxy) -> Bool {
        guard let targetIdx = resolveAnchor() else { return false }
        hasRestoredScroll = false
        holder.docsPendingAnchor = nil
        DispatchQueue.main.async {
            proxy.scrollTo(targetIdx, anchor: .top)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                proxy.scrollTo(targetIdx, anchor: .top)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    hasRestoredScroll = true
                    holder.docsScrollOffsets[pageId] = latestMeasuredY
                    holder.docsCurrentScrollOffset = latestMeasuredY
                }
            }
        }
        return true
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                content()
            }
            .scrollPosition($scrollPosition)
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                max(0, geo.contentOffset.y + geo.contentInsets.top)
            } action: { _, newY in
                latestMeasuredY = newY
                guard hasRestoredScroll else { return }
                holder.docsScrollOffsets[pageId] = newY
                let wasShown = holder.docsCurrentScrollOffset > 24
                let shouldShow = newY > 24
                if wasShown != shouldShow || abs(holder.docsCurrentScrollOffset - newY) > 12 {
                    holder.docsCurrentScrollOffset = newY
                }
            }
            .onAppear {
                if performAnchorJump(using: proxy) { return }
                let saved = holder.docsScrollOffsets[pageId] ?? 0
                latestMeasuredY = saved
                holder.docsCurrentScrollOffset = saved
                if saved > 1 {
                    DispatchQueue.main.async {
                        scrollPosition.scrollTo(y: saved)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                            hasRestoredScroll = true
                        }
                    }
                } else {
                    hasRestoredScroll = true
                }
            }
            .onChange(of: holder.docsAnchorTrigger) { _, _ in
                _ = performAnchorJump(using: proxy)
            }
            .onChange(of: holder.docsScrollToTopTrigger) { _, _ in
                withAnimation(.easeOut(duration: 0.24)) {
                    scrollPosition.scrollTo(y: 0)
                }
                holder.docsScrollOffsets[pageId] = 0
                if holder.docsCurrentScrollOffset != 0 {
                    holder.docsCurrentScrollOffset = 0
                }
            }
        }
    }
}

private struct DocArticleView: View {
    let page: DocPage
    let baseUrl: URL?
    @ObservedObject var model: AppState
    @ObservedObject var holder: MainNavHolder

    @Environment(\.colorScheme) private var colorScheme

    private let proseMaxColumnWidth: CGFloat = 684
    private let diagramMaxColumnWidth: CGFloat = 1120

    private var blocks: [DocMarkdownBlock] {
        DocsMarkdownParser.parseCached(id: "\(model.lang.rawValue):\(page.id)", markdown: page.content)
    }

    private func resolvePendingAnchorBlockIndex() -> Int? {
        guard let req = holder.docsPendingAnchor, req.pageId == page.id else { return nil }
        return DocsMarkdownParser.blockIndex(for: req.anchor, in: blocks)
    }

    private func isExpandedDiagramBlock(_ block: DocMarkdownBlock) -> Bool {
        if case .table = block {
            return true
        }
        if case .code(let codeLang, let code) = block {
            let lowLang = codeLang.lowercased()
            return (lowLang == "mermaid" || lowLang == "diagram" || lowLang.isEmpty)
                && MermaidFlowchartEngine.isFlowchartSource(code)
        }
        return false
    }

    private var articleContent: some View {
        VStack(alignment: .center, spacing: 12) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { idx, block in
                let maxColW = isExpandedDiagramBlock(block) ? diagramMaxColumnWidth : proseMaxColumnWidth
                renderBlock(block)
                    .frame(maxWidth: maxColW, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .id(idx)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 36)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    var body: some View {
        DocArticleModernScrollView(
            pageId: page.id,
            holder: holder,
            resolveAnchor: { resolvePendingAnchorBlockIndex() }
        ) {
            articleContent
        }
    }

    @ViewBuilder
    private func renderBlock(_ block: DocMarkdownBlock) -> some View {
        switch block {
        case .divider:
            Divider().opacity(0.45).padding(.vertical, 6)

        case .h1(let s):
            styledMarkdownText(s, isHeading: true)
                .font(.system(size: 24, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .padding(.bottom, 6)

        case .h2(let s):
            styledMarkdownText(s, isHeading: true)
                .font(.system(size: 18, weight: .semibold))
                .tracking(-0.2)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .padding(.top, 16)
                .padding(.bottom, 2)

        case .h3(let s):
            styledMarkdownText(s, isHeading: true)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .padding(.top, 10)
                .padding(.bottom, 1)

        case .paragraph(let s):
            styledMarkdownText(s)
                .font(.system(size: 14))
                .lineSpacing(4)
                .foregroundStyle(.primary.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

        case .list(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        switch item.kind {
                        case .bullet:
                            Text(item.level > 0 ? "◦" : "•")
                                .font(.system(size: item.level > 0 ? 12 : 14, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 16, alignment: .center)
                        case .numbered(let num):
                            Text("\(num).")
                                .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 18, alignment: .trailing)
                        }
                        styledMarkdownText(item.text)
                            .font(.system(size: 14))
                            .lineSpacing(3.5)
                            .foregroundStyle(.primary.opacity(0.88))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .padding(.leading, CGFloat(item.level) * 18)
                }
            }

        case .callout(let style, let text):
            let tintColor: Color = {
                switch style {
                case .info: return Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.09)
                case .warn: return Color(nsColor: .systemOrange).opacity(colorScheme == .dark ? 0.16 : 0.11)
                case .tip: return Color(nsColor: .systemGreen).opacity(colorScheme == .dark ? 0.15 : 0.10)
                case .neutral: return Color(nsColor: .quaternarySystemFill)
                }
            }()
            let iconName: String = {
                switch style {
                case .info: return "info.circle.fill"
                case .warn: return "exclamationmark.triangle.fill"
                case .tip: return "lightbulb.fill"
                case .neutral: return "text.quote"
                }
            }()
            let iconTint: Color = {
                switch style {
                case .info: return Color.accentColor
                case .warn: return Color(nsColor: .systemOrange)
                case .tip: return Color(nsColor: .systemGreen)
                case .neutral: return .secondary
                }
            }()

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: iconName)
                    .font(.system(size: 14))
                    .foregroundStyle(iconTint)
                    .padding(.top, 2)
                styledMarkdownText(text)
                    .font(.system(size: 13.5))
                    .lineSpacing(3.5)
                    .foregroundStyle(.primary.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tintColor))

        case .code(let codeLang, let code):
            let lowLang = codeLang.lowercased()
            let isMermaidOrDiagram = (lowLang == "mermaid" || lowLang == "diagram" || lowLang.isEmpty)
                && MermaidFlowchartEngine.isFlowchartSource(code)
            if isMermaidOrDiagram {
                DocDiagramBlockView(code: code, appState: model)
            } else {
                DocCodeBlockView(langTag: codeLang, code: code, appState: model)
            }

        case .image(let caption, let relPath):
            let nsImg: NSImage? = {
                if let pageDir = page.directoryUrl {
                    let candidate = URL(fileURLWithPath: relPath, relativeTo: pageDir).standardizedFileURL
                    if let hit = DocsMarkdownParser.cachedImage(at: candidate) {
                        return hit
                    }
                }
                if let base = baseUrl {
                    let fallback = URL(fileURLWithPath: relPath, relativeTo: base).standardizedFileURL
                    if let hit = DocsMarkdownParser.cachedImage(at: fallback) {
                        return hit
                    }
                }
                return nil
            }()
            if let nsImg = nsImg {
                let validDims = nsImg.size.width.isFinite && nsImg.size.width > 0 && nsImg.size.height.isFinite && nsImg.size.height > 0
                let aspect = validDims ? max(0.1, nsImg.size.width / nsImg.size.height) : 1.6
                VStack(alignment: .center, spacing: 8) {
                    Image(nsImage: nsImg)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(aspect, contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 360)
                        .padding(.vertical, 14)
                        .padding(.horizontal, 20)
                        .frame(maxWidth: .infinity)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    if !caption.isEmpty {
                        Text(caption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
                .padding(.vertical, 4)
            }

        case .table(let headers, let rows):
            let weights = tableColumnWeights(headers: headers, rows: rows)
            VStack(alignment: .leading, spacing: 0) {
                ProportionalTableRowLayout(weights: weights, spacing: 14) {
                    ForEach(headers.indices, id: \.self) { idx in
                        styledMarkdownText(headers[idx], isHeading: true)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .quaternarySystemFill))

                Divider()

                ForEach(rows.indices, id: \.self) { rIdx in
                    if rIdx > 0 {
                        Divider()
                            .opacity(0.55)
                    }
                    ProportionalTableRowLayout(weights: weights, spacing: 14) {
                        ForEach(0..<headers.count, id: \.self) { cIdx in
                            let val = cIdx < rows[rIdx].count ? rows[rIdx][cIdx] : ""
                            styledMarkdownText(val)
                                .font(.system(size: 13.5).monospacedDigit())
                                .lineSpacing(2.5)
                                .foregroundStyle(.primary.opacity(0.9))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.5)
            )
        }
    }

    private func tableColumnWeights(headers: [String], rows: [[String]]) -> [CGFloat] {
        DocsMarkdownParser.cachedWeights(forHeaders: headers, rows: rows) {
            guard !headers.isEmpty else { return [1.0] }
            let count = headers.count
            var rawWeights: [CGFloat] = headers.indices.map { idx in
                var maxChars = headers[idx].count
                var longestWord = headers[idx]
                    .split(whereSeparator: { $0.isWhitespace })
                    .map(\.count)
                    .max() ?? headers[idx].count
                for r in rows where idx < r.count {
                    let cell = r[idx]
                    maxChars = max(maxChars, cell.count)
                    let cellWord = cell
                        .split(whereSeparator: { $0.isWhitespace })
                        .map(\.count)
                        .max() ?? cell.count
                    longestWord = max(longestWord, cellWord)
                }
                let byWord = CGFloat(max(6, longestWord)) * 1.25
                let byTotal = sqrt(CGFloat(max(8, maxChars))) * 2.9
                return max(byWord, byTotal)
            }
            let sum = max(0.001, rawWeights.reduce(0, +))
            let minShare: CGFloat = count <= 2 ? 0.28 : (count == 3 ? 0.22 : 0.17)
            let maxShare: CGFloat = count <= 2 ? 0.72 : 0.52
            rawWeights = rawWeights.map { min(maxShare, max(minShare, $0 / sum)) }
            return rawWeights
        }
    }

    private func styledMarkdownText(_ raw: String, isHeading: Bool = false) -> Text {
        if let attr = DocsMarkdownParser.styledAttributedText(raw, isHeading: isHeading) {
            return Text(attr)
        }
        return Text(raw)
    }
}

private struct DocCodeBlockView: View {
    let langTag: String
    let code: String
    @ObservedObject var appState: AppState

    @State private var isHovered = false
    @State private var copied = false

    private var blockBackground: Color {
        Color(nsColor: .quaternarySystemFill)
    }

    private var headerBackground: Color {
        Color(nsColor: .tertiarySystemFill)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 0) {
                if !langTag.isEmpty {
                    Text(langTag)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(headerBackground)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    Text(code)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                }
            }
            .background(blockBackground)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code, forType: .string)
                copied = true
                appState.showToast(appState.tr("Команда скопирована", "Command copied"))
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(copied ? Color(nsColor: .systemGreen) : .secondary)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: .tertiarySystemFill))
                    )
            }
            .buttonStyle(.plain)
            .padding(7)
            .opacity((isHovered || copied) ? 1 : 0)
            .animation(.easeOut(duration: 0.14), value: isHovered || copied)
            .help(appState.tr("Копировать", "Copy"))
        }
        .onHover { isHovered = $0 }
    }
}

// MARK: - Full-Width Native Flowchart & Architecture Diagram Engine (Mermaid-Compatible)
private struct DiagramNodeModel: Identifiable {
    enum Tone {
        case standard
        case accent
        case green
        case amber
        case red
    }

    let id: String
    var title: String
    var details: [String]
    var isDecision: Bool
    var tone: Tone
    var incomingBadges: [String] = []
    var subgraphId: String? = nil
}

private struct DiagramEdgeModel {
    let from: String
    let to: String
    let label: String
}

private struct DiagramSubgraphModel: Identifiable {
    let id: String
    let title: String
    var nodeIds: [String]
}

private struct DiagramStageModel: Identifiable {
    let id: String
    let subgraphTitle: String?
    let nodes: [DiagramNodeModel]
    let connectorLabelToNext: String
    let fanOutFromSingle: Bool
    let fanInToSingle: Bool
    let branchCountToNext: Int
}

private enum MermaidFlowchartEngine {
    static func isFlowchartSource(_ source: String) -> Bool {
        for rawLine in source.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("%%") { continue }
            let low = line.lowercased()
            return low.hasPrefix("flowchart ") || low == "flowchart" || low.hasPrefix("graph ") || low == "graph"
        }
        return false
    }

    static func parseStages(_ source: String) -> [DiagramStageModel] {
        guard isFlowchartSource(source) else { return [] }
        var nodesById: [String: DiagramNodeModel] = [:]
        var nodeOrder: [String] = []
        var edges: [DiagramEdgeModel] = []
        var subgraphs: [DiagramSubgraphModel] = []
        var currentSubgraphIdx: Int? = nil

        func ensureNode(_ rawId: String) -> String {
            let cleanId = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
            if nodesById[cleanId] == nil {
                nodesById[cleanId] = DiagramNodeModel(
                    id: cleanId,
                    title: cleanId,
                    details: [],
                    isDecision: false,
                    tone: .standard,
                    subgraphId: currentSubgraphIdx.map { subgraphs[$0].id }
                )
                nodeOrder.append(cleanId)
                if let sIdx = currentSubgraphIdx, !subgraphs[sIdx].nodeIds.contains(cleanId) {
                    subgraphs[sIdx].nodeIds.append(cleanId)
                }
            }
            return cleanId
        }

        func parseNodeToken(_ rawToken: String) -> String {
            var token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
            var tone: DiagramNodeModel.Tone = .standard
            if let range = token.range(of: ":::") {
                let cls = String(token[range.upperBound...]).trimmingCharacters(in: .whitespaces).lowercased()
                token = String(token[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                switch cls {
                case "accent", "primary", "blue": tone = .accent
                case "green", "ok", "success": tone = .green
                case "amber", "warn", "warning", "decision": tone = .amber
                case "red", "err", "error", "danger": tone = .red
                default: break
                }
            }

            var idPart = token
            var rawLabel: String? = nil
            var isDecision = false

            let bOpen = token.firstIndex(of: "[")
            let cOpen = token.firstIndex(of: "{")
            let pOpen = token.firstIndex(of: "(")
            let earliest = [
                bOpen.map { (idx: $0, kind: Character("[")) },
                cOpen.map { (idx: $0, kind: Character("{")) },
                pOpen.map { (idx: $0, kind: Character("(")) },
            ].compactMap { $0 }.min { $0.idx < $1.idx }

            if let open = earliest {
                let closeChar: Character = (open.kind == "[") ? "]" : (open.kind == "{" ? "}" : ")")
                if let closeIdx = token.lastIndex(of: closeChar), open.idx < closeIdx {
                    idPart = String(token[..<open.idx]).trimmingCharacters(in: .whitespaces)
                    rawLabel = String(token[token.index(after: open.idx)..<closeIdx])
                    if open.kind == "{" {
                        isDecision = true
                        if tone == .standard { tone = .amber }
                    }
                }
            }

            let cid = ensureNode(idPart.isEmpty ? token : idPart)
            if var existing = nodesById[cid] {
                if let rawLabel = rawLabel {
                    var unwrapped = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                    if unwrapped.hasPrefix("\"") && unwrapped.hasSuffix("\"") && unwrapped.count >= 2 {
                        unwrapped = String(unwrapped.dropFirst().dropLast())
                    }
                    let normalized = unwrapped
                        .replacingOccurrences(of: "<br/>", with: "\n")
                        .replacingOccurrences(of: "<br>", with: "\n")
                        .replacingOccurrences(of: "\\n", with: "\n")
                    let parts = normalized
                        .components(separatedBy: "\n")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    if let first = parts.first {
                        existing.title = first
                        existing.details = Array(parts.dropFirst())
                    }
                }
                if isDecision { existing.isDecision = true }
                if tone != .standard { existing.tone = tone }
                if existing.subgraphId == nil, let sIdx = currentSubgraphIdx {
                    existing.subgraphId = subgraphs[sIdx].id
                    if !subgraphs[sIdx].nodeIds.contains(cid) {
                        subgraphs[sIdx].nodeIds.append(cid)
                    }
                }
                nodesById[cid] = existing
            }
            return cid
        }

        for rawLine in source.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("%%") || line.hasPrefix("classDef ") || line.hasPrefix("class ") || line.hasPrefix("style ") {
                continue
            }
            if line.hasPrefix("flowchart ") || line.hasPrefix("graph ") {
                continue
            }
            if line.hasPrefix("subgraph ") {
                let rest = String(line.dropFirst("subgraph ".count)).trimmingCharacters(in: .whitespaces)
                var sgId = rest
                var sgTitle = rest
                if let bOpen = rest.firstIndex(of: "["), let bClose = rest.lastIndex(of: "]"), bOpen < bClose {
                    sgId = String(rest[..<bOpen]).trimmingCharacters(in: .whitespaces)
                    sgTitle = String(rest[rest.index(after: bOpen)..<bClose]).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                } else {
                    sgTitle = sgTitle.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                }
                subgraphs.append(DiagramSubgraphModel(id: sgId, title: sgTitle, nodeIds: []))
                currentSubgraphIdx = subgraphs.count - 1
                continue
            }
            if line == "end" {
                currentSubgraphIdx = nil
                continue
            }

            // Parse directed edge: LHS -->|Label| RHS or LHS --> RHS or LHS -.-> RHS
            var arrowRange: Range<String.Index>? = nil
            for arrow in ["==>", "-.->", "-->", "---"] {
                if let r = line.range(of: arrow) {
                    arrowRange = r
                    break
                }
            }

            if let ar = arrowRange {
                let lhs = String(line[..<ar.lowerBound]).trimmingCharacters(in: .whitespaces)
                var rhs = String(line[ar.upperBound...]).trimmingCharacters(in: .whitespaces)
                var edgeLabel = ""
                if rhs.hasPrefix("|"), let secondPipe = rhs.dropFirst().firstIndex(of: "|") {
                    edgeLabel = String(rhs[rhs.index(after: rhs.startIndex)..<secondPipe])
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                    rhs = String(rhs[rhs.index(after: secondPipe)...]).trimmingCharacters(in: .whitespaces)
                }
                let fromId = parseNodeToken(lhs)
                let toId = parseNodeToken(rhs)
                edges.append(DiagramEdgeModel(from: fromId, to: toId, label: edgeLabel))
            } else {
                _ = parseNodeToken(line)
            }
        }

        guard !nodeOrder.isEmpty else { return [] }
        let subgraphIdSet = Set(subgraphs.map(\.id))

        // Build stages first (Case A subgraph layout vs Case B topological rank layout)
        let rawStages: [(id: String, title: String?, nodeIds: [String])]
        if !subgraphs.isEmpty && subgraphs.contains(where: { !$0.nodeIds.isEmpty }) {
            var list: [(id: String, title: String?, nodeIds: [String])] = []
            for sg in subgraphs where !sg.nodeIds.isEmpty {
                list.append((id: sg.id, title: sg.title, nodeIds: sg.nodeIds))
            }
            let groupedNodeIds = Set(subgraphs.flatMap(\.nodeIds))
            for nid in nodeOrder where !groupedNodeIds.contains(nid) && !subgraphIdSet.contains(nid) {
                list.append((id: nid, title: nil, nodeIds: [nid]))
            }
            rawStages = list
        } else {
            var rank: [String: Int] = [:]
            for nid in nodeOrder { rank[nid] = 0 }
            for _ in 0..<max(1, nodeOrder.count) {
                var changed = false
                for e in edges {
                    let u = rank[e.from] ?? 0
                    let v = rank[e.to] ?? 0
                    if v < u + 1 {
                        rank[e.to] = u + 1
                        changed = true
                    }
                }
                if !changed { break }
            }
            let maxRank = rank.values.max() ?? 0
            var list: [(id: String, title: String?, nodeIds: [String])] = []
            for r in 0...maxRank {
                let ids = nodeOrder.filter { (rank[$0] ?? 0) == r }
                if !ids.isEmpty {
                    list.append((id: "rank-\(r)", title: nil, nodeIds: ids))
                }
            }
            rawStages = list
        }

        // Identify stage-to-stage connector labels already rendered so we preserve any
        // branching, intra-stage, cross-stage, or subgraph-scoped edge labels on nodes without duplicates.
        var connectorLabeledEdgeIndices = Set<Int>()
        for idx in rawStages.indices where idx + 1 < rawStages.count {
            let cur = rawStages[idx]
            let next = rawStages[idx + 1]
            let fanOut = (cur.nodeIds.count == 1 && next.nodeIds.count > 1)
            let curSet = Set(cur.nodeIds).union([cur.id])
            let nextSet = Set(next.nodeIds).union([next.id])
            let matchingIndices = edges.indices.filter { curSet.contains(edges[$0].from) && nextSet.contains(edges[$0].to) }
            let uniqueLabels = Array(Set(matchingIndices.map { edges[$0].label }.filter { !$0.isEmpty }))
            if uniqueLabels.count == 1 && !fanOut {
                for ei in matchingIndices where !edges[ei].label.isEmpty {
                    connectorLabeledEdgeIndices.insert(ei)
                }
            }
        }

        var outgoingCount: [String: Int] = [:]
        for e in edges {
            outgoingCount[e.from, default: 0] += 1
        }
        let subgraphById = Dictionary(uniqueKeysWithValues: subgraphs.map { ($0.id, $0) })
        for (ei, e) in edges.enumerated() where !e.label.isEmpty {
            let isBranch = (outgoingCount[e.from] ?? 0) > 1
            let involvesSubgraph = subgraphIdSet.contains(e.from)
                || subgraphIdSet.contains(e.to)
                || nodesById[e.from]?.subgraphId != nil
                || nodesById[e.to]?.subgraphId != nil
            guard isBranch || involvesSubgraph || !connectorLabeledEdgeIndices.contains(ei) else { continue }
            if connectorLabeledEdgeIndices.contains(ei) && !isBranch { continue }
            if !subgraphIdSet.contains(e.to), var tgt = nodesById[e.to] {
                if !tgt.incomingBadges.contains(e.label) {
                    tgt.incomingBadges.append(e.label)
                    nodesById[e.to] = tgt
                }
            } else if subgraphIdSet.contains(e.to), let targetFirst = subgraphById[e.to]?.nodeIds.first, var tgt = nodesById[targetFirst] {
                if !tgt.incomingBadges.contains(e.label) {
                    tgt.incomingBadges.append(e.label)
                    nodesById[targetFirst] = tgt
                }
            }
        }

        return buildStageModels(rawStages: rawStages, nodesById: nodesById, edges: edges)
    }

    private static func buildStageModels(
        rawStages: [(id: String, title: String?, nodeIds: [String])],
        nodesById: [String: DiagramNodeModel],
        edges: [DiagramEdgeModel]
    ) -> [DiagramStageModel] {
        var out: [DiagramStageModel] = []
        for idx in rawStages.indices {
            let cur = rawStages[idx]
            let models = cur.nodeIds.compactMap { nodesById[$0] }
            var connLabel = ""
            var fanOut = false
            var fanIn = false
            if idx + 1 < rawStages.count {
                let next = rawStages[idx + 1]
                let curSet = Set(cur.nodeIds).union([cur.id])
                let nextSet = Set(next.nodeIds).union([next.id])
                let stageEdges = edges.filter { curSet.contains($0.from) && nextSet.contains($0.to) }
                if cur.nodeIds.count == 1 && next.nodeIds.count > 1 {
                    fanOut = true
                } else if cur.nodeIds.count > 1 && next.nodeIds.count == 1 {
                    fanIn = true
                }
                let uniqueLabels = Array(Set(stageEdges.map(\.label).filter { !$0.isEmpty }))
                if uniqueLabels.count == 1 && !fanOut {
                    connLabel = uniqueLabels[0]
                }
            }
            var branchCount = 1
            if fanOut, idx + 1 < rawStages.count {
                branchCount = rawStages[idx + 1].nodeIds.count
            } else if fanIn {
                branchCount = cur.nodeIds.count
            }
            out.append(DiagramStageModel(
                id: cur.id,
                subgraphTitle: cur.title,
                nodes: models,
                connectorLabelToNext: connLabel,
                fanOutFromSingle: fanOut,
                fanInToSingle: fanIn,
                branchCountToNext: branchCount
            ))
        }
        return out
    }
}

private struct DocDiagramBlockView: View {
    let code: String
    @ObservedObject var appState: AppState
    @Environment(\.colorScheme) private var colorScheme

    private var stages: [DiagramStageModel] {
        DocsMarkdownParser.cachedStages(for: code) {
            MermaidFlowchartEngine.parseStages(code)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(appState.tr("Схема работы", "Architecture & Flow Diagram"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color(nsColor: .tertiarySystemFill))

            if stages.isEmpty {
                Text(code)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.9))
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(stages.enumerated()), id: \.element.id) { idx, stage in
                        diagramStageView(stage)
                            .frame(maxWidth: .infinity)

                        if idx + 1 < stages.count {
                            DiagramConnectorView(
                                label: stage.connectorLabelToNext,
                                fanOut: stage.fanOutFromSingle,
                                fanIn: stage.fanInToSingle,
                                branchCount: stage.branchCountToNext
                            )
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .quaternarySystemFill).opacity(colorScheme == .dark ? 0.65 : 0.75))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.5)
        )
    }

    @ViewBuilder
    private func diagramStageView(_ stage: DiagramStageModel) -> some View {
        if let sgTitle = stage.subgraphTitle, !sgTitle.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(sgTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                AdaptiveDiagramGrid(minCardWidth: stage.nodes.count >= 5 ? 132 : 156, spacing: 10) {
                    ForEach(stage.nodes) { node in
                        DiagramNodeCardView(node: node)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor).opacity(colorScheme == .dark ? 0.45 : 0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), style: StrokeStyle(lineWidth: 0.8, dash: [4, 3]))
            )
        } else {
            AdaptiveDiagramGrid(minCardWidth: stage.nodes.count >= 5 ? 136 : 162, spacing: 10) {
                ForEach(stage.nodes) { node in
                    DiagramNodeCardView(node: node)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

private struct DiagramNodeCardView: View {
    let node: DiagramNodeModel
    @Environment(\.colorScheme) private var colorScheme

    private var strokeColor: Color {
        switch node.tone {
        case .standard:
            return Color(nsColor: .separatorColor).opacity(colorScheme == .dark ? 0.65 : 0.55)
        case .accent:
            return Color.accentColor.opacity(0.62)
        case .green:
            return StatusPalette.green.opacity(0.62)
        case .amber:
            return StatusPalette.amber.opacity(0.68)
        case .red:
            return StatusPalette.red.opacity(0.68)
        }
    }

    private var cardFill: Color {
        switch node.tone {
        case .standard:
            return Color(nsColor: .controlBackgroundColor).opacity(colorScheme == .dark ? 0.78 : 0.96)
        case .accent:
            return Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.08)
        case .green:
            return StatusPalette.green.opacity(colorScheme == .dark ? 0.16 : 0.09)
        case .amber:
            return StatusPalette.amber.opacity(colorScheme == .dark ? 0.16 : 0.10)
        case .red:
            return StatusPalette.red.opacity(colorScheme == .dark ? 0.18 : 0.10)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !node.incomingBadges.isEmpty {
                HStack(spacing: 5) {
                    ForEach(node.incomingBadges, id: \.self) { badge in
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.turn.down.right")
                                .font(.system(size: 9, weight: .bold))
                            Text(badge)
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(node.tone == .red ? StatusPalette.red : Color.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill((node.tone == .red ? StatusPalette.red : Color.accentColor).opacity(0.14))
                        )
                    }
                }
                .padding(.bottom, 1)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if node.isDecision {
                    Image(systemName: "diamond.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(StatusPalette.amber)
                }
                Text(node.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !node.details.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(node.details.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(strokeColor, lineWidth: node.tone == .standard ? 0.7 : 1.1)
        )
    }
}

private struct DiagramConnectorView: View {
    let label: String
    let fanOut: Bool
    let fanIn: Bool
    let branchCount: Int

    var body: some View {
        VStack(spacing: 0) {
            Canvas { ctx, size in
                let midX = size.width / 2
                let stroke = StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round)
                let color = Color.secondary.opacity(0.55)

                if fanOut || fanIn {
                    let count = max(2, branchCount)
                    let tapXs = (0..<count).map { idx in
                        size.width * (CGFloat(idx) + 0.5) / CGFloat(count)
                    }
                    let spanLeft = tapXs.first ?? size.width * 0.25
                    let spanRight = tapXs.last ?? size.width * 0.75
                    let busY = size.height * 0.48
                    var p = Path()
                    if fanOut {
                        p.move(to: CGPoint(x: midX, y: 0))
                        p.addLine(to: CGPoint(x: midX, y: busY))
                        p.move(to: CGPoint(x: spanLeft, y: busY))
                        p.addLine(to: CGPoint(x: spanRight, y: busY))
                        for tapX in tapXs {
                            p.move(to: CGPoint(x: tapX, y: busY))
                            p.addLine(to: CGPoint(x: tapX, y: size.height - 2))
                        }
                        ctx.stroke(p, with: .color(color), style: stroke)
                        for tapX in tapXs {
                            drawArrowHead(ctx: &ctx, tip: CGPoint(x: tapX, y: size.height), color: color)
                        }
                    } else {
                        for tapX in tapXs {
                            p.move(to: CGPoint(x: tapX, y: 0))
                            p.addLine(to: CGPoint(x: tapX, y: busY))
                        }
                        p.move(to: CGPoint(x: spanLeft, y: busY))
                        p.addLine(to: CGPoint(x: spanRight, y: busY))
                        p.move(to: CGPoint(x: midX, y: busY))
                        p.addLine(to: CGPoint(x: midX, y: size.height - 2))
                        ctx.stroke(p, with: .color(color), style: stroke)
                        drawArrowHead(ctx: &ctx, tip: CGPoint(x: midX, y: size.height), color: color)
                    }
                } else {
                    var p = Path()
                    p.move(to: CGPoint(x: midX, y: 0))
                    p.addLine(to: CGPoint(x: midX, y: size.height - 2))
                    ctx.stroke(p, with: .color(color), style: stroke)
                    drawArrowHead(ctx: &ctx, tip: CGPoint(x: midX, y: size.height), color: color)
                }
            }
            .frame(height: label.isEmpty ? 22 : 30)
            .overlay {
                if !label.isEmpty {
                    Text(label)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color(nsColor: .windowBackgroundColor))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 0.6)
                        )
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func drawArrowHead(ctx: inout GraphicsContext, tip: CGPoint, color: Color) {
        var head = Path()
        head.move(to: tip)
        head.addLine(to: CGPoint(x: tip.x - 4, y: tip.y - 6))
        head.addLine(to: CGPoint(x: tip.x + 4, y: tip.y - 6))
        head.closeSubpath()
        ctx.fill(head, with: .color(color))
    }
}

private struct AdaptiveDiagramGrid: Layout {
    var minCardWidth: CGFloat = 156
    var spacing: CGFloat = 10

    private func computeRows(count: Int, availableWidth: CGFloat) -> [[Int]] {
        guard count > 0 else { return [] }
        let safeW = (availableWidth.isFinite && availableWidth > 0) ? max(160, availableWidth) : 640
        let maxCols = max(1, min(count, Int((safeW + spacing) / (minCardWidth + spacing))))
        let rowCount = Int(ceil(Double(count) / Double(maxCols)))
        let balancedCols = max(1, Int(ceil(Double(count) / Double(max(1, rowCount)))))
        var rows: [[Int]] = []
        var idx = 0
        while idx < count {
            let end = min(count, idx + balancedCols)
            rows.append(Array(idx..<end))
            idx = end
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let count = subviews.count
        guard count > 0 else { return .zero }
        if let rawW = proposal.width, rawW.isFinite, rawW <= 1 {
            return CGSize(width: 0, height: 0)
        }
        let width: CGFloat = {
            if let rawW = proposal.width, rawW.isFinite, rawW > 1 {
                return max(160, rawW)
            }
            return 640
        }()
        let rows = computeRows(count: count, availableWidth: width)
        var totalHeight: CGFloat = 0

        for (rIdx, rowIndices) in rows.enumerated() {
            let cols = rowIndices.count
            let colW = max(40, floor((width - spacing * CGFloat(max(0, cols - 1))) / CGFloat(cols)))
            var rowMaxH: CGFloat = 0
            for i in rowIndices {
                let sz = subviews[i].sizeThatFits(ProposedViewSize(width: colW, height: nil))
                rowMaxH = max(rowMaxH, sz.height.isFinite ? sz.height : 0)
            }
            totalHeight += rowMaxH
            if rIdx > 0 { totalHeight += spacing }
        }
        return CGSize(width: width, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let count = subviews.count
        guard count > 0 else { return }
        let safeBoundsW = (bounds.width.isFinite && bounds.width > 0) ? max(160, bounds.width) : 640
        let rows = computeRows(count: count, availableWidth: safeBoundsW)
        var y = bounds.minY

        for rowIndices in rows {
            let cols = rowIndices.count
            let colW = max(40, floor((safeBoundsW - spacing * CGFloat(max(0, cols - 1))) / CGFloat(cols)))
            var rowMaxH: CGFloat = 0
            for i in rowIndices {
                let sz = subviews[i].sizeThatFits(ProposedViewSize(width: colW, height: nil))
                rowMaxH = max(rowMaxH, sz.height.isFinite ? sz.height : 0)
            }

            var x = bounds.minX
            let limitMaxX = bounds.minX + safeBoundsW
            for (pos, i) in rowIndices.enumerated() {
                let itemW = (pos == cols - 1) ? max(40, limitMaxX - x) : colW
                subviews[i].place(
                    at: CGPoint(x: x, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: itemW, height: rowMaxH)
                )
                x += itemW + spacing
            }
            y += rowMaxH + spacing
        }
    }
}

private struct ProportionalTableRowLayout: Layout {
    let weights: [CGFloat]
    var spacing: CGFloat = 14

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        if let rawW = proposal.width, rawW.isFinite, rawW <= 1 {
            return CGSize(width: 0, height: 0)
        }
        let count = subviews.count
        let totalSpacing = spacing * CGFloat(max(0, count - 1))
        let safeW: CGFloat = {
            if let rawW = proposal.width, rawW.isFinite, rawW > 1 {
                return rawW
            }
            return 620
        }()
        let availableWidth = max(140, safeW - totalSpacing)
        let sumWeights = max(0.001, weights.prefix(count).reduce(0, +))

        var maxHeight: CGFloat = 0
        for idx in subviews.indices {
            let w = idx < weights.count ? weights[idx] : 1.0
            let colWidth = max(24, floor(availableWidth * (w / sumWeights)))
            let sz = subviews[idx].sizeThatFits(ProposedViewSize(width: colWidth, height: nil))
            maxHeight = max(maxHeight, sz.height.isFinite ? sz.height : 0)
        }
        return CGSize(width: availableWidth + totalSpacing, height: maxHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let count = subviews.count
        let totalSpacing = spacing * CGFloat(max(0, count - 1))
        let safeBoundsW = (bounds.width.isFinite && bounds.width > 0) ? bounds.width : 620
        let availableWidth = max(140, safeBoundsW - totalSpacing)
        let sumWeights = max(0.001, weights.prefix(count).reduce(0, +))

        var x = bounds.minX
        let limitMaxX = bounds.minX + safeBoundsW
        for idx in subviews.indices {
            let w = idx < weights.count ? weights[idx] : 1.0
            let colWidth: CGFloat = (idx == count - 1)
                ? max(24, limitMaxX - x)
                : max(24, floor(availableWidth * (w / sumWeights)))
            let sz = subviews[idx].sizeThatFits(ProposedViewSize(width: colWidth, height: nil))
            let safeH: CGFloat = (sz.height.isFinite && sz.height >= 0) ? sz.height : 0
            subviews[idx].place(
                at: CGPoint(x: x, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: colWidth, height: safeH)
            )
            x += colWidth + spacing
        }
    }
}

enum DocsSelfTestRunner {
    @MainActor
    static func runAllDocsLayoutTests(state: AppState) -> Int {
        var testedCount = 0
        let repo = DocsRepository()
        let holder = MainNavHolder()
        for lang in [AppLang.ru, AppLang.en] {
            repo.reload(lang: lang)
            for page in repo.pages {
                let article = DocArticleView(page: page, baseUrl: repo.docsBaseUrl, model: state, holder: holder)
                    .environmentObject(state)
                    .environmentObject(state.configStore)
                let host = NSHostingView(rootView: article)
                for width in [CGFloat(0), CGFloat(320), CGFloat(640), CGFloat(960), CGFloat(1440)] {
                    host.frame = NSRect(x: 0, y: 0, width: width, height: 900)
                    host.layoutSubtreeIfNeeded()
                    _ = host.fittingSize
                }
                // Explicit .infinity proposal guard test (prevents regression of AdaptiveDiagramGrid SIGTRAP)
                let infView = DocArticleView(page: page, baseUrl: repo.docsBaseUrl, model: state, holder: holder)
                    .fixedSize(horizontal: false, vertical: true)
                    .environmentObject(state)
                    .environmentObject(state.configStore)
                let infHost = NSHostingView(rootView: infView)
                infHost.frame = NSRect(x: 0, y: 0, width: 960, height: 900)
                infHost.layoutSubtreeIfNeeded()
                testedCount += 1
            }
        }
        return testedCount
    }
}
